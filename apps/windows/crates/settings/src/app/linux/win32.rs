#![forbid(unsafe_code)]

//! Win32 の呼び出しと同じ名前・同じ形の関数(Windows は ffi/win32.rs)．ウィンドウは GTK 3 のウィンドウ(linux_ui::toplevel)で，
//! GTK の合図を Win32 のメッセージにして，登録したウィンドウの手続きに渡す．ウィンドウの手続き(window.rs・wizard.rs)を OS ごとに書き分けないため．
//! 座標と大きさは，Windows と同じくデバイスのピクセルで受け渡す．どの関数も UI のスレッドから呼ぶ(post だけはどのスレッドからも呼べる)

use super::edit::Field;
use super::os::{
    HWND, LPARAM, LRESULT, PCWSTR, SYS_COLOR_INDEX, WINDOW_EX_STYLE, WINDOW_STYLE, WM_ACTIVATE,
    WM_CLOSE, WM_CTLCOLOREDIT, WM_CTLCOLORSTATIC, WM_DESTROY, WM_DPICHANGED, WM_GETMINMAXINFO,
    WM_KEYDOWN, WM_KILLFOCUS, WM_LBUTTONDBLCLK, WM_LBUTTONDOWN, WM_LBUTTONUP, WM_MOUSELEAVE,
    WM_MOUSEMOVE, WM_MOUSEWHEEL, WM_PAINT, WM_RBUTTONUP, WM_SETTINGCHANGE, WM_SIZE, WM_SYSKEYDOWN,
    WM_TIMER, WNDPROC, WPARAM, WS_POPUP, WS_THICKFRAME,
};
use linux_ui::cairo::ImageSurface;
use linux_ui::dialog::{self, Choose, Filter, Message};
use linux_ui::gtk::{self, Timeout};
use linux_ui::runtime;
use linux_ui::toplevel::{self, Event, Key, Kind};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use std::time::{Duration, Instant};

pub use super::os::HWND as Window;

/// 96dpi のときの 1 ピクセル
pub const BASE_DPI: u32 = 96;
/// 続けて描くときの 1 フレームの長さ(60 フレーム毎秒)．描き直しの求めをこの間隔にまとめ，動きのあいだも描きすぎない
const FRAME: Duration = Duration::from_millis(16);
/// 左のボタンと右のボタン(GDK の番号)
const BUTTON_LEFT: u32 = 1;
const BUTTON_RIGHT: u32 = 3;

type Procedure = extern "system" fn(HWND, u32, WPARAM, LPARAM) -> LRESULT;

/// 枠のあるウィンドウか，開いた一覧のウィンドウ
struct Top {
    window: toplevel::Window,
    procedure: Procedure,
    kind: Kind,
    /// resize で決めた大きさ(GTK がウィンドウに行き渡らせるまで，client_size はこの値を答える)
    pending_size: Cell<Option<(i32, i32)>>,
    /// 描き直しを頼んである(次のフレームで WM_PAINT を渡す)
    paint_pending: Cell<bool>,
    last_paint: Cell<Option<Instant>>,
    timers: RefCell<HashMap<usize, Timeout>>,
    /// 最後に知らせた DPI(文字の倍率が変わったときに WM_DPICHANGED を渡すかを決める)
    dpi: Cell<u32>,
}

enum Slot {
    Top(Top),
    Field(Field),
}

thread_local! {
    /// ウィンドウと打つ欄(HWND の番号で引く)
    static SLOTS: RefCell<HashMap<usize, Rc<Slot>>> = RefCell::new(HashMap::new());
    static NEXT: Cell<usize> = const { Cell::new(1) };
    static CLASSES: RefCell<HashMap<&'static str, Procedure>> = RefCell::new(HashMap::new());
    /// WM_GETMINMAXINFO の答え(set_min_size が置く)
    static MIN_SIZE: Cell<Option<(i32, i32)>> = const { Cell::new(None) };
    /// 初めに見せたウィンドウ(設定の画面かウィザードのウィンドウ)．あとから起動したプロセスに頼まれたときに前に出す
    static MAIN_WINDOW: Cell<Option<HWND>> = const { Cell::new(None) };
    /// 外観の設定が変わった知らせを受け取るようにしたか
    static WATCHING: Cell<bool> = const { Cell::new(false) };
}

fn id(window: HWND) -> usize {
    window.0 as usize
}

fn handle(id: usize) -> HWND {
    HWND(id as *mut _)
}

fn slot(window: HWND) -> Option<Rc<Slot>> {
    SLOTS.with(|slots| slots.borrow().get(&id(window)).cloned())
}

