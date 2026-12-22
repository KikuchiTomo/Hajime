use super::display_attribute;
use super::edit_session;
use super::guard::guard;
use super::hook::KeyboardHook;
use super::input_scope::{self, Privacy};
use super::keyboard;
use super::langbar::{self, Anchor, InputModeItem};
use super::launch;
use super::phonetic;
use super::preserved::{self, Preserved};
use super::timer::{self, Deferred};
use super::ui_element::UiElement;
use crate::filter;
use crate::handover::{self, Resent};
use crate::hold::{Expected, Hold, Waiting};
use crate::key::{self, RawKey};
use crate::late::{Late, Unanswered};
use crate::moving::{Arrival, Moving};
use crate::plan::{Appearance, CompositionPlan, PanelAnchor};
use crate::refusal::{self, Refusal};
use crate::remains;
use crate::solo::{self, Filtered, SoloTap};
use crate::window_anchor;
use ipc::liveness::Liveness;
use ipc::windows::{pipe_name, EngineClient, Outcome, Pending};
use ipc::{
    EditOperation, ErrorCode, FieldContext, InputMode, Key, KeyChord, Rect, RequestBody,
    ResponseBody, SessionState, TargetInfo, TextSegment, TextStyle,
};
use std::cell::RefCell;
use std::collections::VecDeque;
use std::mem::ManuallyDrop;
use std::rc::Rc;
use std::time::{Duration, Instant};
use windows::Win32::Foundation::{HWND, LPARAM, POINT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::ClientToScreen;
use windows::Win32::System::Com::{CoCreateInstance, CLSCTX_INPROC_SERVER};
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::System::Variant::{VariantClear, VARIANT, VT_I4, VT_UNKNOWN};
use windows::Win32::UI::Shell::{
    SHQueryUserNotificationState, QUERY_USER_NOTIFICATION_STATE, QUNS_RUNNING_D3D_FULL_SCREEN,
};
use windows::Win32::UI::TextServices::{
    CLSID_TF_CategoryMgr, IEnumTfDisplayAttributeInfo, ITfCategoryMgr, ITfCompartment,
    ITfCompartmentEventSink, ITfCompartmentEventSink_Impl, ITfCompartmentMgr, ITfComposition,
    ITfCompositionSink, ITfCompositionSink_Impl, ITfContext, ITfContextComposition,
    ITfDisplayAttributeInfo, ITfDisplayAttributeProvider, ITfDisplayAttributeProvider_Impl,
    ITfDocumentMgr, ITfEditRecord, ITfInsertAtSelection, ITfKeyEventSink, ITfKeyEventSink_Impl,
    ITfKeystrokeMgr, ITfRange, ITfSource, ITfTextEditSink, ITfTextEditSink_Impl,
    ITfTextInputProcessor, ITfTextInputProcessorEx, ITfTextInputProcessorEx_Impl,
    ITfTextInputProcessor_Impl, ITfThreadFocusSink, ITfThreadFocusSink_Impl, ITfThreadMgr,
    ITfThreadMgrEventSink, ITfThreadMgrEventSink_Impl, ITfThreadMgrEx,
    GUID_COMPARTMENT_EMPTYCONTEXT, GUID_COMPARTMENT_KEYBOARD_DISABLED,
    GUID_COMPARTMENT_KEYBOARD_INPUTMODE_CONVERSION, GUID_COMPARTMENT_KEYBOARD_OPENCLOSE,
    GUID_COMPARTMENT_TRANSITORYEXTENSION_PARENT, GUID_PROP_ATTRIBUTE,
    INSERT_TEXT_AT_SELECTION_FLAGS, TF_AE_NONE, TF_ANCHOR_END, TF_ANCHOR_START,
    TF_CONVERSIONMODE_ALPHANUMERIC, TF_CONVERSIONMODE_FULLSHAPE, TF_CONVERSIONMODE_NATIVE,
    TF_DEFAULT_SELECTION, TF_ES_ASYNCDONTCARE, TF_ES_READ, TF_ES_READWRITE, TF_ES_SYNC,
    TF_IAS_QUERYONLY, TF_SELECTION, TF_SELECTIONSTYLE, TF_ST_CORRECTION,
};
use windows::Win32::UI::WindowsAndMessaging::{
    GetClassNameW, GetForegroundWindow, GetGUIThreadInfo, GetWindowRect, GetWindowThreadProcessId,
    GUITHREADINFO,
};
use windows_core::{
    implement, ComObject, IUnknown, IUnknownImpl, Interface, Ref, Result, BOOL, GUID,
};

const RESPONSE_TIMEOUT: Duration = Duration::from_millis(ipc::timing::KEY_RESPONSE_MILLISECONDS);
/// 変換のキー(Space・変換)の返事を待つ時間．Zenzai で文全体を変換し直すので CPU では 100ms ほどかかる．
/// 待たずにタイマーで後から反映すると，変換が出るまで間が空き，タイマーの知らせが遅れるアプリでは更に遅れる
const CONVERSION_TIMEOUT: Duration =
    Duration::from_millis(ipc::timing::CONVERSION_RESPONSE_MILLISECONDS);
const RECONNECT_INTERVAL: Duration = Duration::from_millis(ipc::timing::RECONNECT_MILLISECONDS);
/// エンジンを待ってキーを溜めているあいだ，つながったかを見る間隔(ミリ秒)と，つなぎ直す間隔
const HOLD_POLL_MILLISECONDS: u32 = 50;
/// 溜めたキーの途中の Enter をアプリに送り直したあと，残りを送るまでの時間(ミリ秒)．時計は，届いているキーより後に鳴る
const RESUME_MILLISECONDS: u32 = 10;
/// 溜めたキーの返事を見に来る間隔(ミリ秒)．続けて打ったキーが待つ時間になるので，短くする
const MOVING_POLL_MILLISECONDS: u32 = 10;
const ENTER: WPARAM = WPARAM(key::VK_RETURN as usize);
/// Enter のキーの lParam(スキャンコード 0x1C)
const ENTER_STROKE: LPARAM = LPARAM(0x1C << 16);
const HOLD_RECONNECT_INTERVAL: Duration = Duration::from_millis(200);
/// 入力メニューの「単語の登録…」で読む，選んでいる文字の長さの上限．キーで頼まれたときはエンジンが上限を渡すが，
/// メニューからは渡されないので，登録できる単語の長さの上限(core の DefaultSettings.maximumUserDictionaryWordLength)と同じにする．
/// 登録できない長さの文字を読んで送らないため
const MENU_REGISTRATION_LENGTH: u32 = 64;
/// アプリの側が終わらせた組み立ての範囲から読む長さの上限(UTF-16)．これより長い組み立ては，残ったと確かめられないものとして扱う
const MAXIMUM_TERMINATED_LENGTH: usize = 4096;
/// 予約したキーで受け取った打鍵が，続けてキーのシンクにも届くのを待つ長さ
const PRESERVED_ECHO_WINDOW: Duration = Duration::from_millis(500);

thread_local! {
    static ACTIVE: RefCell<Option<ComObject<TextService>>> = const { RefCell::new(None) };
}

#[implement(
    ITfTextInputProcessorEx,
    ITfTextInputProcessor,
    ITfKeyEventSink,
    ITfThreadMgrEventSink,
    ITfCompositionSink,
    ITfTextEditSink,
    ITfCompartmentEventSink,
    ITfThreadFocusSink,
    ITfDisplayAttributeProvider
)]
#[derive(Default)]
pub struct TextService {
    inner: RefCell<Inner>,
}

#[derive(Default)]
struct Inner {
    thread_mgr: Option<ITfThreadMgr>,
    client_id: u32,
    sink_cookie: Option<u32>,
    /// アプリに入力先が移った・外れたを知る ITfThreadFocusSink の登録
    thread_focus_cookie: Option<u32>,
    mode_cookie: Option<(ITfCompartment, u32)>,
    engine: Option<Rc<EngineClient>>,
    session: Option<u32>,
    state: Option<SessionState>,
    last_open_attempt: Option<Instant>,
    /// セッションを開く要求の，まだ届いていない返事．エンジンは起動してすぐパイプを作り，準備ができてから答える
    opening: Option<Pending>,
    /// エンジンにつながるのを待つあいだに打ったキー
    hold: Hold,
    /// 画面に出ている組み立て中の文字が，エンジンを待つあいだ溜めたキーか
    shows_held: bool,
    /// 画面に出ている組み立て中の文字．組み立て中にエンジンが落ちたら，これを確定する
    shown: String,
    /// 最後に分かっていた状態で，入力モードを切り替えられる入力先だったか(「IME を使わない」のアプリでは，エンジンを待ってキーを溜めない)
    refuses_mode: bool,
    composition: Option<ITfComposition>,
    /// 組み立て中の文字を書いた直後に，欄から読んだもの．アプリが消していないかを確かめるのに使う(remains)
    settled: String,
    /// 欄の編集を知る ITfTextEditSink を付けた文脈と，その登録
    edit_sink: Option<(ITfContext, u32)>,
    /// アプリの側が終わらせた組み立ての範囲(読めなければ中が None)．エンジンにはまだ知らせていない
    terminated: Option<Option<ITfRange>>,
    /// アプリの側が組み立てを終わらせたとき，返事がまだで，欄に出ていなかった分
    unshown: Option<Unshown>,
    /// アプリに渡すことになるかもしれないキーの返事を待つあいだに打ったキー
    moving: Moving<Stroke>,
    /// 打ち直した打鍵のうち，エンジンに送らずにアプリに渡すものの番号
    passing_mark: Option<u16>,
    /// 返事を待っている，そのキー
    moving_from: Option<Stroke>,
    /// いま扱っている打鍵．エンジンが使わなかったときに，アプリに送り直すのに使う
    stroke: Option<(WPARAM, LPARAM)>,
    /// エンジンとつなぎ直すとき，新しいセッションに引き継ぐ入力モード(新しいセッションは日本語入力から始まる)．
    /// 入力先がほかのアプリに移ったら，そのあいだに変わったモードを戻さないよう忘れる
    kept_mode: Option<InputMode>,
    /// 返事の届いていない要求(送った順)
    late: VecDeque<Late<Pending, ITfContext, (WPARAM, LPARAM)>>,
    /// 返事を待っているあいだ，エンジンの計算が進んでいるかを確かめるもの(late が空になったら None)
    liveness: Option<Liveness>,
    /// 接続が切れて送り直しているキーを，送っている途中か(late の is_retry)
    is_retrying: bool,
    /// hold に，接続が切れて送り直すキーがあるか
    holds_retry: bool,
    atoms: Vec<(Appearance, u32)>,
    caret: Option<Rect>,
    /// 入力メニューを出す直前に，入力先で選んでいた範囲(文字は読まずに，範囲だけを持つ)．メニューを閉じたら捨てる
    menu_selection: Option<(ITfContext, ITfRange)>,
    /// 候補のウィンドウをそろえる字．そろえる字を添えない返事でも，組み立て中の文字が同じあいだは前の字にそろえる
    panel_anchor: PanelAnchor,
    timer: usize,
    application_id: Option<String>,
    mode_item: Option<ComObject<InputModeItem>>,
    /// 予約したキー(Alt の付いた表のキー．preserved)
    preserved: Vec<Preserved>,
    /// 予約したキーで受け取った打鍵(仮想キー・受け取った時刻)．同じ打鍵がキーのシンクにも届く欄で 2 回扱わないため
    preserved_echo: Option<(u16, Instant)>,
    /// 大文字のロックを戻すために送った CapsLock．その打鍵が TSF にも届くので，割り当てたキーとして扱わないため
    caps_lock_echo: Resent,
    /// 割り当てた CapsLock で OS が反転した大文字のロックを，キーを離したあとに戻すか
    restores_caps_lock: bool,
    /// 割り当てた CapsLock を前に押した時刻(押し続けたときのくり返しを見分ける)
    caps_lock_at: Option<u32>,
    /// 入力していないときに予約する表のキー(エンジンは組み立て中に表のキーを返さないので，組み立て中はこれを使う)
    idle_chords: Vec<KeyChord>,
    /// 組み立て中に，候補をアプリに描いてもらうかを尋ねた結果と，渡している候補(ui_element)
    ui_element: Option<UiElement>,
    /// 切り替えなどのキーに割り当てた Alt を，単独で押しているか
    solo: SoloTap,
    /// アプリに渡したキーのあとで英数のモードに戻すか(ゲームの Enter と Esc)．時計が鳴ったときに戻す
    returns_to_direct: bool,
    /// 入力先が組み立てを断ったか．断られたら，注目が動くまでキーをアプリに渡す
    refusal: Refusal,
    /// IMM32 のアプリに送り直した打鍵(handover)．TSF にも届くので，エンジンに送らずにアプリに渡すため
    resent: Resent,
    /// 単独で押す Alt を割り当てているあいだだけ付けるフック
    hook: Option<KeyboardHook>,
    /// フックが見分けた，単独で押した Alt と，離した時刻．エンジンに送るのは，フックの処理を終えてから
    solo_tapped: Option<(Key, u32)>,
    /// 注目のある入力欄の種類．最後に読んだもの(まだ読んでいなければ None)
    privacy: Option<Privacy>,
}

fn same_context(first: Option<&ITfContext>, second: Option<&ITfContext>) -> bool {
    let identity = |context: Option<&ITfContext>| context?.cast::<IUnknown>().ok();
    match (identity(first), identity(second)) {
        (Some(first), Some(second)) => first == second,
        _ => false,
    }
}

fn arrival(wparam: WPARAM) -> Arrival {
    Arrival {
        vk: wparam.0 as u16,
        mark: keyboard::replay_mark(),
    }
}

/// 送ったキーが，このスレッドの窓に届くか(別の窓やアプリが前に出ていれば false)
fn receives_keys() -> bool {
    let mut info = GUITHREADINFO {
        cbSize: std::mem::size_of::<GUITHREADINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: info は大きさを入れた構造体で，呼び出しのあいだ生きている．0 は前に出ているスレッド
    unsafe {
        GetGUIThreadInfo(0, &mut info).is_ok()
            && GetWindowThreadProcessId(info.hwndFocus, None) == GetCurrentThreadId()
    }
}

/// エンジンにつなぐ手元側を作る(実際につなぐのは，初めの要求を送るとき)
fn connect() -> Option<EngineClient> {
    pipe_name("engine")
        .ok()
        .and_then(|name| EngineClient::start(name).ok())
}

/// 溜めて，あとで打ち直す打鍵
struct Stroke {
    wparam: WPARAM,
    lparam: LPARAM,
    modifiers: ipc::Modifiers,
    /// 打ったときの入力欄
    context: ITfContext,
}

/// アプリの側が終わらせた組み立ての，まだ欄に出ていなかった分
struct Unshown {
    /// 組み立ての範囲と，終わったときに出ていた文字
    range: ITfRange,
    shown: String,
    /// 返事の無いキーの，打ったままの文字
    typed: String,
}

impl Inner {
    /// アプリの側が range の組み立てを終わらせた．その欄に打ったキーの返事は，届いても欄に書かない(出ている文字に，もう一度全文を
    /// 書いてしまう)．まだ出ていなかった分があれば返す
    fn cut_late(&mut self, range: Option<&ITfRange>, shown: String) -> Option<Unshown> {
        let range = range?;
        let context = unsafe { range.GetContext() }.ok()?;
        let mut keys = Vec::new();
        for late in &mut self.late {
            if same_context(late.target.as_ref(), Some(&context)) {
                late.target = None;
                keys.extend(late.key.take());
            }
        }
        if keys.is_empty() {
            return None;
        }
        let typed = crate::hold::typed(&keys);
        // 溜めたキーを見せているあいだは，出ている文字も返事の無いキーと同じものなので，そのあとに打った分だけを足す
        let typed = match typed.strip_prefix(self.shown.as_str()) {
            Some(rest) if self.shows_held => rest.to_string(),
            _ => typed,
        };
        Some(Unshown {
            range: range.clone(),
            shown,
            typed,
        })
    }
}

impl ITfTextInputProcessor_Impl for TextService_Impl {
    fn Activate(&self, ptim: Ref<ITfThreadMgr>, tid: u32) -> Result<()> {
        self.ActivateEx(ptim, tid, 0)
    }

    fn Deactivate(&self) -> Result<()> {
        guard(|| {
            self.apply_late(RESPONSE_TIMEOUT);
            self.leave_held();
            // この IME を使い終えるので，これより後の返事は受け取れない
            let late: Vec<_> = std::mem::take(&mut self.inner.borrow_mut().late).into();
            if !late.is_empty() {
                self.type_unanswered(late);
            }
            self.release_moving(false);
            self.finish_composition(None);
            self.unwatch_edits();
            self.cancel_timer();
            timer::close();
            if let Some((compartment, cookie)) = self.inner.borrow_mut().mode_cookie.take() {
                if let Ok(source) = compartment.cast::<ITfSource>() {
                    let _ = unsafe { source.UnadviseSink(cookie) };
                }
            }
            let element = self.inner.borrow_mut().ui_element.take();
            if let Some(element) = element {
                element.end();
            }
            let (thread_mgr, client_id, cookie, focus_cookie, engine, session, mode_item) = {
                let mut inner = self.inner.borrow_mut();
                (
                    inner.thread_mgr.take(),
                    inner.client_id,
                    inner.sink_cookie.take(),
                    inner.thread_focus_cookie.take(),
                    inner.engine.take(),
                    inner.session.take(),
                    inner.mode_item.take(),
                )
            };
            if let (Some(engine), Some(session)) = (engine, session) {
                let _ = engine.send(RequestBody::CloseSession { session });
            }
            if let Some(thread_mgr) = thread_mgr {
                if let Some(item) = mode_item {
                    langbar::remove(&thread_mgr, &item.to_interface());
                }
                if let Ok(keystrokes) = thread_mgr.cast::<ITfKeystrokeMgr>() {
                    let mut current = std::mem::take(&mut self.inner.borrow_mut().preserved);
                    preserved::clear(&keystrokes, &mut current);
                    let _ = unsafe { keystrokes.UnadviseKeyEventSink(client_id) };
                }
                if let Ok(source) = thread_mgr.cast::<ITfSource>() {
                    for cookie in [cookie, focus_cookie].into_iter().flatten() {
                        let _ = unsafe { source.UnadviseSink(cookie) };
                    }
                }
            }
            *self.inner.borrow_mut() = Inner::default();
            ACTIVE.with(|active| active.borrow_mut().take());
            Ok(())
        })
    }
}

impl ITfTextInputProcessorEx_Impl for TextService_Impl {
    fn ActivateEx(&self, ptim: Ref<ITfThreadMgr>, tid: u32, _dwflags: u32) -> Result<()> {
        guard(|| {
            let thread_mgr = ptim.ok()?.clone();
            let key_sink: ITfKeyEventSink = self.to_interface();
            unsafe {
                thread_mgr
                    .cast::<ITfKeystrokeMgr>()?
                    .AdviseKeyEventSink(tid, &key_sink, true)?
            };
            let focus_sink: ITfThreadMgrEventSink = self.to_interface();
            let cookie = unsafe {
                thread_mgr
                    .cast::<ITfSource>()?
                    .AdviseSink(&ITfThreadMgrEventSink::IID, &focus_sink)?
            };
            let thread_focus_sink: ITfThreadFocusSink = self.to_interface();
            let thread_focus_cookie = unsafe {
                thread_mgr
                    .cast::<ITfSource>()?
                    .AdviseSink(&ITfThreadFocusSink::IID, &thread_focus_sink)
                    .ok()
            };
            let atoms = register_attributes().unwrap_or_default();
            let mode_cookie = self.watch_mode(&thread_mgr).ok();
            let engine = connect().map(Rc::new);
            let application_id = std::env::current_exe().ok().and_then(|path| {
                path.file_name()
                    .map(|name| name.to_string_lossy().to_lowercase())
            });
            let mode_item = ComObject::new(InputModeItem::new(Box::new(MenuActions)));
            let mode_item = langbar::add(&thread_mgr, &mode_item.to_interface())
                .ok()
                .map(|()| mode_item);
            {
                let mut inner = self.inner.borrow_mut();
                inner.mode_item = mode_item;
                inner.thread_mgr = Some(thread_mgr);
                inner.client_id = tid;
                inner.sink_cookie = Some(cookie);
                inner.thread_focus_cookie = thread_focus_cookie;
                inner.mode_cookie = mode_cookie;
                inner.atoms = atoms;
                inner.engine = engine;
                inner.application_id = application_id;
            }
            ACTIVE.with(|active| *active.borrow_mut() = Some(self.to_object()));
            self.ensure_session();
            Ok(())
        })
    }
}

/// キーを受け取ってよい入力先の文脈．文脈が無いとき・入力先が IME を切っているときは None．
/// ゲームは遊んでいるあいだ，キーボードを無効にした文脈(GUID_COMPARTMENT_KEYBOARD_DISABLED)や空の文脈
/// (GUID_COMPARTMENT_EMPTYCONTEXT)に入力先を移して IME を切る(Unreal Engine で作った VALORANT など)．
/// それでも日本語の入力でキーを受け取ると，移動の WASD などがゲームに届かず遊べなくなる
fn key_target<'a>(pic: &'a Ref<ITfContext>) -> Option<&'a ITfContext> {
    let context = pic.as_ref()?;
    let (keyboard_disabled, empty) = context_switches(context);
    (!keyboard_disabled && !empty).then_some(context)
}

