//! Fcitx 5 のアドオン(C++)から呼ぶ橋渡し．エンジン(hajime-engine-host)との通信は Windows と同じ ipc を使い，
//! C++ には C の関数(include/hajime_bridge.h)だけを見せる．C++ 側は JSON もソケットも扱わない
//!
//! 文字列はすべて UTF-8．橋渡しが返す文字列は，次に同じ橋渡しを呼ぶまで有効

pub mod session;
pub mod ui;

mod ffi;

use ipc::client::EngineClient;
use ipc::{FieldContext, InputMode, Key, KeyInput, MenuCommand, Modifiers, Rect, RequestBody};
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
}

impl Bridge {
    /// engine はエンジンの実行ファイル．動いていなければ起こす(動いていれば，起こしたものはすぐ終わる)
    pub fn new(engine: Option<&Path>) -> std::io::Result<Self> {
        if let Some(engine) = engine {
            // 起こせなくても入力は続ける(あとでつながれば使う)
            let _ = std::process::Command::new(engine)
                .stdin(std::process::Stdio::null())
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .spawn();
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

    /// 入力メニューで選んだ操作
    pub fn menu(&mut self, command: MenuCommand) {
        let _ = self
            .client
            .send(RequestBody::Menu { command })
            .wait(MENU_TIMEOUT);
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