fn insert(slot: impl FnOnce(HWND) -> Option<Slot>) -> Option<HWND> {
    let number = NEXT.with(|next| next.replace(next.get() + 1));
    let window = handle(number);
    let slot = slot(window)?;
    SLOTS.with(|slots| slots.borrow_mut().insert(number, Rc::new(slot)));
    Some(window)
}

/// window が枠のあるウィンドウか開いた一覧のウィンドウなら f を呼ぶ(表は借りたままにしない．f の中で GTK が合図を出して，手続きが表を引くため)
fn with_top<T>(window: HWND, f: impl FnOnce(&Top) -> T) -> Option<T> {
    match slot(window)?.as_ref() {
        Slot::Top(top) => Some(f(top)),
        Slot::Field(_) => None,
    }
}

/// window が打つ欄なら f を呼ぶ
pub(super) fn with_field<T>(window: HWND, f: impl FnOnce(&Field) -> T) -> Option<T> {
    match slot(window)?.as_ref() {
        Slot::Field(field) => Some(f(field)),
        Slot::Top(_) => None,
    }
}

/// 打つ欄を表に入れる(edit::create)
pub(super) fn insert_field(field: impl FnOnce(HWND) -> Option<Field>) -> Option<HWND> {
    insert(|window| field(window).map(Slot::Field))
}

/// parent の GTK のウィンドウを借りて f を呼ぶ(打つ欄を作る・標準のウィンドウの持ち主にする)
pub(super) fn with_toplevel<T>(window: HWND, f: impl FnOnce(&toplevel::Window) -> T) -> Option<T> {
    with_top(window, |top| f(&top.window))
}

/// ウィンドウの手続きにメッセージを渡す．ウィンドウが無ければ 0
pub fn send(window: HWND, message: u32, wparam: usize, lparam: isize) -> isize {
    with_top(window, |top| top.procedure).map_or(0, |procedure| {
        procedure(window, message, WPARAM(wparam), LPARAM(lparam)).0
    })
}

/// 自分のウィンドウにメッセージを置く(手続きの外で処理させる)．どのスレッドからも呼べる
pub fn post(window: HWND, message: u32, wparam: usize, lparam: isize) {
    let number = id(window);
    runtime::post(move || {
        send(handle(number), message, wparam, lparam);
    });
}

/// ウィンドウの手続きが扱わなかったメッセージ．GTK の既定の扱いは合図の側で済ませているので，することは無い
pub fn default_procedure(
    _window: HWND,
    _message: u32,
    _wparam: WPARAM,
    _lparam: LPARAM,
) -> LRESULT {
    LRESULT(0)
}

/// GTK を使えるようにする(Windows は DPI の扱いと COM の準備)．画面につなげなければ false
pub fn prepare_ui() -> bool {
    runtime::set_program_name(PROGRAM_NAME);
    gtk::init()
}

/// X11 のウィンドウの種類の名前(デスクトップの .desktop ファイルの StartupWMClass と合わせる)
const PROGRAM_NAME: &str = "hajime-settings";

pub fn dpi(window: HWND) -> u32 {
    with_top(window, top_dpi).unwrap_or(BASE_DPI)
}

/// ウィンドウの DPI．画面の倍率(整数)と，デスクトップの文字の倍率(整数でない拡大はここに出る)の大きい方に合わせる(候補ウィンドウと同じ)
fn top_dpi(top: &Top) -> u32 {
    let scale = (top.window.scale_factor() as f32).max(gtk::appearance().text_scale);
    (BASE_DPI as f32 * scale).round().max(1.0) as u32
}

/// 96dpi の値をウィンドウの DPI の値にする
pub fn scale(value: f32, dpi: u32) -> i32 {
    (value * dpi as f32 / BASE_DPI as f32).round() as i32
}

/// ウィンドウの種類を登録する(名前から手続きを引けるようにする)
pub fn register_class(name: PCWSTR, procedure: WNDPROC, _shadow: bool) {
    if let Some(procedure) = procedure {
        CLASSES.with(|classes| classes.borrow_mut().insert(name.0, procedure));
    }
}

fn pack(x: i32, y: i32) -> isize {
    // Win32 と同じく，下の 16 ビットに x，上の 16 ビットに y を入れる
    ((x as i16 as u16 as isize) & 0xffff) | (((y as i16 as u16 as isize) & 0xffff) << 16)
}