/// 文脈が IME を切っているか．(キーボードが無効か，空の文脈か)
fn context_switches(context: &ITfContext) -> (bool, bool) {
    let Ok(compartments) = context.cast::<ITfCompartmentMgr>() else {
        return (false, false);
    };
    let is_set = |guid: &GUID| {
        // SAFETY: guid は呼び出しのあいだ生きている．compartment は無ければ空の値で作られるだけで，入力先は変わらない
        unsafe { compartments.GetCompartment(guid) }
            .ok()
            .and_then(|compartment| compartment_i32(&compartment))
            .is_some_and(|value| value != 0)
    };
    (
        is_set(&GUID_COMPARTMENT_KEYBOARD_DISABLED),
        is_set(&GUID_COMPARTMENT_EMPTYCONTEXT),
    )
}

/// OS が IMM32 のアプリの文書に付ける印(公開されていない compartment．VT_I4 の一番下の位)．Mozc の tip_transitory_extension.cc と同じ
const IMM32_DOCUMENT: GUID = GUID::from_u128(0xa94c5fd2_c471_4031_9546_709c17300cb9);

/// 入力先が IMM32 のアプリか(handover::is_imm32)．受け取ると答えたキーは，あとで受け取らないと答えても届かない
fn is_imm32(context: &ITfContext) -> bool {
    // SAFETY: context は TSF が渡した生きている文脈．どちらも状態を返すだけ
    let status = unsafe { context.GetStatus() };
    let Ok(flags) = status.map(|status| status.dwStaticFlags) else {
        return false;
    };
    // TRANSITORY の旗の無い文脈(WPF など)では，compartment を読まない
    if !handover::is_imm32(flags, true, true) {
        return false;
    }
    // SAFETY: context は上と同じ
    let document = unsafe { context.GetDocumentMgr() };
    let compartments = document.and_then(|document| document.cast::<ITfCompartmentMgr>());
    let compartment = |guid: &GUID| {
        let compartments = compartments.as_ref().ok()?;
        // SAFETY: guid は呼び出しのあいだ生きている．compartment は無ければ空の値で作られるだけで，入力先は変わらない
        unsafe { compartments.GetCompartment(guid) }.ok()
    };
    let is_emulated = compartment(&IMM32_DOCUMENT)
        .and_then(|value| compartment_i32(&value))
        .is_some_and(|value| value & 1 != 0);
    let has_extension = compartment(&GUID_COMPARTMENT_TRANSITORYEXTENSION_PARENT)
        .is_some_and(|value| compartment_has_object(&value));
    handover::is_imm32(flags, has_extension, is_emulated)
}

/// 入力先の種類を読む．前面のウィンドウのクラス名，文脈の状態，スレッドを有効にしたときの旗．どれも入力内容ではない
fn target_info(thread_mgr: Option<&ITfThreadMgr>, context: Option<&ITfContext>) -> TargetInfo {
    let (keyboard_disabled, empty_context) = context.map_or((false, false), context_switches);
    // SAFETY: context は TSF が返した生きている文脈．GetStatus は状態を返すだけ
    let status = context.and_then(|context| unsafe { context.GetStatus() }.ok());
    // SAFETY: thread_mgr は Activate で受け取った生きているスレッドマネージャー．GetActiveFlags は旗を返すだけ
    let active_flags = thread_mgr
        .and_then(|manager| manager.cast::<ITfThreadMgrEx>().ok())
        .and_then(|manager| unsafe { manager.GetActiveFlags() }.ok());
    TargetInfo {
        window_class: foreground_window_class(),
        has_context: context.is_some(),
        keyboard_disabled,
        empty_context,
        dynamic_flags: status.as_ref().map(|status| status.dwDynamicFlags),
        static_flags: status.as_ref().map(|status| status.dwStaticFlags),
        active_flags,
        exclusive_full_screen: exclusive_full_screen(),
    }
}

/// 排他のフルスクリーン(Direct3D)で動いているか．ボーダーレスのウィンドウ・動画・プレゼンは別の状態なので含まれない．
/// 入力先を移したときにだけ読む(キーごとには読まない)．読めなければ None
fn exclusive_full_screen() -> Option<bool> {
    // SAFETY: 引数は無く，今の状態を返すだけ
    let state = unsafe { SHQueryUserNotificationState() }.ok()?;
    Some(is_exclusive_full_screen(state))
}

fn is_exclusive_full_screen(state: QUERY_USER_NOTIFICATION_STATE) -> bool {
    state == QUNS_RUNNING_D3D_FULL_SCREEN
}

/// ウィンドウのクラス名の長さの上限(WNDCLASS の決まり)
const MAXIMUM_CLASS_NAME: usize = 256;

/// 前面のウィンドウのクラス名．前面のウィンドウが無い・読めないときは None
fn foreground_window_class() -> Option<String> {
    // SAFETY: 前面のウィンドウのハンドルを返すだけ(無ければ空)
    let window = unsafe { GetForegroundWindow() };
    if window.is_invalid() {
        return None;
    }
    let mut name = [0u16; MAXIMUM_CLASS_NAME + 1];
    // SAFETY: name はこの呼び出しのあいだ生きている．書き込むのは name の長さまで
    let length = unsafe { GetClassNameW(window, &mut name) };
    let length = usize::try_from(length).ok().filter(|length| *length > 0)?;
    Some(String::from_utf16_lossy(name.get(..length)?))
}

/// compartment の値(VT_I4 のときだけ)
fn compartment_i32(compartment: &ITfCompartment) -> Option<i32> {
    // SAFETY: GetValue が返した VARIANT は，型(vt)を確かめてから読み，読んだあと VariantClear で放す
    unsafe {
        let mut value = compartment.GetValue().ok()?;
        let inner = &value.Anonymous.Anonymous;
        let number = (inner.vt == VT_I4).then(|| inner.Anonymous.lVal);
        let _ = VariantClear(&mut value);
        number
    }
}

/// compartment に COM のオブジェクトが入っているか
fn compartment_has_object(compartment: &ITfCompartment) -> bool {
    // SAFETY: GetValue が返した VARIANT は，型(vt)を確かめてから読み，読んだあと VariantClear で放す
    unsafe {
        let Ok(mut value) = compartment.GetValue() else {
            return false;
        };
        let inner = &value.Anonymous.Anonymous;
        let found = inner.vt == VT_UNKNOWN && inner.Anonymous.punkVal.is_some();
        let _ = VariantClear(&mut value);
        found
    }
}

fn register_attributes() -> Result<Vec<(Appearance, u32)>> {
    let categories: ITfCategoryMgr =
        unsafe { CoCreateInstance(&CLSID_TF_CategoryMgr, None, CLSCTX_INPROC_SERVER)? };
    display_attribute::APPEARANCES
        .into_iter()
        .map(|appearance| {
            let atom = unsafe { categories.RegisterGUID(&display_attribute::guid(appearance))? };
            Ok((appearance, atom))
        })
        .collect()
}

impl ITfKeyEventSink_Impl for TextService_Impl {
    fn OnSetFocus(&self, _fforeground: BOOL) -> Result<()> {
        Ok(())
    }

    fn OnTestKeyDown(&self, pic: Ref<ITfContext>, wparam: WPARAM, lparam: LPARAM) -> Result<BOOL> {
        guard(|| {
            self.settle_lost();
            self.settle_terminated();
            self.send_solo();
            self.restore_caps_lock();
            // OnKeyDown で受け取らないキーを，ここで受け取ると答えない(答えると，アプリにキーが届かないことがある)
            let Some(context) = key_target(&pic) else {
                return Ok(false.into());
            };
            if self.is_resent(wparam) {
                self.passed(wparam);
                return Ok(false.into());
            }
            if self.is_preserved_echo(wparam, false) {
                return Ok(true.into());
            }
            if self.presses_solo(context, wparam, lparam) {
                return Ok(true.into());
            }
            if self.holds_alt(wparam) {
                return Ok(true.into());
            }
            if self.caps_lock_input(context, wparam, lparam).is_some() {
                return Ok(true.into());
            }
            if self.holds_for_move(context, wparam) {
                return Ok(true.into());
            }
            let wanted = self.wants(wparam, lparam).is_some();
            let eaten = wanted && !self.passes_secure_field(context);
            if !eaten {
                self.passed(wparam);
            }
            Ok(eaten.into())
        })
    }

    fn OnTestKeyUp(&self, pic: Ref<ITfContext>, wparam: WPARAM, lparam: LPARAM) -> Result<BOOL> {
        guard(|| {
            if let Ok(vk) = u16::try_from(wparam.0) {
                let mut inner = self.inner.borrow_mut();
                inner.resent.released(vk);
                inner.caps_lock_echo.released(vk);
            }
            self.restore_caps_lock();
            if self.held_solo(wparam, lparam).is_some() || self.holds_alt(wparam) {
                return Ok(true.into());
            }
            // 受け取ると答えたときだけ OnKeyUp が呼ばれる．押したときに受け取ったキーなので，アプリには渡さなくてよい
            let wanted =
                key_target(&pic).is_some() && self.wanted_release(wparam, lparam).is_some();
            Ok(wanted.into())
        })
    }

    fn OnKeyDown(&self, pic: Ref<ITfContext>, wparam: WPARAM, lparam: LPARAM) -> Result<BOOL> {
        guard(|| {
            self.settle_lost();
            self.settle_terminated();
            self.send_solo();
            let Some(context) = key_target(&pic) else {
                return Ok(false.into());
            };
            if self.is_resent(wparam) {
                self.passed(wparam);
                return Ok(false.into());
            }
            // 予約したキーで受け取った打鍵が，キーのシンクにも届いた．もう送ったので，送らずに受け取る
            if self.is_preserved_echo(wparam, true) {
                return Ok(true.into());
            }
            if self.presses_solo(context, wparam, lparam) {
                return Ok(true.into());
            }
            if self.holds_alt(wparam) {
                return Ok(true.into());
            }
            if let Some(input) = self.caps_lock_input(context, wparam, lparam) {
                let vk = wparam.0 as u16;
                // OS は，TSF に渡す前に大文字のロックを反転している．割り当てたキーは，ロックをかけるために使わないので戻す
                if vk == key::VK_CAPITAL {
                    self.inner.borrow_mut().restores_caps_lock = true;
                    self.restore_caps_lock();
                }
                // 押し続けたときのくり返しでは，切り替えを何度も行わない
                let now = keyboard::now();
                let last = self.inner.borrow_mut().caps_lock_at.replace(now);
                let since_last = last.map(|last| now.wrapping_sub(last));
                if key::is_caps_lock_repeat(vk, input.is_repeat == Some(true), since_last) {
                    return Ok(true.into());
                }
                return self.send_key(context, input);
            }
            if self.holds_for_move(context, wparam) {
                self.hold_stroke(context, wparam, lparam);
                return Ok(true.into());
            }
            self.passed(wparam);
            let Some(input) = self.wants(wparam, lparam) else {
                return Ok(false.into());
            };
            let modifiers = input.modifiers.clone();
            let resendable = handover::can_resend(&input.key);
            // 返事を待っているあいだは，どのキーも受け取ると答えている(wants)．そのあとで使わないと答えても，アプリに届かないことがある
            let was_waiting = !self.inner.borrow().late.is_empty();
            self.inner.borrow_mut().stroke = Some((wparam, lparam));
            let eaten = self.send_key(context, input);
            self.inner.borrow_mut().stroke = None;
            let eaten = eaten?;
            if !eaten.as_bool() && resendable && !was_waiting && is_imm32(context) {
                return Ok(self.resend(wparam, lparam, &modifiers).into());
            }
            if !eaten.as_bool() && resendable && was_waiting {
                let stroke = Stroke {
                    wparam,
                    lparam,
                    modifiers,
                    context: context.clone(),
                };
                return Ok(self.replay(&[stroke], true).into());
            }
            Ok(eaten)
        })
    }

    fn OnKeyUp(&self, pic: Ref<ITfContext>, wparam: WPARAM, lparam: LPARAM) -> Result<BOOL> {
        guard(|| {
            if let Some(key) = self.held_solo(wparam, lparam) {
                let at = keyboard::message_time();
                let tapped = self.inner.borrow_mut().solo.release(&key, at);
                if let (true, Some(context)) = (tapped, key_target(&pic)) {
                    let _ = self.send_key(context, solo::input(key, Some(at)))?;
                }
                return Ok(true.into());
            }
            if self.holds_alt(wparam) {
                return Ok(true.into());
            }
            let Some(context) = key_target(&pic) else {
                return Ok(false.into());
            };
            let Some(input) = self.wanted_release(wparam, lparam) else {
                return Ok(false.into());
            };
            let (engine, session) = {
                let inner = self.inner.borrow();
                (inner.engine.clone(), inner.session)
            };
            self.send_edit(context, engine, session, |session, context| {
                RequestBody::KeyReleased {
                    session,
                    input,
                    context,
                }
            });
            Ok(true.into())
        })
    }

    fn OnPreservedKey(&self, pic: Ref<ITfContext>, rguid: *const GUID) -> Result<BOOL> {
        guard(|| {
            self.settle_lost();
            self.settle_terminated();
            self.send_solo();
            let Some(context) = key_target(&pic) else {
                return Ok(false.into());
            };
            if rguid.is_null() {
                return Ok(false.into());
            }
            self.inner.borrow_mut().solo.interrupt();
            // SAFETY: TSF が渡す識別子．null でないことは上で確かめた
            let guid = unsafe { *rguid };
            let found = self.inner.borrow().preserved.iter().find_map(|preserved| {
                (preserved.guid == guid).then(|| (preserved.chord.clone(), preserved.vk()))
            });
            let Some((chord, vk)) = found else {
                return Ok(false.into());
            };
            // エンジンにつながっていないときはアプリに渡す
            if self.inner.borrow().state.is_none() {
                return Ok(false.into());
            }
            let input = ipc::KeyInput {
                key: chord.key,
                modifiers: chord.modifiers,
                key_label: None,
                is_keypad: false,
                pressed_at: None,
                is_repeat: None,
                sets_mode: None,
            };
            let eaten = self.send_key(context, input)?;
            if eaten.as_bool() {
                self.inner.borrow_mut().preserved_echo = Some((vk, Instant::now()));
            }
            Ok(eaten)
        })
    }
}

impl TextService_Impl {
    /// この打鍵は，IMM32 のアプリに送り直したものか
    fn is_resent(&self, wparam: WPARAM) -> bool {
        let Ok(vk) = u16::try_from(wparam.0) else {
            return false;
        };
        let is_modifier = key::is_modifier_only(vk);
        let mut inner = self.inner.borrow_mut();
        if let Some(mark) = keyboard::replay_mark() {
            // 番号で見分けられたので，仮想キーでの覚えは要らない(利用者が続けて打つ同じキーと取り違えないように)
            inner.resent.clear();
            return inner.passing_mark == Some(mark);
        }
        if inner.moving.reads_marks() && inner.moving.is_replaying(Instant::now()) {
            return false;
        }
        inner.resent.matches(vk, is_modifier, Instant::now())
    }

    /// 受け取ると答えたのにエンジンが使わなかった打鍵を，IMM32 のアプリに送り直す(handover)．送れたら true．
    /// 確定の文字列は，今の打鍵の処理が終わるときにアプリに届き，送り直した打鍵はそのあとに届く
    fn resend(&self, wparam: WPARAM, lparam: LPARAM, modifiers: &ipc::Modifiers) -> bool {
        let Ok(vk) = u16::try_from(wparam.0) else {
            return false;
        };
        self.inner.borrow_mut().resent.record(vk, Instant::now());
        let sent = keyboard::resend(wparam, lparam, modifiers);
        if !sent {
            self.inner.borrow_mut().resent.clear();
        }
        sent
    }

