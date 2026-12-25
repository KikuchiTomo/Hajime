//! エンジンの 1 つのセッションにキーを送り，返ってきた編集の操作を Fcitx 5 に渡せる形にまとめる(Windows の TSF の DLL の text_service と同じ役)

use crate::launch::Launcher;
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
/// エンジンにつながるのを待っているあいだ，つながったかを見に来てもらう間隔(ミリ秒)
const OPEN_POLL_MILLISECONDS: u32 = 50;
/// エンジンにつながらないとき，つなぎ直すまでの間隔
const RECONNECT_INTERVAL: Duration = Duration::from_millis(100);
/// エンジンにつながるまで，打ったキーを溜めておく時間．過ぎたら，溜めたキーを打ったままの文字でアプリに渡す．
/// エンジンは起動から答え始めるまでに CPU の時間で約 3 秒かかるので，遅い PC でも間に合う長さにする
/// (溜めているあいだも，打った文字は入力中の文字として見える)
const HOLD_LIMIT: Duration = Duration::from_secs(10);
/// エンジンが動きはじめていて(ソケットにはつながる)，まだ答えないときに，キーを溜めておく時間．パッケージを入れたあとの初めての起動では，
/// モデルと辞書を確かめるのに時間がかかることがある．そのあいだは「準備中」と見せて待つ(is_preparing)
const PREPARING_LIMIT: Duration = Duration::from_secs(60);
/// 打ったままの文字を渡したあと，打鍵がこれだけ空いたら区切りとみなして，日本語入力に戻る
const PASS_PAUSE: Duration = Duration::from_secs(1);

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

/// 入力の枠組み(Fcitx 5・IBus)から受けたままのキー．エンジンがあとから使わないと答えたときに，アプリに送り直すのに使う
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct NativeKey {
    /// キーの記号(keysym)
    pub symbol: u32,
    /// キーの番号(枠組みから受けたまま)
    pub code: u32,
    /// 修飾キーの状態(枠組みから受けたまま)
    pub state: u32,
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
    /// 受け取ったことにしたのに，エンジンが使わなかったキー．確定と入力中の文字を反映したあとで，アプリに送り直す
    pub unused_key: Option<NativeKey>,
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
    late: VecDeque<Late>,
    /// 遅れた返事が溜まりきっている(MAXIMUM_LATE_KEYS)あいだに打たれたキー(打った順)．まだエンジンに送っていない．
    /// 受け取ったことにして溜め，返事が片付いて空きができたら，溜めた順にエンジンへ送る(キーを失わず，順も変えない)
    /// エンジンにつながるのを待っているあいだのキーも，ここに溜める
    held: VecDeque<HeldKey>,
    /// 画面に出ている入力中の文字．組み立て中にエンジンが落ちたら，これを確定する
    shown: String,
    /// shown が，エンジンの答えていないキー(late と held)の打ったままの文字か．つながったあとも，返事で置き換わるまで続く．
    /// このあいだに組み立てを終えたら，shown とキーの文字は同じものなので，片方だけを確定する
    shows_held: bool,
    launcher: Rc<Launcher>,
    /// セッションを開く要求の，まだ届いていない返事
    opening: Option<Pending>,
    /// 最後にエンジンにつなげなかった時刻
    open_failed: Option<Instant>,
    /// エンジンにつながるのを待って，キーを溜め始めた時刻
    waiting_since: Option<Instant>,
    /// 溜めても間に合わなかったあと，まだつながっていないか．つながるまでは，溜めずにアプリに渡す
    gave_up: bool,
    /// 溜めるのをあきらめて，キーをアプリに渡しているあいだの，最後のキーの時刻．
    /// 区切りがつくまで組み立てを始めない(1 つの語の中で，打ったままの文字と変換した文字を混ぜない)
    passing_since: Option<Instant>,
    /// 入力先になったときに知らせた中身．エンジンが起動し直したときに，もう一度知らせる
    focus: Option<FieldContext>,
}

/// 溜めておくキー
#[derive(Clone)]
struct HeldKey {
    input: KeyInput,
    context: FieldContext,
    /// アプリに送り直すときのキー．分からなければ None
    native: Option<NativeKey>,
    /// 前にエンジンに送って，返事の前にエンジンが落ちたキーか．もう一度落ちたら，送り直さない(同じキーで落ち続けないように)
    is_retry: bool,
}

/// 返事の届いていない要求
struct Late {
    pending: Pending,
    /// キーの要求なら，そのキー(返事の前にエンジンが落ちたら，起動し直したエンジンに送り直す)
    key: Option<HeldKey>,
    /// 返事が届いたときに反映するもの
    effect: Effect,
}

impl Late {
    fn new(pending: Pending, key: Option<HeldKey>) -> Self {
        Self {
            pending,
            key,
            effect: Effect::All,
        }
    }
}

/// 遅れて届いた返事のうち，反映するもの
#[derive(Clone, Copy, PartialEq, Eq)]
enum Effect {
    /// 確定する文字・入力中の文字・状態のすべて
    All,
    /// 状態(入力モードなど)だけ．文字は，組み立てを終えたときに，画面に出ていたとおりに確定してある
    State,
    /// 何も反映しない(組み立てを終える前に送った要求の返事)
    Nothing,
}

/// 遅れた返事で，エンジンが使わないと答えた，文字にならないキーをどうするか
#[derive(Clone, Copy, PartialEq, Eq)]
enum Unused {
    /// アプリに送り直す(Output::unused_key)
    Resend,
    /// 捨てる
    Drop,
}

/// 溜めておくキーの数の上限．エンジンが答えられるようになるまでの打鍵がこれを超えるときは，超えた分から待たせる
const MAXIMUM_HELD_KEYS: usize = 1024;

