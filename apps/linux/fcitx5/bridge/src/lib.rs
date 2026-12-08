//! Fcitx 5 のアドオン(C++)から呼ぶ橋渡し．エンジン(hajime-engine-host)との通信は Windows と同じ ipc を使い，
//! C++ には C の関数(include/hajime_bridge.h)だけを見せる．C++ 側は JSON もソケットも扱わない
//!
//! 文字列はすべて UTF-8．橋渡しが返す文字列は，次に同じ橋渡しを呼ぶまで有効

pub mod session;
pub mod ui;

mod ffi;

use hajime_tsf::menu::Selection;
use ipc::client::EngineClient;
use ipc::{FieldContext, InputMode, Key, KeyInput, Modifiers, Rect, RequestBody, ResponseBody};
use session::{Output, Preedit, Session};
use std::ffi::CString;
use std::io::Read;
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::rc::Rc;
use std::time::{Duration, Instant};
use ui::{Panel, Receiver};

pub use session::Display;

/// 候補ウィンドウが動いているかを確かめ直す間隔
const WINDOW_CHECK_INTERVAL: Duration = Duration::from_secs(1);

/// 入力メニューの操作の返事を待つ時間
const MENU_TIMEOUT: Duration = Duration::from_millis(ipc::timing::KEY_RESPONSE_MILLISECONDS);

/// 入力メニューの 1 項目．id が 0 なら区切りの線
pub struct MenuItem {
    pub id: u32,
    pub label: CString,
    pub checked: bool,
}

/// エンジンの実行ファイルを起こし，エンジンと候補の指示の両方につなぐ
pub struct Bridge {
    client: Rc<EngineClient>,
    /// 候補ウィンドウに候補を出すセッションと，Fcitx 5 の候補の一覧に出すセッション
    window: Session,
    panel_session: Session,
    receiver: Receiver,
    notify: UnixStream,
    output: Output,
    commit: CString,
    preedit: Vec<(CString, ipc::TextStyle)>,
    panel: Panel,
    candidates: Vec<(CString, CString)>,
    note: CString,
    hints: CString,
    /// 候補ウィンドウが動いているかを最後に確かめた時刻と，その結果
    window_checked: Option<(Instant, bool)>,
    menu: Vec<MenuItem>,
}

impl Bridge {
    /// engine はエンジンの実行ファイル．動いていなければ起こす(動いていれば，起こしたものはすぐ終わる)
    pub fn new(engine: Option<&Path>) -> std::io::Result<Self> {
        if let Some(engine) = engine {
            // 起こせなくても入力は続ける(あとでつながれば使う)
            if let Ok(mut child) = std::process::Command::new(engine)
                .stdin(std::process::Stdio::null())
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .spawn()
            {
                // 終わったエンジン(もう動いていて，すぐ終わったものを含む)を引き取る．引き取らないと，終わったプロセスが残り続ける
                let _ = std::thread::Builder::new()
                    .name("hajime-engine-wait".into())
                    .spawn(move || {
                        let _ = child.wait();
                    });
            }
        }
        let client = Rc::new(EngineClient::start_unix(ipc::unix::socket_path("engine")?)?);
        let (notify, sender) = UnixStream::pair()?;
        notify.set_nonblocking(true)?;
        sender.set_nonblocking(true)?;
        let receiver = Receiver::start(ipc::unix::socket_path("candidate-panel")?, sender)?;
        Ok(Self {
            window: Session::new(client.clone(), Display::Window),
            panel_session: Session::new(client.clone(), Display::Client),
            client,
            receiver,
            notify,
            output: Output::default(),
            commit: CString::default(),
            preedit: Vec::new(),
            panel: Panel::default(),
            candidates: Vec::new(),
            note: CString::default(),
            hints: CString::default(),
            window_checked: None,
            menu: Vec::new(),
        })
    }

    fn session(&mut self, display: Display) -> &mut Session {
        match display {
            Display::Window => &mut self.window,
            Display::Client => &mut self.panel_session,
        }
    }