    /// キーをエンジンに送り，返事を反映する．受け取った(アプリに渡さない)なら true
    fn send_key(&self, context: &ITfContext, input: ipc::KeyInput) -> Result<BOOL> {
        {
            // コマンドの候補を確定すると，エンジンがアプリやページを開く．エンジンは裏のプロセスでウィンドウを前に出せないので，
            // 前にいる入力先のアプリから，つないでいるエンジンにだけ前に出ることを許す(許さないと開いたアプリが後ろに出る)
            if input.key == Key::Enter {
                self.allow_engine_foreground();
            }
            // 前のキーの返事が遅れていたら，少し待って送った順に反映してから，このキーを送る
            let recovered = self.apply_late(RESPONSE_TIMEOUT);
            if let Some(committed) = recovered {
                // 待っているあいだに接続が切れて，出ていた文字を確定し，返事の無いキーを溜めた．このキーは，そのあとに続ける．
                // 続くものが無い Space と Enter は，その確定に使ったものとして受け取る(survive_engine_loss と同じ)
                let ends = matches!(input.key, Key::Space | Key::Enter);
                if committed && ends && self.inner.borrow().hold.is_empty() {
                    return Ok(true.into());
                }
                return Ok(match self.waits_for_engine(input) {
                    Some(input) => self.hold_key(context, input),
                    None => false,
                }
                .into());
            }
            self.begin_ui_element();
            let field = self.field_context(context);
            if field.is_secure && !self.is_busy(context) {
                return Ok(false.into());
            }
            let timeout = if matches!(input.key, Key::Space | Key::Henkan) {
                CONVERSION_TIMEOUT
            } else {
                RESPONSE_TIMEOUT
            };
            let (engine, session) = {
                let inner = self.inner.borrow();
                (inner.engine.clone(), inner.session)
            };
            let (Some(engine), Some(session)) = (engine, session) else {
                // エンジンを待つあいだに溜めるキー(wants が選んだもの)．Alt の単独押しなどは溜めない
                let holds = self
                    .inner
                    .borrow()
                    .hold
                    .decide(&input, self.expected_mode())
                    == Waiting::Hold;
                return Ok((holds && self.hold_key(context, input)).into());
            };
            let pending = engine.send(RequestBody::Key {
                session,
                input: input.clone(),
                context: field,
            });
            if !self.inner.borrow().late.is_empty() {
                // 前のキーの返事がまだ届いていない．このキーの返事を先に反映すると順が入れ替わるので，前の返事のあとに反映する
                self.defer(pending, Some(input), Some(context));
                return Ok(true.into());
            }
            match pending.outcome(timeout) {
                // エンジンが落ちたか，起動し直していて，このセッションを知らない
                Outcome::Unavailable
                | Outcome::Reply(ResponseBody::Error {
                    code: ErrorCode::UnknownSession,
                }) => {
                    self.forget_session();
                    Ok(self.survive_engine_loss(context, input).into())
                }
                Outcome::Reply(body) => {
                    // 確定してから渡す文字(英字入力の空白など)は，IMM32 のアプリでは確定の文字列に含める
                    let body = if handover::can_join_commit(&body, &input) && is_imm32(context) {
                        handover::join_commit(body, &input)
                    } else {
                        body
                    };
                    Ok(self.apply_response(context, body).into())
                }
                Outcome::TimedOut => {
                    self.defer(pending, Some(input), Some(context));
                    Ok(true.into())
                }
            }
        }
    }

    /// フックに届いたキー．割り当てた Alt だけの押し・離しなら true(アプリに渡さない)．アプリがメッセージを取り出している途中なので，
    /// エンジンの返事を待つことと，入力欄を読むことはしない
    fn filters_key(&self, wparam: WPARAM, lparam: LPARAM) -> bool {
        let released = (lparam.0 >> 31) & 1 != 0;
        let key = solo::alt_key(wparam.0 as u16, keyboard::is_extended(lparam));
        let takes = !released && key.as_ref().is_some_and(|key| self.takes_alt(key));
        let filtered =
            self.inner
                .borrow_mut()
                .solo
                .filter(key.clone(), released, takes, keyboard::now());
        if let (Filtered::Tapped, Some(key)) = (filtered, key) {
            self.inner.borrow_mut().solo_tapped = Some((key, keyboard::now()));
            timer::defer(Deferred::Solo, on_solo);
        }
        filtered != Filtered::Pass
    }

    /// いま押した Alt を，割り当てのキーとして受け取るか．Shift か Ctrl を先に押しているとき(AltGr も)・パスワードの欄・
    /// 文字を入れられない所(IME を切った文脈やボタン)では，アプリに渡す．「IME を使わない」のアプリでは，エンジンが割り当てを知らせない
    fn takes_alt(&self, key: &Key) -> bool {
        let wanted = {
            let inner = self.inner.borrow();
            filter::wants_solo(inner.state.as_ref(), key)
                && inner.privacy != Some(Privacy::Secure)
                && !inner.refusal.passes_keys()
        };
        wanted
            && !keyboard::shift_or_control_pressed()
            && self
                .focused_context()
                .is_some_and(|(context, ..)| context_switches(&context) == (false, false))
    }

    /// フックが見分けた，単独で押した Alt をエンジンに送る．次のキーが先に届いたら，そのキーより先に送る(モードの切り替えの順を保つ)
    fn send_solo(&self) {
        let tapped = self.inner.borrow_mut().solo_tapped.take();
        if let (Some((key, at)), Some((context, ..))) = (tapped, self.focused_context()) {
            let _ = self.send_key(&context, solo::input(key, Some(at)));
        }
    }

    /// 入力位置がパスワードなどの秘密の欄で，キーをエンジンに送らずにアプリに渡すか．
    /// 組み立て中などで渡せないとき(is_busy)は送る．エンジンは秘密の欄と知って組み立てを終え，キーを渡すと答える
    fn passes_secure_field(&self, context: &ITfContext) -> bool {
        if self.is_busy(context) {
            return false;
        }
        let client_id = self.inner.borrow().client_id;
        let privacy = read_field(context, client_id, 0, false).privacy;
        self.inner.borrow_mut().privacy = Some(privacy);
        privacy == Privacy::Secure
    }

    /// この欄で組み立て中か，この欄に打ったキーの返事を待っているか．前の欄の返事を待っているだけなら false
    /// (パスワードの欄に移ったあとのキーを，前の欄の続きとしてエンジンに送らないように)
    fn is_busy(&self, context: &ITfContext) -> bool {
        let inner = self.inner.borrow();
        if inner.late.is_empty() {
            return inner.state.as_ref().is_some_and(|state| state.is_composing);
        }
        inner
            .late
            .iter()
            .any(|late| late.key.is_some() && same_context(late.target.as_ref(), Some(context)))
    }

    /// 注目のある文脈(組み立て中の文字が別の欄に残っていても，今の入力先)
    fn context_in_focus(&self) -> Option<ITfContext> {
        let manager = self.inner.borrow().thread_mgr.clone()?;
        unsafe { manager.GetFocus().and_then(|focus| focus.GetTop()) }.ok()
    }

    /// 組み立てを始めるかもしれないキーを送る前に，候補のウィンドウを出してよいかをアプリに尋ねる(組み立てにつき 1 回)．
    /// アプリの処理が中で動くので，inner を借りたまま呼ばない
    fn begin_ui_element(&self) {
        let thread_mgr = {
            let inner = self.inner.borrow();
            if inner.ui_element.is_some() {
                return;
            }
            inner.thread_mgr.clone()
        };
        let element = thread_mgr.as_ref().and_then(UiElement::begin);
        self.inner.borrow_mut().ui_element = element;
    }

    /// 候補をアプリに描いてもらっているなら，今の候補を渡す．組み立てが終わっていたら，アプリに終わりを知らせる
    fn update_ui_element(&self, state: &SessionState) {
        let Some(element) = self.inner.borrow_mut().ui_element.take() else {
            return;
        };
        if element.app_draws() {
            element.update(state.candidates.as_ref());
        }
        if state.is_composing {
            self.inner.borrow_mut().ui_element = Some(element);
        } else {
            element.end();
        }
    }

    /// エンジンの返した状態を覚え，Alt の付いたキーを予約し直す．入力していないときは表のキー，
    /// 組み立て中はそれに Alt+英字・数字・記号・矢印を足す(filter::composing_chords)
    fn set_state(&self, state: SessionState) {
        self.update_ui_element(&state);
        let (thread_mgr, client_id, chords) = {
            let mut inner = self.inner.borrow_mut();
            if let Some(idle) = filter::preserved_chords(&state) {
                inner.idle_chords = idle;
            }
            let chords = filter::chords_while(state.is_composing, &inner.idle_chords);
            let hooks = filter::wants_solo(Some(&state), &Key::LeftAlt)
                || filter::wants_solo(Some(&state), &Key::RightAlt);
            if hooks && inner.hook.is_none() {
                inner.hook = Some(KeyboardHook::install());
            } else if !hooks {
                inner.hook = None;
            }
            inner.state = Some(state);
            (inner.thread_mgr.clone(), inner.client_id, chords)
        };
        let Some(thread_mgr) = thread_mgr else {
            return;
        };
        let Ok(keystrokes) = thread_mgr.cast::<ITfKeystrokeMgr>() else {
            return;
        };
        let mut current = std::mem::take(&mut self.inner.borrow_mut().preserved);
        preserved::replace(&keystrokes, client_id, &mut current, &chords);
        self.inner.borrow_mut().preserved = current;
    }

    /// 組み立て中(入力中・変換中)の Alt だけの打鍵か．アプリ(メモ帳・RichEdit など)は Alt の押下で組み立てを終え，
    /// 離上でメニューに入るので，組み立て中は押下も離上も受け取ってアプリに渡さない(Alt+→ などを変換の操作として使えるように)．
    /// 組み立てが終わっていれば渡し，Alt でアプリのメニューに入れる
    fn holds_alt(&self, wparam: WPARAM) -> bool {
        key::is_alt(wparam.0 as u16)
            && self
                .inner
                .borrow()
                .state
                .as_ref()
                .is_some_and(|state| state.is_composing)
    }

    /// 切り替えなどのキーに割り当てた Alt を押したか．単独で押したのかは離したときに決まるので，押したことを覚えて，アプリに渡さずに待つ
    /// (ふつうはフックが先に取り除くので，ここに来るのはフックを付けられないときだけ．Alt と組み合わせたキーは，OS が Alt を押していると伝えるので，アプリで使える)．
    /// ほかのキーを押したら，単独ではなくなる．同じ打鍵で OnTestKeyDown と OnKeyDown の 2 回呼ばれる
    fn presses_solo(&self, context: &ITfContext, wparam: WPARAM, lparam: LPARAM) -> bool {
        let key = solo::alt_key(wparam.0 as u16, keyboard::is_extended(lparam));
        let wanted = key
            .filter(|key| filter::wants_solo(self.inner.borrow().state.as_ref(), key))
            .filter(|_| !self.passes_secure_field(context));
        let mut inner = self.inner.borrow_mut();
        let Some(key) = wanted else {
            inner.solo.interrupt();
            return false;
        };
        inner.solo.press(key, keyboard::message_time());
        // Shift か Ctrl を先に押していれば組み合わせ(AltGr も，OS が Ctrl と右の Alt を一緒に押したことにする)
        if keyboard::shift_or_control_pressed() {
            inner.solo.interrupt();
        }
        true
    }

    /// CapsLock を切り替えなどのキーに割り当てていて，いま押したのがそのキーなら，エンジンに送る打鍵(R-09)．
    /// Shift などと一緒に押したとき(大文字のロックをかける)・割り当てていないとき・パスワードの欄・ロックを戻すために送った打鍵は None
    fn caps_lock_input(
        &self,
        context: &ITfContext,
        wparam: WPARAM,
        lparam: LPARAM,
    ) -> Option<ipc::KeyInput> {
        let vk = u16::try_from(wparam.0).ok()?;
        let assigned = filter::wants_solo(self.inner.borrow().state.as_ref(), &Key::CapsLock);
        let scan = ((lparam.0 >> 16) & 0xff) as u16;
        if !key::is_caps_lock(vk, scan, assigned)
            || (vk == key::VK_CAPITAL && self.is_caps_lock_echo())
        {
            return None;
        }
        let raw = keyboard::read(wparam, lparam)?;
        let mut input = key::translate(&raw)?;
        input.key = Key::CapsLock;
        let takes = filter::takes_caps_lock(self.inner.borrow().state.as_ref(), &input);
        (takes && !self.passes_secure_field(context)).then_some(input)
    }

    /// 割り当てた CapsLock を押したあとに，OS が反転した大文字のロックを戻す．
    /// ロックがかかったときだけ戻す(かかっていたロックを外したのなら，そのまま)．キーを押しているあいだは反転できないので，
    /// 離すまで待つ(押したとき・どれかのキーを押したとき・離したときに呼ぶ)
    fn restore_caps_lock(&self) {
        if !self.inner.borrow().restores_caps_lock || keyboard::caps_lock_pressed() {
            return;
        }
        self.inner.borrow_mut().restores_caps_lock = false;
        if keyboard::caps_lock_on() {
            self.inner
                .borrow_mut()
                .caps_lock_echo
                .record(key::VK_CAPITAL, Instant::now());
            keyboard::toggle_caps_lock();
        }
    }

    /// この打鍵は，大文字のロックを戻すために送ったものか
    fn is_caps_lock_echo(&self) -> bool {
        self.inner
            .borrow_mut()
            .caps_lock_echo
            .matches(key::VK_CAPITAL, false, Instant::now())
    }

    /// 押したことを受け取った Alt か
    fn held_solo(&self, wparam: WPARAM, lparam: LPARAM) -> Option<Key> {
        let key = solo::alt_key(wparam.0 as u16, keyboard::is_extended(lparam))?;
        self.inner.borrow().solo.holds(&key).then_some(key)
    }

    /// 離したことをエンジンに知らせるキー(親指シフト入力で，決まっていない打鍵があるあいだだけ)．
    /// 返事が遅れているあいだは，状態が古く，送っても順が変わるので知らせない(判定時間が過ぎたときに決まる)
    fn wanted_release(&self, wparam: WPARAM, lparam: LPARAM) -> Option<ipc::KeyInput> {
        {
            let inner = self.inner.borrow();
            if !inner.late.is_empty() || !filter::wants_release(inner.state.as_ref()) {
                return None;
            }
        }
        let raw: RawKey = keyboard::read(wparam, lparam)?;
        if key::is_modifier_only(raw.vk) {
            return None;
        }
        key::translate(&raw)
    }

    /// この打鍵は，予約したキーでもう受け取ったものか(take なら覚えを消す)
    fn is_preserved_echo(&self, wparam: WPARAM, take: bool) -> bool {
        let mut inner = self.inner.borrow_mut();
        let Some((vk, at)) = inner.preserved_echo else {
            return false;
        };
        if at.elapsed() > PRESERVED_ECHO_WINDOW {
            inner.preserved_echo = None;
            return false;
        }
        let echo = wparam.0 == usize::from(vk);
        if echo && take {
            inner.preserved_echo = None;
        }
        echo
    }

    fn wants(&self, wparam: WPARAM, lparam: LPARAM) -> Option<ipc::KeyInput> {
        let layout = self
            .inner
            .borrow()
            .state
            .as_ref()
            .and_then(|state| state.keyboard_layout.clone());
        // CapsLock を切り替えのキーに割り当てているときは，大文字のロックが残っていても，打つ文字に影響させない
        let ignore_caps_lock =
            filter::wants_solo(self.inner.borrow().state.as_ref(), &Key::CapsLock);
        let raw: RawKey =
            keyboard::read_with(wparam, lparam, ignore_caps_lock)?.with_layout(layout.as_deref());
        if key::is_modifier_only(raw.vk) {
            return None;
        }
        let input = key::translate(&raw)?;
        if self.inner.borrow().state.is_none() {
            return self.waits_for_engine(input);
        }
        // 溜めたキーをまだ送り終えていなければ，このキーより先に送る
        self.send_held();
        if self
            .inner
            .borrow_mut()
            .hold
            .continues_passing(&input, Instant::now())
        {
            return None;
        }
        // 入力先が組み立てを断ったら，注目が動くまでキーをアプリに渡す(エンジンだけが組み立て中になり，
        // 何も出ないままキーを受け取り続けないように)．エンジンにやめさせるのは，ここでは通信しないので時計に任せる
        let refusal = self.inner.borrow().refusal;
        if refusal.passes_keys() {
            if refusal.is_pending() && self.inner.borrow().timer == 0 {
                self.schedule_timer(Some(0));
            }
            return None;
        }
        // 返事が遅れているあいだは，入力の状態(組み立て中か)が古いので，キーをすべてエンジンに送って順を保つ
        // (古い状態で決めると，組み立て中の Enter をアプリに渡してしまう)
        let late = !self.inner.borrow().late.is_empty();
        if !late && filter::returns_to_direct(self.inner.borrow().state.as_ref(), &input) {
            // キーはアプリに渡す．モードを変えるのは，キーを渡し終えてから時計で行う(ここではエンジンと通信しない)
            self.inner.borrow_mut().returns_to_direct = true;
            self.schedule_timer(Some(0));
            return None;
        }
        (late || filter::consumes(self.inner.borrow().state.as_ref(), &input)).then_some(input)
    }

    /// エンジンにつながる前に分かる，この欄の入力モード．前につながっていたときのモードか，OS の入力モード(OPENCLOSE)から決める．
    /// 新しい窓ではどちらも無いことがある
    fn expected_mode(&self) -> Expected {
        let known = {
            let inner = self.inner.borrow();
            if inner.refuses_mode || inner.refusal.passes_keys() {
                return Expected::Direct;
            }
            inner.kept_mode
        };
        match known.or_else(|| self.compartment_mode()) {
            Some(InputMode::Japanese) => Expected::Japanese,
            Some(InputMode::Direct) => Expected::Direct,
            None => Expected::Unknown,
        }
    }

    /// エンジンにつながっていないときのキー．溜めるなら Some．つなぎ直すのは時計に任せる(ここでは通信しない)
    fn waits_for_engine(&self, input: ipc::KeyInput) -> Option<ipc::KeyInput> {
        if self.inner.borrow().timer == 0 {
            self.schedule_timer(Some(0));
        }
        let expected = self.expected_mode();
        let waiting = self.inner.borrow().hold.decide(&input, expected);
        match waiting {
            Waiting::Hold => Some(input),
            Waiting::Release => {
                self.release_held();
                None
            }
            Waiting::Pass => {
                let mut inner = self.inner.borrow_mut();
                inner.hold.passed(&input, Instant::now());
                None
            }
        }
    }

    /// キーを溜め，打ったままの文字を組み立て中の文字として見せる．入力先が組み立てを断ったら，溜めずに false
    fn hold_key(&self, context: &ITfContext, input: ipc::KeyInput) -> bool {
        let expected = self.expected_mode();
        self.inner
            .borrow_mut()
            .hold
            .push(input, expected, Instant::now());
        self.show_held(context);
        if self.abandon_refused() {
            self.inner.borrow_mut().hold.reset();
            return false;
        }
        self.schedule_timer(Some(HOLD_POLL_MILLISECONDS));
        true
    }

