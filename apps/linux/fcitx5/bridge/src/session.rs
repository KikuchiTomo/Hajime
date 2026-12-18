//! エンジンの 1 つのセッションにキーを送り，返ってきた編集の操作を Fcitx 5 に渡せる形にまとめる(Windows の TSF の DLL の text_service と同じ役)

use ipc::client::{EngineClient, Outcome, Pending};
use ipc::timing::{CONVERSION_RESPONSE_MILLISECONDS, KEY_RESPONSE_MILLISECONDS, MAXIMUM_LATE_KEYS};
use ipc::{
    EditOperation, ErrorCode, FieldContext, InputMode, Key, KeyInput, Rect, RequestBody,
    ResponseBody, SessionState, TextMark, TextStyle,
};
use std::collections::VecDeque;
use std::rc::Rc;
use std::time::{Duration, Instant};

/// キーの返事を待つ時間．間に合わなければ，あとで(次のキーか wake で)反映する
const RESPONSE_TIMEOUT: Duration = Duration::from_millis(KEY_RESPONSE_MILLISECONDS);
/// 変換のキー(Space・変換)の返事を待つ時間．文全体を変換し直すので長く待つ
const CONVERSION_TIMEOUT: Duration = Duration::from_millis(CONVERSION_RESPONSE_MILLISECONDS);
/// 遅れた返事があるあいだ，届いたかを見に来てもらう間隔(ミリ秒)
const LATE_POLL_MILLISECONDS: u32 = 10;

/// 候補をどこに出すセッションか
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Display {
    /// 候補ウィンドウ(入力位置を画面の上の位置で知らせられる入力欄．X11)
    Window,
    /// Fcitx 5 の候補の一覧(候補のウィンドウを入力位置に置けない入力欄．Wayland)
    Client,
    /// アドオンが候補ウィンドウと同じ画像を描く，入力位置のウィンドウ(Wayland の入力メソッドのインターフェース zwp_input_method_v2 を使える入力欄)
    Popup,
}

/// 入力中の文字
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Preedit {
    pub segments: Vec<(String, TextStyle)>,
    /// 区間ごとの印(segments と同じ並び．変換の見直しで割れた所など)．印を知らないエンジンの区間は None
    pub marks: Vec<Option<TextMark>>,
    /// 入力位置(入力中の文字の頭からの UTF-16 の位置)．None なら末尾
    pub caret: Option<u32>,
    /// 候補のウィンドウをそろえる字(入力中の文字の頭からの UTF-16 の位置)．None なら頭
    pub panel_anchor: Option<u32>,
}

impl Preedit {
    pub fn text(&self) -> String {
        self.segments
            .iter()
            .map(|(text, _)| text.as_str())
            .collect()
    }

    /// Fcitx 5 に知らせるカーソルの位置(入力中の文字の頭からのバイト数)．候補のウィンドウをそろえる字があればその字，無ければ入力位置．
    /// アプリはカーソルの画面の上の位置を知らせるので，候補のウィンドウをその字にそろえられる(mozc と同じ)
    pub fn cursor_bytes(&self) -> usize {
        let text = self.text();
        match self.panel_anchor.or(self.caret) {
            Some(units) => byte_offset(&text, units),
            None => text.len(),
        }
    }
}

impl Preedit {
    /// アドオンが描く入力位置のウィンドウ(Display::Popup)を出す入力欄で，Fcitx 5 に知らせるカーソルの位置(バイト数)．
    /// ウィンドウを置く場所はコンポジターがカーソルの位置に合わせて決めるので，カーソルをウィンドウをそろえたい字に置く．
    /// 候補のウィンドウをそろえる字があればその字．無くても，変換して文節を選んでいるあいだは入力中の文字の頭
    /// (候補ウィンドウが分岐図を入力中の文字の頭にそろえるのと同じ)．打っているあいだは入力位置
    pub fn popup_cursor_bytes(&self) -> usize {
        let converting = self
            .segments
            .iter()
            .any(|(_, style)| *style == TextStyle::Focused);
        if self.panel_anchor.is_none() && converting {
            return 0;
        }
        self.cursor_bytes()
    }
}