/// GDK のキーの番号を Win32 の仮想キーにする．ウィンドウの手続きとキーの書き方(crate::keys)が使うキーだけ
pub(super) fn virtual_key(key: &Key) -> u16 {
    match key.keyval {
        0xff08 => 0x08,
        0xff09 | 0xfe20 => 0x09,
        0xff0d | 0xff8d => 0x0D,
        0xff1b => 0x1B,
        0x20 => 0x20,
        0xff55 => 0x21,
        0xff56 => 0x22,
        0xff57 => 0x23,
        0xff50 => 0x24,
        0xff51 => 0x25,
        0xff52 => 0x26,
        0xff53 => 0x27,
        0xff54 => 0x28,
        0xffff => 0x2E,
        // 変換・無変換・カナ・英数・半角/全角
        0xff23 => 0x1C,
        0xff22 => 0x1D,
        0xff25..=0xff27 => 0xF2,
        0xff30 => 0xF0,
        0xff2a => 0xF3,
        // Shift・Ctrl・Alt(Meta)・Super
        0xffe1 | 0xffe2 => 0x10,
        0xffe3 | 0xffe4 => 0x11,
        0xffe7..=0xffea => 0x12,
        0xffeb | 0xffec => 0x5B,
        // F1〜F24
        keyval @ 0xffbe..=0xffd5 => 0x70 + (keyval - 0xffbe) as u16,
        // 英字と数字は文字の番号と同じ．ほかの記号は仮想キーにしない(記号の番号がほかのキーの仮想キーと重なるため)
        keyval @ 0x61..=0x7a => (keyval - 0x20) as u16,
        keyval @ (0x30..=0x39 | 0x41..=0x5a) => keyval as u16,
        _ => 0,
    }
}

/// GTK のウィンドウに起きたことを，Win32 のメッセージにして手続きに渡す
fn translate(window: HWND, event: &Event) -> bool {
    match *event {
        Event::Resized => {
            with_top(window, |top| top.pending_size.set(None));
            send(window, WM_SIZE, 0, 0);
        }
        Event::Motion { x, y } => {
            send(window, WM_MOUSEMOVE, 0, pack(x, y));
        }
        Event::Leave => {
            send(window, WM_MOUSELEAVE, 0, 0);
        }
        Event::Press {
            x,
            y,
            button: BUTTON_LEFT,
            double,
        } => {
            let message = if double {
                WM_LBUTTONDBLCLK
            } else {
                WM_LBUTTONDOWN
            };
            send(window, message, 0, pack(x, y));
        }
        Event::Release { x, y, button } => {
            let message = match button {
                BUTTON_LEFT => WM_LBUTTONUP,
                BUTTON_RIGHT => WM_RBUTTONUP,
                _ => return false,
            };
            send(window, message, 0, pack(x, y));
        }
        Event::Scroll { x, y, delta } => {
            let wparam = ((delta as i16 as u16 as usize) & 0xffff) << 16;
            send(window, WM_MOUSEWHEEL, wparam, pack(x, y));
        }
        Event::Key(key) => {
            let virtual_key = virtual_key(&key);
            if virtual_key == 0 {
                return false;
            }
            let message = if key.alt { WM_SYSKEYDOWN } else { WM_KEYDOWN };
            send(window, message, usize::from(virtual_key), 0);
        }
        Event::Active(active) => {
            if !active {
                send(window, WM_KILLFOCUS, 0, 0);
            }
            send(window, WM_ACTIVATE, usize::from(active), 0);
        }
        // 手続きが 0 でない値を返したら，閉じずに残す
        Event::Close => {
            if send(window, WM_CLOSE, 0, 0) == 0 {
                destroy(window);
            }
        }
        Event::ScaleChanged => notify_dpi(window),
        Event::Press { .. } => return false,
    }
    true
}

/// DPI が変わっていたら WM_DPICHANGED を渡す(wparam の上下の 16 ビットに新しい DPI．Win32 と同じ形)
fn notify_dpi(window: HWND) {
    let Some(changed) = with_top(window, |top| {
        let dpi = top_dpi(top);
        (top.dpi.replace(dpi) != dpi).then_some(dpi)
    })
    .flatten() else {
        return;
    };
    let dpi = changed as usize & 0xffff;
    send(window, WM_DPICHANGED, dpi | (dpi << 16), 0);
    apply_min_size(window);
}

/// デスクトップの外観(明暗・テーマ・アニメーション・文字の倍率)が変わった．枠のあるウィンドウに知らせる
fn appearance_changed() {
    let windows: Vec<usize> = SLOTS.with(|slots| {
        slots
            .borrow()
            .iter()
            .filter(|(_, slot)| matches!(slot.as_ref(), Slot::Top(top) if top.kind != Kind::Popup))
            .map(|(number, _)| *number)
            .collect()
    });
    for number in windows {
        let window = handle(number);
        notify_dpi(window);
        send(window, WM_SETTINGCHANGE, 0, 0);
    }
}