    fn show_held(&self, context: &ITfContext) {
        let text = self.inner.borrow().hold.shown();
        let segments = if text.is_empty() {
            vec![]
        } else {
            vec![TextSegment {
                text,
                style: TextStyle::Reading,
                mark: None,
            }]
        };
        let operation = EditOperation::SetComposition {
            segments,
            caret: None,
            panel_anchor: None,
            replaced_length: None,
        };
        self.apply_operations(context, vec![operation], true);
    }

    /// 溜めたキーを，打ったままの文字で確定する(キーをアプリに渡す前なので，同期で書く)
    fn release_held(&self) {
        if self.inner.borrow().hold.is_empty() {
            return;
        }
        let context = self.focused_context().map(|(context, ..)| context);
        self.commit_held(context.as_ref());
    }

    /// 溜めたキーを忘れ，打ったままの文字を context に入れる．画面に出すのが遅れていても失わないよう，溜めたキーから文字を作る
    fn commit_held(&self, context: Option<&ITfContext>) {
        let text = {
            let mut inner = self.inner.borrow_mut();
            let text = inner.hold.shown();
            inner.hold.clear();
            text
        };
        if let Some(context) = context.filter(|_| !text.is_empty()) {
            self.apply_operations(context, vec![EditOperation::Commit { text }], false);
        }
    }

    /// 入力先が動く．溜めたキーは，組み立て中の文字を出した文書に，打ったままの文字で確定する
    fn leave_held(&self) {
        let context = {
            let inner = self.inner.borrow();
            let composition = inner
                .composition
                .as_ref()
                .filter(|_| !inner.hold.is_empty());
            composition.and_then(|current| unsafe {
                current.GetRange().and_then(|range| range.GetContext()).ok()
            })
        };
        self.commit_held(context.as_ref());
        self.inner.borrow_mut().hold.reset();
    }

    /// 画面に出ている組み立て中の文字を，そのまま確定する．出ていなければ何もしない
    fn commit_shown(&self, context: &ITfContext) -> bool {
        let text = {
            let mut inner = self.inner.borrow_mut();
            if inner.composition.is_none() {
                return false;
            }
            std::mem::take(&mut inner.shown)
        };
        self.apply_operations(context, vec![EditOperation::Commit { text }], false);
        true
    }

    /// エンジンが落ちていたときのキー．組み立て中の文字は見えているとおりに確定し，このキーは，日本語入力なら溜める
    /// (起動し直したエンジンに送る)．Space と Enter は，その確定に使ったものとして受け取る
    fn survive_engine_loss(&self, context: &ITfContext, input: ipc::KeyInput) -> bool {
        // 見せているのが溜めたキーなら，このキーと残りがその文字なので，また溜める
        let committed = !self.inner.borrow().shows_held && self.commit_shown(context);
        let ends = matches!(input.key, Key::Space | Key::Enter);
        match self.waits_for_engine(input) {
            Some(input) => self.hold_key(context, input),
            None => committed && ends,
        }
    }

    /// まだつながっていないとき，溜めているあいだ(か，エンジンが答え始めるのを待っているあいだ)は見に来続ける．待つ時間を過ぎたら，
    /// 溜めた分を打ったままの文字で確定する
    fn keep_holding(&self) {
        let (is_waiting, is_expired) = {
            let inner = self.inner.borrow();
            let waiting =
                inner.session.is_none() && (!inner.hold.is_empty() || inner.opening.is_some());
            (waiting, inner.hold.is_expired(Instant::now()))
        };
        if !is_waiting {
            return;
        }
        if is_expired {
            self.release_held();
            self.inner.borrow_mut().hold.give_up(Instant::now());
        }
        self.schedule_timer(Some(HOLD_POLL_MILLISECONDS));
    }

    /// つながったので，溜めたキーを打った順にエンジンに送る．英数入力だったら，打ったままの文字で確定する
    fn send_held(&self) {
        let keys = {
            let mut inner = self.inner.borrow_mut();
            inner.is_retrying = std::mem::take(&mut inner.holds_retry);
            inner.hold.connected()
        };
        self.send_keys(keys);
        self.inner.borrow_mut().is_retrying = false;
    }

    fn send_keys(&self, keys: Vec<ipc::KeyInput>) {
        let Some((context, ..)) = self.focused_context().filter(|_| !keys.is_empty()) else {
            return;
        };
        let japanese =
            self.inner.borrow().state.as_ref().is_some_and(|state| {
                filter::switches_mode(state) && state.mode == InputMode::Japanese
            });
        if !japanese {
            self.commit_shown(&context);
            return;
        }
        let mut rest = keys.into_iter();
        while let Some(input) = rest.next() {
            let typed = handover::typed_text(&input).map(str::to_string);
            let is_enter = input.key == Key::Enter;
            let modifiers = input.modifiers.clone();
            let handled = self
                .send_key(&context, input)
                .is_ok_and(|eaten| eaten.as_bool());
            if handled {
                continue;
            }
            if let Some(text) = typed {
                // エンジンが使わなかった文字(英字入力の空白など)は，アプリに渡す代わりに，ここで入れる
                self.apply_operations(&context, vec![EditOperation::Commit { text }], true);
            } else if is_enter {
                // エンジンが使わなかった Enter(英字入力の改行)は，アプリに送り直す．アプリが処理してから，残りを送る
                let rest: Vec<ipc::KeyInput> = rest.collect();
                let remains = !rest.is_empty();
                {
                    let mut inner = self.inner.borrow_mut();
                    inner.holds_retry = inner.is_retrying && remains;
                    inner.hold.resume_later(rest);
                }
                self.resend(ENTER, ENTER_STROKE, &modifiers);
                if remains {
                    self.schedule_timer(Some(RESUME_MILLISECONDS));
                }
                return;
            }
        }
    }

    /// 間に合わなかった返事を，あとで反映するために残す．key は，キーの要求ならそのキー
    /// target は，要求を送ったときの入力欄
    fn defer(&self, pending: Pending, key: Option<ipc::KeyInput>, target: Option<&ITfContext>) {
        {
            let mut inner = self.inner.borrow_mut();
            let is_retry = inner.is_retrying;
            let stroke = inner.stroke.filter(|_| key.is_some());
            // 文字のほかのキーは，エンジンが使わなければアプリに渡す．返事が届くまで，あとのキーを溜める
            let passes = key
                .as_ref()
                .filter(|key| handover::typed_text(key).is_none());
            let moves = match (passes, stroke, target) {
                (Some(key), Some((wparam, lparam)), Some(target)) => {
                    inner.moving.wait(Instant::now());
                    inner.moving_from = Some(Stroke {
                        wparam,
                        lparam,
                        modifiers: key.modifiers.clone(),
                        context: target.clone(),
                    });
                    true
                }
                _ => false,
            };
            let resends = passes.is_some_and(|key| handover::can_resend(&key.key));
            inner.late.push_back(Late {
                pending,
                target: target.cloned(),
                key,
                stroke,
                moves,
                resends,
                is_retry,
            });
            if inner.liveness.is_none() {
                inner.liveness = Some(Liveness::new(connect(), Instant::now()));
            }
        }
        self.schedule_timer(Some(RESPONSE_TIMEOUT.as_millis() as u32));
    }

    /// 前のキーの返事か，打ち直した打鍵を待っているので，この打鍵を溜めるか．待っているあいだに移った先の欄のキーは溜めない
    fn holds_for_move(&self, context: &ITfContext, wparam: WPARAM) -> bool {
        self.settle_moving();
        let key = arrival(wparam);
        let inner = self.inner.borrow();
        let is_elsewhere = inner
            .moving_from
            .as_ref()
            .is_some_and(|from| !same_context(Some(&from.context), Some(context)));
        !key::is_modifier_only(key.vk) && !is_elsewhere && inner.moving.holds(key, Instant::now())
    }

    fn hold_stroke(&self, context: &ITfContext, wparam: WPARAM, lparam: LPARAM) {
        let stroke = Stroke {
            wparam,
            lparam,
            modifiers: keyboard::pressed_modifiers(),
            context: context.clone(),
        };
        self.inner.borrow_mut().moving.hold(arrival(wparam), stroke);
        self.follow_moving();
        self.await_moving();
    }

    /// 打ち直した分より先に届いた打鍵を，その後ろに並ぶように，すぐ打ち直す
    fn follow_moving(&self) {
        if !receives_keys() {
            // ほかのアプリへ移っている．残った分は，待つ時間が過ぎたら release_moving が捨てる
            return;
        }
        let strokes = {
            let mut inner = self.inner.borrow_mut();
            let modifiers = inner.moving.strokes().map(|stroke| &stroke.modifiers);
            if !inner.moving.can_follow() || !keyboard::can_replay(modifiers) {
                return;
            }
            inner.moving.follow()
        };
        self.deliver(&strokes, false);
    }

    /// 打鍵をふつうに扱った
    fn passed(&self, wparam: WPARAM) {
        self.inner.borrow_mut().moving.passed(arrival(wparam));
        self.follow_moving();
        self.await_moving();
    }

    /// 溜めた打鍵があるか，打ち直した分を待っているあいだ，時計で見に来続ける
    fn await_moving(&self) {
        let waits = {
            let inner = self.inner.borrow();
            inner.timer == 0 && inner.moving.is_active(Instant::now())
        };
        if waits {
            self.schedule_timer(Some(MOVING_POLL_MILLISECONDS));
        }
    }

    /// 今，溜めた打鍵(from があれば，それも)を打ち直せるか
    fn can_replay(&self) -> bool {
        let inner = self.inner.borrow();
        let strokes = inner.moving_from.iter().chain(inner.moving.strokes());
        !inner.moving.is_replaying(Instant::now())
            && keyboard::can_replay(strokes.map(|stroke| &stroke.modifiers))
    }

    /// 待っていた返事が，届かずに捨てられていたら(アプリが欄を空にしたなど)，待つのをやめる
    fn settle_moving(&self) {
        let is_lost = {
            let inner = self.inner.borrow();
            inner.moving.is_waiting() && !inner.late.iter().any(|late| late.moves)
        };
        if is_lost && self.can_replay() {
            self.release_moving(false);
        }
    }

    /// 待っていた返事が届いた(か，つなぎ直した)．使われなかったキー(sends_first)と，そのあとに打ったキーを，打った順にアプリへ打ち直す．
    ///
    /// 待っているあいだに利用者がほかの欄かほかのアプリへ移っていたら，打ち直すと移った先に入る．Tab より前に打った字は，元の欄に
    /// 打ったまま入れて残す．Tab のあとの字は，どの欄に打つつもりだったか分からず(パスワードかもしれない)，見える欄に残さないよう捨てる
    fn release_moving(&self, sends_first: bool) {
        let (from, mut strokes) = {
            let mut inner = self.inner.borrow_mut();
            (inner.moving_from.take(), inner.moving.release())
        };
        if let Some(from) = from {
            let is_here = same_context(Some(&from.context), self.context_in_focus().as_ref());
            if !is_here || !receives_keys() {
                if from.wparam.0 as u16 != key::VK_TAB {
                    self.type_strokes(&strokes);
                }
                return;
            }
            if sends_first {
                strokes.insert(0, from);
            }
        } else if !receives_keys() {
            // 打ち直した分を待つあいだに，ほかのアプリへ移った．Tab のあとの字かもしれないので捨てる
            return;
        }
        if !keyboard::can_replay(strokes.iter().map(|stroke| &stroke.modifiers)) {
            // 待てないとき(つなぎ直すときなど)に，利用者がほかの修飾キーを押している．打ち直すと別のショートカットになる
            self.type_strokes(&strokes);
            return;
        }
        self.deliver(&strokes, sends_first);
    }

    /// 打ち直す．打ち直せなければ，打ったままの文字を欄に入れて残す
    fn deliver(&self, strokes: &[Stroke], passes_first: bool) {
        if !self.replay(strokes, passes_first) {
            self.type_strokes(strokes);
        }
    }

    /// 溜めた打鍵のうち，Tab より前の文字を，打ったまま元の欄に入れる
    fn type_strokes(&self, strokes: &[Stroke]) {
        let Some(context) = strokes.first().map(|stroke| stroke.context.clone()) else {
            return;
        };
        let text: String = strokes
            .iter()
            .take_while(|stroke| stroke.wparam.0 as u16 != key::VK_TAB)
            .filter(|stroke| !stroke.modifiers.control && !stroke.modifiers.alt)
            .filter_map(|stroke| keyboard::typed(stroke.wparam, stroke.lparam, &stroke.modifiers))
            .collect();
        if !text.is_empty() {
            self.apply_operations(&context, vec![EditOperation::Commit { text }], true);
        }
    }

    /// 打鍵を打ち直す．passes_first なら，1 つ目はエンジンが使わなかったものなので，エンジンに送らずにアプリに渡す．
    /// 打ち直せなければ(権限の低いアプリの中など) false
    fn replay(&self, strokes: &[Stroke], passes_first: bool) -> bool {
        let Some(first) = strokes.first() else {
            return true;
        };
        let marks = {
            let mut inner = self.inner.borrow_mut();
            let now = Instant::now();
            if passes_first {
                inner.resent.record(first.wparam.0 as u16, now);
            }
            let keys = strokes.iter().map(|stroke| stroke.wparam.0 as u16);
            let marks = inner.moving.replayed(keys, now);
            if passes_first {
                inner.passing_mark = marks.first().copied();
            }
            marks
        };
        let strokes: Vec<_> = strokes
            .iter()
            .zip(marks)
            .map(|(stroke, mark)| (stroke.wparam, stroke.lparam, stroke.modifiers.clone(), mark))
            .collect();
        let sent = keyboard::replay(&strokes);
        if !sent {
            let mut inner = self.inner.borrow_mut();
            inner.resent.clear();
            inner.moving.forget_sent();
        }
        self.await_moving();
        sent
    }

    /// 時計で，溜めた打鍵を見る．待つ上限を超えたら，つなぎ直すときと同じ形で，打った字を失わずに待つのをやめる
    fn check_moving(&self) {
        self.settle_moving();
        let now = Instant::now();
        let (is_over, is_ready) = {
            let inner = self.inner.borrow();
            let is_over = inner.moving.is_waiting() && inner.moving.is_over_limit(now);
            (is_over, inner.moving.is_ready(now))
        };
        if is_over {
            self.recover();
        } else if is_ready && self.can_replay() {
            self.release_moving(false);
        } else {
            self.follow_moving();
        }
        self.await_moving();
    }

    /// 返事を待っている要求があれば，時計で受け取りに行く
    fn await_late(&self) {
        if !self.inner.borrow().late.is_empty() {
            self.schedule_timer(Some(RESPONSE_TIMEOUT.as_millis() as u32));
        }
    }

    /// エンジンとの接続が切れたか，エンジンが止まっている．つなぎ直し，打った文字は失わない:
    /// 出ている組み立て中の文字はそのまま確定し，返事の無いキーは新しい接続に送り直す．今の入力先で文字を確定したら true
    fn recover(&self) -> bool {
        let focused = self.context_in_focus();
        let late: Vec<_> = {
            let mut inner = self.inner.borrow_mut();
            inner.liveness = None;
            inner.engine = connect().map(Rc::new);
            std::mem::take(&mut inner.late).into()
        };
        // 打ったあとにほかの欄へ移っていたら，送り直しても元の欄では組み立てられない
        let composing = self.focused_context().map(|(context, ..)| context);
        let moved = !same_context(composing.as_ref(), focused.as_ref())
            || late.iter().any(|late| {
                late.key.is_some() && !same_context(late.target.as_ref(), focused.as_ref())
            });
        let waits_for_tab = {
            let inner = self.inner.borrow();
            let from = inner.moving_from.as_ref();
            from.is_some_and(|from| from.wparam.0 as u16 == key::VK_TAB)
        };
        if moved || waits_for_tab {
            self.type_unanswered(late);
            self.forget_session();
            self.release_moving(waits_for_tab);
            return false;
        }
        // 見せているのが溜めたキーなら，返事の無いキーと同じものなので，確定せずに送り直す(二重に入れない)
        let committed = !self.inner.borrow().shows_held
            && focused
                .as_ref()
                .is_some_and(|context| self.commit_shown(context));
        self.forget_session();
        let Some(context) = focused else {
            return false;
        };
        match crate::late::unanswered(late, committed) {
            Unanswered::Send(keys) if keys.is_empty() => {}
            Unanswered::Send(keys) => {
                {
                    let mut inner = self.inner.borrow_mut();
                    inner.holds_retry = true;
                    for key in keys {
                        inner.hold.push(key, Expected::Japanese, Instant::now());
                    }
                }
                self.show_held(&context);
            }
            Unanswered::Type(text) if text.is_empty() => {}
            Unanswered::Type(text) => {
                self.apply_operations(&context, vec![EditOperation::Commit { text }], false);
                self.release_moving(false);
                self.schedule_timer(Some(HOLD_POLL_MILLISECONDS));
                return true;
            }
        }
        // あとに打ったキーは，送り直すキーに続けて溜まる(waits_for_engine)
        self.release_moving(false);
        self.schedule_timer(Some(HOLD_POLL_MILLISECONDS));
        committed
    }

    /// 出ている組み立て中の文字と，返事の無いキーの打ったままの文字を，打った欄に入れる
    fn type_unanswered(&self, late: Vec<Late<Pending, ITfContext, (WPARAM, LPARAM)>>) {
        // 見せているのが溜めたキーなら，下で入れる文字と同じもの
        let shows_held = self.inner.borrow().shows_held;
        if let Some((context, ..)) = self.focused_context().filter(|_| !shows_held) {
            self.commit_shown(&context);
        }
        let mut typed: Vec<(ITfContext, Vec<ipc::KeyInput>)> = Vec::new();
        for late in late {
            let (Some(target), Some(key)) = (late.target, late.key) else {
                continue;
            };
            match typed.last_mut() {
                Some((last, keys)) if same_context(Some(last), Some(&target)) => keys.push(key),
                _ => typed.push((target, vec![key])),
            }
        }
        for (target, keys) in typed {
            let text = crate::hold::typed(&keys);
            if !text.is_empty() {
                self.apply_operations(&target, vec![EditOperation::Commit { text }], false);
            }
        }
    }

    /// 使えなくなったセッションを忘れる．出ている組み立て中の文字は，次の組み立てで置き換えないように，そのまま確定する
    fn lose_session(&self) {
        // 溜めたキーをまだ送っていなければ，見せている文字は，つながったら送るもの
        let waits = !self.inner.borrow().hold.is_empty();
        if let Some((context, ..)) = self.focused_context().filter(|_| !waits) {
            self.commit_shown(&context);
        }
        self.forget_session();
    }