/// text の頭から UTF-16 で units 進んだ位置のバイト数(字の途中なら次の字の頭．末尾を超えたら末尾)
pub fn byte_offset(text: &str, units: u32) -> usize {
    let mut passed = 0u32;
    for (index, character) in text.char_indices() {
        if passed >= units {
            return index;
        }
        passed += character.len_utf16() as u32;
    }
    text.len()
}

/// 1 回のキー(または wake など)の結果．遅れて届いた前のキーの返事も，送った順にまとめてある
#[derive(Debug, Default, PartialEq)]
pub struct Output {
    /// キーをこちらで受け取ったか(false ならアプリに渡す)
    pub handled: bool,
    /// 確定する文字(複数の確定はつなげる)
    pub commit: String,
    /// 入力中の文字．None なら前のまま
    pub preedit: Option<Preedit>,
    /// 入力中の文字を出す前に，入力位置の前から消す字数(入力中の予測を確定した直後に戻すとき)
    pub replaced_length: u32,
    /// この時間(ミリ秒)のあとに wake を送る．None なら送らない
    pub wake_after: Option<u32>,
    /// 選んでいる文字の再変換を頼まれた(読める字数の上限)
    pub reconversion: Option<u32>,
    /// 選んでいる文字の単語の登録を頼まれた(読める字数の上限)
    pub registration: Option<u32>,
}

pub struct Session {
    client: Rc<EngineClient>,
    display: Display,
    session: Option<u32>,
    is_composing: bool,
    mode: InputMode,
    /// エンジンが読みたい，入力位置の前の文字の数
    preceding_text_length: u32,
    /// 設定の「キー配列」(ABC・US・Dvorak・Colemak)．None なら OS の配列のまま打つ
    keyboard_layout: Option<String>,
    /// キーを離したことも知らせてほしいか(親指シフト入力で，決まっていない打鍵があるあいだ)
    wants_key_releases: bool,
    /// 単独で押したら知らせてほしい修飾キー(切り替えなどのキーに割り当てた左右の Alt)
    solo_keys: Vec<Key>,
    /// 表に無いキーを，エンジンに送らずにアプリに渡してよい状態(英数のモード)．送るときは None
    passing: Option<SessionState>,
    /// 返事の届いていない要求(送った順)
    late: VecDeque<Pending>,
    /// 遅れた返事が溜まりきっている(MAXIMUM_LATE_KEYS)あいだに打たれたキー(打った順)．まだエンジンに送っていない．
    /// 受け取ったことにして溜め，返事が片付いて空きができたら，溜めた順にエンジンへ送る(キーを失わず，順も変えない)
    held: VecDeque<(KeyInput, FieldContext)>,
}

/// 溜めておくキーの数の上限．エンジンが答えられるようになるまでの打鍵がこれを超えるときは，超えた分から待たせる
const MAXIMUM_HELD_KEYS: usize = 1024;

impl Session {
    pub fn new(client: Rc<EngineClient>, display: Display) -> Self {
        Self {
            client,
            display,
            session: None,
            is_composing: false,
            mode: InputMode::Japanese,
            preceding_text_length: 0,
            keyboard_layout: None,
            wants_key_releases: false,
            solo_keys: Vec::new(),
            passing: None,
            late: VecDeque::new(),
            held: VecDeque::new(),
        }
    }

    pub fn is_composing(&self) -> bool {
        self.is_composing
    }

    pub fn mode(&self) -> InputMode {
        self.mode
    }

    pub fn preceding_text_length(&self) -> u32 {
        self.preceding_text_length
    }

    pub fn keyboard_layout(&self) -> Option<&str> {
        self.keyboard_layout.as_deref()
    }

