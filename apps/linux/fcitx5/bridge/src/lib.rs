//! Fcitx 5 のアドオン(C++)から呼ぶブリッジ．エンジン(hajime-engine-host)との通信は Windows と同じ ipc を使い，
//! C++ には C の関数(include/hajime_bridge.h)だけを見せる．C++ 側は JSON もソケットも扱わない
//!
//! 文字列はすべて UTF-8．ブリッジが返す文字列は，次に同じブリッジを呼ぶまで有効

mod launch;
pub mod popup;
mod repeat;
pub mod session;
pub mod ui;

mod ffi;

use hajime_tsf::menu::Selection;
use hajime_tsf::solo::{self, SoloTap};
use ipc::client::EngineClient;
use ipc::{
    FieldContext, InputMode, Key, KeyInput, MenuCommand, Modifiers, Rect, RequestBody, ResponseBody,
};
use launch::Launcher;
use repeat::RepeatTracker;
use session::{Output, Preedit, Session};
use std::ffi::CString;
use std::io::Read;
use std::os::unix::net::UnixStream;
use std::path::Path;
use std::rc::Rc;
use std::time::{Duration, Instant};
use ui::{Panel, Receiver};

pub use session::{Display, NativeKey};

/// 候補ウィンドウが動いているかを確かめ直す間隔
const WINDOW_CHECK_INTERVAL: Duration = Duration::from_secs(1);

/// 入力メニューの操作の返事を待つ時間
const MENU_TIMEOUT: Duration = Duration::from_millis(ipc::timing::KEY_RESPONSE_MILLISECONDS);

/// 入力メニューの 1 項目．id が 0 なら区切りの線
pub struct MenuItem {
    pub id: u32,
    pub label: CString,
    /// 印を付け外しする項目か(今は付いていなくても)
    pub checkable: bool,
    pub checked: bool,
}

/// キーの位置(evdev のキーコード)と，キーを受けた時刻(ミリ秒)と，受けたままのキー．分からなければ None
#[derive(Clone, Copy, Debug, Default)]
pub struct KeyPress {
    pub scan: Option<u16>,
    pub time: Option<u32>,
    /// 枠組みから受けたままのキー(エンジンがあとから使わないと答えたときに，アプリに送り直す)
    pub native: Option<NativeKey>,
}

/// エンジンの実行ファイルを起こし，エンジンと候補の指示の両方につなぐ
pub struct Bridge {
    client: Rc<EngineClient>,
    /// 候補ウィンドウに候補を出すセッションと，Fcitx 5 の候補の一覧に出すセッションと，
    /// アドオンが入力位置のウィンドウに候補ウィンドウと同じ画像を描くセッション
    window: Session,
    panel_session: Session,
    popup_session: Session,
    /// 入力位置のウィンドウの中身
    popup: popup::Panel,
    receiver: Receiver,
    notify: UnixStream,
    output: Output,
    /// 直前の結果を返したセッションの候補の出し方(Fcitx 5 に知らせるカーソルの位置の決め方が違う)
    output_display: Display,
    commit: CString,
    preedit: Vec<(CString, ipc::TextStyle, Option<ipc::TextMark>)>,
    panel: Panel,
    candidates: Vec<(CString, CString)>,
    note: CString,
    hints: CString,
    /// 入力位置のウィンドウの中身を読み上げてもらう文(popup_announcement が返すあいだ持つ)
    announcement: CString,
    /// 候補ウィンドウが動いているかを最後に確かめた時刻と，その結果
    window_checked: Option<(Instant, bool)>,
    /// 押し続けて OS がくり返したキーかを見分ける
    repeats: RepeatTracker,
    /// 切り替えなどのキーに割り当てた Alt を，単独で押しているか
    solo: SoloTap,
    menu: Vec<MenuItem>,
}