    fn forget_session(&self) {
        let element = {
            let mut inner = self.inner.borrow_mut();
            inner.session = None;
            if let Some(state) = inner.state.take() {
                inner.refuses_mode = !filter::switches_mode(&state);
                if !inner.refuses_mode {
                    inner.kept_mode = Some(state.mode);
                }
            }
            inner.last_open_attempt = None;
            inner.opening = None;
            inner.ui_element.take()
        };
        // アプリに描いてもらっていた候補を消す
        if let Some(element) = element {
            element.end();
        }
    }

    fn ensure_session(&self) {
        let wait = {
            let mut inner = self.inner.borrow_mut();
            if inner.session.is_some() {
                return;
            }
            if inner.opening.is_none() {
                let holding = !inner.hold.is_empty();
                let interval = if holding {
                    HOLD_RECONNECT_INTERVAL
                } else {
                    RECONNECT_INTERVAL
                };
                if inner
                    .last_open_attempt
                    .is_some_and(|last| last.elapsed() < interval)
                {
                    return;
                }
                inner.last_open_attempt = Some(Instant::now());
                inner.opening = inner
                    .engine
                    .as_ref()
                    .map(|engine| engine.send(RequestBody::OpenSession));
                // 溜めているあいだは，何度も見に来るので待たない
                if holding {
                    Duration::ZERO
                } else {
                    RESPONSE_TIMEOUT
                }
            } else {
                Duration::ZERO
            }
        };
        let Some(opening) = self.inner.borrow_mut().opening.take() else {
            return;
        };
        let body = match opening.outcome(wait) {
            Outcome::Reply(body) => body,
            // 動きはじめたエンジンは，準備ができてから答える．頼み直すとセッションが余分に開くので，返事を待ち続ける
            Outcome::TimedOut => {
                self.inner.borrow_mut().opening = Some(opening);
                // 次のキーを待たずに受け取りに行く(窓を開いてすぐ，打ち始める前につながるように)
                self.schedule_timer(Some(HOLD_POLL_MILLISECONDS));
                return;
            }
            Outcome::Unavailable => return,
        };
        if let ResponseBody::SessionOpened { session, state } = body {
            let mode = state.mode;
            let kept = {
                let mut inner = self.inner.borrow_mut();
                inner.session = Some(session);
                inner.kept_mode.take()
            };
            self.set_state(state);
            self.show_mode(mode);
            if let Some(kept) = kept.filter(|kept| *kept != mode) {
                self.send_mode(kept);
            }
            self.activate();
            self.send_held();
        }
    }

    /// アプリに入力先が移ったことをエンジンに知らせる．除外設定で決めたモードか，ほかのアプリで最後に使ったモードに揃う
    fn activate(&self) {
        self.settle_terminated();
        self.inner.borrow_mut().solo.reset();
        let (engine, session, thread_mgr) = {
            let inner = self.inner.borrow();
            (
                inner.engine.clone(),
                inner.session,
                inner.thread_mgr.clone(),
            )
        };
        let (Some(engine), Some(session)) = (engine, session) else {
            return;
        };
        let target = thread_mgr.as_ref().and_then(|manager| unsafe {
            manager
                .GetFocus()
                .and_then(|focus: ITfDocumentMgr| focus.GetTop())
                .ok()
        });
        // 入力先の種類(ウィンドウのクラス名・文脈の状態)．入力内容は含まない．エンジンがゲームを見分けるのと，
        // 利用者が不具合を報告するときに写すのに使う．入力先が移ったときに一度だけ読む(キーごとには読まない)
        let info = target_info(thread_mgr.as_ref(), target.as_ref());
        // 前のキーの返事が遅れていたら，先に反映する(あとから古い返事がモードを戻さないように)
        if self.apply_late(RESPONSE_TIMEOUT).is_some() {
            // つなぎ直した．新しいセッションを開いたときに，もう一度知らせる
            return;
        }
        // 今の入力位置(モード表示をそこに出す)．読めなければ前の位置
        let client_id = self.inner.borrow().client_id;
        let field = target
            .as_ref()
            .map(|target| read_field(target, client_id, 0, true))
            .unwrap_or_default();
        let (current, privacy) = (field.caret, field.privacy);
        self.inner.borrow_mut().privacy = target.is_some().then_some(privacy);
        // このスレッドで一度も入力位置を読めていなければ，入力先のウィンドウの中を基準にする
        let fallback = target.as_ref().and_then(window_fallback);
        let window_id = target.as_ref().and_then(window_id);
        // エンジンはアプリの識別子だけを使う．入力欄の前の文字は読まない・送らない
        let context = {
            let mut inner = self.inner.borrow_mut();
            if let Some(current) = &current {
                inner.caret = Some(current.clone());
            }
            FieldContext {
                application_id: inner.application_id.clone(),
                is_secure: privacy == Privacy::Secure,
                preceding_text: None,
                caret: inner.caret.clone().or(fallback),
                can_replace_preceding_text: Some(true),
                can_show_menu: Some(true),
                can_request_word_registration: Some(true),
                target: Some(info),
                is_private: Some(privacy == Privacy::Private),
                app_draws_candidates: None,
                window_id,
            }
        };
        let pending = engine.send(RequestBody::Activate { session, context });
        match pending.outcome(RESPONSE_TIMEOUT) {
            Outcome::Reply(body) => match (body, &target) {
                (body, Some(target)) => {
                    self.apply_response(target, body);
                }
                (ResponseBody::Edit { state, .. }, None) => {
                    let mode = state.mode;
                    self.set_state(state);
                    self.show_mode(mode);
                }
                _ => {}
            },
            // 間に合わなければ，キーの返事と同じく，あとで送った順に反映する(エンジンとモードがずれたままにしない)
            Outcome::TimedOut => {
                self.defer(pending, None, target.as_ref());
            }
            Outcome::Unavailable => self.lose_session(),
        }
        self.sync_open_close();
    }

    /// 入力モードをエンジンに伝え，返事を反映する．入力先の文脈が無いとき(ボタンに注目があるときなど)と，返事が間に合わなかった
    /// ときも，状態を写す(写さないと，エンジンは日本語入力なのに，英数入力としてキーをアプリに渡し続ける)
    fn send_mode(&self, mode: InputMode) {
        self.settle_lost();
        self.settle_terminated();
        let (engine, session, thread_mgr) = {
            let inner = self.inner.borrow();
            (
                inner.engine.clone(),
                inner.session,
                inner.thread_mgr.clone(),
            )
        };
        let (Some(engine), Some(session)) = (engine, session) else {
            return;
        };
        let context = thread_mgr.and_then(|manager| unsafe {
            manager
                .GetFocus()
                .and_then(|focus: ITfDocumentMgr| focus.GetTop())
                .ok()
        });
        let pending = engine.send(RequestBody::SetMode { session, mode });
        if !self.inner.borrow().late.is_empty() {
            // 前の返事がまだ届いていない．順を入れ替えないよう，そのあとに反映する
            self.defer(pending, None, context.as_ref());
            return;
        }
        match pending.outcome(RESPONSE_TIMEOUT) {
            Outcome::Reply(body) => match (body, &context) {
                (body, Some(context)) => {
                    self.apply_response(context, body);
                }
                (ResponseBody::Edit { state, .. }, None) => {
                    let mode = state.mode;
                    self.set_state(state);
                    self.show_mode(mode);
                }
                _ => {}
            },
            Outcome::TimedOut => {
                self.defer(pending, None, context.as_ref());
            }
            Outcome::Unavailable => self.lose_session(),
        }
    }

    /// OS の入力モード(OPENCLOSE)を，エンジンのモードにそろえる．セッションを作った直後や，入力先の文脈が無いまま
    /// モードがそろえられたときはずれている．ずれたままだと，IME の状態を読むアプリや道具が，日本語入力なのに英数入力とみなす
    fn sync_open_close(&self) {
        let open_close = self.compartment_mode();
        let mode = {
            let inner = self.inner.borrow();
            if !inner.late.is_empty() {
                return;
            }
            filter::open_close_to_write(inner.state.as_ref(), open_close)
        };
        if let Some(mode) = mode {
            self.select_mode(mode);
        }
    }

    fn field_context(&self, context: &ITfContext) -> FieldContext {
        let (application_id, caret, client_id, wanted, composing) = {
            let inner = self.inner.borrow();
            (
                inner.application_id.clone(),
                inner.caret.clone(),
                inner.client_id,
                inner
                    .state
                    .as_ref()
                    .and_then(|state| state.preceding_text_length),
                inner.composition.is_some(),
            )
        };
        // 組み立てている途中は前の位置を使うので，入力位置の画面の上の位置は尋ねない(キーごとにアプリに配置を尋ねない)
        let app_draws_candidates = self
            .inner
            .borrow()
            .ui_element
            .as_ref()
            .is_some_and(UiElement::app_draws);
        let mut field = read_field(context, client_id, wanted.unwrap_or(0), !composing);
        // エンジンを待つあいだ見せていた，打ったままの文字は，前の文字列ではない(send_held がこれから送る)
        if self.inner.borrow().shows_held {
            let inner = self.inner.borrow();
            if let Some(preceding) = &mut field.preceding_text {
                if let Some(rest) = preceding.strip_suffix(inner.shown.as_str()) {
                    *preceding = rest.to_string();
                }
            }
        }
        // 何も選んでいない入力位置の画面の位置を返さない欄(WinForms の TextBox など)では，システムのキャレットの位置を使う
        // (使わないと前の欄やほかのアプリの位置が残り，パレットやモード表示がそこに出る)
        if !composing && field.caret.is_none() {
            field.caret = system_caret();
        }
        // 組み立てていないときは今の入力位置を使う(前の組み立ての位置は，ほかの欄やほかのアプリのことがある．
        // モード表示や最初の候補のウィンドウがそこに出てしまう)
        let caret = match (composing, field.caret) {
            (false, Some(current)) => {
                self.inner.borrow_mut().caret = Some(current.clone());
                Some(current)
            }
            // 入力位置を知らせないアプリ(ゲームなど)で，一度も位置を読めていなければ，入力先のウィンドウの中を基準にする
            // (送らないと，エンジンは前に使った別のアプリの位置に候補ウィンドウを出す)
            _ => caret.or_else(|| window_fallback(context)),
        };
        FieldContext {
            application_id,
            is_secure: field.privacy == Privacy::Secure,
            preceding_text: field.preceding_text,
            caret,
            // 組み立てを始めるときに，入力位置の前の文字を置き換えられる(show の replaced_length)
            can_replace_preceding_text: Some(true),
            // 入力メニューを入力位置に出せる(ShowMenu)．選んでいる文字を読んで単語の登録に渡せる(RequestWordRegistration)
            can_show_menu: Some(true),
            can_request_word_registration: Some(true),
            target: None,
            is_private: Some(field.privacy == Privacy::Private),
            app_draws_candidates: Some(app_draws_candidates),
            window_id: window_id(context),
        }
    }

    fn apply_response(&self, context: &ITfContext, body: ResponseBody) -> bool {
        match body {
            ResponseBody::Edit {
                handled,
                operations,
                state,
            } => {
                let wake = state.wake_after_milliseconds;
                let mode = state.mode;
                self.set_state(state);
                self.show_mode(mode);
                let applied = self.apply_operations(context, operations, handled);
                self.schedule_timer(wake);
                // 断られた組み立てをエンジンにやめさせる(編集がこの中で済んで断られたとき)．キーはアプリに渡す
                if self.abandon_refused() {
                    return false;
                }
                handled && applied
            }
            ResponseBody::Error {
                code: ErrorCode::UnknownSession,
            } => {
                self.lose_session();
                false
            }
            _ => false,
        }
    }

    /// 遅れた返事を送った順に反映する．まだ届いていない返事があれば，それとそのあとの返事は残す(順を入れ替えない)．
    /// 先頭から wait の時間まで待つ(Duration::ZERO なら待たない)．接続が切れていてつなぎ直したら，recover の結果を返す
    fn apply_late(&self, wait: Duration) -> Option<bool> {
        let deadline = Instant::now() + wait;
        let mut applied = false;
        loop {
            let Some(late) = self.inner.borrow_mut().late.pop_front() else {
                self.inner.borrow_mut().liveness = None;
                break;
            };
            // 打ち直した打鍵がまだ届き終えていなければ，使われなかったキーを先に渡せない(順が入れ替わる)
            // 打ったときに無かった修飾キーを押しているあいだも，別のキーになるので待つ
            if late.moves && !self.can_replay() {
                self.inner.borrow_mut().late.push_front(late);
                break;
            }
            let remaining = deadline.saturating_duration_since(Instant::now());
            let body = match late.pending.outcome(remaining) {
                Outcome::TimedOut => {
                    self.inner.borrow_mut().late.push_front(late);
                    break;
                }
                Outcome::Unavailable
                | Outcome::Reply(ResponseBody::Error {
                    code: ErrorCode::UnknownSession,
                }) => {
                    self.inner.borrow_mut().late.push_front(late);
                    return Some(self.recover());
                }
                Outcome::Reply(body) => body,
            };
            if let Some(liveness) = self.inner.borrow_mut().liveness.as_mut() {
                liveness.replied();
            }
            applied = true;
            let unused = matches!(&body, ResponseBody::Edit { handled: false, .. });
            if late.moves {
                match &late.target {
                    Some(context) => {
                        self.apply_response(context, body);
                    }
                    None => {
                        if let ResponseBody::Edit { state, .. } = body {
                            self.set_state(state);
                        }
                    }
                }
                let resends = late.resends;
                self.release_moving(unused && resends);
                break;
            }
            let Some(context) = &late.target else {
                if let ResponseBody::Edit { state, .. } = body {
                    let mode = state.mode;
                    self.set_state(state);
                    self.show_mode(mode);
                }
                continue;
            };
            self.apply_response(context, body);
            // 受け取ったことにしたキーを，エンジンが使わなかった．アプリに届くようにする(send_keys と同じ)
            let Some(key) = late.key.filter(|_| unused) else {
                continue;
            };
            if let Some(text) = handover::typed_text(&key).map(str::to_string) {
                self.apply_operations(context, vec![EditOperation::Commit { text }], true);
            } else if let Some((wparam, lparam)) = late
                .stroke
                .or((key.key == Key::Enter).then_some((ENTER, ENTER_STROKE)))
                .filter(|_| handover::can_resend(&key.key))
            {
                // 待っているあいだにほかの欄かほかのアプリへ移っていたら，そちらで働いてしまうので送らない
                if same_context(Some(context), self.context_in_focus().as_ref())
                    && receives_keys()
                    && !keyboard::presses_other_modifiers(&key.modifiers)
                {
                    self.resend(wparam, lparam, &key.modifiers);
                }
                if !self.inner.borrow().late.is_empty() {
                    self.schedule_timer(Some(RESUME_MILLISECONDS));
                }
                break;
            }
        }
        if applied {
            // 窓を開いた直後の activate の返事が遅れたときも，OS の入力モードをそろえる
            self.sync_open_close();
        }
        None
    }

    /// 操作を文書に反映する．再変換を頼まれたのに始められなかった(選んでいる文字が無い)ときは false
    ///
    /// handled が false(このキーはあとでアプリに渡る)で確定を含むときは，キーより先に確定が済むよう同期で書く
    fn apply_operations(
        &self,
        context: &ITfContext,
        operations: Vec<EditOperation>,
        handled: bool,
    ) -> bool {
        let mut edits = Vec::new();
        let mut reconversion = None;
        let mut registration = None;
        let mut shows_menu = false;
        for operation in operations {
            match operation {
                EditOperation::SelectMode { mode } => self.select_mode(mode),
                EditOperation::RequestReconversion { maximum_length } => {
                    reconversion = Some(maximum_length)
                }
                EditOperation::RequestWordRegistration { maximum_length } => {
                    registration = Some(maximum_length)
                }
                EditOperation::ShowMenu => shows_menu = true,
                other => edits.push(other),
            }
        }
        let reconverted =
            reconversion.is_none_or(|maximum_length| self.reconvert(context, maximum_length));
        if let Some(maximum_length) = registration {
            self.register_word(context, maximum_length);
        }
        // メニューは閉じるまで戻らないので，キーの処理と組み立て中の文字の確定(下の edit)を終えてから出す
        if shows_menu {
            timer::defer(Deferred::Menu, on_menu);
        }
        if edits.is_empty() {
            return reconverted;
        }
        let client_id = self.inner.borrow().client_id;
        let service = self.to_object();
        let sink: ITfCompositionSink = self.to_interface();
        let target = context.clone();
        // 組み立て中の文字を出す編集か(断られたかを見分けるのに使う)
        let starts = edits.iter().any(|edit| {
            matches!(edit, EditOperation::SetComposition { segments, .. } if !CompositionPlan::new(segments).is_empty())
        });
        // 溜めているあいだ(まだエンジンに送っていないとき)に見せる文字か
        let holds = !self.inner.borrow().hold.is_empty();
        let commits_before_key = !handled
            && edits
                .iter()
                .any(|edit| matches!(edit, EditOperation::Commit { .. }));
        let body = move |ec: u32| {
            let (mut composition, atoms) = {
                let inner = service.inner.borrow();
                (inner.composition.clone(), inner.atoms.clone())
            };
            // エンジンの返事を待つあいだにアプリが組み立て中の文字を消していたら，返事を書かずに組み立てを終える(settle_lost と同じ)．
            // 終わりだけを 1 回の書き込みにする
            if let Some(current) = composition.as_ref() {
                let settled = service.inner.borrow().settled.clone();
                if composition_text(ec, current).is_some_and(|now| remains::is_lost(&settled, &now))
                {
                    let _ = end_lost(ec, &target, current);
                    service.forget_lost();
                    timer::defer(Deferred::Terminated, on_terminated);
                    return Ok(());
                }
            }
            let mut result = Ok(());
            // 候補のウィンドウをそろえる字(組み立て中の文字の頭からの UTF-16 の位置)．無ければ頭にそろえる
            let mut panel_anchor = None;
            // この返事で書き換えた組み立て中の文字(そろえる字を前の返事から引き継ぐかを決める)
            let mut written = None;
            for edit in edits {
                if let EditOperation::SetComposition {
                    panel_anchor: anchor,
                    segments,
                    ..
                } = &edit
                {
                    panel_anchor = *anchor;
                    written = Some(CompositionPlan::new(segments).text);
                }
                result = match edit {
                    EditOperation::Commit { text } => commit(ec, &target, &mut composition, &text),
                    EditOperation::SetComposition {
                        segments,
                        caret,
                        replaced_length,
                        ..
                    } => show(
                        ec,
                        &target,
                        &mut composition,
                        &CompositionPlan::new(&segments).with_caret(caret),
                        replaced_length,
                        &atoms,
                        &sink,
                    ),
                    EditOperation::SelectMode { .. }
                    | EditOperation::RequestReconversion { .. }
                    | EditOperation::RequestWordRegistration { .. }
                    | EditOperation::ShowMenu => Ok(()),
                };
                if result.is_err() {
                    break;
                }
            }
            // 添えない返事でも，組み立て中の文字が同じあいだは前の字にそろえる(基準が行き来してウィンドウが動き続けないように)
            let panel_anchor = {
                let mut inner = service.inner.borrow_mut();
                if composition.is_none() {
                    inner.panel_anchor.reset();
                    None
                } else {
                    inner.panel_anchor.resolve(written.as_deref(), panel_anchor)
                }
            };
            // 候補のウィンドウを置く基準(そろえる字があればその字)と，組み立て中の文字全体の位置(予測のウィンドウを右に置く基準)
            let rects = composition.as_ref().and_then(|current| {
                let whole = text_rect(ec, &target, current).ok()?;
                let caret = panel_anchor
                    .and_then(|offset| anchored_rect(ec, &target, current, offset, &whole))
                    .unwrap_or_else(|| whole.clone());
                Some((caret, whole))
            });
            let caret = rects.as_ref().map(|(caret, _)| caret.clone());
            let settled = composition
                .as_ref()
                .and_then(|current| composition_text(ec, current))
                .unwrap_or_default();
            // 入力先が組み立てを始めさせなかった．あとから済んだ編集でも分かるよう，ここで覚える
            let refused = refusal::is_refused(starts, result.is_err(), composition.is_some());
            let (engine, session) = {
                let mut inner = service.inner.borrow_mut();
                if refused {
                    inner.refusal.refused();
                }
                inner.settled = settled;
                match (&composition, written) {
                    (None, _) => inner.shown.clear(),
                    (Some(_), Some(written)) => inner.shown = String::from_utf16_lossy(&written),
                    (Some(_), None) => {}
                }
                inner.shows_held = composition.is_some() && holds;
                inner.composition = composition;
                if caret.is_some() {
                    inner.caret = caret.clone();
                }
                (inner.engine.clone(), inner.session)
            };
            if let (Some(engine), Some(session), Some((rect, whole))) = (engine, session, rects) {
                let _ = engine.send(RequestBody::Caret {
                    session,
                    rect,
                    composition: Some(whole),
                });
            }
            // エンジンに組み立てをやめさせるのは，編集を終えてから(時計で)行う
            if refused {
                service.schedule_timer(Some(0));
            }
            result
        };
        if starts {
            self.watch_edits(context);
        }
        let requested = if commits_before_key {
            edit_session::request_before_return(context, client_id, body)
        } else {
            edit_session::request(
                context,
                client_id,
                TF_ES_ASYNCDONTCARE | TF_ES_READWRITE,
                body,
            )
        };
        // 編集そのものを断られた(読み取り専用の入力先など)ときも，組み立てを断られたものとして扱う
        let has_composition = self.inner.borrow().composition.is_some();
        if refusal::is_refused(starts, requested.is_err(), has_composition) {
            self.inner.borrow_mut().refusal.refused();
        }
        reconverted
    }