    pub fn key(&mut self, input: KeyInput, context: FieldContext) -> Output {
        // パスワードなどの秘密の欄では，キーをエンジンに送らずアプリに渡す．組み立て中か，前のキーの返事を待っているあいだは送る
        // (エンジンが秘密の欄と知って組み立てを終え，キーを渡すと答える)
        if context.is_secure && !self.is_composing && self.late.is_empty() {
            return Output::default();
        }
        // CapsLock は，切り替えなどのキーに割り当てているときの，Shift などを押していないものだけ送る(ほかは大文字のロックのキーのまま)
        if input.key == Key::CapsLock
            && !(self.wants_solo(&Key::CapsLock)
                && !input.modifiers.shift
                && !input.modifiers.control
                && !input.modifiers.alt)
        {
            return Output::default();
        }
        // 英数のモードで受け取らないキーは，エンジンと通信せずにアプリに渡す(ゲームの操作のキーを待たせない)．
        // 受け取るキーの判断は Windows の DLL と同じ(tsf の filter)．「¥」のキーは，修飾キーによって入れる文字をエンジンが決めるので送る．
        // 割り当てた修飾キーの単独押しは，受け取るキーの表に無くても送る(英数から日本語に切り替えられるように)
        if self.late.is_empty()
            && input.key != Key::Yen
            && !self.wants_solo(&input.key)
            && self
                .passing
                .as_ref()
                .is_some_and(|state| !hajime_tsf::filter::consumes(Some(state), &input))
        {
            return Output::default();
        }
        let timeout = if matches!(input.key, Key::Space | Key::Henkan) {
            CONVERSION_TIMEOUT
        } else {
            RESPONSE_TIMEOUT
        };
        self.send_key(timeout, input, context)
    }

    pub fn wants_solo(&self, key: &Key) -> bool {
        self.solo_keys.contains(key)
    }

    /// キーを離したことを知らせる．エンジンが頼んでいないとき・返事が遅れているときは知らせず None を返す
    /// (知らせなくても，判定時間が過ぎたときの wake で決まる)
    pub fn key_released(&mut self, input: KeyInput, context: FieldContext) -> Option<Output> {
        if !self.wants_key_releases || !self.late.is_empty() {
            return None;
        }
        Some(
            self.request(RESPONSE_TIMEOUT, |session| RequestBody::KeyReleased {
                session,
                input: input.clone(),
                context: context.clone(),
            }),
        )
    }

    pub fn wake(&mut self, context: FieldContext) -> Output {
        // 遅れた返事を待っているあいだは，エンジンに尋ねずに届いた分だけを反映して返す．
        // 続けて wake を送ると，その結果で，いま反映した確定や入力中の文字を取りこぼす
        if !self.late.is_empty() || !self.held.is_empty() {
            let mut output = Output::default();
            self.apply_late(&mut output, Duration::ZERO);
            self.flush_held();
            if !self.late.is_empty() || !self.held.is_empty() {
                output.wake_after = Some(LATE_POLL_MILLISECONDS);
            }
            return output;
        }
        self.request(RESPONSE_TIMEOUT, |session| RequestBody::Wake {
            session,
            context: context.clone(),
        })
    }

    pub fn activate(&mut self, context: FieldContext) -> Output {
        self.request(RESPONSE_TIMEOUT, |session| RequestBody::Activate {
            session,
            context: context.clone(),
        })
    }

    /// 入力先から外れた．組み立て中の文字の扱いはエンジンが決め，確定する文字があれば返す
    pub fn deactivate(&mut self) -> Output {
        if self.session.is_none() {
            return Output::default();
        }
        let output = self.request(RESPONSE_TIMEOUT, |session| RequestBody::Deactivate {
            session,
        });
        self.is_composing = false;
        output
    }

    pub fn set_mode(&mut self, mode: InputMode) -> Output {
        self.request(RESPONSE_TIMEOUT, |session| RequestBody::SetMode {
            session,
            mode,
        })
    }

    /// 入力先で選んでいる文字を再変換する
    pub fn reconvert(&mut self, text: String, context: FieldContext) -> Output {
        self.request(CONVERSION_TIMEOUT, |session| RequestBody::Reconvert {
            session,
            text: text.clone(),
            reading: None,
            context: context.clone(),
        })
    }

    pub fn open_handwriting(&mut self, context: FieldContext) -> Output {
        self.request(RESPONSE_TIMEOUT, |session| RequestBody::OpenHandwriting {
            session,
            context: context.clone(),
        })
    }

    pub fn open_palette(&mut self, context: FieldContext) -> Output {
        self.request(RESPONSE_TIMEOUT, |session| RequestBody::OpenPalette {
            session,
            context: context.clone(),
        })
    }