    /// 候補ウィンドウ(hajime-candidate-ui)が動いているか．動いていなければ，どの入力欄でも Fcitx 5 の候補の一覧に出す．
    /// 候補ウィンドウは，1 つだけ動かすための印として candidate-ui.sock で待ち受けている．
    /// キーのたびに呼ばれるので，確かめた結果を WINDOW_CHECK_INTERVAL のあいだ覚える
    pub fn window_available(&mut self) -> bool {
        let now = Instant::now();
        if let Some((checked, available)) = self.window_checked {
            if now.duration_since(checked) < WINDOW_CHECK_INTERVAL {
                return available;
            }
        }
        let available = ipc::unix::socket_path("candidate-ui")
            .and_then(|path| ipc::unix::connect(&path))
            .is_ok();
        self.window_checked = Some((now, available));
        available
    }

    pub fn key(
        &mut self,
        display: Display,
        key: Key,
        modifiers: Modifiers,
        is_keypad: bool,
        context: FieldContext,
    ) -> bool {
        let input = KeyInput {
            key,
            modifiers,
            key_label: None,
            is_keypad,
        };
        let output = self.session(display).key(input, context);
        self.store(output)
    }

    pub fn wake(&mut self, display: Display, context: FieldContext) {
        let output = self.session(display).wake(context);
        self.store(output);
    }

    pub fn activate(&mut self, display: Display, context: FieldContext) {
        let output = self.session(display).activate(context);
        self.store(output);
    }

    pub fn deactivate(&mut self, display: Display) {
        let output = self.session(display).deactivate();
        self.store(output);
    }

    pub fn set_mode(&mut self, display: Display, mode: InputMode) {
        let output = self.session(display).set_mode(mode);
        self.store(output);
    }

    pub fn reconvert(&mut self, display: Display, text: String, context: FieldContext) {
        let output = self.session(display).reconvert(text, context);
        self.store(output);
    }

    pub fn open_handwriting(&mut self, display: Display, context: FieldContext) {
        let output = self.session(display).open_handwriting(context);
        self.store(output);
    }

    pub fn open_palette(&mut self, display: Display, context: FieldContext) {
        let output = self.session(display).open_palette(context);
        self.store(output);
    }

    pub fn caret(&mut self, display: Display, rect: Rect, composition: Option<Rect>) {
        self.session(display).caret(rect, composition);
    }

    /// 入力メニューの項目を，今の設定に合わせて作り直す(Windows の入力メニューと同じ項目．tsf::menu)．
    /// 「更新を確認」は出さない(Linux の配布物は distro のパッケージの仕組みで更新する)
    pub fn load_menu(&mut self) {
        let settings = match self
            .client
            .send(RequestBody::ReadSettings)
            .wait(MENU_TIMEOUT)
        {
            Some(ResponseBody::Settings { settings }) => Some(settings),
            _ => None,
        };
        self.menu = hajime_tsf::menu::items(settings.as_ref())
            .into_iter()
            .filter_map(|item| match item {
                hajime_tsf::menu::Item::Separator => Some(MenuItem {
                    id: 0,
                    label: CString::default(),
                    checked: false,
                }),
                hajime_tsf::menu::Item::Command { id, .. }
                    if hajime_tsf::menu::selection(id) == Some(Selection::CheckForUpdates) =>
                {
                    None
                }
                hajime_tsf::menu::Item::Command { id, label, checked } => Some(MenuItem {
                    id,
                    label: c_string(label),
                    checked,
                }),
            })
            .collect();
    }

    /// 入力メニューで選んだ項目(load_menu で作った項目の番号)を行う．selected は入力先で選んでいる文字(単語の登録に使う)
    pub fn select_menu(
        &mut self,
        display: Display,
        id: u32,
        selected: Option<String>,
        context: FieldContext,
    ) {
        match hajime_tsf::menu::selection(id) {
            Some(Selection::Command(command)) => {
                let _ = self
                    .client
                    .send(RequestBody::Menu { command })
                    .wait(MENU_TIMEOUT);
                self.store(Output::default());
            }
            Some(Selection::Handwriting) => self.open_handwriting(display, context),
            Some(Selection::Palette) => self.open_palette(display, context),
            Some(Selection::RegisterWord) => {
                self.register_word(selected.unwrap_or_default());
                self.store(Output::default());
            }
            Some(Selection::CheckForUpdates) | None => {
                self.store(Output::default());
            }
        }
    }