#[allow(clippy::too_many_arguments)]
pub fn create(
    _ex_style: WINDOW_EX_STYLE,
    class: PCWSTR,
    text: &str,
    style: WINDOW_STYLE,
    rect: (i32, i32, i32, i32),
    parent: Option<HWND>,
    _id: u16,
) -> Option<HWND> {
    let procedure = CLASSES.with(|classes| classes.borrow().get(class.0).copied())?;
    let kind = if style.contains(WS_POPUP) {
        Kind::Popup
    } else {
        Kind::Normal {
            resizable: style.contains(WS_THICKFRAME),
        }
    };
    if !WATCHING.with(|watching| watching.replace(true)) {
        gtk::on_appearance_changed(appearance_changed);
    }
    let parent = parent.and_then(slot);
    let created = insert(|window| {
        let parent = match parent.as_deref() {
            Some(Slot::Top(top)) => Some(&top.window),
            _ => None,
        };
        let gtk_window =
            toplevel::Window::new(kind, text, parent, move |event| translate(window, event))?;
        Some(Slot::Top(Top {
            window: gtk_window,
            procedure,
            kind,
            pending_size: Cell::new(None),
            paint_pending: Cell::new(false),
            last_paint: Cell::new(None),
            timers: RefCell::new(HashMap::new()),
            dpi: Cell::new(BASE_DPI),
        }))
    })?;
    with_top(created, |top| top.dpi.set(top_dpi(top)));
    let (x, y, width, height) = rect;
    if width != super::os::CW_USEDEFAULT && height != super::os::CW_USEDEFAULT {
        place(created, x, y, width, height);
    }
    Some(created)
}

pub fn set_font(_window: HWND, _font: &Font) {
    // 打つ欄の書体は，欄に共通の CSS で決める(edit::restyle)
    super::edit::restyle();
}

pub fn set_text(window: HWND, text: &str) {
    with_field(window, |field| field.set_text(text));
}

pub fn window_text(window: HWND) -> String {
    with_field(window, Field::text).unwrap_or_default()
}

pub fn place(window: HWND, x: i32, y: i32, width: i32, height: i32) {
    if with_field(window, |field| field.entry().place(x, y, width, height)).is_some() {
        return;
    }
    with_top(window, |top| {
        if x != super::os::CW_USEDEFAULT && y != super::os::CW_USEDEFAULT {
            top.window.move_to(x, y);
        }
    });
    resize(window, width, height);
}

/// 枠を外し，パネルを除いた画面いっぱいに広げる(初期設定の舞台)．広がった大きさは WM_SIZE で届く
pub fn fill_screen(window: HWND) {
    with_top(window, |top| top.window.fill_screen());
}

/// ほかのウィンドウの上に重ねる．デスクトップが，見せたときに上に重ねるので，何もしない(Windows では，隠れることがある)
pub fn raise(_window: HWND) {}

/// 位置を変えずに，ウィンドウの中の大きさだけを変える(Win32 は枠を含む大きさ．GTK のウィンドウは中の大きさで決める)
pub fn resize(window: HWND, width: i32, height: i32) {
    with_top(window, |top| {
        top.pending_size.set(Some((width, height)));
        top.window.resize(width, height);
    });
}

pub fn show(window: HWND, visible: bool) {
    if with_field(window, |field| field.entry().show(visible)).is_some() {
        return;
    }
    with_top(window, |top| {
        if visible {
            top.window.show();
        } else {
            top.window.hide();
        }
    });
}

/// 最初に見せる
pub fn show_default(window: HWND) {
    apply_min_size(window);
    show(window, true);
    MAIN_WINDOW.with(|main| main.set(Some(window)));
}

/// window を前に出す．最小化していれば元に戻す(Windows の SetForegroundWindow に当たる)
pub fn bring_to_front(window: HWND) {
    with_top(window, |top| top.window.raise());
}

/// 初めに見せたウィンドウを前に出すよう，UI のスレッドに頼む．どのスレッドからも呼べる
/// (あとから起動したプロセスが印のソケットにつないだとき)
pub(super) fn raise_main_window_later() {
    runtime::post(|| {
        if let Some(window) = MAIN_WINDOW.with(Cell::get) {
            bring_to_front(window);
        }
    });
}

/// 前に出さずに見せる(開いた一覧．ウィンドウがフォーカスを受けない作りになっている)
pub fn show_inactive(window: HWND) {
    show(window, true);
}

/// ウィンドウの手続きに最小の大きさを聞いて(WM_GETMINMAXINFO)，ウィンドウに決める
fn apply_min_size(window: HWND) {
    MIN_SIZE.with(|size| size.set(None));
    send(window, WM_GETMINMAXINFO, 0, 0);
    if let Some((width, height)) = MIN_SIZE.with(Cell::take) {
        with_top(window, |top| {
            if top.kind == (Kind::Normal { resizable: true }) {
                top.window.set_min_size(width, height);
            }
        });
    }
}