impl Session {
    pub fn new(client: Rc<EngineClient>, display: Display, launcher: Rc<Launcher>) -> Self {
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
            shown: String::new(),
            shows_held: false,
            launcher,
            opening: None,
            open_failed: None,
            waiting_since: None,
            gave_up: false,
            passing_since: None,
            focus: None,
        }
    }

    /// 入力中の文字を出しているか(エンジンを待って溜めているキーを含む)
    pub fn is_composing(&self) -> bool {
        self.is_composing || !self.held.is_empty()
    }

    /// エンジンの準備を待って，打ったキーを溜めているか(入力位置の近くに「準備中」と出す)
    pub fn is_preparing(&self) -> bool {
        self.session.is_none() && !self.held.is_empty()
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

    pub fn key(
        &mut self,
        input: KeyInput,
        native: Option<NativeKey>,
        context: FieldContext,
    ) -> Output {
        // パスワードなどの秘密の欄では，キーをエンジンに送らずアプリに渡す．組み立て中か，前のキーの返事を待っているあいだは送る
        // (エンジンが秘密の欄と知って組み立てを終え，キーを渡すと答える)
        if context.is_secure && !self.is_composing && !self.awaits_reply() && self.held.is_empty() {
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
        if !self.awaits_reply()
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
        let key = HeldKey {
            input,
            context,
            native,
            is_retry: false,
        };
        let mut output = self.send_key(timeout, key);
        if self.shows_held && self.session.is_some() {
            self.show_held(&mut output);
        }
        output
    }

    /// 文字に関わる返事を待っているか(組み立てを終えたあとの，文字を反映しない返事は数えない)
    pub fn awaits_reply(&self) -> bool {
        self.late.iter().any(|late| late.effect == Effect::All)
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
        if self.session.is_none() && !self.held.is_empty() {
            return self.wait_for_engine(Duration::ZERO);
        }
        // 遅れた返事を待っているあいだは，エンジンに尋ねずに届いた分だけを反映して返す．
        // 続けて wake を送ると，その結果で，いま反映した確定や入力中の文字を取りこぼす
        if !self.late.is_empty() || !self.held.is_empty() {
            let mut output = Output::default();
            self.apply_late(&mut output, Duration::ZERO, Unused::Resend);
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
        // この中でセッションを開いたときに，入力先を 2 回知らせないよう，覚えるのは送ったあと
        self.focus = None;
        self.passing_since = None;
        let output = self.request(RESPONSE_TIMEOUT, |session| RequestBody::Activate {
            session,
            context: context.clone(),
        });
        self.focus = Some(FieldContext {
            preceding_text: None,
            ..context
        });
        output
    }

    /// 入力先から外れた(か，組み立てをやめる)．組み立て中の文字の扱いはエンジンが決め，確定する文字があれば返す．
    /// 返事が間に合わなければ，画面に出ている文字と，まだ出ていないキーの打ったままの文字を確定し，遅れて届く返事の文字は使わない
    /// (あとのキーのときに，二重に，または別の入力欄に入らないように)
    pub fn deactivate(&mut self) -> Output {
        self.focus = None;
        self.passing_since = None;
        let mut output = Output::default();
        // 入力先から外れるので，使われなかったキーを送り直しても別の入力欄に入る
        self.apply_late(&mut output, RESPONSE_TIMEOUT, Unused::Drop);
        let Some(session) = self.session else {
            // エンジンを待って溜めていたキーは，打ったままの文字で確定する(次の入力欄に持ち越さない)
            let released = self.release_held();
            return merge_outputs(output, released);
        };
        self.flush_held();
        let pending = self.client.send(RequestBody::Deactivate { session });
        let reply = match self.awaits_reply() {
            true => Outcome::TimedOut,
            false => pending.outcome(RESPONSE_TIMEOUT),
        };
        match reply {
            Outcome::Reply(reply) if !is_unknown_session(&reply) => self.apply(reply, &mut output),
            Outcome::Reply(_) | Outcome::Unavailable => {
                self.lose_session(&mut output);
                let released = self.release_held();
                output = merge_outputs(output, released);
            }
            Outcome::TimedOut => {
                output.commit.push_str(&self.shown);
                let unanswered = self.late.iter().filter_map(|late| late.key.as_ref());
                for key in unanswered.chain(&self.held).filter(|_| !self.shows_held) {
                    output
                        .commit
                        .push_str(&raw_text(&key.input).unwrap_or_default());
                }
                output.preedit = Some(Preedit::default());
                self.discard_late();
                self.late.push_back(Late {
                    effect: Effect::State,
                    ..Late::new(pending, None)
                });
            }
        }
        self.held.clear();
        self.is_composing = false;
        self.shown.clear();
        self.shows_held = false;
        output
    }

    /// 入力欄の側(IBus と GNOME Shell)が，画面に出ていた文字をもう確定して，組み立てを終えた．エンジンにもやめさせ，返事の文字は使わない
    /// (使うと二重に入る．返事は待たない)．keeps_focus なら同じ入力欄のままなので，まだ画面に出ていなかったキーは，
    /// 新しい組み立てとして送り直す．入力先から外れたときは，入れる先がもう無いので捨てる
    pub fn abandon(&mut self, keeps_focus: bool) -> Output {
        if !keeps_focus {
            self.focus = None;
        }
        self.passing_since = None;
        let Some(session) = self.session else {
            // 溜めていたキーは，打ったままの文字で画面に出ていたので，もう確定されている
            self.release_held();
            return Output::default();
        };
        let unanswered: Vec<HeldKey> = self
            .late
            .iter_mut()
            .filter(|late| late.effect == Effect::All)
            .filter_map(|late| late.key.take())
            .collect();
        self.discard_late();
        let shown = std::mem::take(&mut self.shown);
        self.late.push_back(Late {
            effect: Effect::State,
            ..Late::new(
                self.client.send(RequestBody::Abandon {
                    session,
                    shown: Some(shown),
                }),
                None,
            )
        });
        self.is_composing = false;
        // キーの文字を見せていたなら，それも入力欄の側がもう確定した
        if keeps_focus && !std::mem::take(&mut self.shows_held) {
            for key in unanswered.into_iter().rev() {
                self.held.push_front(key);
            }
        } else {
            self.shows_held = false;
            self.held.clear();
        }
        Output {
            wake_after: (!self.held.is_empty()).then_some(LATE_POLL_MILLISECONDS),
            ..Output::default()
        }
    }

    /// 届いていない返事の文字を使わないことにする(組み立てを終えたとき)
    fn discard_late(&mut self) {
        for late in &mut self.late {
            late.key = None;
            if late.effect == Effect::All {
                late.effect = Effect::Nothing;
            }
        }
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

    /// 入力メニューの「再変換」．選んでいる文字を求められたら，結果の reconversion に入る(キーの「再変換」と同じ)
    pub fn request_reconversion(&mut self, context: FieldContext) -> Output {
        self.request(RESPONSE_TIMEOUT, |session| {
            RequestBody::RequestReconversion {
                session,
                context: context.clone(),
            }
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
    fn send_key(&mut self, timeout: Duration, key: HeldKey) -> Output {
        let mut output = Output::default();
        if self.passes(&key.input) {
            // あとで組み立てられるように，つなぎ直しは進めておく
            self.poll_open(Duration::ZERO);
            return output;
        }
        if self.session.is_some() {
            self.apply_late(&mut output, Duration::ZERO, Unused::Resend);
        }
        if self.session.is_none() {
            let more = self.key_without_engine(timeout, key);
            return merge_outputs(output, more);
        }
        self.flush_held();
        if self.held.is_empty() && self.late.len() < MAXIMUM_LATE_KEYS {
            // 空きがあるので，ふつうに送る．前のキーの返事が遅れていたら，少し待って送った順に反映してから送る
            self.apply_late(&mut output, RESPONSE_TIMEOUT, Unused::Resend);
            if output.unused_key.is_some() {
                // 前のキーをアプリに送り直すので，このキーの結果はそのあとに反映する(順を入れ替えない)
                self.held.push_back(key);
                self.flush_held();
                output.handled = true;
                output.wake_after = Some(LATE_POLL_MILLISECONDS);
                return output;
            }
            let more = match self.session {
                Some(session) => self.exchange_key(session, timeout, key),
                None => self.key_without_engine(timeout, key),
            };
            return merge_outputs(output, more);
        }
        // 溜めるところが無いときは，エンジンの返事を待って空ける
        let deadline = Instant::now() + CONVERSION_TIMEOUT;
        while self.held.len() >= MAXIMUM_HELD_KEYS
            && output.unused_key.is_none()
            && Instant::now() < deadline
        {
            self.apply_late(&mut output, RESPONSE_TIMEOUT, Unused::Resend);
            self.flush_held();
        }
        if self.held.len() >= MAXIMUM_HELD_KEYS {
            // エンジンが長く答えない．キーを奪わず，アプリに渡す
            output.handled = false;
            output.wake_after = Some(LATE_POLL_MILLISECONDS);
            return output;
        }
        self.held.push_back(key);
        output.handled = true;
        output.wake_after = Some(LATE_POLL_MILLISECONDS);
        output
    }

    /// つながっているエンジンにキーを送って，返事を待つ．間に合わなければ，受け取ったことにして，あとで反映する
    fn exchange_key(&mut self, session: u32, timeout: Duration, key: HeldKey) -> Output {
        let mut output = Output::default();
        let pending = self.send(session, &key);
        if self.late.is_empty() {
            match pending.outcome(timeout) {
                Outcome::Reply(reply) if !is_unknown_session(&reply) => {
                    self.apply(reply, &mut output);
                    return output;
                }
                Outcome::TimedOut => {}
                // エンジンが落ちたか，起動し直していて，このセッションを知らない
                Outcome::Reply(_) | Outcome::Unavailable => {
                    self.lose_session(&mut output);
                    let more = self.key_without_engine(timeout, key);
                    return merge_outputs(output, more);
                }
            }
        }
        // 返事が間に合わないか，前の返事がまだ届いていない(この返事を先に反映すると順が入れ替わる)
        self.late.push_back(Late::new(pending, Some(key)));
        output.handled = true;
        output.wake_after = Some(LATE_POLL_MILLISECONDS);
        output
    }

    fn send(&self, session: u32, key: &HeldKey) -> Pending {
        self.client.send(RequestBody::Key {
            session,
            input: key.input.clone(),
            context: key.context.clone(),
        })
    }

    /// 溜めたキーを，遅れた返事の空きがあるあいだ，溜めた順に送る(返事は遅れた返事として，送った順に反映する)
    fn flush_held(&mut self) {
        let Some(session) = self.session else { return };
        while self.late.len() < MAXIMUM_LATE_KEYS {
            let Some(key) = self.held.pop_front() else {
                return;
            };
            let pending = self.send(session, &key);
            self.late.push_back(Late::new(pending, Some(key)));
        }
    }

    /// エンジンにつながっていないときのキー．つながるまで順に溜め(溜めた文字は，打ったままの形で入力中の文字として見せる)，
    /// つながったら最初から組み立てる．間に合わなければ，溜めた分を打ったままの文字でアプリに渡し，区切りがつくまで組み立てを始めない．
    /// 1 回に待つのは RESPONSE_TIMEOUT まで
    fn key_without_engine(&mut self, timeout: Duration, key: HeldKey) -> Output {
        // 溜め始めるのは，文字のキーから．ほかのキー(Enter・矢印・ショートカットなど)は，溜めたキーが無ければアプリに渡す．
        // 英数のモードだったときと，パスワードなどの欄では溜めない
        let holds = !self.held.is_empty()
            || (raw_text(&key.input).is_some_and(|text| text != " ")
                && self.mode != InputMode::Direct
                && !key.context.is_secure);
        if self.held.is_empty() {
            if let Some(session) = self.poll_open(RESPONSE_TIMEOUT) {
                return self.exchange_key(session, timeout, key);
            }
        }
        if !holds || self.held.len() >= MAXIMUM_HELD_KEYS {
            return Output::default();
        }
        let erases = key.input.key == Key::Backspace && !self.held_text().is_empty();
        self.held.push_back(key);
        // 打った文字を全部消したら，何も打っていないのと同じにする(Windows の DLL の Hold::push と同じ)．
        // 溜めたままにすると，あとの Enter やショートカットまで溜めてしまい，アプリに届かない
        if erases && self.held_text().is_empty() {
            self.held.clear();
            self.waiting_since = None;
            self.shown.clear();
            self.shows_held = false;
            return Output {
                handled: true,
                preedit: Some(Preedit::default()),
                ..Output::default()
            };
        }
        self.waiting_since.get_or_insert_with(Instant::now);
        let wait = if self.held.len() > 1 {
            RESPONSE_TIMEOUT
        } else {
            Duration::ZERO
        };
        let mut output = self.wait_for_engine(wait);
        output.handled = true;
        output
    }

    /// 溜めるのをあきらめたあと，アプリに渡すキーか．つながるまでと，つながったあとも区切りがつくまでは渡す．
    /// Enter・Space・Tab・Esc か，打鍵の間が空いたら区切りとみなす
    fn passes(&mut self, input: &KeyInput) -> bool {
        if !self.gave_up
            && self
                .passing_since
                .is_none_or(|last| last.elapsed() >= PASS_PAUSE)
        {
            self.passing_since = None;
            return false;
        }
        self.passing_since = match input.key {
            Key::Enter | Key::Space | Key::Tab | Key::Escape => None,
            _ => Some(Instant::now()),
        };
        true
    }

    /// 溜めたキーがあるあいだ，エンジンにつながったかを見る．つながったら，溜めた順に送る．待ちきれなければ，打ったままの文字を渡す
    fn wait_for_engine(&mut self, wait: Duration) -> Output {
        if self.poll_open(wait).is_some() {
            let mut output = Output::default();
            self.flush_held();
            self.apply_late(&mut output, wait, Unused::Resend);
            if !self.late.is_empty() || !self.held.is_empty() {
                output.wake_after = Some(LATE_POLL_MILLISECONDS);
            }
            return output;
        }
        // 返事を待っている要求があるのは，エンジンのソケットにつながったとき(動きはじめている)
        let limit = if self.opening.is_some() {
            PREPARING_LIMIT
        } else {
            HOLD_LIMIT
        };
        if self
            .waiting_since
            .is_some_and(|since| since.elapsed() >= limit)
        {
            self.gave_up = true;
            self.passing_since = Some(Instant::now());
            return self.release_held();
        }
        let mut output = Output {
            wake_after: Some(OPEN_POLL_MILLISECONDS),
            ..Output::default()
        };
        self.show_held(&mut output);
        output
    }

    /// エンジンの答えていないキーを，打ったままの文字で見せる
    fn show_held(&mut self, output: &mut Output) {
        self.shows_held = true;
        self.shown = self.held_text();
        output.preedit = Some(Preedit {
            segments: vec![(self.shown.clone(), TextStyle::Reading)],
            marks: vec![None],
            ..Preedit::default()
        });
    }

    /// 溜めたキーを，打ったままの文字で確定する
    fn release_held(&mut self) -> Output {
        self.waiting_since = None;
        if self.held.is_empty() {
            return Output::default();
        }
        let commit = self.held_text();
        self.held.clear();
        self.shown.clear();
        self.shows_held = false;
        Output {
            commit,
            preedit: Some(Preedit::default()),
            ..Output::default()
        }
    }

    /// 返事の届いていないキーと溜めたキーで入るはずの，打ったままの文字
    fn held_text(&self) -> String {
        let mut text = String::new();
        let unanswered = self.late.iter().filter_map(|late| late.key.as_ref());
        for key in unanswered.chain(&self.held) {
            if key.input.key == Key::Backspace {
                text.pop();
            } else if let Some(typed) = raw_text(&key.input) {
                text.push_str(&typed);
            }
        }
        text
    }

    /// エンジンとの接続が切れた(エンジンが落ちた)か，エンジンが起動し直していた．画面に出ていた文字は捨てずに確定し，
    /// 返事の届いていないキーは，起動し直したエンジンに送り直すために，溜めたキーの前に戻す
    fn lose_session(&mut self, output: &mut Output) {
        self.session = None;
        self.passing = None;
        self.wants_key_releases = false;
        if self.is_composing && !self.shown.is_empty() {
            output.commit.push_str(&self.shown);
            output.preedit = Some(Preedit::default());
        }
        self.is_composing = false;
        self.shown.clear();
        self.shows_held = false;
        let unanswered: Vec<HeldKey> = self.late.drain(..).filter_map(|late| late.key).collect();
        for key in unanswered.into_iter().rev() {
            if !key.is_retry {
                self.held.push_front(HeldKey {
                    is_retry: true,
                    ..key
                });
            }
        }
        if !self.held.is_empty() {
            self.waiting_since.get_or_insert_with(Instant::now);
        }
    }

    /// 遅れた前の返事を反映してから要求(キーのほか)を送り，返事をまとめる．
    /// エンジンが作り直されてセッションを知らないときは，開き直して 1 回だけ送り直す
    fn request(&mut self, timeout: Duration, body: impl Fn(u32) -> RequestBody) -> Output {
        let mut output = Output::default();
        // 前のキーの返事が遅れていたら，少し待って送った順に反映してから，この要求を送る
        self.apply_late(&mut output, RESPONSE_TIMEOUT, Unused::Resend);
        for _ in 0..2 {
            let Some(session) = self.poll_open(RESPONSE_TIMEOUT) else {
                break;
            };
            // エンジンを待って溜めていたキーを，先に送る
            self.flush_held();
            let pending = self.client.send(body(session));
            if !self.late.is_empty() {
                // 前の返事がまだ届いていない．この返事を先に反映すると順が入れ替わるので，前の返事のあとに反映する
                output.handled = self.defer(pending);
                output.wake_after = Some(LATE_POLL_MILLISECONDS);
                return output;
            }
            match pending.outcome(timeout) {
                Outcome::Reply(reply) if is_unknown_session(&reply) => {
                    self.lose_session(&mut output);
                }
                Outcome::Reply(reply) => {
                    self.apply(reply, &mut output);
                    return output;
                }
                Outcome::TimedOut => {
                    output.handled = self.defer(pending);
                    if output.handled {
                        output.wake_after = Some(LATE_POLL_MILLISECONDS);
                    }
                    return output;
                }
                Outcome::Unavailable => {
                    self.lose_session(&mut output);
                    break;
                }
            }
        }
        if !self.held.is_empty() {
            output.wake_after = Some(OPEN_POLL_MILLISECONDS);
        }
        output
    }

    /// 遅れた返事として覚える．覚えきれなければ false
    fn defer(&mut self, pending: Pending) -> bool {
        if self.late.len() >= MAXIMUM_LATE_KEYS {
            return false;
        }
        self.late.push_back(Late::new(pending, None));
        true
    }

    /// 遅れた返事を送った順に反映する．まだ届いていない返事があれば，それとそのあとの返事は残す(順を入れ替えない)．
    /// 先頭から wait の時間まで待つ(Duration::ZERO なら待たない)．
    /// アプリに送り直すキーがあれば，そこで止める(あとの返事は次に反映する．確定する文字とキーの順を入れ替えない)
    fn apply_late(&mut self, output: &mut Output, wait: Duration, unused: Unused) {
        if output.unused_key.is_some() {
            return;
        }
        let deadline = Instant::now() + wait;
        while let Some(late) = self.late.front() {
            match late
                .pending
                .outcome(deadline.saturating_duration_since(Instant::now()))
            {
                Outcome::Reply(reply) if !is_unknown_session(&reply) => {
                    let Some(late) = self.late.pop_front() else {
                        return;
                    };
                    match (late.effect, reply) {
                        (Effect::All, reply) => {
                            // 入力先の知らせなどの返事は，見せているキーの答えではないので，見せたままにする
                            let held =
                                (late.key.is_none() && self.shows_held).then(|| self.shown.clone());
                            self.apply(reply, output);
                            if let Some(held) = held.filter(|_| !self.is_composing) {
                                self.shown = held;
                                self.shows_held = true;
                            }
                        }
                        (Effect::State, ResponseBody::Edit { state, .. }) => {
                            self.take_state(state);
                            continue;
                        }
                        _ => continue,
                    }
                    let key = late.key;
                    // 受け取ったことにしたキーを，エンジンが使わなかった．文字のキーは打った文字を入れ，
                    // ほかのキー(Enter・矢印・ショートカットなど)はアプリに送り直す
                    if let (false, Some(key)) = (output.handled, key) {
                        if let Some(text) = raw_text(&key.input) {
                            output.commit.push_str(&text);
                        } else if unused == Unused::Resend && key.native.is_some() {
                            output.unused_key = key.native;
                            return;
                        }
                    }
                }
                Outcome::Reply(_) | Outcome::Unavailable => {
                    self.lose_session(output);
                    return;
                }
                Outcome::TimedOut => return,
            }
        }
    }

    /// セッションを開く．開いていればその番号．開く要求の返事は wait まで待ち，間に合わなければ次に見る．
    /// エンジンにつながらなければ，間隔を空けてつなぎ直し，動いていないエンジンを起動し直す
    fn poll_open(&mut self, wait: Duration) -> Option<u32> {
        if self.session.is_some() {
            return self.session;
        }
        let pending = match self.opening.take() {
            Some(pending) => pending,
            None => {
                if self
                    .open_failed
                    .is_some_and(|failed| failed.elapsed() < RECONNECT_INTERVAL)
                {
                    return None;
                }
                self.client.send(match self.display {
                    Display::Window => RequestBody::OpenSession,
                    Display::Client => RequestBody::OpenClientSession { draws_window: None },
                    Display::Popup => RequestBody::OpenClientSession {
                        draws_window: Some(true),
                    },
                })
            }
        };
        match pending.outcome(wait) {
            Outcome::Reply(ResponseBody::SessionOpened { session, state }) => {
                self.open_failed = None;
                self.waiting_since = None;
                self.gave_up = false;
                self.launcher.connected();
                self.take_state(state);
                self.session = Some(session);
                // 入力先になったあとでエンジンが起動し直したら，入力先をもう一度知らせる(アプリごとの設定を使えるように)
                if let Some(context) = self.focus.clone() {
                    let pending = self.client.send(RequestBody::Activate { session, context });
                    self.late.push_back(Late::new(pending, None));
                }
                self.session
            }
            Outcome::TimedOut => {
                self.opening = Some(pending);
                None
            }
            Outcome::Reply(_) => {
                self.open_failed = Some(Instant::now());
                None
            }
            Outcome::Unavailable => {
                self.open_failed = Some(Instant::now());
                self.launcher.launch();
                None
            }
        }
    }

    fn take_state(&mut self, state: SessionState) {
        self.passing = passing(&state);
        self.is_composing = state.is_composing;
        self.mode = state.mode;
        self.preceding_text_length = state.preceding_text_length.unwrap_or(0);
        self.keyboard_layout = state.keyboard_layout;
        self.wants_key_releases = state.wants_key_releases == Some(true);
        self.solo_keys = state.solo_keys.unwrap_or_default();
    }

    fn apply(&mut self, reply: ResponseBody, output: &mut Output) {
        if let ResponseBody::Edit {
            handled,
            operations,
            state,
        } = reply
        {
            output.handled = handled;
            output.wake_after = state.wake_after_milliseconds;
            self.take_state(state);
            let composed = operations
                .iter()
                .any(|operation| matches!(operation, EditOperation::SetComposition { .. }));
            merge(operations, output);
            if composed || !self.is_composing {
                self.shows_held = false;
            }
            if !self.is_composing {
                self.shown.clear();
            } else if let (true, Some(preedit)) = (composed, &output.preedit) {
                self.shown = preedit.text();
            }
        }
    }
}

/// エンジンがこのセッションを知らない(起動し直した)という返事か
fn is_unknown_session(reply: &ResponseBody) -> bool {
    matches!(
        reply,
        ResponseBody::Error {
            code: ErrorCode::UnknownSession
        }
    )
}

/// キーで入る，打ったままの文字．文字のキーでない・ショートカットなら None
fn raw_text(input: &KeyInput) -> Option<String> {
    if input.modifiers.control || input.modifiers.alt {
        return None;
    }
    match &input.key {
        Key::Character { text } => Some(text.clone()),
        Key::Space => Some(" ".to_owned()),
        Key::Yen => Some("\\".to_owned()),
        _ => None,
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
        unused_key: after.unused_key.or(before.unused_key),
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
    use ipc::framing::{read_message, write_message};
    use ipc::{Request, Response, TextSegment, PROTOCOL_VERSION};
    use std::os::unix::net::UnixStream;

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
        let received = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
        let recorder = received.clone();
        let (client, mut server) = UnixStream::pair().unwrap();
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
            window_id: None,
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
            sets_mode: None,
        }
    }

    #[test]
    fn 秘密の欄のキーはエンジンに送らずアプリに渡す() {
        // どのキーにも「かな」を確定するエンジン
        let mut session = Session::new(late_engine(Duration::ZERO), Display::Window, no_launch());
        let secure = FieldContext {
            is_secure: true,
            ..context()
        };
        assert_eq!(
            session.key(enter(), None, secure.clone()),
            Output::default()
        );
        // 組み立て中なら，組み立てを終えてもらうためにエンジンに送る
        session.is_composing = true;
        assert_eq!(session.key(enter(), None, secure).commit, "かな");
    }

    #[test]
    fn 英数のモードで受け取らないキーはエンジンに送らずアプリに渡す() {
        // どのキーにも「かな」を確定するエンジン．送っていなければ何も確定しない
        let mut session = Session::new(late_engine(Duration::ZERO), Display::Window, no_launch());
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
        assert_eq!(session.key(enter(), None, context()), Output::default());
        let yen = KeyInput {
            key: Key::Yen,
            ..enter()
        };
        assert_eq!(session.key(yen, None, context()).commit, "かな");
        // 割り当てた Alt の単独押しは，表に無くても送る．割り当てていなければ送らない
        let alt = KeyInput {
            key: Key::RightAlt,
            ..enter()
        };
        session.passing = passing(&state);
        assert_eq!(session.key(alt.clone(), None, context()), Output::default());
        session.solo_keys = vec![Key::RightAlt];
        assert_eq!(session.key(alt, None, context()).commit, "かな");
        session.passing = passing(&state);
        // 表にあるキーは送る．返事で状態が変わる(ここでは日本語のモード)と，次のキーからはすべて送る
        let toggle = KeyInput {
            key: Key::HankakuZenkaku,
            ..enter()
        };
        assert_eq!(session.key(toggle, None, context()).commit, "かな");
        assert_eq!(session.key(enter(), None, context()).commit, "かな");
        // エンジンが頼んでいなければ，英数のモードでも送る(ターミナル)
        state.passes_unlisted_keys = None;
        assert!(passing(&state).is_none());
    }

    #[test]
    fn capslock_は割り当てたときの修飾キーなしだけエンジンに送る() {
        let mut session = Session::new(late_engine(Duration::ZERO), Display::Window, no_launch());
        let caps = KeyInput {
            key: Key::CapsLock,
            ..enter()
        };
        // 割り当てていなければ，アプリに渡す(大文字のロックのキーのまま)
        assert_eq!(
            session.key(caps.clone(), None, context()),
            Output::default()
        );
        assert!(!session.wants_solo(&Key::CapsLock));
        session.solo_keys = vec![Key::CapsLock];
        assert_eq!(session.key(caps.clone(), None, context()).commit, "かな");
        // Shift を押した CapsLock は，割り当てていても大文字のロックのキーのまま
        let mut shift = caps;
        shift.modifiers.shift = true;
        assert_eq!(session.key(shift, None, context()), Output::default());
    }

    #[test]
    fn 遅れて届いた返事の確定は_次の_wake_で取りこぼさずに返す() {
        // キーの返事を待つ時間(50ms)より遅い返事
        let mut session = Session::new(
            late_engine(Duration::from_millis(200)),
            Display::Window,
            no_launch(),
        );
        let output = session.key(enter(), None, context());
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
        let mut session = Session::new(client, Display::Window, no_launch());
        let mut commit = String::new();
        let count = MAXIMUM_LATE_KEYS * 3;
        let typed: Vec<String> = (0..count).map(|index| format!("k{index}")).collect();
        for text in &typed {
            let key = KeyInput {
                key: Key::Character { text: text.clone() },
                ..enter()
            };
            // 溜めたキーも，アプリに渡さずに受け取る
            let output = session.key(key, None, context());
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

    fn no_launch() -> Rc<Launcher> {
        Rc::new(Launcher::start(None))
    }

    type Received = std::sync::Arc<std::sync::Mutex<Vec<String>>>;

    /// 打った文字をそのまま入力中の文字にするエンジン．lives は，エンジンの 1 回ごとの(つながるようになる時刻，答えるキーの数)．
    /// 決めた数のキーに答えたら，次のキーに答えずに落ちる．返すのは，エンジンごとに届いた文字
    fn mortal_engine(lives: Vec<(Duration, usize)>) -> (Rc<EngineClient>, Received) {
        slow_engine(lives, Duration::ZERO)
    }

    /// mortal_engine と同じで，キーの返事を delay だけ遅らせるエンジン
    fn slow_engine(lives: Vec<(Duration, usize)>, delay: Duration) -> (Rc<EngineClient>, Received) {
        let received = Received::default();
        let recorder = received.clone();
        let started = Instant::now();
        let mut lives: VecDeque<_> = lives.into();
        let client = EngineClient::start_with(move || {
            let refused = || std::io::Error::from(std::io::ErrorKind::ConnectionRefused);
            let (ready, keys) = *lives.front().ok_or_else(refused)?;
            if started.elapsed() < ready {
                return Err(refused());
            }
            lives.pop_front();
            let (client, server) = UnixStream::pair()?;
            let recorder = recorder.clone();
            std::thread::spawn(move || serve(server, keys, delay, &recorder));
            Ok(client)
        })
        .unwrap();
        (Rc::new(client), received)
    }

    fn serve(mut server: UnixStream, keys: usize, delay: Duration, received: &Received) {
        let index = {
            let mut received = received.lock().unwrap();
            received.push(String::new());
            received.len() - 1
        };
        let mut text = String::new();
        while let Ok(request) = read_message::<_, Request>(&mut server) {
            let state = SessionState {
                mode: InputMode::Japanese,
                is_composing: true,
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
            let body = match request.body {
                RequestBody::Hello { .. } => ResponseBody::Hello {
                    protocol_version: PROTOCOL_VERSION,
                },
                RequestBody::OpenSession => ResponseBody::SessionOpened {
                    session: 1,
                    state: SessionState {
                        is_composing: false,
                        ..state
                    },
                },
                RequestBody::Key { input, .. } => {
                    if text.chars().count() == keys {
                        return;
                    }
                    text.push_str(&raw_text(&input).unwrap_or_default());
                    received.lock().unwrap()[index].clone_from(&text);
                    std::thread::sleep(delay);
                    ResponseBody::Edit {
                        handled: true,
                        operations: vec![EditOperation::SetComposition {
                            segments: vec![TextSegment {
                                text: format!("<{text}>"),
                                style: TextStyle::Reading,
                                mark: None,
                            }],
                            caret: None,
                            panel_anchor: None,
                            replaced_length: None,
                        }],
                        state,
                    }
                }
                // 確定は，学習をファイルに書くあいだ遅れる
                RequestBody::Deactivate { .. } | RequestBody::Abandon { .. } => {
                    std::thread::sleep(Duration::from_millis(150));
                    ResponseBody::Edit {
                        handled: true,
                        operations: vec![EditOperation::Commit {
                            text: format!("確定{}", std::mem::take(&mut text)),
                        }],
                        state: SessionState {
                            is_composing: false,
                            ..state
                        },
                    }
                }
                RequestBody::Activate { .. } => ResponseBody::Edit {
                    handled: true,
                    operations: Vec::new(),
                    state: SessionState {
                        is_composing: !text.is_empty(),
                        ..state
                    },
                },
                _ => ResponseBody::Edit {
                    handled: true,
                    operations: Vec::new(),
                    state,
                },
            };
            let response = Response {
                id: request.id,
                body,
            };
            if write_message(&mut server, &response).is_err() {
                return;
            }
        }
    }

    fn character(text: &str) -> KeyInput {
        KeyInput {
            key: Key::Character { text: text.into() },
            ..enter()
        }
    }

    /// 返事が片付くまで wake で進め，確定した文字と，最後の入力中の文字を返す
    fn settle(session: &mut Session) -> (String, Option<String>) {
        let mut commit = String::new();
        let mut preedit = None;
        for _ in 0..400 {
            let output = session.wake(context());
            commit.push_str(&output.commit);
            preedit = output.preedit.map(|preedit| preedit.text()).or(preedit);
            if output.wake_after.is_none() {
                break;
            }
            std::thread::sleep(Duration::from_millis(5));
        }
        (commit, preedit)
    }

    #[test]
    fn エンジンの起動を待つあいだのキーは溜めて_つながったら最初から組み立てる() {
        let (client, received) = mortal_engine(vec![(Duration::from_millis(400), 100)]);
        let mut session = Session::new(client, Display::Window, no_launch());
        // 溜めるキーが無いあいだの Enter は，アプリに渡す
        assert!(!session.key(enter(), None, context()).handled);
        for (index, text) in ["k", "y", "o"].iter().enumerate() {
            let started = Instant::now();
            let output = session.key(character(text), None, context());
            assert!(started.elapsed() < Duration::from_millis(100));
            assert!(output.handled);
            assert!(output.commit.is_empty());
            // 打ったままの文字を，入力中の文字として見せる
            assert_eq!(output.preedit.unwrap().text(), "kyo"[..=index]);
        }
        assert_eq!(settle(&mut session), (String::new(), Some("<kyo>".into())));
        assert_eq!(*received.lock().unwrap(), ["kyo"]);
        // つながったあとは，ふつうに続きを組み立てる
        let output = session.key(character("u"), None, context());
        assert_eq!(output.preedit.unwrap().text(), "<kyou>");
    }

    #[test]
    fn 間に合わなければ溜めた分を打ったまま渡し_区切りまで組み立てを始めない() {
        let (client, received) = mortal_engine(vec![(Duration::from_millis(600), 100)]);
        let mut session = Session::new(client, Display::Window, no_launch());
        for text in ["k", "y"] {
            assert!(session.key(character(text), None, context()).handled);
        }
        session.waiting_since = Instant::now().checked_sub(HOLD_LIMIT);
        let output = session.wake(context());
        assert_eq!(output.commit, "ky");
        assert_eq!(output.preedit, Some(Preedit::default()));
        assert_eq!(output.wake_after, None);
        // つながるまでは，もう溜めない
        assert!(!session.key(character("o"), None, context()).handled);
        // 続けて打っているあいだは，つながっても途中から組み立てない
        let deadline = Instant::now() + Duration::from_secs(5);
        while session.session.is_none() && Instant::now() < deadline {
            assert_eq!(
                session.key(character("u"), None, context()),
                Output::default()
            );
            std::thread::sleep(Duration::from_millis(20));
        }
        assert!(session.session.is_some());
        assert_eq!(
            session.key(character("h"), None, context()),
            Output::default()
        );
        // 区切り(Enter)のあとから，組み立てる
        assert_eq!(session.key(enter(), None, context()), Output::default());
        let output = session.key(character("a"), None, context());
        assert_eq!(output.preedit.unwrap().text(), "<a>");
        assert_eq!(*received.lock().unwrap(), ["a"]);
    }

    #[test]
    fn 組み立て中にエンジンが落ちたら_出ていた文字を確定して_続きを新しいエンジンで組み立てる() {
        let (client, received) =
            mortal_engine(vec![(Duration::ZERO, 2), (Duration::from_millis(300), 100)]);
        let mut session = Session::new(client, Display::Window, no_launch());
        for text in ["a", "b"] {
            assert!(session.key(character(text), None, context()).handled);
        }
        // このキーでエンジンが落ちる．出ていた文字は確定し，キーは溜める
        let output = session.key(character("c"), None, context());
        assert!(output.handled);
        assert_eq!(output.commit, "<ab>");
        assert_eq!(output.preedit.unwrap().text(), "c");
        assert!(session.key(character("d"), None, context()).handled);
        assert_eq!(settle(&mut session), (String::new(), Some("<cd>".into())));
        assert_eq!(*received.lock().unwrap(), ["ab", "cd"]);
    }

    #[test]
    fn つながった直後に入力先から外れても_溜めた文字を二重に入れない() {
        for leaves in [false, true] {
            // つながるが，キーの返事は遅い
            let lives = vec![(Duration::from_millis(100), 100)];
            let (client, _) = slow_engine(lives, Duration::from_millis(400));
            let mut session = Session::new(client, Display::Window, no_launch());
            // 入力先になったことは，つながったら，キーより先に知らせる
            session.activate(context());
            for text in ["k", "y"] {
                assert!(session.key(character(text), None, context()).handled);
            }
            while session.session.is_none() {
                session.wake(context());
                std::thread::sleep(Duration::from_millis(10));
            }
            assert_eq!(
                session
                    .key(character("o"), None, context())
                    .preedit
                    .unwrap()
                    .text(),
                "kyo"
            );
            // 入力先の知らせの返事は，キーの返事より先に届く
            while session.late.iter().any(|late| late.key.is_none()) {
                assert!(session.wake(context()).commit.is_empty());
            }
            if leaves {
                assert_eq!(session.deactivate().commit, "kyo");
            } else {
                // 入力欄の側が，見えていた「kyo」をもう確定した
                assert_eq!(session.abandon(true), Output::default());
            }
            assert!(!session.is_composing());
        }
    }

    #[test]
    fn 秘密の欄のキーと英数のモードのキーは_エンジンを待つあいだも溜めない() {
        let (client, _) = mortal_engine(Vec::new());
        let mut session = Session::new(client, Display::Window, no_launch());
        let secure = FieldContext {
            is_secure: true,
            ..context()
        };
        assert_eq!(session.key(character("a"), None, secure), Output::default());
        session.mode = InputMode::Direct;
        assert_eq!(
            session.key(character("a"), None, context()),
            Output::default()
        );
        assert!(session.held.is_empty());
        // 入力先から外れたら，溜めていたキーは打ったままの文字で確定し，次の欄に持ち越さない
        session.mode = InputMode::Japanese;
        assert!(session.key(character("a"), None, context()).handled);
        assert_eq!(session.deactivate().commit, "a");
        assert!(!session.is_composing());
    }

    /// key で 1 字打ち，返事が片付くまで進めて，確定した文字と入力中の文字を返す
    fn type_and_settle(session: &mut Session, text: &str) -> (String, Option<String>) {
        let output = session.key(character(text), None, context());
        let (commit, preedit) = settle(session);
        let shown = output.preedit.map(|preedit| preedit.text());
        (output.commit + &commit, preedit.or(shown))
    }

    #[test]
    fn 入力欄の側が確定したあとは_遅れて届くエンジンの確定を使わない() {
        let (client, _) = mortal_engine(vec![(Duration::ZERO, 100)]);
        let mut session = Session::new(client, Display::Window, no_launch());
        type_and_settle(&mut session, "a");
        let started = Instant::now();
        assert_eq!(session.abandon(true), Output::default());
        assert!(started.elapsed() < Duration::from_millis(40));
        assert!(!session.is_composing());
        // 次の組み立ては新しく始まり，前の確定は入らない
        assert_eq!(
            type_and_settle(&mut session, "b"),
            (String::new(), Some("<b>".into()))
        );
    }

    #[test]
    fn 入力欄の側が確定したときに_まだ出ていなかったキーは_新しい組み立てにする() {
        let (client, _) = slow_engine(vec![(Duration::ZERO, 100)], Duration::from_millis(80));
        let mut session = Session::new(client, Display::Window, no_launch());
        type_and_settle(&mut session, "a");
        // b の返事が届く前に，入力欄の側が a を確定した
        assert_eq!(session.key(character("b"), None, context()).preedit, None);
        assert!(session.abandon(true).wake_after.is_some());
        assert_eq!(settle(&mut session), (String::new(), Some("<b>".into())));
        // 入力先から外れたときは，次の入力欄に持ち越さない
        assert_eq!(session.key(character("c"), None, context()).preedit, None);
        assert_eq!(session.abandon(false).wake_after, None);
        assert_eq!(settle(&mut session), (String::new(), None));
    }

    #[test]
    fn 入力先から外れたときの確定が間に合わなければ_出ていた文字を確定して_あとから入れない() {
        let (client, _) = mortal_engine(vec![(Duration::ZERO, 100)]);
        let mut session = Session::new(client, Display::Window, no_launch());
        type_and_settle(&mut session, "a");
        let output = session.deactivate();
        assert_eq!(output.commit, "<a>");
        assert_eq!(output.preedit, Some(Preedit::default()));
        // パスワードの欄に移ったら，返事が残っていても，キーをエンジンに送らない
        let secure = FieldContext {
            is_secure: true,
            ..context()
        };
        assert_eq!(session.key(character("x"), None, secure), Output::default());
        assert_eq!(
            type_and_settle(&mut session, "b"),
            (String::new(), Some("<b>".into()))
        );
    }

    #[test]
    fn エンジンが動きはじめて答えないあいだは_準備中として待ち続ける() {
        // つながるが，挨拶に答えないエンジン(モデルと辞書を確かめている)
        let mut servers = Vec::new();
        let client = EngineClient::start_with(move || {
            let (client, server) = UnixStream::pair()?;
            servers.push(server);
            Ok(client)
        })
        .unwrap();
        let mut session = Session::new(Rc::new(client), Display::Window, no_launch());
        assert!(!session.is_preparing());
        assert!(session.key(character("a"), None, context()).handled);
        assert!(session.is_preparing());
        // つながらないときにあきらめる時間を過ぎても，打ったままの文字を渡さない
        session.waiting_since = Instant::now().checked_sub(HOLD_LIMIT);
        let output = session.key(character("b"), None, context());
        assert!(output.handled && output.commit.is_empty());
        assert_eq!(output.preedit.unwrap().text(), "ab");
        // それでも答えなければ，あきらめて渡す
        session.waiting_since = Instant::now().checked_sub(PREPARING_LIMIT);
        assert_eq!(session.wake(context()).commit, "ab");
        assert!(!session.is_preparing());
    }

    /// 文字のキーだけを受け取って「か」を確定し，ほかのキーは使わないエンジン．再変換は組み立てを始める．返事はすべて delay だけ遅い
    fn picky_engine(delay: Duration) -> Rc<EngineClient> {
        let (client, mut server) = UnixStream::pair().unwrap();
        std::thread::spawn(move || {
            let edit = |handled, operations, is_composing| ResponseBody::Edit {
                handled,
                operations,
                state: SessionState {
                    mode: InputMode::Japanese,
                    is_composing,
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
                },
            };
            while let Ok(request) = read_message::<_, Request>(&mut server) {
                let body = match request.body {
                    RequestBody::Hello { .. } => ResponseBody::Hello {
                        protocol_version: PROTOCOL_VERSION,
                    },
                    RequestBody::OpenSession => {
                        let ResponseBody::Edit { state, .. } = edit(true, Vec::new(), false) else {
                            return;
                        };
                        ResponseBody::SessionOpened { session: 1, state }
                    }
                    RequestBody::Key { input, .. } => {
                        std::thread::sleep(delay);
                        match input.key {
                            Key::Character { .. } => {
                                let text = "か".to_string();
                                edit(true, vec![EditOperation::Commit { text }], false)
                            }
                            _ => edit(false, Vec::new(), false),
                        }
                    }
                    RequestBody::Reconvert { .. } => {
                        std::thread::sleep(delay);
                        edit(true, Vec::new(), true)
                    }
                    _ => edit(true, Vec::new(), false),
                };
                let id = request.id;
                if write_message(&mut server, &Response { id, body }).is_err() {
                    return;
                }
            }
        });
        let mut stream = Some(client);
        Rc::new(
            EngineClient::start_with(move || {
                stream
                    .take()
                    .ok_or_else(|| std::io::Error::from(std::io::ErrorKind::NotConnected))
            })
            .unwrap(),
        )
    }

    const NATIVE_ENTER: NativeKey = NativeKey {
        symbol: 0xff0d,
        code: 36,
        state: 0,
    };

    #[test]
    fn 遅れた返事で使わないと答えたキーは_順を変えずにアプリに送り直す() {
        let delay = RESPONSE_TIMEOUT + Duration::from_millis(30);
        let mut session = Session::new(picky_engine(delay), Display::Window, no_launch());
        session.activate(context());
        assert!(session.key(enter(), Some(NATIVE_ENTER), context()).handled);
        // Enter を送り直すまでは，あとに打った文字の確定を返さない
        let next = session.key(character("k"), None, context());
        assert!(next.handled);
        let mut outputs = vec![next];
        let deadline = Instant::now() + Duration::from_secs(2);
        while outputs.iter().all(|output| output.commit.is_empty()) && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(5));
            outputs.push(session.wake(context()));
        }
        let results: Vec<_> = outputs
            .into_iter()
            .map(|output| (output.unused_key, output.commit))
            .filter(|(key, commit)| key.is_some() || !commit.is_empty())
            .collect();
        assert_eq!(
            results,
            vec![(Some(NATIVE_ENTER), String::new()), (None, "か".into())]
        );
    }

    #[test]
    fn 入力先から外れるときは_使われなかったキーを送り直さない() {
        let delay = RESPONSE_TIMEOUT + Duration::from_millis(30);
        let mut session = Session::new(picky_engine(delay), Display::Window, no_launch());
        session.activate(context());
        session.key(enter(), Some(NATIVE_ENTER), context());
        assert_eq!(session.deactivate().unused_key, None);
        std::thread::sleep(delay);
        assert_eq!(session.activate(context()).unused_key, None);
    }

    #[test]
    fn 再変換の返事が遅れているあいだは_返事を待っている() {
        let delay = CONVERSION_TIMEOUT + Duration::from_millis(100);
        let mut session = Session::new(picky_engine(delay), Display::Window, no_launch());
        session.activate(context());
        session.reconvert("変換".into(), context());
        assert!(!session.is_composing() && session.awaits_reply());
        std::thread::sleep(delay);
        session.wake(context());
        assert!(session.is_composing() && !session.awaits_reply());
    }

    #[test]
    fn エンジンを待つあいだに打った文字を全部消したら_あとのキーを溜めない() {
        let (client, _) = mortal_engine(vec![(Duration::from_millis(500), 100)]);
        let mut session = Session::new(client, Display::Window, no_launch());
        assert!(session.key(character("a"), None, context()).handled);
        let backspace = KeyInput {
            key: Key::Backspace,
            ..enter()
        };
        let erased = session.key(backspace, None, context());
        assert!(erased.handled);
        assert_eq!(erased.preedit, Some(Preedit::default()));
        assert!(!session.is_preparing() && !session.is_composing());
        assert!(!session.key(enter(), None, context()).handled);
    }
}