    /// 設定の「キー配列」で，キーの位置(scan．US 配列の位置)から打つ文字．OS の配列のまま打つときは None
    pub fn layout_character(
        &self,
        display: Display,
        scan: u16,
        shift: bool,
        caps_lock: bool,
    ) -> Option<char> {
        let layout = match display {
            Display::Window => self.window.keyboard_layout(),
            Display::Client => self.panel_session.keyboard_layout(),
        }?;
        hajime_tsf::layout::character(layout, scan, shift, caps_lock)
    }

    /// 入力先で選んでいる文字を，単語の登録に渡す(エンジンが設定の画面を開く)
    pub fn register_word(&mut self, text: String) {
        let _ = self
            .client
            .send(RequestBody::OpenWordRegistration {
                text,
                reading: None,
            })
            .wait(MENU_TIMEOUT);
    }

    /// Fcitx 5 の候補の一覧で押した候補を知らせる．エンジンは次の wake で，キーで選んだのと同じに処理する
    pub fn choose(&mut self, index: usize) -> bool {
        let Some(entry) = self.panel.entries.get(index) else {
            return false;
        };
        self.client
            .send(RequestBody::ChooseCandidate {
                target: entry.target.clone(),
            })
            .wait(MENU_TIMEOUT)
            .is_some()
    }

    pub fn is_composing(&self, display: Display) -> bool {
        match display {
            Display::Window => self.window.is_composing(),
            Display::Client => self.panel_session.is_composing(),
        }
    }

    pub fn mode(&self, display: Display) -> InputMode {
        match display {
            Display::Window => self.window.mode(),
            Display::Client => self.panel_session.mode(),
        }
    }

    pub fn preceding_text_length(&self, display: Display) -> u32 {
        match display {
            Display::Window => self.window.preceding_text_length(),
            Display::Client => self.panel_session.preceding_text_length(),
        }
    }

    fn store(&mut self, output: Output) -> bool {
        self.commit = c_string(&output.commit);
        if let Some(preedit) = &output.preedit {
            self.preedit = preedit
                .segments
                .iter()
                .map(|(text, style)| (c_string(text), *style))
                .collect();
        }
        let handled = output.handled;
        self.output = output;
        handled
    }

    /// 候補の一覧が変わったという知らせを読み捨て，今の一覧を取り込む
    pub fn load_panel(&mut self) {
        let mut buffer = [0u8; 64];
        while matches!(self.notify.read(&mut buffer), Ok(count) if count > 0) {}
        self.panel = self.receiver.panel();
        self.candidates = self
            .panel
            .entries
            .iter()
            .map(|entry| (c_string(&entry.text), c_string(&entry.comment)))
            .collect();
        self.note = c_string(&self.panel.note);
        self.hints = c_string(&self.panel.hints);
    }

    /// 直前の結果の確定した文字(試すため)
    pub fn commit_text(&self) -> String {
        self.commit.to_string_lossy().into_owned()
    }

    /// 直前の結果の入力中の文字(試すため)
    pub fn preedit(&self) -> Option<&Preedit> {
        self.output.preedit.as_ref()
    }

    /// 候補の一覧を取り込んで返す(試すため)
    pub fn load_panel_now(&mut self) -> Vec<String> {
        self.load_panel();
        self.panel
            .entries
            .iter()
            .map(|entry| entry.text.clone())
            .collect()
    }
}

/// C に渡す文字列．途中に NUL のある文字列は C では表せないので空にする
fn c_string(text: &str) -> CString {
    CString::new(text).unwrap_or_default()
}
