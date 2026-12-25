//! エンジンが，候補を手元側で出すセッション(openClientSession)に送る指示(UiCommand)を受け取り，Fcitx 5 の候補の一覧に出せる形にして持つ．
//! 候補ウィンドウ(hajime-candidate-ui)を入力位置に置けない入力欄(Wayland)で使う(ADR 0012)．
//! 入力位置のウィンドウに候補ウィンドウと同じ画像を描くとき(popup)のために，届いた指示そのものも順に溜めておく

use ipc::framing::read_message;
use ipc::timing::RECONNECT_MILLISECONDS;
use ipc::{BranchMap, CandidateList, InputMode, PointerTarget, UiCommand};
use std::io::Write;
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::Duration;

/// Fcitx 5 の候補の一覧に出すキーの案内の数
const MAXIMUM_HINTS: usize = 3;
/// 溜めておく指示の数の上限．アドオンは知らせのたびに取り出すので，ふつうは数個しか溜まらない．
/// 取り出されないまま超えたら，古い指示を捨てて候補を消す指示に置き換える(中身のつじつまが合わなくなるため)
const MAXIMUM_PENDING: usize = 256;

/// 一覧の 1 行
#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub text: String,
    /// 候補の横に添える説明(「入力のまま」・絵文字の名前・ユーザー辞書の語のコメントなど)．無ければ空
    pub comment: String,
    /// 押したときにエンジンに知らせる対象
    pub target: PointerTarget,
}

/// Fcitx 5 に出す候補の一覧と案内
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Panel {
    pub entries: Vec<Entry>,
    /// 選んでいる候補(entries の位置)
    pub selected: Option<usize>,
    /// 候補の上に出す案内(注釈・誤用の注意など)
    pub note: String,
    /// 候補の下に出すキーの案内
    pub hints: String,
    /// 1 つ目の候補の位置と，候補の総数(「3 / 12」)
    pub position: Option<(u32, u32)>,
}

impl Panel {
    /// 指示を当てる．候補に関係しない指示(書体・モード表示・手書き)は持たない
    pub fn apply(&mut self, command: UiCommand) {
        match command {
            UiCommand::ShowCandidates { list, .. } => *self = Self::from_list(list),
            UiCommand::ShowBranchMap { map, .. } => *self = Self::from_map(map),
            UiCommand::Hide => *self = Self::default(),
            // Fcitx 5 の案内は文字の行なので，部品を 1 行の文にしたものを出す
            UiCommand::ShowNote { note, .. } => {
                *self = Self {
                    note: note.text,
                    ..Self::default()
                }
            }
            _ => {}
        }
    }

    /// キーの案内．Fcitx 5 の案内は 1 行の文字なので，先頭の MAXIMUM_HINTS 個だけを出す(全部を並べるとウィンドウが画面の幅ほどになる)
    fn hints(hints: &[ipc::KeyHint]) -> String {
        hints
            .iter()
            .take(MAXIMUM_HINTS)
            .map(|hint| format!("{} {}", hint.keys, hint.label))
            .collect::<Vec<_>>()
            .join("　")
    }

    fn from_list(list: CandidateList) -> Self {
        Self {
            entries: list
                .entries
                .into_iter()
                .enumerate()
                .map(|(index, entry)| Entry {
                    text: entry.text,
                    comment: entry.annotation.or(entry.detail).unwrap_or_default(),
                    target: PointerTarget::Entry {
                        index: index as u32,
                    },
                })
                .collect(),
            selected: list.selected_entry.map(|index| index as usize),
            note: list.note.map(|note| note.text).unwrap_or_default(),
            hints: list.hints.as_deref().map(Self::hints).unwrap_or_default(),
            position: Some((list.position, list.total)),
        }
    }