impl Bridge {
    /// engine はエンジンの実行ファイル．動いていなければ起こす(動いていれば，起こしたものはすぐ終わる)
    pub fn new(engine: Option<&Path>) -> std::io::Result<Self> {
        let launcher = Rc::new(Launcher::start(engine));
        let client = Rc::new(EngineClient::start_unix(ipc::unix::socket_path("engine")?)?);
        let (notify, sender) = UnixStream::pair()?;
        notify.set_nonblocking(true)?;
        sender.set_nonblocking(true)?;
        // 入力位置のウィンドウに描く作り(機能 popup)でだけ，届いた指示そのものを溜めておく
        let receiver = Receiver::start(
            ipc::unix::socket_path("candidate-panel")?,
            sender,
            cfg!(feature = "popup"),
        )?;
        Ok(Self {
            window: Session::new(client.clone(), Display::Window, launcher.clone()),
            panel_session: Session::new(client.clone(), Display::Client, launcher.clone()),
            popup_session: Session::new(client.clone(), Display::Popup, launcher),
            popup: popup::Panel::new(engine),
            client,
            receiver,
            notify,
            output: Output::default(),
            output_display: Display::Window,
            commit: CString::default(),
            preedit: Vec::new(),
            panel: Panel::default(),
            candidates: Vec::new(),
            note: CString::default(),
            hints: CString::default(),
            announcement: CString::default(),
            window_checked: None,
            repeats: RepeatTracker::default(),
            solo: SoloTap::default(),
            menu: Vec::new(),
        })
    }

    fn session(&mut self, display: Display) -> &mut Session {
        match display {
            Display::Window => &mut self.window,
            Display::Client => &mut self.panel_session,
            Display::Popup => &mut self.popup_session,
        }
    }