/// 最小の大きさを WM_GETMINMAXINFO に答える
pub fn set_min_size(_lparam: LPARAM, width: i32, height: i32) {
    MIN_SIZE.with(|size| size.set(Some((width, height))));
}

/// WM_DPICHANGED で OS が勧めるウィンドウの位置．GTK はウィンドウを自分で置き直すので無い
pub fn suggested_rect(_lparam: LPARAM) -> Option<(i32, i32, i32, i32)> {
    None
}

pub fn enable(window: HWND, enabled: bool) {
    with_field(window, |field| field.entry().enable(enabled));
}

/// ウィンドウを消す．枠のあるウィンドウは，手続きに WM_DESTROY を渡してから，中の打つ欄と一緒に消す
pub fn destroy(window: HWND) {
    let Some(slot) = slot(window) else { return };
    if let Slot::Top(top) = slot.as_ref() {
        send(window, WM_DESTROY, 0, 0);
        top.timers.borrow_mut().clear();
    }
    let removed: Vec<Rc<Slot>> = SLOTS.with(|slots| {
        let mut slots = slots.borrow_mut();
        let fields: Vec<usize> = slots
            .iter()
            .filter(
                |(_, slot)| matches!(slot.as_ref(), Slot::Field(field) if field.parent() == window),
            )
            .map(|(number, _)| *number)
            .collect();
        fields
            .into_iter()
            .chain([id(window)])
            .filter_map(|number| slots.remove(&number))
            .collect()
    });
    // 表を借り終えてから放す(GTK の部品を消すと合図が出て，手続きが表を引く)
    drop(removed);
}

/// 描き直しを頼む．続けて頼んでも，次のフレームで 1 度だけ WM_PAINT を渡す
pub fn invalidate(window: HWND) {
    let Some(wait) = with_top(window, |top| {
        if top.paint_pending.replace(true) {
            return None;
        }
        let since = top
            .last_paint
            .get()
            .map_or(FRAME, |painted| painted.elapsed());
        Some(FRAME.saturating_sub(since))
    })
    .flatten() else {
        return;
    };
    let number = id(window);
    // 描く処理が続いても，GTK が画面に出す順番が回るようにする
    runtime::after_presenting(u32::try_from(wait.as_millis()).unwrap_or(0), move || {
        let window = handle(number);
        if with_top(window, |top| {
            top.paint_pending.set(false);
            top.last_paint.set(Some(Instant::now()));
        })
        .is_some()
        {
            send(window, WM_PAINT, 0, 0);
            // 描き終えた今の状態を，スクリーンリーダーに読み上げてもらう(フォーカスや状態が変わっていれば)
            super::uia::painted(window);
        }
    });
}

/// スクリーンリーダーを使う設定か
pub(super) fn screen_reader() -> bool {
    gtk::appearance().screen_reader
}

/// window(枠のあるウィンドウか開いた一覧のウィンドウ)から，スクリーンリーダーに text を読み上げてもらう
pub(super) fn announce(window: HWND, text: &str) {
    with_top(window, |top| top.window.announce(text));
}

/// 描き直しの求めを済んだことにする(Win32 の決まり)．求めは invalidate が渡す前に下ろしているので，することは無い
pub fn validate(_window: HWND) {}

/// 描いた画像をウィンドウに出す(draw::Surface が呼ぶ)
pub(super) fn present(window: HWND, picture: ImageSurface) {
    with_top(window, |top| top.window.present(picture));
}

pub fn client_size(window: HWND) -> (i32, i32) {
    with_top(window, |top| {
        top.pending_size.get().unwrap_or_else(|| top.window.size())
    })
    .unwrap_or((0, 0))
}

/// ウィンドウの中の点を画面の点にする
pub fn to_screen(window: HWND, x: i32, y: i32) -> (i32, i32) {
    let (left, top) = with_top(window, |top| top.window.origin()).unwrap_or((0, 0));
    (x + left, y + top)
}

/// 画面の点をウィンドウの中の点にする
pub fn to_client(window: HWND, x: i32, y: i32) -> (i32, i32) {
    let (left, top) = with_top(window, |top| top.window.origin()).unwrap_or((0, 0));
    (x - left, y - top)
}

/// 枠を含むウィンドウの大きさは，出す前には分からない．置き場所はウィンドウマネージャーが決める(Wayland では選べない)
pub fn outer_size(_window: HWND) -> Option<(i32, i32)> {
    None
}