    /// 候補のウィンドウを置く基準(rect)と，入力中の文字全体の位置(composition)を知らせる．返事は待たない
    pub fn caret(&mut self, rect: Rect, composition: Option<Rect>) {
        if let Some(session) = self.session {
            let _ = self.client.send(RequestBody::Caret {
                session,
                rect,
                composition,
            });
        }
    }

    /// キーを送る．遅れた返事が溜まりきっているときは，エンジンが追いつくまで溜めておき(送らず，アプリにも渡さず)，受け取ったことにして返す．
    /// 溜めたキーは，空きができしだい溜めた順に送る(flush_held)．溜めきれないとき(MAXIMUM_HELD_KEYS)は，空くまで待たせる
    fn send_key(&mut self, timeout: Duration, input: KeyInput, context: FieldContext) -> Output {
        let mut output = Output::default();
        self.apply_late(&mut output, Duration::ZERO);
        self.flush_held();
        if self.held.is_empty() && self.late.len() < MAXIMUM_LATE_KEYS {
            // 空きがあるので，ふつうに送る
            let more = self.request(timeout, |session| RequestBody::Key {
                session,
                input: input.clone(),
                context: context.clone(),
            });
            return merge_outputs(output, more);
        }
        // 溜めるところが無いときは，エンジンの返事を待って空ける
        let deadline = Instant::now() + CONVERSION_TIMEOUT;
        while self.held.len() >= MAXIMUM_HELD_KEYS && Instant::now() < deadline {
            self.apply_late(&mut output, RESPONSE_TIMEOUT);
            self.flush_held();
        }
        if self.held.len() >= MAXIMUM_HELD_KEYS {
            // エンジンが長く答えない．キーを奪わず，アプリに渡す
            output.handled = false;
            output.wake_after = Some(LATE_POLL_MILLISECONDS);
            return output;
        }
        self.held.push_back((input, context));
        output.handled = true;
        output.wake_after = Some(LATE_POLL_MILLISECONDS);
        output
    }

    /// 溜めたキーを，遅れた返事の空きがあるあいだ，溜めた順に送る(返事は遅れた返事として，送った順に反映する)
    fn flush_held(&mut self) {
        while self.late.len() < MAXIMUM_LATE_KEYS {
            let Some((input, context)) = self.held.pop_front() else {
                return;
            };
            let Some(session) = self.open() else {
                // エンジンにつながらない．溜めたキーは送れないので捨てる(つながらないあいだは，どのキーも同じ)
                self.held.clear();
                return;
            };
            let pending = self.client.send(RequestBody::Key {
                session,
                input,
                context,
            });
            self.late.push_back(pending);
        }
    }

    /// 遅れた前の返事を反映してから要求を送り，返事をまとめる．
    /// エンジンが作り直されてセッションを知らないときは，開き直して 1 回だけ送り直す
    fn request(&mut self, timeout: Duration, body: impl Fn(u32) -> RequestBody) -> Output {
        let mut output = Output::default();
        // 前のキーの返事が遅れていたら，少し待って送った順に反映してから，この要求を送る
        self.apply_late(&mut output, RESPONSE_TIMEOUT);
        for _ in 0..2 {
            let Some(session) = self.open() else {
                // エンジンにつながらないとき，組み立て中ならキーをアプリに渡さない(読みの途中に文字が入るのを防ぐ)
                output.handled = self.is_composing;
                return output;
            };
            let pending = self.client.send(body(session));
            if !self.late.is_empty() {
                // 前の返事がまだ届いていない．この返事を先に反映すると順が入れ替わるので，前の返事のあとに反映する
                output.handled = self.defer(pending);
                output.wake_after = Some(LATE_POLL_MILLISECONDS);
                return output;
            }
            match pending.outcome(timeout) {
                Outcome::Reply(ResponseBody::Error {
                    code: ErrorCode::UnknownSession,
                }) => self.session = None,
                Outcome::Reply(reply) => {
                    self.apply(reply, &mut output);
                    return output;
                }
                Outcome::TimedOut => {
                    // エンジンが固まっていたら，キーを奪わずアプリに渡す(入力が消えないように)
                    output.handled = self.defer(pending);
                    if output.handled {
                        output.wake_after = Some(LATE_POLL_MILLISECONDS);
                    }
                    return output;
                }
                Outcome::Unavailable => {
                    self.session = None;
                    self.is_composing = false;
                    return output;
                }
            }
        }
        output
    }