    fn session_ref(&self, display: Display) -> &Session {
        match display {
            Display::Window => &self.window,
            Display::Client => &self.panel_session,
            Display::Popup => &self.popup_session,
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
        press: KeyPress,
        context: FieldContext,
    ) -> bool {
        let is_repeat = press.scan.map(|scan| self.repeats.press(scan, press.time));
        let input = KeyInput {
            key,
            modifiers,
            key_label: press.scan.filter(|_| !is_keypad).and_then(key_label),
            is_keypad,
            pressed_at: press.time,
            is_repeat,
            sets_mode: None,
        };
        let output = self.session(display).key(input, press.native, context);
        self.output_display = display;
        self.store(output)
    }

    /// 左右の Alt を単独で押して離したかを見分け，エンジンが頼んでいれば知らせる．key は左右の Alt で，ほかのキーなら None．
    /// 知らせて受け取られたら true(結果を読む)
    pub fn solo_key(
        &mut self,
        display: Display,
        key: Option<Key>,
        released: bool,
        time: u32,
        context: FieldContext,
    ) -> bool {
        let Some(key) = key.filter(|key| self.session_ref(display).wants_solo(key)) else {
            if !released {
                self.solo.interrupt();
            }
            return false;
        };
        if !released {
            self.solo.press(key, time);
            return false;
        }
        if !self.solo.release(&key, time) {
            return false;
        }
        let input = solo::input(key, Some(time).filter(|time| *time != 0));
        // Alt はアプリにこれまでどおり渡しているので，送り直さない
        let output = self.session(display).key(input, None, context);
        self.output_display = display;
        self.store(output)
    }

    /// キーを離した．押し続けたキーのくり返しを見分けるのに使い，エンジンが頼んでいれば知らせる．
    /// 知らせて結果が変わったかもしれなければ true(結果を読む)．key は文字にならないキーなら None
    pub fn key_released(
        &mut self,
        display: Display,
        key: Option<Key>,
        press: KeyPress,
        context: FieldContext,
    ) -> bool {
        if let Some(scan) = press.scan {
            self.repeats.release(scan, press.time);
        }
        let Some(key) = key else { return false };
        let input = KeyInput {
            key,
            modifiers: Modifiers {
                shift: false,
                control: false,
                alt: false,
            },
            key_label: press.scan.and_then(key_label),
            is_keypad: false,
            pressed_at: press.time,
            is_repeat: None,
            sets_mode: None,
        };
        let Some(output) = self.session(display).key_released(input, context) else {
            return false;
        };
        self.output_display = display;
        self.store(output);
        true
    }

    pub fn wake(&mut self, display: Display, context: FieldContext) {
        let output = self.session(display).wake(context);
        self.output_display = display;
        self.store(output);
    }

    pub fn activate(&mut self, display: Display, context: FieldContext) {
        self.repeats.reset();
        self.solo.reset();
        let output = self.session(display).activate(context);
        self.output_display = display;
        self.store(output);
    }

    pub fn is_preparing(&self, display: Display) -> bool {
        self.session_ref(display).is_preparing()
    }

    /// 入力欄の側が画面に出ていた文字をもう確定したときの deactivate(Session::abandon)
    pub fn abandon(&mut self, display: Display, keeps_focus: bool) {
        let output = self.session(display).abandon(keeps_focus);
        self.output_display = display;
        self.store(output);
    }

    pub fn deactivate(&mut self, display: Display) {
        let output = self.session(display).deactivate();
        self.output_display = display;
        self.store(output);
    }

    pub fn set_mode(&mut self, display: Display, mode: InputMode) {
        let output = self.session(display).set_mode(mode);
        self.output_display = display;
        self.store(output);
    }

    pub fn reconvert(&mut self, display: Display, text: String, context: FieldContext) {
        let output = self.session(display).reconvert(text, context);
        self.output_display = display;
        self.store(output);
    }

    pub fn open_handwriting(&mut self, display: Display, context: FieldContext) {
        let output = self.session(display).open_handwriting(context);
        self.output_display = display;
        self.store(output);
    }

    pub fn open_palette(&mut self, display: Display, context: FieldContext) {
        let output = self.session(display).open_palette(context);
        self.output_display = display;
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
                    checkable: false,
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
                    checkable: matches!(
                        hajime_tsf::menu::selection(id),
                        Some(Selection::Command(
                            MenuCommand::ToggleLiveConversion | MenuCommand::ToggleLearningPause
                        ))
                    ),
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
            Some(Selection::Reconvert) => {
                let output = self.session(display).request_reconversion(context);
                self.store(output);
            }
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
        let layout = self.session_ref(display).keyboard_layout()?;
        // CapsLock を切り替えのキーに割り当てているときは，大文字のロックが残っていても，打つ文字に影響させない
        let caps_lock = caps_lock && !self.assigns_caps_lock(display);
        hajime_tsf::layout::character(layout, scan, shift, caps_lock)
    }

    /// CapsLock を切り替えなどのキーに割り当てているか
    pub fn assigns_caps_lock(&self, display: Display) -> bool {
        self.session_ref(display).wants_solo(&Key::CapsLock)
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

    /// 入力位置のウィンドウに候補ウィンドウと同じ画像を描けるか(描く層を使える作りで，失敗していない)
    pub fn popup_supported(&mut self) -> bool {
        self.popup.supported()
    }

    /// デスクトップの外観を，入力位置のウィンドウの画像に伝える
    pub fn set_popup_appearance(&mut self, appearance: popup::Appearance) {
        self.popup.set_appearance(appearance);
    }

    /// デスクトップのアニメーション効果がオフかを，入力位置のウィンドウの画像に伝える
    pub fn set_popup_reduce_motion(&mut self, reduce_motion: bool) {
        self.popup.set_reduce_motion(reduce_motion);
    }

    /// 入力位置のウィンドウの今の中身を，scale 倍(画面の拡大率)の画素に描く．force なら前と同じ画像でも描き直す．
    /// 分岐図の向きが変わったら，エンジンに知らせる(矢印キーを表示の向きに効かせるため)
    pub fn render_popup(&mut self, scale: u32, force: bool) -> popup::Rendered {
        self.load_panel();
        let rendered = self.popup.render(scale, force);
        if let Some(mirrored) = self.popup.take_mirrored_change() {
            // 返事は待たない(次のキーまでに届けば足りる)
            let _ = self.client.send(RequestBody::BranchLayout { mirrored });
        }
        rendered
    }

    /// 最後に描いた入力位置のウィンドウの画像
    pub fn popup_picture(&self) -> &popup::Picture {
        self.popup.picture()
    }

    /// 入力位置のウィンドウの中身をスクリーンリーダーに読み上げてもらう文．前に返した文と同じか，読み上げるものが無ければ None．
    /// 返した文は，次に呼ぶまで有効
    pub fn popup_announcement(&mut self) -> Option<&std::ffi::CStr> {
        let text = self.popup.announcement()?;
        self.announcement = CString::new(text).ok()?;
        Some(&self.announcement)
    }

    /// 入力位置のウィンドウの中身を読み上げてもらう文があれば，エンジンを通して候補ウィンドウ(読み上げの API を持つ)に渡す．
    /// 読み上げの API を持たない作り(Fcitx 5 のアドオン)が，画像を出したあとに呼ぶ．返事は待たない
    pub fn announce_popup(&mut self) {
        if let Some(text) = self.popup.announcement() {
            let _ = self.client.send(RequestBody::Announce { text });
        }
    }

    /// モード表示を消すまでの時間(ミリ秒)．出していなければ None
    pub fn popup_expires_after(&mut self) -> Option<u32> {
        self.popup.expires_after()
    }

    /// 入力位置のウィンドウの (x, y)(論理ピクセル)を押した．候補に当たっていればエンジンに知らせる．
    /// エンジンは次の wake で，キーで選んだのと同じに処理する
    pub fn choose_popup(&mut self, x: f32, y: f32) -> bool {
        let Some(target) = self.popup.target_at(x, y) else {
            return false;
        };
        self.client
            .send(RequestBody::ChooseCandidate { target })
            .wait(MENU_TIMEOUT)
            .is_some()
    }

    pub fn is_composing(&self, display: Display) -> bool {
        self.session_ref(display).is_composing()
    }

    /// 組み立てているか，文字に関わる返事を待っているか(このあいだは，候補の出し方が変わってもこのセッションを使い続ける)
    pub fn is_busy(&self, display: Display) -> bool {
        let session = self.session_ref(display);
        session.is_composing() || session.awaits_reply()
    }

    /// 入力位置の前から消す文字の数．エンジンは UTF-16 で数え，入力の枠組みは文字の数で消す(絵文字や「𠮟」は，UTF-16 では 2 つで 1 文字)．
    /// preceding は入力位置の前の文字．読めなければ，1 文字が UTF-16 で 1 つとみなす
    pub fn replaced_characters(&self, preceding: Option<&str>) -> u32 {
        replaced_characters(self.output.replaced_length, preceding.unwrap_or_default())
    }

    pub fn mode(&self, display: Display) -> InputMode {
        self.session_ref(display).mode()
    }

    pub fn preceding_text_length(&self, display: Display) -> u32 {
        self.session_ref(display).preceding_text_length()
    }

    fn store(&mut self, output: Output) -> bool {
        self.commit = c_string(&output.commit);
        if let Some(preedit) = &output.preedit {
            self.preedit = preedit
                .segments
                .iter()
                .enumerate()
                .map(|(index, (text, style))| {
                    let mark = preedit.marks.get(index).copied().flatten();
                    (c_string(text), *style, mark)
                })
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
        self.popup.apply(self.receiver.take_arrivals());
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

    /// 直前の結果の入力中の文字で，Fcitx 5 に知らせるカーソルの位置(頭からのバイト数)
    pub fn preedit_cursor(&self) -> usize {
        match (&self.output.preedit, self.output_display) {
            (Some(preedit), Display::Popup) => preedit.popup_cursor_bytes(),
            (Some(preedit), _) => preedit.cursor_bytes(),
            (None, _) => 0,
        }
    }

    /// 直前の結果の確定した文字(試すため)
    pub fn commit_text(&self) -> String {
        self.commit.to_string_lossy().into_owned()
    }

    /// 直前の結果が頼んだ，次の wake までの時間(ミリ秒．試すため)
    pub fn wake_after_milliseconds(&self) -> Option<u32> {
        self.output.wake_after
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

/// UTF-16 で units の長さの文字が，preceding の末尾の何文字にあたるか．preceding が足りない分は，1 文字を UTF-16 で 1 つとみなす
fn replaced_characters(units: u32, preceding: &str) -> u32 {
    let mut remaining = units;
    let mut characters = 0;
    for character in preceding.chars().rev() {
        if remaining == 0 {
            break;
        }
        remaining = remaining.saturating_sub(character.len_utf16() as u32);
        characters += 1;
    }
    characters + remaining
}

/// C に渡す文字列．途中に NUL のある文字列は C では表せないので空にする
fn c_string(text: &str) -> CString {
    CString::new(text).unwrap_or_default()
}
/// キーの位置(evdev のキーコード)から，JIS キーボードの刻印を引く．かな入力はこの刻印からかなを決める(Windows と同じ表)．
/// evdev のキーコードは，主な文字のキーでは PC のスキャンコードと同じ．「ろ」のキーは番号が違い，「¥」のキーは表に無いので別に引く
fn key_label(scan: u16) -> Option<String> {
    const EVDEV_RO: u16 = 89;
    const EVDEV_YEN: u16 = 124;
    const SCAN_RO: u16 = 0x73;
    match scan {
        EVDEV_YEN => Some("¥".into()),
        EVDEV_RO => hajime_tsf::key::jis_label(SCAN_RO, false).map(String::from),
        scan => hajime_tsf::key::jis_label(scan, false).map(String::from),
    }
}

#[cfg(test)]
mod replaced_characters_tests {
    use super::replaced_characters;

    #[test]
    fn 消す長さを_utf16_から文字の数にする() {
        assert_eq!(replaced_characters(0, "きょう"), 0);
        assert_eq!(replaced_characters(2, "きょう"), 2);
        // 絵文字や「𠮟」は UTF-16 では 2 つで 1 文字
        assert_eq!(replaced_characters(2, "今日は😊"), 1);
        assert_eq!(replaced_characters(3, "今日は𠮟る"), 2);
        // 前の文字を読めないか足りないときは，1 文字を 1 つとみなす
        assert_eq!(replaced_characters(3, ""), 3);
        assert_eq!(replaced_characters(4, "😊"), 3);
    }
}

#[cfg(test)]
mod key_label_tests {
    use super::key_label;

    #[test]
    fn evdev_keycodes_map_to_jis_labels() {
        // KEY_Q，KEY_1，KEY_LEFTBRACE(JIS の @)，KEY_APOSTROPHE(JIS の :)
        assert_eq!(key_label(16).as_deref(), Some("q"));
        assert_eq!(key_label(2).as_deref(), Some("1"));
        assert_eq!(key_label(26).as_deref(), Some("@"));
        assert_eq!(key_label(40).as_deref(), Some(":"));
        // 「ろ」と「¥」のキーは，evdev のキーコードが PC のスキャンコードと違う
        assert_eq!(key_label(89).as_deref(), Some("_"));
        assert_eq!(key_label(124).as_deref(), Some("¥"));
        // US 配列で「ろ」を打つ「`」のキー(KEY_GRAVE)
        assert_eq!(key_label(41).as_deref(), Some("`"));
        // 文字のキーでないもの(KEY_ESC)
        assert_eq!(key_label(1), None);
    }
}