/// 枠を含むウィンドウの，左上の画面の上の位置(outer_size が None なので使わない)
pub fn outer_corner(window: HWND) -> (i32, i32) {
    to_screen(window, 0, 0)
}

/// タイトルバーと，Wayland では広さを教えてもらえないパネルのために空けておく高さ(96dpi の値)．
/// GNOME の上のバー(32)とタイトルバー(47)，KDE のパネル(44)とタイトルバー(30 ほど)が入る
const RESERVED_HEIGHT: f32 = 80.0;

/// 枠とタイトルバーが，中身のほかに使う幅と高さ．出す前には分からないので，見込みの高さを空ける
pub fn frame_size(window: HWND) -> (i32, i32) {
    (0, scale(RESERVED_HEIGHT, dpi(window)))
}

/// ウィンドウのある画面の作業領域(左・上・右・下)
pub fn work_area(window: HWND) -> (i32, i32, i32, i32) {
    with_top(window, |top| top.window.work_area())
        .flatten()
        .map_or((0, 0, i32::MAX, i32::MAX), |area| {
            (area.x, area.y, area.x + area.width, area.y + area.height)
        })
}

/// タイトルバーの明暗は，デスクトップ(ウィンドウマネージャー)が決める
pub fn set_dark_title_bar(_window: HWND, _dark: bool) {}

/// Windows 11 の Mica に当たる背景は無い．偽を返し，ウィンドウの背景は不透明に塗らせる
pub fn set_mica(_window: HWND, _on: bool) -> bool {
    false
}

/// 透明に描いた所に，後ろの画面がそのまま見えるウィンドウか(初期設定の舞台)．画面を重ね合わせないデスクトップでは偽
pub fn see_through(window: HWND) -> bool {
    !high_contrast() && with_top(window, |top| top.window.is_sheer()).unwrap_or(false)
}

/// ウィンドウの [左, 上, 幅, 高さ](ウィンドウの中のピクセル)のほかを押すと，後ろのアプリに届くようにする
pub fn keep_only(window: HWND, [left, top, width, height]: [i32; 4]) {
    with_top(window, |top_window| {
        top_window.window.take_input_only(left, top, width, height)
    });
}

/// ウィンドウを隠したまま見せる仕組み(DWM の cloak)は無い．最初の画像は，見せる前に描いたものが出る
pub fn cloak(_window: HWND, _on: bool) {}

/// 画面の合成を待つ．描く間隔は invalidate がそろえるので，ここでは待たない
pub fn wait_for_compositor() {}

/// 開いた一覧のウィンドウの角は丸めない(枠の無いウィンドウの形は変えず，四角のまま出す)
pub fn set_round_corners(_window: HWND) {}

/// アプリをダークで描くか(デスクトップの外観の設定)
pub fn apps_use_dark() -> bool {
    gtk::appearance().dark
}

pub fn high_contrast() -> bool {
    gtk::appearance().high_contrast
}

/// 動きを見せるか(デスクトップのアニメーションの設定)
pub fn animations_enabled() -> bool {
    gtk::appearance().animations
}

/// 高コントラストのときの色．GTK のテーマが決めている色を引く．引けなければ，明暗に合わせた白と黒にする
pub fn system_color(index: SYS_COLOR_INDEX) -> tokens::Rgb {
    use super::os::{
        COLOR_BTNFACE, COLOR_BTNTEXT, COLOR_GRAYTEXT, COLOR_HIGHLIGHT, COLOR_HIGHLIGHTTEXT,
        COLOR_HOTLIGHT, COLOR_WINDOWTEXT,
    };
    let (name, foreground) = match index {
        COLOR_WINDOWTEXT => (c"theme_text_color", true),
        COLOR_HIGHLIGHT | COLOR_HOTLIGHT => (c"theme_selected_bg_color", true),
        COLOR_HIGHLIGHTTEXT => (c"theme_selected_fg_color", false),
        COLOR_GRAYTEXT => (c"insensitive_fg_color", true),
        COLOR_BTNFACE => (c"theme_bg_color", false),
        COLOR_BTNTEXT => (c"theme_fg_color", true),
        _ => (c"theme_base_color", false),
    };
    let (red, green, blue) = runtime::theme_color(name).unwrap_or_else(|| {
        // 文字の側は背景と反対の明るさにする
        let light = gtk::appearance().dark == foreground;
        if light {
            (u8::MAX, u8::MAX, u8::MAX)
        } else {
            (0, 0, 0)
        }
    });
    tokens::Rgb { red, green, blue }
}

/// Ctrl・Shift を押しているか
pub fn modifiers() -> (bool, bool) {
    let (shift, control, _) = gtk::held_modifiers();
    (control, shift)
}