    /// 分岐図は，選んでいる文節の候補(語の候補のあとに，カタカナなどの種類)を一覧にする
    fn from_map(map: BranchMap) -> Self {
        let Some(column) = map.columns.into_iter().find(|column| column.is_focused) else {
            return Self::default();
        };
        let alternatives = column.alternatives.len();
        let selected = column
            .selected_variant
            .map(|index| alternatives + index as usize)
            .or(column.selected_alternative.map(|index| index as usize));
        let note = column
            .usage_note
            .or(map.note.map(|note| note.text))
            .unwrap_or_default();
        let notes = column.alternative_notes;
        let details = column.alternative_details.unwrap_or_default();
        let comment = |index: usize| {
            notes
                .get(index)
                .cloned()
                .flatten()
                .or_else(|| details.get(index).cloned().flatten())
                .unwrap_or_default()
        };
        let entries = column
            .alternatives
            .into_iter()
            .enumerate()
            .map(|(index, text)| Entry {
                text,
                comment: comment(index),
                target: PointerTarget::Alternative {
                    index: index as u32,
                },
            })
            .chain(
                column
                    .variants
                    .into_iter()
                    .enumerate()
                    .map(|(index, text)| Entry {
                        text,
                        comment: String::new(),
                        target: PointerTarget::Variant {
                            index: index as u32,
                        },
                    }),
            )
            .collect();
        Self {
            entries,
            selected,
            note,
            hints: Self::hints(&map.hints),
            position: Some((map.position, map.total)),
        }
    }
}

/// 入力位置のウィンドウに描く側(popup)に渡す，届いた順の知らせ
#[derive(Clone, Debug, PartialEq)]
pub enum Arrival {
    Command(Box<UiCommand>),
    /// エンジンとの接続が切れた(出しているものを消す)
    Disconnected,
}

#[derive(Default)]
struct Shared {
    panel: Panel,
    /// まだ取り出していない知らせ(keeps_arrivals のときだけ溜める)
    arrivals: Vec<Arrival>,
    /// コマンド(hajime-ime)から頼まれた入力モード．続けて頼まれたら，最後のものだけを残す
    requested_mode: Option<InputMode>,
}

impl Shared {
    fn push(&mut self, arrival: Arrival) {
        if self.arrivals.len() >= MAXIMUM_PENDING {
            self.arrivals.clear();
            self.arrivals
                .push(Arrival::Command(Box::new(UiCommand::Hide)));
        }
        self.arrivals.push(arrival);
    }

    fn receive(&mut self, command: UiCommand, keeps_arrivals: bool) {
        // 入力モードは候補の表示ではないので，表示には渡さず，入力欄を受け持つ側が取り出すまで持つ
        if let UiCommand::SelectMode { mode } = command {
            self.requested_mode = Some(mode);
            return;
        }
        if keeps_arrivals {
            self.push(Arrival::Command(Box::new(command.clone())));
        }
        self.panel.apply(command);
    }
}

/// 候補の一覧を受け取り続ける．変わったら notify に 1 バイト書く(アドオンはその読む側を Fcitx 5 のイベントループで見る)
pub struct Receiver {
    shared: Arc<Mutex<Shared>>,
}

impl Receiver {
    /// keeps_arrivals なら，届いた指示そのものも溜めておく(take_arrivals で取り出す)
    pub fn start(path: PathBuf, notify: UnixStream, keeps_arrivals: bool) -> std::io::Result<Self> {
        let shared = Arc::new(Mutex::new(Shared::default()));
        let thread_shared = Arc::clone(&shared);
        std::thread::Builder::new()
            .name("hajime-candidate-receiver".into())
            .spawn(move || receive(&path, &thread_shared, notify, keeps_arrivals))?;
        Ok(Self { shared })
    }

    pub fn panel(&self) -> Panel {
        self.shared
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .panel
            .clone()
    }

    /// コマンドから頼まれた入力モード．一度取り出したら消える
    pub fn take_requested_mode(&self) -> Option<InputMode> {
        self.shared
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .requested_mode
            .take()
    }

    /// 前に取り出してから届いた知らせ(届いた順)
    pub fn take_arrivals(&self) -> Vec<Arrival> {
        std::mem::take(
            &mut self
                .shared
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .arrivals,
        )
    }
}