    /// 入力先に組み立てを断られていたら，エンジンに組み立てをやめさせる(断られてから一度だけ)．やめさせたら true．
    /// エンジンは組み立て中の文字を確定しようとするが，断った入力先には書けないので操作は捨て，状態だけを写す
    fn abandon_refused(&self) -> bool {
        if !self.inner.borrow_mut().refusal.take_pending() {
            return false;
        }
        let (engine, session) = {
            let inner = self.inner.borrow();
            (inner.engine.clone(), inner.session)
        };
        if let (Some(engine), Some(session)) = (engine, session) {
            if let Some(ResponseBody::Edit { state, .. }) = engine
                // 何も入っていないので，学習させない
                .send(RequestBody::Abandon {
                    session,
                    shown: Some(String::new()),
                })
                .wait(RESPONSE_TIMEOUT)
            {
                let mode = state.mode;
                self.set_state(state);
                self.show_mode(mode);
            }
        }
        true
    }

    fn select_mode(&self, mode: InputMode) {
        let (thread_mgr, client_id) = {
            let inner = self.inner.borrow();
            (inner.thread_mgr.clone(), inner.client_id)
        };
        let Some(thread_mgr) = thread_mgr else { return };
        let open = match mode {
            InputMode::Japanese => 1,
            InputMode::Direct => 0,
        };
        let Ok(compartments) = thread_mgr.cast::<ITfCompartmentMgr>() else {
            return;
        };
        unsafe {
            if let Ok(compartment) =
                compartments.GetCompartment(&GUID_COMPARTMENT_KEYBOARD_OPENCLOSE)
            {
                let _ = compartment.SetValue(client_id, &variant_i32(open));
            }
        }
    }

    /// タスクバーの「あ」「A」と，入力モードの compartment(タッチキーボードなどが読む)を今のモードに合わせる
    fn show_mode(&self, mode: InputMode) {
        let (item, thread_mgr, client_id) = {
            let inner = self.inner.borrow();
            (
                inner.mode_item.clone(),
                inner.thread_mgr.clone(),
                inner.client_id,
            )
        };
        if let Some(item) = item {
            item.set_mode(Some(mode));
        }
        let Some(compartments) =
            thread_mgr.and_then(|manager| manager.cast::<ITfCompartmentMgr>().ok())
        else {
            return;
        };
        let conversion = match mode {
            InputMode::Japanese => TF_CONVERSIONMODE_NATIVE | TF_CONVERSIONMODE_FULLSHAPE,
            InputMode::Direct => TF_CONVERSIONMODE_ALPHANUMERIC,
        };
        unsafe {
            if let Ok(compartment) =
                compartments.GetCompartment(&GUID_COMPARTMENT_KEYBOARD_INPUTMODE_CONVERSION)
            {
                // 返事のたびに同じ値を書き直さない(書くたびに compartment を見ているほかの部品へ知らせが飛ぶ)
                if compartment_i32(&compartment) != Some(conversion as i32) {
                    let _ = compartment.SetValue(client_id, &variant_i32(conversion as i32));
                }
            }
        }
    }

    fn engine_request(&self, body: RequestBody) -> Option<ResponseBody> {
        let engine = self.inner.borrow().engine.clone()?;
        engine.send(body).wait(RESPONSE_TIMEOUT)
    }

    /// 欄の編集の知らせ(ITfTextEditSink)を context に付ける．前の文脈のものは外す．付けられなくても，キーの前に確かめる(settle_lost)
    fn watch_edits(&self, context: &ITfContext) {
        if self
            .inner
            .borrow()
            .edit_sink
            .as_ref()
            .is_some_and(|(watched, _)| watched == context)
        {
            return;
        }
        self.unwatch_edits();
        let sink: ITfTextEditSink = self.to_interface();
        // SAFETY: context は TSF が渡した生きている文脈
        let cookie = context
            .cast::<ITfSource>()
            .and_then(|source| unsafe { source.AdviseSink(&ITfTextEditSink::IID, &sink) });
        if let Ok(cookie) = cookie {
            self.inner.borrow_mut().edit_sink = Some((context.clone(), cookie));
        }
    }

    fn unwatch_edits(&self) {
        let watched = self.inner.borrow_mut().edit_sink.take();
        if let Some((context, cookie)) = watched {
            if let Ok(source) = context.cast::<ITfSource>() {
                // SAFETY: watch_edits で付けた登録
                let _ = unsafe { source.UnadviseSink(cookie) };
            }
        }
    }

    /// アプリが組み立て中の文字を消していたら，組み立てを終え，エンジンにも捨てさせる(確定も学習もしない)．
    /// アプリは終わらせた知らせを送らないことがあるので，エンジンに次の要求を送る前に確かめる．終わりだけを 1 回の書き込みにし，
    /// 次の組み立ての始まりと重ねない(WPF は，消したあとの 2 つが重なると落ちる)
    fn settle_lost(&self) {
        let (composition, settled, client_id) = {
            let inner = self.inner.borrow();
            (
                inner.composition.clone(),
                inner.settled.clone(),
                inner.client_id,
            )
        };
        let Some(composition) = composition.filter(|_| !settled.is_empty()) else {
            return;
        };
        // SAFETY: TSF が返した生きている組み立て
        let Ok(range) = (unsafe { composition.GetRange() }) else {
            return;
        };
        if !read_range(&range, client_id).is_some_and(|now| remains::is_lost(&settled, &now)) {
            return;
        }
        self.cancel_timer();
        self.forget_lost();
        // SAFETY: 上と同じ範囲
        if let Ok(context) = unsafe { range.GetContext() } {
            let target = context.clone();
            let _ = edit_session::request_before_return(&context, client_id, move |ec| {
                end_lost(ec, &target, &composition)
            });
        }
        self.settle_terminated();
    }

    /// 消された組み立てを忘れ，残った文字は無かったものとしてエンジンに知らせる用意をする．待っている返事は，消された組み立ての
    /// ものなので捨てる(あとから反映すると，消えた文字が欄に戻る)
    fn forget_lost(&self) {
        let mut inner = self.inner.borrow_mut();
        inner.composition = None;
        inner.settled.clear();
        inner.shown.clear();
        inner.hold.clear();
        inner.terminated = Some(None);
        inner.late.clear();
        inner.unshown = None;
        inner.liveness = None;
    }

    /// アプリの側が終わらせた組み立てを，エンジンにも終わらせる．画面に残った文字を読んで渡し，見えていたとおりに残っていないか，
    /// 読めなければ，エンジンは学習しない(アプリが組み立て中の欄を空にすることがある．入っていない文字を学習しない)
    fn settle_terminated(&self) {
        let Some(range) = self.inner.borrow_mut().terminated.take() else {
            return;
        };
        let (engine, session, client_id) = {
            let inner = self.inner.borrow();
            (inner.engine.clone(), inner.session, inner.client_id)
        };
        let unshown = self.inner.borrow_mut().unshown.take();
        let was_cut = unshown.is_some();
        if let Some(unshown) = unshown {
            self.add_unshown(unshown);
        }
        let (Some(engine), Some(session)) = (engine, session) else {
            return;
        };
        if was_cut {
            // 前のキーの返事を待っているので，そのあとで組み立てをやめさせる．欄の文字は変換の途中なので，学習させない
            let pending = engine.send(RequestBody::Abandon {
                session,
                shown: Some(String::new()),
            });
            self.defer(pending, None, None);
            return;
        }
        let remaining = range
            .and_then(|range| read_range(&range, client_id))
            .unwrap_or_default();
        let body = engine
            .send(RequestBody::Abandon {
                session,
                shown: Some(remaining),
            })
            .wait(CONVERSION_TIMEOUT);
        if let Some(ResponseBody::Edit { state, .. }) = body {
            self.set_state(state);
        } else {
            // 返事が間に合わなくても，組み立てはもう無い(組み立て中のままだと，アプリのキーまで受け取り続ける)
            let state = self.inner.borrow().state.clone();
            if let Some(mut state) = state {
                state.is_composing = false;
                self.set_state(state);
            }
        }
    }

    /// まだ欄に出ていなかった分を，残った文字のあとに足す．アプリが文字を変えていたら，何もしない
    fn add_unshown(&self, unshown: Unshown) {
        if unshown.typed.is_empty() {
            return;
        }
        let Ok(context) = (unsafe { unshown.range.GetContext() }) else {
            return;
        };
        let client_id = self.inner.borrow().client_id;
        let target = context.clone();
        let _ = edit_session::request(
            &context,
            client_id,
            TF_ES_ASYNCDONTCARE | TF_ES_READWRITE,
            move |ec| {
                if input_scope::privacy(ec, &target, &unshown.range) == Privacy::Secure
                    || range_text(ec, &unshown.range)? != unshown.shown
                {
                    return Ok(());
                }
                let typed: Vec<u16> = unshown.typed.encode_utf16().collect();
                // SAFETY: ec は書き込みのもの．範囲は TSF が返した生きているもの
                unsafe {
                    let end = unshown.range.Clone()?;
                    end.Collapse(ec, TF_ANCHOR_END)?;
                    end.SetText(ec, 0, &typed)
                }
            },
        );
    }

    fn finish_composition(&self, context: Option<&ITfContext>) {
        self.settle_lost();
        self.settle_terminated();
        let (composition, engine, session) = {
            let inner = self.inner.borrow();
            (
                inner.composition.clone(),
                inner.engine.clone(),
                inner.session,
            )
        };
        let (Some(engine), Some(session)) = (engine, session) else {
            return;
        };
        let pending = engine.send(RequestBody::Deactivate { session });
        let target = context
            .cloned()
            .or_else(|| {
                composition.as_ref().and_then(|current| unsafe {
                    current.GetRange().and_then(|range| range.GetContext()).ok()
                })
            })
            .or_else(|| {
                // 組み立てがまだ始まっていなければ，返事を待っているキーを打った欄で始まり，そこで確定する
                let inner = self.inner.borrow();
                let mut waiting = inner.late.iter().rev().filter(|late| late.key.is_some());
                waiting.next().and_then(|late| late.target.clone())
            });
        if !self.inner.borrow().late.is_empty() {
            // 前のキーの返事がまだ届いていない．組み立ての続きと確定は，そのあとで元の欄に反映する
            self.defer(pending, None, target.as_ref());
            return;
        }
        match (pending.outcome(RESPONSE_TIMEOUT), target) {
            (Outcome::Reply(body), Some(target)) => {
                self.apply_response(&target, body);
            }
            (Outcome::Reply(ResponseBody::Edit { state, .. }), None) => self.set_state(state),
            (Outcome::TimedOut, target) => self.defer(pending, None, target.as_ref()),
            _ => {}
        }
    }

    fn schedule_timer(&self, milliseconds: Option<u32>) {
        self.cancel_timer();
        let Some(milliseconds) = milliseconds else {
            return;
        };
        timer::schedule(milliseconds, on_timer);
        self.inner.borrow_mut().timer = 1;
    }

    fn cancel_timer(&self) {
        let timer = std::mem::take(&mut self.inner.borrow_mut().timer);
        if timer != 0 {
            timer::cancel();
        }
    }

    fn on_wake(&self) {
        self.cancel_timer();
        if self.inner.borrow().session.is_none() {
            self.ensure_session();
            self.keep_holding();
            self.check_moving();
            return;
        }
        self.check_moving();
        self.settle_lost();
        self.settle_terminated();
        self.send_held();
        // ゲームに Enter か Esc を渡したあと．OS の入力モードを英数にすると，OnChange がエンジンのモードも変える
        if std::mem::take(&mut self.inner.borrow_mut().returns_to_direct) {
            self.select_mode(InputMode::Direct);
        }
        // あとから済んだ編集で組み立てを断られていたら，エンジンに組み立てをやめさせる
        self.abandon_refused();
        self.apply_late(Duration::ZERO);
        let stalled = self
            .inner
            .borrow_mut()
            .liveness
            .as_mut()
            .is_some_and(|liveness| liveness.is_stalled(Instant::now()));
        if stalled {
            self.recover();
            return;
        }
        if !self.inner.borrow().late.is_empty() {
            let poll = if self.inner.borrow().moving.is_waiting() {
                MOVING_POLL_MILLISECONDS
            } else {
                RESPONSE_TIMEOUT.as_millis() as u32
            };
            self.schedule_timer(Some(poll));
            return;
        }
        let Some((context, engine, session)) = self.focused_context() else {
            return;
        };
        let wants_wake = self
            .inner
            .borrow()
            .state
            .as_ref()
            .is_some_and(|state| state.wake_after_milliseconds.is_some());
        if !wants_wake {
            return;
        }
        self.send_edit(&context, engine, session, |session, context| {
            RequestBody::Wake { session, context }
        });
    }

    /// 入力メニューの「手書き入力」．キーの「手書き入力」と同じく，組み立て中の文字を確定してからウィンドウを開く(エンジンが edit で返す)
    fn open_handwriting(&self) {
        self.send_menu_edit(|session, context| RequestBody::OpenHandwriting { session, context });
    }

    /// 入力メニューの「絵文字と記号」(R-26)．組み立て中の文字を確定してから，前に見ていた種類でパレットを開く(エンジンが edit で返す．
    /// 開いているあいだは状態の isComposing が真になり，キーをすべてエンジンに送る)
    fn open_palette(&self) {
        self.send_menu_edit(|session, context| RequestBody::OpenPalette { session, context });
    }

    /// 入力メニューを出す直前に，選んでいる範囲を覚える．選んでいない・秘密の欄・読めないときは覚えない
    fn remember_menu_selection(&self) {
        let client_id = self.inner.borrow().client_id;
        let selection = self.focused_context().and_then(|(context, ..)| {
            selected_range(&context, client_id).map(|range| (context, range))
        });
        self.inner.borrow_mut().menu_selection = selection;
    }

    /// 入力メニューの「再変換」．キーの「再変換」と同じ要求をエンジンに送る(選んでいる文字は，エンジンに求められたときに読む)．
    /// メニューを出したことで選択が外れていれば，出す直前の範囲を選び直してから送る．選び直せなければ，選んでいないときと同じになる
    fn reconvert_from_menu(&self) {
        if self.inner.borrow().session.is_none() {
            self.ensure_session();
        }
        let remembered = self.inner.borrow_mut().menu_selection.take();
        let focused = self.focused_context().map(|(context, ..)| context);
        // 注目している文書がほかに移っていれば，覚えた範囲は使わない．メニューが前に出ていて注目している文書が無ければ，出す前の文書に送る
        let context = match (focused, remembered) {
            (Some(focused), Some((context, range))) if focused == context => {
                self.restore_selection(&context, range);
                context
            }
            (Some(focused), _) => focused,
            (None, Some((context, range))) => {
                self.restore_selection(&context, range);
                context
            }
            (None, None) => return,
        };
        let (engine, session) = {
            let inner = self.inner.borrow();
            (inner.engine.clone(), inner.session)
        };
        self.send_edit(&context, engine, session, |session, context| {
            RequestBody::RequestReconversion { session, context }
        });
    }

    /// 選択が外れていれば range を選び直す．選んでいる文字があれば，利用者の今の選択なので変えない
    fn restore_selection(&self, context: &ITfContext, range: ITfRange) {
        let client_id = self.inner.borrow().client_id;
        let target = context.clone();
        let _ = edit_session::request(
            context,
            client_id,
            TF_ES_SYNC | TF_ES_READWRITE,
            move |ec| {
                let empty = match selection_range(ec, &target)? {
                    Some(current) => unsafe { current.IsEmpty(ec)? }.as_bool(),
                    None => true,
                };
                if empty {
                    set_selection(ec, &target, &range)?;
                }
                Ok(())
            },
        );
    }