/// ポインターがウィンドウから出た知らせは，GTK がいつも届ける
pub fn track_leave(_window: HWND) {}

/// 描き直しを待っている欄を描かせる．GTK は 1 フレームの中で欄も描くので，することは無い
pub fn paint_children(_window: HWND) {}

/// ボタンを押しているあいだ，GTK はウィンドウの外へ出たポインターの動きも押したウィンドウに届ける(Win32 の SetCapture に当たることを自分でする)
pub fn capture(_window: HWND) {}

pub fn release_capture() {}

/// フォーカスを入れる．枠のあるウィンドウなら，打つ欄からフォーカスを外してキーをウィンドウで受ける
pub fn focus(window: HWND) {
    if with_field(window, |field| field.entry().focus()).is_some() {
        return;
    }
    with_top(window, |top| top.window.take_focus());
}

/// フォーカスのあるウィンドウか打つ欄．このアプリのウィンドウが前に出ていなければ None
pub fn focused() -> Option<HWND> {
    let slots: Vec<(usize, Rc<Slot>)> = SLOTS.with(|slots| {
        slots
            .borrow()
            .iter()
            .map(|(number, slot)| (*number, Rc::clone(slot)))
            .collect()
    });
    let field = slots.iter().find_map(|(number, slot)| match slot.as_ref() {
        Slot::Field(field) if field.entry().has_focus() => Some(handle(*number)),
        _ => None,
    });
    field.or_else(|| {
        slots.iter().find_map(|(number, slot)| match slot.as_ref() {
            Slot::Top(top)
                if top.kind != Kind::Popup && top.window.is_active() && top.window.has_focus() =>
            {
                Some(handle(*number))
            }
            _ => None,
        })
    })
}

/// 「*.json;*.txt」のように並べた種類を分ける
fn patterns(pattern: &str) -> Vec<&str> {
    pattern
        .split(';')
        .map(str::trim)
        .filter(|pattern| !pattern.is_empty())
        .collect()
}

fn choose(
    owner: HWND,
    choose: Choose,
    name: &str,
    folder: Option<&str>,
    filter: Option<(&str, &str)>,
) -> Vec<String> {
    let Some(slot) = slot(owner) else {
        return Vec::new();
    };
    let Slot::Top(top) = slot.as_ref() else {
        return Vec::new();
    };
    let patterns = filter.map(|(_, pattern)| patterns(pattern));
    let filter = filter
        .zip(patterns.as_ref())
        .map(|((name, _), patterns)| Filter { name, patterns });
    // 題は GTK の既定(「開く」「保存」など)に任せる
    dialog::choose_files(Some(&top.window), "", choose, name, folder, filter.as_ref())
}

/// ファイルを選ぶウィンドウ(開く・保存)を出し，選んだファイルの場所を返す．キャンセルしたら None
pub fn choose_file(
    owner: HWND,
    open: bool,
    name: &str,
    filter_name: &str,
    pattern: &str,
) -> Option<String> {
    let kind = if open { Choose::Open } else { Choose::Save };
    choose(owner, kind, name, None, Some((filter_name, pattern)))
        .into_iter()
        .next()
}

/// 開くファイルをいくつも選べるウィンドウを出し，選んだファイルの場所を返す．キャンセルしたら空
pub fn choose_files(owner: HWND, filter_name: &str, pattern: &str) -> Vec<String> {
    choose(
        owner,
        Choose::OpenMany,
        "",
        None,
        Some((filter_name, pattern)),
    )
}

/// フォルダを選ぶウィンドウを出し，選んだフォルダの場所を返す．キャンセルしたら None．start があれば，そのフォルダから開く
pub fn choose_folder(owner: HWND, start: Option<&str>) -> Option<String> {
    choose(owner, Choose::Folder, "", start, None)
        .into_iter()
        .next()
}

/// 項目を選ぶメニューを出し，選んだ項目の番号を返す．選ばずに閉じたら None．
/// anchor(画面の座標)があればそこを左上に，無ければポインターの位置に出す
pub fn choose_menu(owner: HWND, items: &[&str], anchor: Option<(i32, i32)>) -> Option<usize> {
    let slot = slot(owner)?;
    let Slot::Top(top) = slot.as_ref() else {
        return None;
    };
    let anchor = anchor.map(|(x, y)| to_client(owner, x, y));
    dialog::choose_menu(&top.window, items, anchor)
}

/// 色を選ぶウィンドウを出し，選んだ色を返す．キャンセルしたら None
pub fn choose_color(owner: HWND, current: Option<(u8, u8, u8)>) -> Option<(u8, u8, u8)> {
    let slot = slot(owner)?;
    let Slot::Top(top) = slot.as_ref() else {
        return None;
    };
    dialog::choose_color(Some(&top.window), "", current)
}