fn receive(
    path: &std::path::Path,
    shared: &Mutex<Shared>,
    mut notify: UnixStream,
    keeps_arrivals: bool,
) {
    loop {
        if let Ok(mut stream) = ipc::unix::connect(path) {
            while let Ok(command) = read_message::<_, UiCommand>(&mut stream) {
                shared
                    .lock()
                    .unwrap_or_else(PoisonError::into_inner)
                    .receive(command, keeps_arrivals);
                // 知らせが溜まっていても 1 回読めば足りるので，書けなくてもよい
                let _ = notify.write(&[1]);
            }
            // 切れたら候補を消す(エンジンが止まった)
            {
                let mut shared = shared.lock().unwrap_or_else(PoisonError::into_inner);
                shared.panel = Panel::default();
                shared.requested_mode = None;
                if keeps_arrivals {
                    shared.push(Arrival::Disconnected);
                }
            }
            let _ = notify.write(&[1]);
        }
        std::thread::sleep(Duration::from_millis(RECONNECT_MILLISECONDS));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    // 指示は JSON から作る．型に省ける項目が足されても，この試験を書き換えずに済む
    fn command(json: serde_json::Value) -> UiCommand {
        serde_json::from_value(json).unwrap()
    }

    #[test]
    fn keeps_only_the_last_requested_mode_and_the_shown_candidates() {
        let mut shared = Shared::default();
        shared.receive(
            command(serde_json::json!({
                "type": "showNote",
                "note": {"tone": "info", "title": "準備中", "text": "準備中"},
            })),
            true,
        );
        let shown = shared.panel.clone();
        for mode in ["japanese", "direct"] {
            shared.receive(
                command(serde_json::json!({"type": "selectMode", "mode": mode})),
                true,
            );
        }
        assert_eq!(shared.requested_mode, Some(InputMode::Direct));
        // 出している案内は消えず，描く側にも渡さない
        assert_eq!(shared.panel, shown);
        assert_eq!(shared.arrivals.len(), 1);
    }

    fn column(focused: bool) -> serde_json::Value {
        serde_json::json!({
            "text": "天気",
            "alternatives": ["天気", "転機"],
            "selectedAlternative": 1,
            "variants": ["テンキ"],
            "isFocused": focused,
            "isUncertain": false,
            "isDecided": false,
            "alternativeNotes": [null, null],
        })
    }

    #[test]
    fn 分岐図は選んでいる文節の候補と種類を一覧にする() {
        let mut panel = Panel::default();
        panel.apply(command(serde_json::json!({
            "type": "showBranchMap",
            "map": {
                "columns": [column(false), column(true)],
                "position": 2,
                "total": 3,
                "note": {"tone": "info", "title": "案内", "text": "案内"},
                "hints": [{"keys": "⇧←→", "label": "区切り調整"}],
            },
        })));
        let texts: Vec<&str> = panel
            .entries
            .iter()
            .map(|entry| entry.text.as_str())
            .collect();
        assert_eq!(texts, ["天気", "転機", "テンキ"]);
        assert_eq!(
            panel.entries[1].target,
            PointerTarget::Alternative { index: 1 }
        );
        assert_eq!(panel.entries[2].target, PointerTarget::Variant { index: 0 });
        assert_eq!(panel.selected, Some(1));
        assert_eq!(panel.note, "案内");
        assert_eq!(panel.hints, "⇧←→ 区切り調整");
        assert_eq!(panel.position, Some((2, 3)));
    }

    #[test]
    fn 溜めた知らせが上限を超えたら_古いものを捨てて候補を消す指示に置き換える() {
        let mut shared = Shared::default();
        for _ in 0..MAXIMUM_PENDING {
            shared.push(Arrival::Disconnected);
        }
        assert_eq!(shared.arrivals.len(), MAXIMUM_PENDING);
        shared.push(Arrival::Disconnected);
        assert_eq!(
            shared.arrivals,
            [
                Arrival::Command(Box::new(UiCommand::Hide)),
                Arrival::Disconnected
            ]
        );
    }

    #[test]
    fn 一覧の候補を出し_隠すと消す() {
        let mut panel = Panel::default();
        panel.apply(command(serde_json::json!({
            "type": "showCandidates",
            "list": {
                "variants": [],
                "entries": [{"text": "→"}, {"text": "へんかん", "annotation": "入力のまま"}],
                "selectedEntry": 0,
                "focus": "candidate",
                "position": 1,
                "total": 1,
            },
        })));
        assert_eq!(panel.entries[0].text, "→");
        assert_eq!(panel.entries[1].comment, "入力のまま");
        assert_eq!(panel.entries[1].target, PointerTarget::Entry { index: 1 });
        panel.apply(command(serde_json::json!({"type": "hide"})));
        assert_eq!(panel, Panel::default());
    }
}