    /// 入力メニューから，文書を書き換えられる要求をエンジンに送る．セッションが無ければ先に作る
    fn send_menu_edit(&self, make: impl FnOnce(u32, FieldContext) -> RequestBody) {
        self.settle_lost();
        self.settle_terminated();
        if self.inner.borrow().session.is_none() {
            self.ensure_session();
        }
        let Some((context, engine, session)) = self.focused_context() else {
            return;
        };
        self.send_edit(&context, engine, session, make);
    }

    /// 再変換．入力先で選んでいる文字(maximum_length 文字まで)を読み，Windows の日本語の解析で読みを求めて，エンジンに変換し直してもらう．
    /// 選んでいない・秘密の欄・長すぎる・エンジンが変換し直さないときは何もせず false
    fn reconvert(&self, context: &ITfContext, maximum_length: u32) -> bool {
        let client_id = self.inner.borrow().client_id;
        let Some(text) = read_selection(context, client_id, maximum_length, Overflow::Reject)
        else {
            return false;
        };
        // MS-IME の日本語の解析が使えなければ，エンジンが同梱の辞書から読みを求める
        let reading = phonetic::reading(&text);
        let (engine, session) = {
            let inner = self.inner.borrow();
            (inner.engine.clone(), inner.session)
        };
        self.send_edit(context, engine, session, |session, context| {
            RequestBody::Reconvert {
                session,
                text,
                reading,
                context,
            }
        });
        // かなも漢字も無い文字などは，エンジンが変換し直さない．始まらなければ，キーをアプリに渡す(返事が遅れているときは始まるとみなす)
        !self.inner.borrow().late.is_empty()
            || self
                .inner
                .borrow()
                .state
                .as_ref()
                .is_some_and(|state| state.is_composing)
    }

    /// 単語の登録(入力していないときのキーの「単語の登録」と，入力メニューの「単語の登録…」)．入力先で選んでいる文字
    /// (maximum_length 文字までで切る)と，Windows の日本語の解析で求めた読みをエンジンに送る．エンジンは設定の画面を
    /// ユーザー辞書の登録で開き，語と読みを渡す．選んでいない・秘密の欄では空の語で開く
    /// (語と読みは入力内容なので，ログにも設定の画面の引数にも出さない)
    fn register_word(&self, context: &ITfContext, maximum_length: u32) {
        let client_id = self.inner.borrow().client_id;
        let text = read_selection(context, client_id, maximum_length, Overflow::Truncate)
            .unwrap_or_default();
        let reading = phonetic::reading(&text);
        self.open_settings(
            RequestBody::OpenWordRegistration { text, reading },
            crate::menu::REGISTER_WORD_ARGUMENTS,
        );
    }

    /// 入力メニューの「単語の登録…」．注目している文書で選んでいる文字を語にする(キーと同じ)
    fn register_selection(&self) {
        match self.focused_context() {
            Some((context, ..)) => self.register_word(&context, MENU_REGISTRATION_LENGTH),
            None => self.open_settings(
                RequestBody::OpenWordRegistration {
                    text: String::new(),
                    reading: None,
                },
                crate::menu::REGISTER_WORD_ARGUMENTS,
            ),
        }
    }

    /// 設定の画面を開く要求をエンジンに送る．エンジンが動いていない・受けなかった(古いエンジン)ときは，設定の画面を arguments で
    /// 直接開く(設定の画面がエンジンを起動し直す)．返事が間に合わないだけなら，エンジンが開いている途中とみなして直接は開かない
    /// (開くとウィンドウが 2 つ出る)．開いたウィンドウが入力先のアプリの後ろに出ないよう，エンジンに前に出ることを許す
    fn open_settings(&self, body: RequestBody, arguments: &str) {
        self.allow_engine_foreground();
        let engine = self.inner.borrow().engine.clone();
        let opened =
            engine.is_some_and(|engine| match engine.send(body).outcome(RESPONSE_TIMEOUT) {
                Outcome::Reply(reply) => matches!(reply, ResponseBody::Done),
                Outcome::TimedOut => true,
                Outcome::Unavailable => false,
            });
        if !opened {
            let _ = launch::start_with(launch::SETTINGS_FILE, arguments);
        }
    }

    /// つないでいるエンジンにだけ，ウィンドウを前に出すことを許す．エンジンは裏のプロセスでウィンドウを前に出せないので，
    /// エンジンが開くアプリ(コマンド・設定の画面)が後ろに出る．前にいる入力先のアプリから許す
    fn allow_engine_foreground(&self) {
        let engine = self.inner.borrow().engine.clone();
        if let Some(id) = engine.and_then(|engine| engine.server_process_id()) {
            // SAFETY: 引数はプロセスの番号だけ
            let _ =
                unsafe { windows::Win32::UI::WindowsAndMessaging::AllowSetForegroundWindow(id) };
        }
    }

    /// 入力メニューを入力位置に出す(キーの「入力メニューを開く」)．タスクバーの右クリックと同じ項目を出し，選んだ項目も同じく行う．
    /// 入力位置を読めなければポインターの位置に出す
    fn show_input_menu(&self) {
        let client_id = self.inner.borrow().client_id;
        let caret = self
            .focused_context()
            .and_then(|(context, ..)| read_field(&context, client_id, 0, true).caret)
            .or_else(|| self.inner.borrow().caret.clone());
        let rect = match caret {
            Some(caret) => RECT {
                left: caret.x,
                top: caret.y,
                right: caret.x.saturating_add(caret.width),
                bottom: caret.y.saturating_add(caret.height),
            },
            None => {
                let mut point = POINT::default();
                // SAFETY: point はこの関数の中の値
                if unsafe { windows::Win32::UI::WindowsAndMessaging::GetCursorPos(&mut point) }
                    .is_err()
                {
                    return;
                }
                RECT {
                    left: point.x,
                    top: point.y,
                    right: point.x,
                    bottom: point.y,
                }
            }
        };
        let _ = langbar::show_menu(&MenuActions, Anchor::Caret(rect));
    }

    /// 入力中の文字の文脈(組み立て中ならそこ，無ければ注目している文書)と，エンジン・セッション
    fn focused_context(&self) -> Option<(ITfContext, Option<Rc<EngineClient>>, Option<u32>)> {
        let (thread_mgr, composition, engine, session) = {
            let inner = self.inner.borrow();
            (
                inner.thread_mgr.clone(),
                inner.composition.clone(),
                inner.engine.clone(),
                inner.session,
            )
        };
        let context = composition
            .as_ref()
            .and_then(|current| unsafe {
                current.GetRange().and_then(|range| range.GetContext()).ok()
            })
            .or_else(|| {
                thread_mgr.and_then(|manager| unsafe {
                    manager
                        .GetFocus()
                        .and_then(|focus: ITfDocumentMgr| focus.GetTop())
                        .ok()
                })
            })?;
        Some((context, engine, session))
    }

    /// edit を返す要求を送り，届いた edit を文書に反映する．間に合わなかった応答は捨てずにあとで反映する(キーと同じ)
    fn send_edit(
        &self,
        context: &ITfContext,
        engine: Option<Rc<EngineClient>>,
        session: Option<u32>,
        make: impl FnOnce(u32, FieldContext) -> RequestBody,
    ) {
        let (Some(engine), Some(session)) = (engine, session) else {
            return;
        };
        let field = self.field_context(context);
        let pending = engine.send(make(session, field));
        match pending.outcome(RESPONSE_TIMEOUT) {
            Outcome::Reply(body) => {
                self.apply_response(context, body);
            }
            Outcome::TimedOut => {
                self.defer(pending, None, Some(context));
            }
            Outcome::Unavailable => {
                self.recover();
            }
        }
    }
}

/// 入力メニューで選んだことを，このスレッドで動いている文字入力のサービスに頼む
struct MenuActions;

impl MenuActions {
    fn active() -> Option<ComObject<TextService>> {
        ACTIVE.with(|active| active.borrow().clone())
    }
}

impl langbar::Actions for MenuActions {
    fn menu_settings(&self) -> Option<ipc::SettingsSnapshot> {
        match Self::active()?.engine_request(RequestBody::ReadSettings)? {
            ResponseBody::Settings { settings } => Some(settings),
            _ => None,
        }
    }

    fn run(&self, command: ipc::MenuCommand) {
        let service = Self::active();
        // 設定の画面を開くコマンドは，エンジンが動いていなくても開けるようにする(設定の画面がエンジンを起動し直す)
        match (crate::menu::settings_arguments(&command), service) {
            (Some(arguments), Some(service)) => {
                service.open_settings(RequestBody::Menu { command }, arguments)
            }
            (Some(arguments), None) => {
                let _ = launch::start_with(launch::SETTINGS_FILE, arguments);
            }
            (None, Some(service)) => {
                let _ = service.engine_request(RequestBody::Menu { command });
            }
            (None, None) => {}
        }
    }

    fn connected(&self) -> bool {
        Self::active().is_some_and(|service| service.inner.borrow().session.is_some())
    }

    fn open_handwriting(&self) {
        if let Some(service) = Self::active() {
            service.open_handwriting();
        }
    }

    fn open_palette(&self) {
        if let Some(service) = Self::active() {
            service.open_palette();
        }
    }

    fn remember_selection(&self) {
        if let Some(service) = Self::active() {
            service.remember_menu_selection();
        }
    }

    fn forget_selection(&self) {
        if let Some(service) = Self::active() {
            // 範囲を手放すのは，借用を返してから(入力先の処理が動くことがあるため)
            let forgotten = service.inner.borrow_mut().menu_selection.take();
            drop(forgotten);
        }
    }

    fn reconvert(&self) {
        if let Some(service) = Self::active() {
            service.reconvert_from_menu();
        }
    }

    fn register_word(&self) {
        match Self::active() {
            Some(service) => service.register_selection(),
            None => {
                let _ =
                    launch::start_with(launch::SETTINGS_FILE, crate::menu::REGISTER_WORD_ARGUMENTS);
            }
        }
    }

    fn toggle_mode(&self) {
        let Some(service) = Self::active() else {
            return;
        };
        let current = service
            .inner
            .borrow()
            .state
            .as_ref()
            .map(|state| state.mode);
        let next = match current {
            Some(InputMode::Japanese) => InputMode::Direct,
            _ => InputMode::Japanese,
        };
        service.select_mode(next);
    }
}

/// キーで頼まれた入力メニューを，キーの処理を終えてから出す(timer のウィンドウの手続きが panic を受け止める)
fn on_menu() {
    let service = ACTIVE.with(|active| active.borrow().clone());
    if let Some(service) = service {
        service.show_input_menu();
    }
}

/// フックに届いたキー(hook)．アプリに渡さないなら true
pub fn hooked_key(wparam: WPARAM, lparam: LPARAM) -> bool {
    ACTIVE
        .with(|active| active.borrow().clone())
        .is_some_and(|service| service.filters_key(wparam, lparam))
}

/// フックが見分けた，単独で押した Alt を，フックの処理を終えてから送る
fn on_solo() {
    let service = ACTIVE.with(|active| active.borrow().clone());
    if let Some(service) = service {
        service.send_solo();
    }
}

/// アプリの側が終わらせた組み立てを，アプリの処理が終わってから片付ける
fn on_terminated() {
    let service = ACTIVE.with(|active| active.borrow().clone());
    if let Some(service) = service {
        service.settle_lost();
        service.settle_terminated();
    }
}

/// 時計が鳴った(timer のウィンドウの手続きが panic を受け止める)
fn on_timer() {
    let service = ACTIVE.with(|active| active.borrow().clone());
    if let Some(service) = service {
        service.inner.borrow_mut().timer = 0;
        service.on_wake();
    }
}

impl ITfThreadMgrEventSink_Impl for TextService_Impl {
    fn OnInitDocumentMgr(&self, _pdim: Ref<ITfDocumentMgr>) -> Result<()> {
        Ok(())
    }

    fn OnUninitDocumentMgr(&self, _pdim: Ref<ITfDocumentMgr>) -> Result<()> {
        Ok(())
    }

    fn OnSetFocus(
        &self,
        _pdimfocus: Ref<ITfDocumentMgr>,
        _pdimprevfocus: Ref<ITfDocumentMgr>,
    ) -> Result<()> {
        guard(|| {
            self.cancel_timer();
            // 注目が動いたら，前の入力先に組み立てを断られていても，次の入力先ではまた試す．
            // 断られたままエンジンが組み立て中なら，下の finish_composition がやめさせる
            self.inner.borrow_mut().refusal.focus_changed();
            self.inner.borrow_mut().privacy = None;
            self.leave_held();
            self.inner.borrow_mut().returns_to_direct = false;
            self.finish_composition(None);
            // 手書きのウィンドウを開いているあいだは，選んだ文字を取りに来続ける．エンジンは deactivate の答えで，そのときだけ
            // 来るよう頼む(入力メニューを出し入れするなど，同じアプリの中で注目が動いても，選んだ文字を入れられるように)
            let wake = self
                .inner
                .borrow()
                .state
                .as_ref()
                .and_then(|state| state.wake_after_milliseconds);
            self.schedule_timer(wake);
            self.await_late();
            // つながるのを待っている途中なら，注目が動いても見に来続ける
            self.keep_holding();
            Ok(())
        })
    }

    fn OnPushContext(&self, _pic: Ref<ITfContext>) -> Result<()> {
        Ok(())
    }

    fn OnPopContext(&self, _pic: Ref<ITfContext>) -> Result<()> {
        Ok(())
    }
}

impl ITfThreadFocusSink_Impl for TextService_Impl {
    fn OnSetThreadFocus(&self) -> Result<()> {
        guard(|| {
            if self.inner.borrow().session.is_some() {
                self.activate();
            } else {
                self.ensure_session();
            }
            Ok(())
        })
    }

    fn OnKillThreadFocus(&self) -> Result<()> {
        guard(|| {
            // 組み立て中の文字を確定する．モードは，変わるたびにエンジンが覚えている
            self.leave_held();
            self.finish_composition(None);
            self.cancel_timer();
            self.await_late();
            self.inner.borrow_mut().kept_mode = None;
            Ok(())
        })
    }
}

impl ITfCompartmentEventSink_Impl for TextService_Impl {
    fn OnChange(&self, rguid: *const GUID) -> Result<()> {
        guard(|| {
            if rguid.is_null() || unsafe { *rguid } != GUID_COMPARTMENT_KEYBOARD_OPENCLOSE {
                return Ok(());
            }
            let Some(mode) = self.compartment_mode() else {
                return Ok(());
            };
            let reports = {
                let inner = self.inner.borrow();
                let known = inner.state.as_ref().map(|state| state.mode);
                filter::reports_mode(known, !inner.late.is_empty(), mode)
            };
            if reports {
                self.send_mode(mode);
            }
            Ok(())
        })
    }
}

impl TextService_Impl {
    fn watch_mode(&self, thread_mgr: &ITfThreadMgr) -> Result<(ITfCompartment, u32)> {
        let compartment = unsafe {
            thread_mgr
                .cast::<ITfCompartmentMgr>()?
                .GetCompartment(&GUID_COMPARTMENT_KEYBOARD_OPENCLOSE)?
        };
        let sink: ITfCompartmentEventSink = self.to_interface();
        let cookie = unsafe {
            compartment
                .cast::<ITfSource>()?
                .AdviseSink(&ITfCompartmentEventSink::IID, &sink)?
        };
        Ok((compartment, cookie))
    }

    fn compartment_mode(&self) -> Option<InputMode> {
        let compartment = self
            .inner
            .borrow()
            .mode_cookie
            .as_ref()
            .map(|(compartment, _)| compartment.clone())?;
        compartment_i32(&compartment).map(|open| {
            if open != 0 {
                InputMode::Japanese
            } else {
                InputMode::Direct
            }
        })
    }
}

impl ITfCompositionSink_Impl for TextService_Impl {
    fn OnCompositionTerminated(
        &self,
        _ecwrite: u32,
        pcomposition: Ref<ITfComposition>,
    ) -> Result<()> {
        guard(|| {
            // アプリは，このあとで欄を空にすることも，空にしてから組み立てを終えることもある．残ったかを確かめるのは，アプリの今の処理が
            // 終わってから(settle_terminated)．ここで欄を読むと，アプリが書き換えている途中に割り込む
            let range = pcomposition
                .as_ref()
                .and_then(|composition| unsafe { composition.GetRange() }.ok());
            {
                let mut inner = self.inner.borrow_mut();
                inner.composition = None;
                let shown = std::mem::take(&mut inner.settled);
                inner.unshown = inner.cut_late(range.as_ref(), shown);
                inner.terminated = Some(range);
                inner.shown.clear();
                // 入力先が組み立てを終えたら，見せていた文字の扱いは入力先が決めた．エンジンに送り直さない
                inner.hold.clear();
            }
            self.cancel_timer();
            timer::defer(Deferred::Terminated, on_terminated);
            Ok(())
        })
    }
}

impl ITfTextEditSink_Impl for TextService_Impl {
    /// 欄が編集された(自分の編集でも来る)．アプリが組み立て中の文字を消していたら，片付けをあとに回す
    /// (この知らせの中では，欄に書けず，組み立ても終えられない)
    fn OnEndEdit(
        &self,
        _pic: Ref<ITfContext>,
        ecreadonly: u32,
        _peditrecord: Ref<ITfEditRecord>,
    ) -> Result<()> {
        guard(|| {
            let (composition, settled) = {
                let inner = self.inner.borrow();
                (inner.composition.clone(), inner.settled.clone())
            };
            let lost = composition
                .and_then(|composition| composition_text(ecreadonly, &composition))
                .is_some_and(|now| remains::is_lost(&settled, &now));
            if lost {
                timer::defer(Deferred::Terminated, on_terminated);
            }
            Ok(())
        })
    }
}

impl ITfDisplayAttributeProvider_Impl for TextService_Impl {
    fn EnumDisplayAttributeInfo(&self) -> Result<IEnumTfDisplayAttributeInfo> {
        guard(|| Ok(display_attribute::enumerate()))
    }

    fn GetDisplayAttributeInfo(&self, guid: *const GUID) -> Result<ITfDisplayAttributeInfo> {
        guard(|| {
            if guid.is_null() {
                return Err(windows::Win32::Foundation::E_INVALIDARG.into());
            }
            display_attribute::info(unsafe { &*guid })
        })
    }
}

fn commit(
    ec: u32,
    context: &ITfContext,
    composition: &mut Option<ITfComposition>,
    text: &str,
) -> Result<()> {
    let text: Vec<u16> = text.encode_utf16().collect();
    unsafe {
        if let Some(current) = composition.take() {
            let range = current.GetRange()?;
            range.SetText(ec, 0, &text)?;
            context
                .GetProperty(&GUID_PROP_ATTRIBUTE)?
                .Clear(ec, &range)?;
            range.Collapse(ec, TF_ANCHOR_END)?;
            set_selection(ec, context, &range)?;
            current.EndComposition(ec)?;
        } else {
            let range = context
                .cast::<ITfInsertAtSelection>()?
                .InsertTextAtSelection(ec, INSERT_TEXT_AT_SELECTION_FLAGS(0), &text)?;
            range.Collapse(ec, TF_ANCHOR_END)?;
            set_selection(ec, context, &range)?;
        }
    }
    Ok(())
}