fn show_message(owner: HWND, title: &str, text: &str, kind: Message) -> bool {
    let slot = slot(owner);
    let parent = match slot.as_deref() {
        Some(Slot::Top(top)) => Some(&top.window),
        _ => None,
    };
    dialog::message(parent, title, text, kind)
}

/// はい・いいえで尋ねるウィンドウ．はいなら true
pub fn ask(owner: HWND, title: &str, text: &str) -> bool {
    show_message(owner, title, text, Message::YesNo)
}

/// 確かめるウィンドウ(OK とキャンセル)．OK なら true
pub fn confirm(owner: HWND, title: &str, text: &str) -> bool {
    show_message(owner, title, text, Message::OkCancel)
}

pub fn message(owner: HWND, title: &str, text: &str, warning: bool) {
    let kind = if warning {
        Message::Warning
    } else {
        Message::Information
    };
    show_message(owner, title, text, kind);
}

/// UTC の年・月・日・時・分・秒を，この PC の地方時にする
pub fn local_time(time: [u16; 6]) -> Option<[u16; 6]> {
    runtime::local_time(time)
}

/// デスクトップの決まりで開くコマンド(xdg-utils)．置き場所は PATH から探す
const OPEN_COMMAND: &str = "xdg-open";

fn open(target: &std::ffi::OsStr) {
    let _ = std::process::Command::new(OPEN_COMMAND)
        .arg(target)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn();
}

/// ファイルを既定のアプリで開く
pub fn open_with_default_app(path: &std::path::Path) {
    open(path.as_os_str());
}

/// URL を既定のブラウザで開く．https の URL だけを渡す(ファイルや実行ファイルを開かない)
pub fn open_url(url: &str) {
    if url.starts_with("https://") {
        open(std::ffi::OsStr::new(url));
    }
}

pub fn run_message_loop() {
    gtk::run();
}

/// ウィンドウに時計を付ける(WM_TIMER が届く)．同じ番号なら置き換える
pub fn set_timer(window: HWND, timer: usize, milliseconds: u32) {
    let number = id(window);
    with_top(window, |top| {
        let timeout = Timeout::start(milliseconds, move || {
            send(handle(number), WM_TIMER, timer, 0);
        });
        top.timers.borrow_mut().insert(timer, timeout);
    });
}

pub fn kill_timer(window: HWND, timer: usize) {
    // 時計は表から外してから放す(放すのは借り終えたあと)
    let removed = with_top(window, |top| top.timers.borrow_mut().remove(&timer));
    drop(removed);
}

pub fn quit() {
    gtk::quit();
}

/// 打つ欄の色をウィンドウの手続きに聞く(Win32 が欄を描く前に送る WM_CTLCOLOREDIT・WM_CTLCOLORSTATIC と同じ聞き方)．
/// 答え(edit::color_field に渡された色)を，使える欄と使えない欄の順に返す．打つ欄を持つウィンドウが無ければ None
pub(super) fn field_colors() -> Option<[super::edit::FieldColors; 2]> {
    let windows: Vec<usize> = SLOTS.with(|slots| {
        slots
            .borrow()
            .iter()
            .filter(|(_, slot)| matches!(slot.as_ref(), Slot::Top(top) if top.kind != Kind::Popup))
            .map(|(number, _)| *number)
            .collect()
    });
    windows.into_iter().find_map(|number| {
        let window = handle(number);
        let ask = |message| {
            super::edit::take_colors();
            (send(window, message, 0, 0) != 0)
                .then(super::edit::take_colors)
                .flatten()
        };
        Some([ask(WM_CTLCOLOREDIT)?, ask(WM_CTLCOLORSTATIC)?])
    })
}

/// 打つ欄を置くウィンドウの画面の倍率(整数)．欄の大きさは GTK のアプリのピクセル(デバイスのピクセル ÷ 倍率)で決まる
pub(super) fn field_scale() -> i32 {
    SLOTS
        .with(|slots| {
            slots
                .borrow()
                .values()
                .find_map(|slot| match slot.as_ref() {
                    Slot::Top(top) if top.kind != Kind::Popup => Some(top.window.scale_factor()),
                    _ => None,
                })
        })
        .unwrap_or(1)
}

/// 打つ欄の書体の大きさ(デバイスのピクセル)．書体の名前は欄に共通の CSS が決める(edit::restyle)
pub struct Font;

impl Font {
    pub fn new(_face: &str, height: i32) -> Option<Self> {
        super::edit::set_font_height(height);
        Some(Self)
    }
}