    /// 遅れた返事として覚える．覚えきれなければ false
    fn defer(&mut self, pending: Pending) -> bool {
        if self.late.len() >= MAXIMUM_LATE_KEYS {
            return false;
        }
        self.late.push_back(pending);
        true
    }

    /// 遅れた返事を送った順に反映する．まだ届いていない返事があれば，それとそのあとの返事は残す(順を入れ替えない)．
    /// 先頭から wait の時間まで待つ(Duration::ZERO なら待たない)
    fn apply_late(&mut self, output: &mut Output, wait: Duration) {
        let deadline = Instant::now() + wait;
        while let Some(pending) = self.late.front() {
            match pending.outcome(deadline.saturating_duration_since(Instant::now())) {
                Outcome::Reply(reply) => {
                    self.late.pop_front();
                    self.apply(reply, output);
                }
                // エンジンとの接続が切れた返事は捨てる
                Outcome::Unavailable => {
                    self.late.pop_front();
                }
                Outcome::TimedOut => break,
            }
        }
    }

    fn open(&mut self) -> Option<u32> {
        if self.session.is_none() {
            let body = match self.display {
                Display::Window => RequestBody::OpenSession,
                Display::Client => RequestBody::OpenClientSession { draws_window: None },
                Display::Popup => RequestBody::OpenClientSession {
                    draws_window: Some(true),
                },
            };
            if let Some(ResponseBody::SessionOpened { session, state }) =
                self.client.send(body).wait(RESPONSE_TIMEOUT)
            {
                self.passing = passing(&state);
                self.is_composing = state.is_composing;
                self.mode = state.mode;
                self.preceding_text_length = state.preceding_text_length.unwrap_or(0);
                self.keyboard_layout = state.keyboard_layout;
                self.wants_key_releases = state.wants_key_releases == Some(true);
                self.solo_keys = state.solo_keys.unwrap_or_default();
                self.session = Some(session);
                self.late.clear();
                self.held.clear();
            }
        }
        self.session
    }

    fn apply(&mut self, reply: ResponseBody, output: &mut Output) {
        match reply {
            ResponseBody::Edit {
                handled,
                operations,
                state,
            } => {
                self.passing = passing(&state);
                self.is_composing = state.is_composing;
                self.mode = state.mode;
                self.preceding_text_length = state.preceding_text_length.unwrap_or(0);
                self.keyboard_layout = state.keyboard_layout;
                self.wants_key_releases = state.wants_key_releases == Some(true);
                self.solo_keys = state.solo_keys.unwrap_or_default();
                output.handled = handled;
                output.wake_after = state.wake_after_milliseconds;
                merge(operations, output);
            }
            ResponseBody::Error {
                code: ErrorCode::UnknownSession,
            } => {
                self.session = None;
                self.is_composing = false;
            }
            _ => {}
        }
    }
}

/// 表に無いキーを送らなくてよい状態なら，受け取るキーを見分けるのに使う写し
fn passing(state: &SessionState) -> Option<SessionState> {
    (state.passes_unlisted_keys == Some(true)).then(|| state.clone())
}

/// 先に反映した返事(before)のあとに，あとの返事(after)を重ねる．確定の文字はつなぎ，入力中の文字・次の wake はあとのものを使う
fn merge_outputs(before: Output, after: Output) -> Output {
    Output {
        handled: after.handled,
        commit: before.commit + &after.commit,
        preedit: after.preedit.or(before.preedit),
        replaced_length: before.replaced_length + after.replaced_length,
        wake_after: after.wake_after,
        reconversion: after.reconversion.or(before.reconversion),
        registration: after.registration.or(before.registration),
    }
}