/// 組み立て中の文字を出す．組み立てを始めるときに replaced_length(UTF-16 の数)があれば，入力位置の前のその長さの文字を
/// 組み立て中の文字で置き換える(確定を取り消して確定する前の変換や読みに戻す．エンジンが入力位置の前の文字列で確かめてから送る)
fn show(
    ec: u32,
    context: &ITfContext,
    composition: &mut Option<ITfComposition>,
    plan: &CompositionPlan,
    replaced_length: Option<u32>,
    atoms: &[(Appearance, u32)],
    sink: &ITfCompositionSink,
) -> Result<()> {
    unsafe {
        if plan.is_empty() {
            if let Some(current) = composition.take() {
                let range = current.GetRange()?;
                range.SetText(ec, 0, &[])?;
                current.EndComposition(ec)?;
            }
            return Ok(());
        }
        let current = match composition {
            Some(current) => current.clone(),
            None => {
                let range = context
                    .cast::<ITfInsertAtSelection>()?
                    .InsertTextAtSelection(ec, TF_IAS_QUERYONLY, &[])?;
                if let Some(length) = replaced_length.filter(|length| *length > 0) {
                    let mut moved = 0;
                    range.ShiftStart(
                        ec,
                        -(length.min(i32::MAX as u32) as i32),
                        &mut moved,
                        std::ptr::null(),
                    )?;
                }
                let started = context
                    .cast::<ITfContextComposition>()?
                    .StartComposition(ec, &range, sink)?;
                *composition = Some(started.clone());
                started
            }
        };
        let range = current.GetRange()?;
        range.SetText(ec, TF_ST_CORRECTION, &plan.text)?;
        let property = context.GetProperty(&GUID_PROP_ATTRIBUTE)?;
        property.Clear(ec, &range)?;
        for styled in &plan.ranges {
            let Some((_, atom)) = atoms
                .iter()
                .find(|(appearance, _)| *appearance == styled.appearance)
            else {
                continue;
            };
            let part: ITfRange = range.Clone()?;
            part.Collapse(ec, TF_ANCHOR_START)?;
            let mut moved = 0;
            part.ShiftEnd(
                ec,
                styled.start + styled.length,
                &mut moved,
                std::ptr::null(),
            )?;
            part.ShiftStart(ec, styled.start, &mut moved, std::ptr::null())?;
            property.SetValue(ec, &part, &variant_i32(*atom as i32))?;
        }
        let caret: ITfRange = range.Clone()?;
        match plan.caret {
            // 文節をその場で打ち直しているときは，打ち直している文節の終わりに入力位置を置く
            Some(offset) => {
                caret.Collapse(ec, TF_ANCHOR_START)?;
                let mut moved = 0;
                caret.ShiftEnd(ec, offset, &mut moved, std::ptr::null())?;
                caret.Collapse(ec, TF_ANCHOR_END)?;
            }
            None => caret.Collapse(ec, TF_ANCHOR_END)?,
        }
        set_selection(ec, context, &caret)?;
    }
    Ok(())
}

fn set_selection(ec: u32, context: &ITfContext, range: &ITfRange) -> Result<()> {
    let selection = TF_SELECTION {
        range: ManuallyDrop::new(Some(range.clone())),
        style: TF_SELECTIONSTYLE {
            ase: TF_AE_NONE,
            fInterimChar: false.into(),
        },
    };
    let result = unsafe { context.SetSelection(ec, std::slice::from_ref(&selection)) };
    drop(ManuallyDrop::into_inner(selection.range));
    result
}

fn text_rect(ec: u32, context: &ITfContext, composition: &ITfComposition) -> Result<Rect> {
    let range = unsafe { composition.GetRange()? };
    range_rect(ec, context, &range)
}

/// 候補のウィンドウを置く基準(macOS の ClientActionPresenter.panelAnchor)．左端は組み立て中の文字の offset の字，上下は
/// 組み立て中の文字の全体(折り返していてもウィンドウを文字に重ねない)．字の位置を読めなければ None
fn anchored_rect(
    ec: u32,
    context: &ITfContext,
    composition: &ITfComposition,
    offset: u32,
    whole: &Rect,
) -> Option<Rect> {
    let range = unsafe { composition.GetRange().ok()?.Clone().ok()? };
    let mut moved = 0;
    unsafe {
        range.Collapse(ec, TF_ANCHOR_START).ok()?;
        range
            .ShiftStart(
                ec,
                i32::try_from(offset).ok()?,
                &mut moved,
                std::ptr::null(),
            )
            .ok()?;
        range.Collapse(ec, TF_ANCHOR_START).ok()?;
        range.ShiftEnd(ec, 1, &mut moved, std::ptr::null()).ok()?;
    }
    if moved == 0 {
        return None;
    }
    let character = range_rect(ec, context, &range).ok()?;
    Some(anchored(whole, &character))
}

/// 組み立て中の文字の全体の位置と，そろえる字の位置から，候補のウィンドウを置く基準を作る
fn anchored(whole: &Rect, character: &Rect) -> Rect {
    Rect {
        x: character.x,
        y: whole.y,
        width: character.width.max(1),
        height: whole.height,
    }
}

/// 範囲の画面の上の位置(入力位置なら幅 0 の範囲)
fn range_rect(ec: u32, context: &ITfContext, range: &ITfRange) -> Result<Rect> {
    let mut rect = RECT::default();
    let mut clipped = BOOL::default();
    unsafe {
        context
            .GetActiveView()?
            .GetTextExt(ec, range, &mut rect, &mut clipped)?;
    }
    // 位置を返せないアプリ(組み立て直後で配置が決まっていない)は空の矩形を返す
    if rect.right == rect.left && rect.bottom == rect.top && rect.left == 0 && rect.top == 0 {
        return Err(windows::Win32::Foundation::E_FAIL.into());
    }
    Ok(Rect {
        x: rect.left,
        y: rect.top,
        width: rect.right - rect.left,
        height: rect.bottom - rect.top,
    })
}

/// 入力欄について読んだこと．入力位置の前の文字列はログに出さない
#[derive(Default)]
struct FieldReading {
    privacy: Privacy,
    preceding_text: Option<String>,
    /// 入力位置の画面の上の位置(読めなければ None)
    caret: Option<Rect>,
}

/// 入力欄が秘密の欄か(パスワードなど)と，入力位置の前の文字列(最大 length 文字．UTF-16 で数える)を 1 回の読み取りで読む．
/// 秘密の欄では前の文字列を読まない．wants_caret なら入力位置の画面の上の位置も読む
/// この入力のスレッドのシステムのキャレット(画面の位置)．キャレットを出していなければ None
fn system_caret() -> Option<Rect> {
    let mut info = GUITHREADINFO {
        cbSize: std::mem::size_of::<GUITHREADINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: info は cbSize を入れた GUITHREADINFO．スレッドはこの入力のスレッド(TSF はアプリの UI のスレッドで呼ぶ)
    unsafe { GetGUIThreadInfo(GetCurrentThreadId(), &mut info) }.ok()?;
    if info.hwndCaret.is_invalid() {
        return None;
    }
    let mut corners = [
        POINT {
            x: info.rcCaret.left,
            y: info.rcCaret.top,
        },
        POINT {
            x: info.rcCaret.right,
            y: info.rcCaret.bottom,
        },
    ];
    for corner in &mut corners {
        // SAFETY: hwndCaret はキャレットを持つウィンドウ，corner はこの呼び出しのあいだ生きている
        unsafe { ClientToScreen(info.hwndCaret, corner) }
            .ok()
            .ok()?;
    }
    Some(Rect {
        x: corners[0].x,
        y: corners[0].y,
        width: corners[1].x - corners[0].x,
        height: corners[1].y - corners[0].y,
    })
}

/// 入力先のウィンドウ
fn active_window(context: &ITfContext) -> Option<HWND> {
    // SAFETY: context は TSF が渡した生きている文脈．GetWnd は入力先のウィンドウ(無ければ空)を返すだけ
    let window = unsafe { context.GetActiveView().and_then(|view| view.GetWnd()) }.ok()?;
    (!window.is_invalid()).then_some(window)
}

/// 入力先のウィンドウを見分ける値(エンジンは同じかどうかだけを比べる)
fn window_id(context: &ITfContext) -> Option<String> {
    active_window(context).map(|window| format!("{:x}", window.0 as usize))
}

/// 入力位置を読めないときの基準．入力先のウィンドウの矩形から作る(window_anchor)．ウィンドウが無ければ None
fn window_fallback(context: &ITfContext) -> Option<Rect> {
    let window = active_window(context)?;
    let mut bounds = RECT::default();
    // SAFETY: window は上で確かめたウィンドウ，bounds はこの呼び出しのあいだ生きている
    unsafe { GetWindowRect(window, &mut bounds) }.ok()?;
    window_anchor::fallback(&Rect {
        x: bounds.left,
        y: bounds.top,
        width: bounds.right - bounds.left,
        height: bounds.bottom - bounds.top,
    })
}

fn read_field(
    context: &ITfContext,
    client_id: u32,
    length: u32,
    wants_caret: bool,
) -> FieldReading {
    let reading = Rc::new(RefCell::new(FieldReading::default()));
    let output = reading.clone();
    let target = context.clone();
    let _ = edit_session::request(context, client_id, TF_ES_SYNC | TF_ES_READ, move |ec| {
        let Some(selection) = selection_start(ec, &target)? else {
            return Ok(());
        };
        let privacy = input_scope::privacy(ec, &target, &selection);
        let caret = if wants_caret {
            range_rect(ec, &target, &selection).ok()
        } else {
            None
        };
        let mut field = output.borrow_mut();
        field.privacy = privacy;
        field.caret = caret;
        if privacy != Privacy::Secure && length > 0 {
            field.preceding_text = preceding_text(ec, &selection, length).ok().flatten();
        }
        Ok(())
    });
    reading.take()
}

/// 組み立て中の文字を欄から読む
fn composition_text(ec: u32, composition: &ITfComposition) -> Option<String> {
    // SAFETY: TSF が返した生きている組み立て
    let range = unsafe { composition.GetRange() }.ok()?;
    range_text(ec, &range).ok()
}

/// アプリに文字を消された組み立てを終える．置き換えられた文字は残し，下線だけを消す
fn end_lost(ec: u32, context: &ITfContext, composition: &ITfComposition) -> Result<()> {
    // SAFETY: ec は書き込みのもの．context と composition は TSF が返した生きているもの
    unsafe {
        if let Ok(range) = composition.GetRange() {
            if let Ok(property) = context.GetProperty(&GUID_PROP_ATTRIBUTE) {
                let _ = property.Clear(ec, &range);
            }
        }
        composition.EndComposition(ec)
    }
}

fn range_text(ec: u32, range: &ITfRange) -> Result<String> {
    let mut buffer = vec![0u16; MAXIMUM_TERMINATED_LENGTH];
    let mut fetched = 0u32;
    // SAFETY: buffer と fetched は呼び出しのあいだ生きている．ec は今の読み取りか書き込みのもの
    unsafe { range.GetText(ec, 0, &mut buffer, &mut fetched)? };
    buffer.truncate(fetched as usize);
    Ok(String::from_utf16_lossy(&buffer))
}

/// 範囲の文字．読めない(書き換えの途中・範囲が無くなった)ときは None
fn read_range(range: &ITfRange, client_id: u32) -> Option<String> {
    // SAFETY: range は TSF が返した生きている範囲
    let context = unsafe { range.GetContext() }.ok()?;
    let read = Rc::new(RefCell::new(None));
    let output = read.clone();
    let range = range.clone();
    edit_session::request(&context, client_id, TF_ES_SYNC | TF_ES_READ, move |ec| {
        *output.borrow_mut() = Some(range_text(ec, &range)?);
        Ok(())
    })
    .ok()?;
    let text = read.borrow_mut().take();
    text
}

/// 選んでいる文字が上限より長いときの扱い
#[derive(Clone, Copy, PartialEq, Eq)]
enum Overflow {
    /// 読まない(再変換．途中までを変換し直すと，残りが元のまま残る)
    Reject,
    /// 頭から上限までにする(単語の登録．エンジンも単語の長さの上限で切る)
    Truncate,
}

/// 入力先で選んでいる文字．選んでいない・秘密の欄では None．maximum_length(UTF-16 で数える)より長いときは overflow に従う
fn read_selection(
    context: &ITfContext,
    client_id: u32,
    maximum_length: u32,
    overflow: Overflow,
) -> Option<String> {
    let selected = Rc::new(RefCell::new(None));
    let output = selected.clone();
    let target = context.clone();
    let _ = edit_session::request(context, client_id, TF_ES_SYNC | TF_ES_READ, move |ec| {
        let Some(range) = selection_range(ec, &target)? else {
            return Ok(());
        };
        // 秘密の欄かは選択の始まりで見る．Clone で別の範囲にする(参照の複製だと選択そのものを縮めてしまう)
        let start = unsafe { range.Clone()? };
        unsafe { start.Collapse(ec, TF_ANCHOR_START)? };
        if input_scope::privacy(ec, &target, &start) == Privacy::Secure {
            return Ok(());
        }
        // 上限より 1 文字多く読み，読み切れたら長すぎるとみなす
        let mut buffer = vec![0u16; maximum_length as usize + 1];
        let mut fetched = 0u32;
        unsafe { range.GetText(ec, 0, &mut buffer, &mut fetched)? };
        if fetched == 0 || (fetched > maximum_length && overflow == Overflow::Reject) {
            return Ok(());
        }
        buffer.truncate(fetched.min(maximum_length) as usize);
        // 切った端が上位サロゲートなら，対になる字ごと落とす(壊れた字を送らない)
        if fetched > maximum_length
            && buffer
                .last()
                .is_some_and(|unit| (0xD800..=0xDBFF).contains(unit))
        {
            buffer.pop();
        }
        if buffer.is_empty() {
            return Ok(());
        }
        *output.borrow_mut() = Some(String::from_utf16_lossy(&buffer));
        Ok(())
    });
    selected.take()
}

/// 入力先で選んでいる範囲．選んでいない・秘密の欄・読めないときは None．文字は読まない
fn selected_range(context: &ITfContext, client_id: u32) -> Option<ITfRange> {
    let selected = Rc::new(RefCell::new(None));
    let output = selected.clone();
    let target = context.clone();
    let _ = edit_session::request(context, client_id, TF_ES_SYNC | TF_ES_READ, move |ec| {
        let Some(range) = selection_range(ec, &target)? else {
            return Ok(());
        };
        if unsafe { range.IsEmpty(ec)? }.as_bool() {
            return Ok(());
        }
        let start = unsafe { range.Clone()? };
        unsafe { start.Collapse(ec, TF_ANCHOR_START)? };
        if input_scope::privacy(ec, &target, &start) != Privacy::Secure {
            *output.borrow_mut() = Some(range);
        }
        Ok(())
    });
    selected.take()
}

/// 選択の範囲(選んでいなければ幅 0)
fn selection_range(ec: u32, context: &ITfContext) -> Result<Option<ITfRange>> {
    let mut selection = [TF_SELECTION {
        range: ManuallyDrop::new(None),
        style: TF_SELECTIONSTYLE {
            ase: TF_AE_NONE,
            fInterimChar: false.into(),
        },
    }];
    let mut fetched = 0u32;
    unsafe { context.GetSelection(ec, TF_DEFAULT_SELECTION, &mut selection, &mut fetched)? };
    let [first] = selection;
    let range = ManuallyDrop::into_inner(first.range);
    if fetched == 0 {
        return Ok(None);
    }
    Ok(range)
}

/// 選択の始まりの位置(幅 0 の範囲)
fn selection_start(ec: u32, context: &ITfContext) -> Result<Option<ITfRange>> {
    let mut selection = [TF_SELECTION {
        range: ManuallyDrop::new(None),
        style: TF_SELECTIONSTYLE {
            ase: TF_AE_NONE,
            fInterimChar: false.into(),
        },
    }];
    let mut fetched = 0u32;
    unsafe { context.GetSelection(ec, TF_DEFAULT_SELECTION, &mut selection, &mut fetched)? };
    let [first] = selection;
    let range = ManuallyDrop::into_inner(first.range);
    if fetched == 0 {
        return Ok(None);
    }
    let Some(range) = range else { return Ok(None) };
    unsafe { range.Collapse(ec, TF_ANCHOR_START)? };
    Ok(Some(range))
}

fn preceding_text(ec: u32, start: &ITfRange, length: u32) -> Result<Option<String>> {
    let length = length.min(i32::MAX as u32);
    let mut buffer = vec![0u16; length as usize];
    let mut fetched = 0u32;
    unsafe {
        let range = start.Clone()?;
        let mut moved = 0;
        range.ShiftStart(ec, -(length as i32), &mut moved, std::ptr::null())?;
        range.GetText(ec, 0, &mut buffer, &mut fetched)?;
    }
    buffer.truncate(fetched as usize);
    Ok((!buffer.is_empty()).then(|| String::from_utf16_lossy(&buffer)))
}

fn variant_i32(value: i32) -> VARIANT {
    let mut variant = VARIANT::default();
    unsafe {
        let inner = &mut *variant.Anonymous.Anonymous;
        inner.vt = VT_I4;
        inner.Anonymous.lVal = value;
    }
    variant
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::Win32::UI::Shell::{QUNS_BUSY, QUNS_PRESENTATION_MODE};

    #[test]
    fn 排他のフルスクリーンだけをゲームの手がかりにする() {
        assert!(is_exclusive_full_screen(QUNS_RUNNING_D3D_FULL_SCREEN));
        // 動画・プレゼンとボーダーレスのゲームは QUNS_BUSY などになるので，手がかりにしない
        assert!(!is_exclusive_full_screen(QUNS_BUSY));
        assert!(!is_exclusive_full_screen(QUNS_PRESENTATION_MODE));
    }

    #[test]
    fn 候補のウィンドウは文節の字の左にそろえ上下は組み立て中の文字の全体にする() {
        let whole = Rect {
            x: 100,
            y: 200,
            width: 300,
            height: 40,
        };
        let character = Rect {
            x: 250,
            y: 220,
            width: 0,
            height: 20,
        };
        assert_eq!(
            anchored(&whole, &character),
            Rect {
                x: 250,
                y: 200,
                width: 1,
                height: 40
            }
        );
    }
}