fn merge(operations: Vec<EditOperation>, output: &mut Output) {
    for operation in operations {
        match operation {
            EditOperation::Commit { text } => output.commit.push_str(&text),
            EditOperation::SetComposition {
                segments,
                caret,
                panel_anchor,
                replaced_length,
            } => {
                output.replaced_length += replaced_length.unwrap_or(0);
                output.preedit = Some(Preedit {
                    marks: segments.iter().map(|segment| segment.mark).collect(),
                    segments: segments
                        .into_iter()
                        .map(|segment| (segment.text, segment.style))
                        .collect(),
                    caret,
                    panel_anchor,
                });
            }
            EditOperation::RequestReconversion { maximum_length } => {
                output.reconversion = Some(maximum_length);
            }
            EditOperation::RequestWordRegistration { maximum_length } => {
                output.registration = Some(maximum_length);
            }
            // モードは状態(SessionState の mode)で受け取る．入力メニューは Fcitx 5 のものを使うので，エンジンには出せないと知らせてある
            EditOperation::SelectMode { .. } | EditOperation::ShowMenu => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use ipc::TextSegment;

    #[test]
    fn 確定はつなげ_入力中の文字は最後のものにする() {
        let operations = vec![
            EditOperation::Commit {
                text: "今日".into(),
            },
            EditOperation::Commit { text: "は".into() },
            EditOperation::SetComposition {
                segments: vec![TextSegment {
                    text: "てんき".into(),
                    style: TextStyle::Reading,
                    mark: None,
                }],
                caret: None,
                panel_anchor: None,
                replaced_length: Some(2),
            },
        ];
        let mut output = Output::default();
        merge(operations, &mut output);
        assert_eq!(output.commit, "今日は");
        assert_eq!(output.replaced_length, 2);
        let preedit = output.preedit.unwrap();
        assert_eq!(
            preedit.segments,
            vec![("てんき".to_string(), TextStyle::Reading)]
        );
        assert_eq!(preedit.cursor_bytes(), "てんき".len());
    }

    #[test]
    fn カーソルは候補のウィンドウをそろえる字に置き_無ければ入力位置に置く() {
        let mut preedit = Preedit {
            segments: vec![
                ("今日は".into(), TextStyle::Converted),
                ("𠮷野家".into(), TextStyle::Focused),
            ],
            marks: vec![],
            caret: Some(1),
            panel_anchor: Some(3),
        };
        assert_eq!(preedit.cursor_bytes(), "今日は".len());
        preedit.panel_anchor = None;
        assert_eq!(preedit.cursor_bytes(), "今".len());
        // 「𠮷」は UTF-16 で 2 つ．その途中を指されたら次の字の頭にする
        preedit.caret = Some(4);
        assert_eq!(preedit.cursor_bytes(), "今日は𠮷".len());
        preedit.caret = Some(100);
        assert_eq!(preedit.cursor_bytes(), preedit.text().len());
    }

    #[test]
    fn 入力位置のウィンドウを出す入力欄では_変換しているあいだカーソルを頭に置く() {
        let mut preedit = Preedit {
            segments: vec![
                ("今日は".into(), TextStyle::Focused),
                ("いい天気".into(), TextStyle::Converted),
            ],
            marks: vec![],
            caret: None,
            panel_anchor: None,
        };
        assert_eq!(preedit.cursor_bytes(), preedit.text().len());
        assert_eq!(preedit.popup_cursor_bytes(), 0);
        // 候補のウィンドウをそろえる字があれば，その字に置く
        preedit.panel_anchor = Some(3);
        assert_eq!(preedit.popup_cursor_bytes(), "今日は".len());
        // 打っているあいだ(選んでいる文節が無い)は，入力位置のまま
        let typing = Preedit {
            segments: vec![("きょうは".into(), TextStyle::Reading)],
            marks: vec![],
            caret: None,
            panel_anchor: None,
        };
        assert_eq!(typing.popup_cursor_bytes(), typing.text().len());
    }

    /// 決まった返事を返すエンジンの代わり．キーの返事だけ delay 遅らせ，確定の文字を返す
    fn late_engine(delay: Duration) -> Rc<EngineClient> {
        late_engine_recording(delay).0
    }

    /// late_engine と同じで，エンジンが受け取った文字キーの文字を，受け取った順に記録して返す
    fn late_engine_recording(
        delay: Duration,
    ) -> (
        Rc<EngineClient>,
        std::sync::Arc<std::sync::Mutex<Vec<String>>>,
    ) {
        use ipc::framing::{read_message, write_message};
        let received = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        let recorder = received.clone();
        use ipc::{Request, Response, PROTOCOL_VERSION};
        let (client, mut server) = std::os::unix::net::UnixStream::pair().unwrap();
        std::thread::spawn(move || {
            let state = || SessionState {
                mode: InputMode::Japanese,
                is_composing: false,
                consumed_keys: Vec::new(),
                wake_after_milliseconds: None,
                preceding_text_length: None,
                keyboard_layout: None,
                direct_after_keys: None,
                wants_key_releases: None,
                solo_keys: None,
                candidates: None,
                passes_unlisted_keys: None,
                consumes_only_letters: None,
            };
            while let Ok(request) = read_message::<_, Request>(&mut server) {
                let body = match request.body {
                    RequestBody::Hello { .. } => ResponseBody::Hello {
                        protocol_version: PROTOCOL_VERSION,
                    },
                    RequestBody::OpenSession => ResponseBody::SessionOpened {
                        session: 1,
                        state: state(),
                    },
                    RequestBody::Key { input, .. } => {
                        if let Key::Character { text } = input.key {
                            if let Ok(mut recorded) = recorder.lock() {
                                recorded.push(text);
                            }
                        }
                        std::thread::sleep(delay);
                        ResponseBody::Edit {
                            handled: true,
                            operations: vec![EditOperation::Commit {
                                text: "かな".into(),
                            }],
                            state: state(),
                        }
                    }
                    _ => ResponseBody::Edit {
                        handled: true,
                        operations: Vec::new(),
                        state: state(),
                    },
                };
                let response = Response {
                    id: request.id,
                    body,
                };
                if write_message(&mut server, &response).is_err() {
                    break;
                }
            }
        });
        let mut stream = Some(client);
        let client = Rc::new(
            EngineClient::start_with(move || {
                stream
                    .take()
                    .ok_or_else(|| std::io::Error::from(std::io::ErrorKind::NotConnected))
            })
            .unwrap(),
        );
        (client, received)
    }

    fn context() -> FieldContext {
        FieldContext {
            application_id: None,
            is_secure: false,
            preceding_text: None,
            caret: None,
            can_replace_preceding_text: None,
            can_show_menu: None,
            can_request_word_registration: None,
            target: None,
            is_private: None,
            app_draws_candidates: None,
        }
    }

    fn enter() -> KeyInput {
        KeyInput {
            key: Key::Enter,
            modifiers: ipc::Modifiers {
                shift: false,
                control: false,
                alt: false,
            },
            key_label: None,
            is_keypad: false,
            pressed_at: None,
            is_repeat: None,
        }
    }

    #[test]
    fn 秘密の欄のキーはエンジンに送らずアプリに渡す() {
        // どのキーにも「かな」を確定するエンジン
        let mut session = Session::new(late_engine(Duration::ZERO), Display::Window);
        let secure = FieldContext {
            is_secure: true,
            ..context()
        };
        assert_eq!(session.key(enter(), secure.clone()), Output::default());
        // 組み立て中なら，組み立てを終えてもらうためにエンジンに送る
        session.is_composing = true;
        assert_eq!(session.key(enter(), secure).commit, "かな");
    }

    #[test]
    fn 英数のモードで受け取らないキーはエンジンに送らずアプリに渡す() {
        // どのキーにも「かな」を確定するエンジン．送っていなければ何も確定しない
        let mut session = Session::new(late_engine(Duration::ZERO), Display::Window);
        let mut state = SessionState {
            mode: InputMode::Direct,
            is_composing: false,
            consumed_keys: vec![ipc::KeyChord {
                key: Key::HankakuZenkaku,
                modifiers: enter().modifiers,
            }],
            wake_after_milliseconds: None,
            preceding_text_length: None,
            keyboard_layout: None,
            direct_after_keys: None,
            wants_key_releases: None,
            solo_keys: None,
            candidates: None,
            passes_unlisted_keys: Some(true),
            consumes_only_letters: None,
        };
        session.passing = passing(&state);
        assert_eq!(session.key(enter(), context()), Output::default());
        let yen = KeyInput {
            key: Key::Yen,
            ..enter()
        };
        assert_eq!(session.key(yen, context()).commit, "かな");
        // 割り当てた Alt の単独押しは，表に無くても送る．割り当てていなければ送らない
        let alt = KeyInput {
            key: Key::RightAlt,
            ..enter()
        };
        session.passing = passing(&state);
        assert_eq!(session.key(alt.clone(), context()), Output::default());
        session.solo_keys = vec![Key::RightAlt];
        assert_eq!(session.key(alt, context()).commit, "かな");
        session.passing = passing(&state);
        // 表にあるキーは送る．返事で状態が変わる(ここでは日本語のモード)と，次のキーからはすべて送る
        let toggle = KeyInput {
            key: Key::HankakuZenkaku,
            ..enter()
        };
        assert_eq!(session.key(toggle, context()).commit, "かな");
        assert_eq!(session.key(enter(), context()).commit, "かな");
        // エンジンが頼んでいなければ，英数のモードでも送る(ターミナル)
        state.passes_unlisted_keys = None;
        assert!(passing(&state).is_none());
    }

    #[test]
    fn capslock_は割り当てたときの修飾キーなしだけエンジンに送る() {
        let mut session = Session::new(late_engine(Duration::ZERO), Display::Window);
        let caps = KeyInput {
            key: Key::CapsLock,
            ..enter()
        };
        // 割り当てていなければ，アプリに渡す(大文字のロックのキーのまま)
        assert_eq!(session.key(caps.clone(), context()), Output::default());
        assert!(!session.wants_solo(&Key::CapsLock));
        session.solo_keys = vec![Key::CapsLock];
        assert_eq!(session.key(caps.clone(), context()).commit, "かな");
        // Shift を押した CapsLock は，割り当てていても大文字のロックのキーのまま
        let mut shift = caps;
        shift.modifiers.shift = true;
        assert_eq!(session.key(shift, context()), Output::default());
    }

    #[test]
    fn 遅れて届いた返事の確定は_次の_wake_で取りこぼさずに返す() {
        // キーの返事を待つ時間(50ms)より遅い返事
        let mut session = Session::new(late_engine(Duration::from_millis(200)), Display::Window);
        let output = session.key(enter(), context());
        // 間に合わなかったキーは受け取ったことにして，あとで見に来てもらう
        assert!(output.handled);
        assert!(output.commit.is_empty());
        assert_eq!(output.wake_after, Some(LATE_POLL_MILLISECONDS));
        // 届く前の wake は，まだ待つ
        let early = session.wake(context());
        assert!(early.commit.is_empty());
        assert_eq!(early.wake_after, Some(LATE_POLL_MILLISECONDS));
        std::thread::sleep(Duration::from_millis(400));
        // 届いたあとの wake で，確定の文字が返る(続けてエンジンに尋ねた結果で上書きしない)
        let late = session.wake(context());
        assert_eq!(late.commit, "かな");
        assert_eq!(late.wake_after, None);
    }

    #[test]
    fn 遅れた返事が溜まりきっても_キーは全部_打った順にエンジンへ届く() {
        // 返事が遅いエンジンに，速く打ち続ける(溜まりきる数より多く)
        let (client, received) = late_engine_recording(Duration::from_millis(60));
        let mut session = Session::new(client, Display::Window);
        let mut commit = String::new();
        let count = MAXIMUM_LATE_KEYS * 3;
        let typed: Vec<String> = (0..count).map(|index| format!("k{index}")).collect();
        for text in &typed {
            let key = KeyInput {
                key: Key::Character { text: text.clone() },
                ..enter()
            };
            // 溜めたキーも，アプリに渡さずに受け取る
            let output = session.key(key, context());
            assert!(output.handled, "{text} を受け取らなかった");
            commit.push_str(&output.commit);
        }
        // 返事が片付くまで wake で進める(アドオンが wake_after のあとに送るのと同じ)
        let deadline = Instant::now() + Duration::from_secs(20);
        while Instant::now() < deadline {
            let output = session.wake(context());
            commit.push_str(&output.commit);
            if output.wake_after.is_none() {
                break;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        let recorded = received
            .lock()
            .map(|texts| texts.clone())
            .unwrap_or_default();
        assert_eq!(
            recorded, typed,
            "エンジンに届いたキーが，打ったキーと同じ順・同じ数でない"
        );
        // 全部のキーの返事(確定)が反映された
        assert_eq!(commit.matches("かな").count(), count);
    }
}
