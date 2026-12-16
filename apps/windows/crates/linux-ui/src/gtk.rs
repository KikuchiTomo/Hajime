//! GTK 3 のウィンドウとイベントループ(Windows の Win32 のウィンドウとメッセージの輪に当たる)．どの関数も，init を呼んだスレッド(UI のスレッド)から呼ぶ．
//! ほかのスレッドから呼べるのは Notifier::notify だけ．
//! ウィンドウは X11 で出す(Wayland のセッションでも XWayland で出す)．Wayland のウィンドウは画面の上の位置を自分で決められず，入力位置に置けないため
#![allow(unsafe_code)]

use crate::cairo::{Context, ImageSurface};
use crate::sys;
use std::cell::{Cell, RefCell};
use std::ffi::{c_int, c_void, CStr, CString};

/// GTK の設定の文字の DPI(gtk-xft-dpi)の単位(1024 分の 1)と，基準の DPI
const XFT_UNITS: f32 = 1024.0;
const BASE_DPI: f32 = 96.0;
/// 読み上げの知らせの強さ(AtkLive の ATK_LIVE_ASSERTIVE)．前の読み上げを打ち切って読む
const ATK_LIVE_ASSERTIVE: c_int = 2;

/// GTK を使えるようにする．画面につなげなければ false
pub fn init() -> bool {
    // SAFETY: 引数は定数と NULL．GTK を使う前に 1 度だけ呼ぶ
    unsafe {
        sys::gdk_set_allowed_backends(c"x11".as_ptr());
        sys::gtk_init_check(std::ptr::null_mut(), std::ptr::null_mut()) != 0
    }
}

/// イベントループを回す．quit を呼ぶまで戻らない
pub fn run() {
    // SAFETY: init のあとに UI のスレッドで呼ぶ
    unsafe { sys::gtk_main() };
}

pub fn quit() {
    // SAFETY: イベントループの中から呼ぶ
    unsafe { sys::gtk_main_quit() };
}

/// GTK から呼ばれる関数の中で起きた panic を外(C の呼び出し元)へ出さない
fn guarded<T>(fallback: T, action: impl FnOnce() -> T) -> T {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(action)).unwrap_or(fallback)
}

/// ほかのスレッドから UI のスレッドを起こす仕組み．起こすと，UI のスレッドで callback が呼ばれる
#[derive(Clone, Copy)]
pub struct Notifier {
    callback: fn(),
}

impl Notifier {
    pub fn new(callback: fn()) -> Self {
        Self { callback }
    }

    pub fn notify(&self) {
        unsafe extern "C" fn run(data: sys::gpointer) -> sys::gboolean {
            // SAFETY: data は notify が渡した fn() のポインタ
            let callback: fn() = unsafe { std::mem::transmute::<*mut c_void, fn()>(data) };
            guarded((), callback);
            0
        }
        // SAFETY: g_idle_add_full はどのスレッドからも呼べる．data は関数のポインタで，解放は要らない
        unsafe {
            sys::g_idle_add_full(
                sys::G_PRIORITY_DEFAULT,
                run,
                self.callback as *mut c_void,
                None,
            );
        }
    }
}

/// 繰り返す時計．drop で止める
pub struct Timeout {
    id: u32,
}

impl Timeout {
    /// milliseconds ごとに callback を呼ぶ
    pub fn start(milliseconds: u32, callback: impl FnMut() + 'static) -> Self {
        unsafe extern "C" fn run(data: sys::gpointer) -> sys::gboolean {
            // SAFETY: data は start が渡した Box<Box<dyn FnMut()>>．時計が生きているあいだ有効
            let callback = unsafe { &mut *(data as *mut Box<dyn FnMut()>) };
            guarded((), callback);
            1
        }
        unsafe extern "C" fn free(data: sys::gpointer) {
            // SAFETY: data は start が Box::into_raw で渡したもの．GLib が時計を消すときに 1 度だけ呼ぶ
            drop(unsafe { Box::from_raw(data as *mut Box<dyn FnMut()>) });
        }
        let callback: Box<Box<dyn FnMut()>> = Box::new(Box::new(callback));
        // SAFETY: data は free で解放する
        let id = unsafe {
            sys::g_timeout_add_full(
                sys::G_PRIORITY_DEFAULT,
                milliseconds.max(1),
                run,
                Box::into_raw(callback).cast(),
                Some(free),
            )
        };
        Self { id }
    }
}

impl Drop for Timeout {
    fn drop(&mut self) {
        // SAFETY: id はこの型が作った時計
        unsafe { sys::g_source_remove(self.id) };
    }
}

/// 画面の上の長方形(デバイスのピクセル)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ScreenRect {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

/// (x, y)(デバイスのピクセル)のある画面の，パネルを除いた広さ．分からなければ None
pub fn work_area_at(x: i32, y: i32) -> Option<ScreenRect> {
    // SAFETY: init のあとに UI のスレッドで呼ぶ．返った画面は GDK が持つ
    unsafe {
        let display = sys::gdk_display_get_default();
        if display.is_null() {
            return None;
        }
        // GDK の座標はアプリのピクセル(デバイスのピクセル ÷ 画面の倍率)．倍率は画面ごとに決まるので，まず 1 倍として画面を引く
        let mut monitor = sys::gdk_display_get_monitor_at_point(display, x, y);
        if monitor.is_null() {
            return None;
        }
        let factor = sys::gdk_monitor_get_scale_factor(monitor).max(1);
        if factor > 1 {
            let scaled = sys::gdk_display_get_monitor_at_point(display, x / factor, y / factor);
            if !scaled.is_null() {
                monitor = scaled;
            }
        }
        let factor = sys::gdk_monitor_get_scale_factor(monitor).max(1);
        let mut area = sys::GdkRectangle::default();
        sys::gdk_monitor_get_workarea(monitor, &mut area);
        Some(ScreenRect {
            x: area.x * factor,
            y: area.y * factor,
            width: area.width * factor,
            height: area.height * factor,
        })
    }
}

/// ポインタの今の位置(画面の上のデバイスのピクセル)．分からなければ None
pub fn pointer_position() -> Option<(i32, i32)> {
    // SAFETY: init のあとに UI のスレッドで呼ぶ．返った席とポインタは GDK が持つ．書き込み先はこの関数の変数
    unsafe {
        let display = sys::gdk_display_get_default();
        if display.is_null() {
            return None;
        }
        let seat = sys::gdk_display_get_default_seat(display);
        if seat.is_null() {
            return None;
        }
        let device = sys::gdk_seat_get_pointer(seat);
        if device.is_null() {
            return None;
        }
        let (mut x, mut y) = (0, 0);
        sys::gdk_device_get_position(device, std::ptr::null_mut(), &mut x, &mut y);
        // GDK の座標はアプリのピクセル．ポインタのある画面の倍率を掛けてデバイスのピクセルにする
        let monitor = sys::gdk_display_get_monitor_at_point(display, x, y);
        let factor = if monitor.is_null() {
            1
        } else {
            sys::gdk_monitor_get_scale_factor(monitor).max(1)
        };
        Some((x * factor, y * factor))
    }
}

/// 押している修飾キー(Shift・Ctrl・Alt)
pub fn held_modifiers() -> (bool, bool, bool) {
    // SAFETY: init のあとに UI のスレッドで呼ぶ
    let state = unsafe {
        let display = sys::gdk_display_get_default();
        if display.is_null() {
            return (false, false, false);
        }
        sys::gdk_keymap_get_modifier_state(sys::gdk_keymap_get_for_display(display))
    };
    (
        state & sys::GDK_SHIFT_MASK != 0,
        state & sys::GDK_CONTROL_MASK != 0,
        state & sys::GDK_MOD1_MASK != 0,
    )
}

/// デスクトップの外観の設定
#[derive(Debug, Clone, PartialEq, Default)]
pub struct Appearance {
    pub dark: bool,
    pub high_contrast: bool,
    /// アニメーションを出すか
    pub animations: bool,
    /// アクセントカラーの名前(GNOME の accent-color．blue・teal など)．決まっていなければ None
    pub accent: Option<String>,
    /// スクリーンリーダーが動いているか
    pub screen_reader: bool,
    /// 文字の倍率(1 が標準)．デスクトップの拡大の設定(整数倍でないもの)は，ここに出る
    pub text_scale: f32,
}

const INTERFACE_SCHEMA: &CStr = c"org.gnome.desktop.interface";
const ACCESSIBILITY_SCHEMA: &CStr = c"org.gnome.desktop.a11y.applications";

/// GSettings の schema の key を読むラッパー．schema か key が無ければ None(無い schema を開くとプロセスが止まるので，先に確かめる)
fn gsettings(schema: &CStr, key: &CStr) -> Option<*mut sys::GSettings> {
    // SAFETY: 文字列は NUL で終わる定数．schema は確かめたら unref する
    unsafe {
        let source = sys::g_settings_schema_source_get_default();
        if source.is_null() {
            return None;
        }
        let found = sys::g_settings_schema_source_lookup(source, schema.as_ptr(), 1);
        if found.is_null() {
            return None;
        }
        let has = sys::g_settings_schema_has_key(found, key.as_ptr()) != 0;
        sys::g_settings_schema_unref(found);
        if !has {
            return None;
        }
        let settings = sys::g_settings_new(schema.as_ptr());
        (!settings.is_null()).then_some(settings)
    }
}

fn gsettings_string(schema: &CStr, key: &CStr) -> Option<String> {
    let settings = gsettings(schema, key)?;
    // SAFETY: settings は開いたばかりのオブジェクト．返った文字列は写してから g_free する
    unsafe {
        let value = sys::g_settings_get_string(settings, key.as_ptr());
        let text = (!value.is_null()).then(|| CStr::from_ptr(value).to_string_lossy().into_owned());
        sys::g_free(value.cast());
        sys::g_object_unref(settings.cast());
        text
    }
}

fn gsettings_boolean(schema: &CStr, key: &CStr) -> Option<bool> {
    let settings = gsettings(schema, key)?;
    // SAFETY: settings は開いたばかりのオブジェクト
    unsafe {
        let value = sys::g_settings_get_boolean(settings, key.as_ptr()) != 0;
        sys::g_object_unref(settings.cast());
        Some(value)
    }
}

/// デスクトップの外観の設定を読む
pub fn appearance() -> Appearance {
    let mut theme: *mut std::ffi::c_char = std::ptr::null_mut();
    let mut prefers_dark: sys::gboolean = 0;
    let mut animations: sys::gboolean = 1;
    let mut xft_dpi: c_int = -1;
    // SAFETY: init のあとに UI のスレッドで呼ぶ．g_object_get は名前と書き込み先の組を NULL で終える．theme は写してから g_free する
    let theme_name = unsafe {
        let settings = sys::gtk_settings_get_default();
        if !settings.is_null() {
            sys::g_object_get(
                settings.cast(),
                c"gtk-theme-name".as_ptr(),
                &mut theme as *mut *mut std::ffi::c_char,
                c"gtk-application-prefer-dark-theme".as_ptr(),
                &mut prefers_dark as *mut sys::gboolean,
                c"gtk-enable-animations".as_ptr(),
                &mut animations as *mut sys::gboolean,
                c"gtk-xft-dpi".as_ptr(),
                &mut xft_dpi as *mut c_int,
                std::ptr::null::<std::ffi::c_char>(),
            );
        }
        let name = if theme.is_null() {
            String::new()
        } else {
            CStr::from_ptr(theme).to_string_lossy().into_owned()
        };
        sys::g_free(theme.cast());
        name.to_lowercase()
    };
    // GNOME などの「ダーク」は color-scheme．それの無いデスクトップは，GTK のテーマの名前で見分ける
    let scheme = gsettings_string(INTERFACE_SCHEMA, c"color-scheme");
    // GTK_THEME(テーマを環境変数で決める GTK の仕組み．「Adwaita:dark」のように暗い見た目を選べる)は，設定のテーマの名前に出ない
    let forced_theme = std::env::var("GTK_THEME")
        .unwrap_or_default()
        .to_lowercase();
    let dark = scheme.as_deref() == Some("prefer-dark")
        || prefers_dark != 0
        || theme_name.contains("dark")
        || forced_theme.contains("dark");
    let accent = gsettings_string(INTERFACE_SCHEMA, c"accent-color");
    Appearance {
        dark,
        high_contrast: theme_name.contains("highcontrast") || theme_name.contains("high-contrast"),
        animations: animations != 0,
        accent,
        screen_reader: gsettings_boolean(ACCESSIBILITY_SCHEMA, c"screen-reader-enabled")
            .unwrap_or(false),
        text_scale: if xft_dpi > 0 {
            xft_dpi as f32 / XFT_UNITS / BASE_DPI
        } else {
            1.0
        },
    }
}

/// デスクトップの外観の設定が変わったら callback を呼ぶ(GTK のテーマ・ダークの好み・アニメーション・文字の DPI)
pub fn on_appearance_changed(callback: fn()) {
    unsafe extern "C" fn changed(
        _object: sys::gpointer,
        _spec: sys::gpointer,
        data: sys::gpointer,
    ) {
        // SAFETY: data は on_appearance_changed が渡した fn() のポインタ
        let callback: fn() = unsafe { std::mem::transmute::<*mut c_void, fn()>(data) };
        guarded((), callback);
    }
    // SAFETY: init のあとに UI のスレッドで呼ぶ．合図の関数の形は notify の合図(対象・項目・data)に合わせてある
    unsafe {
        let settings = sys::gtk_settings_get_default();
        if settings.is_null() {
            return;
        }
        let handler = std::mem::transmute::<
            unsafe extern "C" fn(sys::gpointer, sys::gpointer, sys::gpointer),
            sys::GCallback,
        >(changed);
        for signal in [
            c"notify::gtk-theme-name",
            c"notify::gtk-application-prefer-dark-theme",
            c"notify::gtk-enable-animations",
            c"notify::gtk-xft-dpi",
        ] {
            sys::g_signal_connect_data(
                settings.cast(),
                signal.as_ptr(),
                handler,
                callback as *mut c_void,
                None,
                0,
            );
        }
    }
}

/// ウィンドウの中を押したときに呼ぶ関数(ウィンドウの中のデバイスのピクセル)
type Press = Box<dyn Fn(i32, i32)>;

/// ポインタの動き
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum PointerEvent {
    /// ウィンドウの中で動いた(ウィンドウの中のデバイスのピクセル)
    Move(i32, i32),
    /// ウィンドウの外に出た
    Leave,
    /// ホイールを回した目盛りの数(奥へ回すと正．細かく回せるホイールやタッチパッドは端数になる)
    Wheel(f32),
}

type Pointer = Box<dyn Fn(PointerEvent)>;

/// ウィンドウの上でのポインタの形(手書きのウィンドウの枠をつかんで大きさを変えられることを示す)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Cursor {
    Default,
    /// 左右に広げる
    ResizeHorizontal,
    /// 上下に広げる
    ResizeVertical,
    /// 左上と右下の角
    ResizeDiagonalDown,
    /// 右上と左下の角
    ResizeDiagonalUp,
}

/// ウィンドウが持つ，描いた画像と押したときに呼ぶ関数．ウィンドウと同じだけ生きる(ウィンドウはプロセスが終わるまで持つので，解放しない)
struct PopupState {
    /// 最後に描いた画像(デバイスのピクセル)
    picture: RefCell<Option<ImageSurface>>,
    /// ウィンドウの中を押した(ウィンドウの中のデバイスのピクセル)
    press: RefCell<Option<Press>>,
    /// 押していた左のボタンを離した(手書きのウィンドウが使う)．押したままウィンドウの外へ出て離しても届く(ウィンドウの外の位置は負やウィンドウより大きい値になる)
    release: RefCell<Option<Press>>,
    /// ポインタがウィンドウの中で動いた・ウィンドウの外に出た・ホイールを回した(パレットと手書きのウィンドウが使う)
    pointer: RefCell<Option<Pointer>>,
    /// 合成(透けるウィンドウ)の無い画面では，画像の透けたところをウィンドウの形から抜く
    shaped: Cell<bool>,
}

/// スクリーンリーダー(Orca など)に text を読み上げてもらう．前の読み上げを打ち切って，今の中身を読ませる．
/// AT-SPI の「知らせ」(object:announcement)として送る．ATK 2.50 からの notification(割り込む強さを付けられる)があればそれを，
/// 無ければ 2.46 からの announcement を使う．どちらも無い古い ATK(Ubuntu 22.04 の 2.36)では何もしない．
/// 読み上げを聞いているものがいなければ，ATK は何も送らない
pub(crate) fn announce(widget: *mut sys::GtkWidget, text: &str) {
    let Ok(text) = CString::new(text) else {
        return;
    };
    // SAFETY: widget は呼び出し側が持つ生きているウィンドウ．返る要素は GTK の持ち物で，ウィンドウと同じだけ生きる．
    // 知らせの名前と引数の並びは ATK の決まりどおり(notification は文字列と強さ，announcement は文字列)．text は呼び出しのあいだ有効
    unsafe {
        let accessible = sys::gtk_widget_get_accessible(widget);
        if accessible.is_null() {
            return;
        }
        let kind = sys::atk_object_get_type();
        if sys::g_signal_lookup(c"notification".as_ptr(), kind) != 0 {
            sys::g_signal_emit_by_name(
                accessible.cast(),
                c"notification".as_ptr(),
                text.as_ptr(),
                ATK_LIVE_ASSERTIVE,
            );
        } else if sys::g_signal_lookup(c"announcement".as_ptr(), kind) != 0 {
            sys::g_signal_emit_by_name(accessible.cast(), c"announcement".as_ptr(), text.as_ptr());
        }
    }
}

/// 枠の無い，フォーカスを奪わない，背景の透けるウィンドウ(候補のウィンドウ・吹き出し・予測のウィンドウ)．
/// 位置と大きさはデバイスのピクセルで受け取る
pub struct Popup {
    widget: *mut sys::GtkWidget,
    state: &'static PopupState,
}

impl Popup {
    pub fn new() -> Option<Self> {
        unsafe extern "C" fn draw(
            widget: *mut sys::GtkWidget,
            cr: *mut sys::cairo_t,
            data: sys::gpointer,
        ) -> sys::gboolean {
            guarded(0, || {
                // SAFETY: data は new が渡した PopupState(解放しない)．cr は GTK が描くあいだ有効
                let state = unsafe { &*(data as *const PopupState) };
                let Some(context) = (unsafe { Context::borrow(cr) }) else {
                    return 0;
                };
                context.clear();
                if let Some(picture) = state.picture.borrow().as_ref() {
                    // SAFETY: widget は合図を出したウィンドウ
                    let factor =
                        f64::from(unsafe { sys::gtk_widget_get_scale_factor(widget) }.max(1));
                    // GTK の描き先はアプリのピクセル．画像はデバイスのピクセルなので，倍率で割って重ねる
                    context.scale(1.0 / factor, 1.0 / factor);
                    context.draw_surface(picture, 0.0, 0.0, 1.0);
                }
                1
            })
        }
        unsafe extern "C" fn press(
            widget: *mut sys::GtkWidget,
            event: *mut sys::GdkEvent,
            data: sys::gpointer,
        ) -> sys::gboolean {
            guarded(0, || {
                // SAFETY: data は new が渡した PopupState．event は合図のあいだ有効
                let state = unsafe { &*(data as *const PopupState) };
                let (mut x, mut y, mut button) = (0.0, 0.0, 0);
                // SAFETY: 書き込み先はこの関数の変数
                let read = unsafe {
                    sys::gdk_event_get_coords(event, &mut x, &mut y) != 0
                        && sys::gdk_event_get_button(event, &mut button) != 0
                };
                // 左のボタンだけを受ける
                if !read || button != 1 {
                    return 0;
                }
                // 続けて素早く押すと，GDK は押した知らせのほかに「2 度押した」「3 度押した」の知らせも同じ合図で送る．
                // 押した回数より多く呼ばないよう，押した知らせだけを受ける(手書きの点や短い線を続けて書いても，線を余分に始めない)
                // SAFETY: event は合図のあいだ有効
                if unsafe { sys::gdk_event_get_event_type(event) } != sys::GDK_BUTTON_PRESS {
                    return 1;
                }
                // SAFETY: widget は合図を出したウィンドウ
                let factor = f64::from(unsafe { sys::gtk_widget_get_scale_factor(widget) }.max(1));
                if let Some(callback) = state.press.borrow().as_ref() {
                    callback((x * factor).round() as i32, (y * factor).round() as i32);
                }
                1
            })
        }
        unsafe extern "C" fn release(
            widget: *mut sys::GtkWidget,
            event: *mut sys::GdkEvent,
            data: sys::gpointer,
        ) -> sys::gboolean {
            guarded(0, || {
                // SAFETY: data は new が渡した PopupState．event は合図のあいだ有効
                let state = unsafe { &*(data as *const PopupState) };
                let (mut x, mut y, mut button) = (0.0, 0.0, 0);
                // SAFETY: 書き込み先はこの関数の変数
                let read = unsafe {
                    sys::gdk_event_get_coords(event, &mut x, &mut y) != 0
                        && sys::gdk_event_get_button(event, &mut button) != 0
                };
                if !read || button != 1 {
                    return 0;
                }
                // SAFETY: widget は合図を出したウィンドウ
                let factor = f64::from(unsafe { sys::gtk_widget_get_scale_factor(widget) }.max(1));
                if let Some(callback) = state.release.borrow().as_ref() {
                    callback((x * factor).round() as i32, (y * factor).round() as i32);
                }
                1
            })
        }
        unsafe extern "C" fn pointer(
            widget: *mut sys::GtkWidget,
            event: *mut sys::GdkEvent,
            data: sys::gpointer,
        ) -> sys::gboolean {
            guarded(0, || {
                // SAFETY: data は new が渡した PopupState．event は合図のあいだ有効
                let state = unsafe { &*(data as *const PopupState) };
                let (mut x, mut y) = (0.0, 0.0);
                // SAFETY: 書き込み先はこの関数の変数
                if unsafe { sys::gdk_event_get_coords(event, &mut x, &mut y) } == 0 {
                    return 0;
                }
                // SAFETY: widget は合図を出したウィンドウ
                let factor = f64::from(unsafe { sys::gtk_widget_get_scale_factor(widget) }.max(1));
                if let Some(callback) = state.pointer.borrow().as_ref() {
                    callback(PointerEvent::Move(
                        (x * factor).round() as i32,
                        (y * factor).round() as i32,
                    ));
                }
                0
            })
        }
        unsafe extern "C" fn leave(
            _widget: *mut sys::GtkWidget,
            _event: *mut sys::GdkEvent,
            data: sys::gpointer,
        ) -> sys::gboolean {
            guarded(0, || {
                // SAFETY: data は new が渡した PopupState
                let state = unsafe { &*(data as *const PopupState) };
                if let Some(callback) = state.pointer.borrow().as_ref() {
                    callback(PointerEvent::Leave);
                }
                0
            })
        }
        unsafe extern "C" fn scroll(
            _widget: *mut sys::GtkWidget,
            event: *mut sys::GdkEvent,
            data: sys::gpointer,
        ) -> sys::gboolean {
            guarded(0, || {
                // SAFETY: data は new が渡した PopupState．event は合図のあいだ有効
                let state = unsafe { &*(data as *const PopupState) };
                let (mut dx, mut dy, mut direction) = (0.0, 0.0, 0);
                // 細かく回せるホイールとタッチパッドは回した量，ふつうのホイールは向きで届く．下へ回すと正なので，奥(上)を正にする
                // SAFETY: 書き込み先はこの関数の変数
                let notches = unsafe {
                    if sys::gdk_event_get_scroll_deltas(event, &mut dx, &mut dy) != 0 {
                        -dy as f32
                    } else if sys::gdk_event_get_scroll_direction(event, &mut direction) != 0 {
                        match direction {
                            sys::GDK_SCROLL_UP => 1.0,
                            sys::GDK_SCROLL_DOWN => -1.0,
                            _ => 0.0,
                        }
                    } else {
                        0.0
                    }
                };
                if notches != 0.0 {
                    if let Some(callback) = state.pointer.borrow().as_ref() {
                        callback(PointerEvent::Wheel(notches));
                    }
                }
                1
            })
        }
        let state: &'static PopupState = Box::leak(Box::new(PopupState {
            picture: RefCell::new(None),
            press: RefCell::new(None),
            release: RefCell::new(None),
            pointer: RefCell::new(None),
            shaped: Cell::new(false),
        }));
        // SAFETY: init のあとに UI のスレッドで呼ぶ．作ったウィンドウは GTK が持ち，プロセスが終わるまで消さない．
        // 合図の関数の形は draw(ウィンドウ・cairo_t・data)と button-press-event(ウィンドウ・事象・data)に合わせてある
        unsafe {
            let widget = sys::gtk_window_new(sys::GTK_WINDOW_POPUP);
            if widget.is_null() {
                return None;
            }
            sys::gtk_window_set_accept_focus(widget, 0);
            sys::gtk_window_set_focus_on_map(widget, 0);
            sys::gtk_window_set_keep_above(widget, 1);
            sys::gtk_widget_set_app_paintable(widget, 1);
            let screen = sys::gdk_screen_get_default();
            if !screen.is_null() {
                let visual = sys::gdk_screen_get_rgba_visual(screen);
                if !visual.is_null() {
                    sys::gtk_widget_set_visual(widget, visual);
                }
                state.shaped.set(sys::gdk_screen_is_composited(screen) == 0);
            }
            sys::gtk_widget_add_events(
                widget,
                sys::GDK_BUTTON_PRESS_MASK
                    | sys::GDK_BUTTON_RELEASE_MASK
                    | sys::GDK_POINTER_MOTION_MASK
                    | sys::GDK_LEAVE_NOTIFY_MASK
                    | sys::GDK_SCROLL_MASK
                    | sys::GDK_SMOOTH_SCROLL_MASK,
            );
            let data = state as *const PopupState as sys::gpointer;
            sys::g_signal_connect_data(
                widget.cast(),
                c"draw".as_ptr(),
                std::mem::transmute::<
                    unsafe extern "C" fn(
                        *mut sys::GtkWidget,
                        *mut sys::cairo_t,
                        sys::gpointer,
                    ) -> sys::gboolean,
                    sys::GCallback,
                >(draw),
                data,
                None,
                0,
            );
            sys::g_signal_connect_data(
                widget.cast(),
                c"button-press-event".as_ptr(),
                std::mem::transmute::<
                    unsafe extern "C" fn(
                        *mut sys::GtkWidget,
                        *mut sys::GdkEvent,
                        sys::gpointer,
                    ) -> sys::gboolean,
                    sys::GCallback,
                >(press),
                data,
                None,
                0,
            );
            type EventHandler = unsafe extern "C" fn(
                *mut sys::GtkWidget,
                *mut sys::GdkEvent,
                sys::gpointer,
            ) -> sys::gboolean;
            let handlers: [(&CStr, EventHandler); 4] = [
                (c"button-release-event", release),
                (c"motion-notify-event", pointer),
                (c"leave-notify-event", leave),
                (c"scroll-event", scroll),
            ];
            for (signal, handler) in handlers {
                sys::g_signal_connect_data(
                    widget.cast(),
                    signal.as_ptr(),
                    std::mem::transmute::<EventHandler, sys::GCallback>(handler),
                    data,
                    None,
                    0,
                );
            }
            sys::gtk_widget_realize(widget);
            Some(Self { widget, state })
        }
    }

    /// ウィンドウの中を押したときに呼ぶ関数(ウィンドウの中のデバイスのピクセル)
    pub fn on_press(&self, callback: impl Fn(i32, i32) + 'static) {
        *self.state.press.borrow_mut() = Some(Box::new(callback));
    }

    /// 押していた左のボタンを離したときに呼ぶ関数(ウィンドウの中のデバイスのピクセル．ウィンドウの外で離すと，ウィンドウの外の位置になる)．
    /// X は，ウィンドウの中で押したボタンを離すまで，ポインタの動きと離した知らせをそのウィンドウに届ける
    pub fn on_release(&self, callback: impl Fn(i32, i32) + 'static) {
        *self.state.release.borrow_mut() = Some(Box::new(callback));
    }

    /// ウィンドウの上でのポインタの形を変える
    pub fn set_cursor(&self, cursor: Cursor) {
        // CSS の cursor の名前(GDK が X のカーソルに引き当てる)
        let name = match cursor {
            Cursor::Default => c"default",
            Cursor::ResizeHorizontal => c"ew-resize",
            Cursor::ResizeVertical => c"ns-resize",
            Cursor::ResizeDiagonalDown => c"nwse-resize",
            Cursor::ResizeDiagonalUp => c"nesw-resize",
        };
        // SAFETY: widget はこのウィンドウ．realize してあるので GDK のウィンドウがある．作ったカーソルはウィンドウが参照を持つので，渡したあと unref する
        unsafe {
            let window = sys::gtk_widget_get_window(self.widget);
            let display = sys::gdk_display_get_default();
            if window.is_null() || display.is_null() {
                return;
            }
            let cursor = sys::gdk_cursor_new_from_name(display, name.as_ptr());
            // 名前のカーソルがテーマに無ければ NULL(ウィンドウの既定のカーソルに戻る)
            sys::gdk_window_set_cursor(window, cursor);
            if !cursor.is_null() {
                sys::g_object_unref(cursor.cast());
            }
        }
    }

    /// ウィンドウの左上(画面の上のデバイスのピクセル)．分からなければ None
    pub fn origin(&self) -> Option<(i32, i32)> {
        let (mut left, mut top) = (0, 0);
        // SAFETY: widget はこのウィンドウ．realize してあるので GDK のウィンドウがある．書き込み先はこの関数の変数
        unsafe {
            let window = sys::gtk_widget_get_window(self.widget);
            if window.is_null() {
                return None;
            }
            sys::gdk_window_get_origin(window, &mut left, &mut top);
        }
        let factor = self.scale_factor();
        Some((left * factor, top * factor))
    }

    /// ポインタがウィンドウの中で動いた・外に出た・ホイールを回したときに呼ぶ関数
    pub fn on_pointer(&self, callback: impl Fn(PointerEvent) + 'static) {
        *self.state.pointer.borrow_mut() = Some(Box::new(callback));
    }

    /// ポインタの今の位置(ウィンドウの中のデバイスのピクセル)．分からなければ None
    pub fn pointer_position(&self) -> Option<(i32, i32)> {
        let (x, y) = pointer_position()?;
        let (mut left, mut top) = (0, 0);
        // SAFETY: widget はこのウィンドウ．realize してあるので GDK のウィンドウがある．書き込み先はこの関数の変数
        unsafe {
            let window = sys::gtk_widget_get_window(self.widget);
            if window.is_null() {
                return None;
            }
            sys::gdk_window_get_origin(window, &mut left, &mut top);
        }
        let factor = self.scale_factor();
        Some((x - left * factor, y - top * factor))
    }

    /// このウィンドウを押しても受けず，下のウィンドウ(入力先のアプリ)に通す
    pub fn pass_clicks_through(&self) {
        // SAFETY: widget はこのウィンドウ．空の範囲は渡したあと destroy する(GTK が写して持つ)
        unsafe {
            let region = sys::cairo_region_create();
            sys::gtk_widget_input_shape_combine_region(self.widget, region);
            sys::cairo_region_destroy(region);
        }
    }

    /// スクリーンリーダーに text を読み上げてもらう(announce)
    pub fn announce(&self, text: &str) {
        announce(self.widget, text);
    }

    /// 画面の倍率(整数)
    pub fn scale_factor(&self) -> i32 {
        // SAFETY: widget はこのウィンドウ
        unsafe { sys::gtk_widget_get_scale_factor(self.widget) }.max(1)
    }

    /// ウィンドウを rect(デバイスのピクセル)に出す
    pub fn show_at(&self, rect: ScreenRect) {
        let factor = self.scale_factor();
        // SAFETY: widget はこのウィンドウ
        unsafe {
            sys::gtk_window_move(self.widget, rect.x / factor, rect.y / factor);
            sys::gtk_window_resize(
                self.widget,
                (rect.width + factor - 1) / factor,
                (rect.height + factor - 1) / factor,
            );
            sys::gtk_widget_show(self.widget);
        }
    }

    pub fn hide(&self) {
        // SAFETY: widget はこのウィンドウ
        unsafe { sys::gtk_widget_hide(self.widget) };
    }

    /// 出しているウィンドウを最前面に付け直す
    pub fn raise(&self) {
        // SAFETY: widget はこのウィンドウ．realize してあるので GDK のウィンドウがある
        unsafe {
            let window = sys::gtk_widget_get_window(self.widget);
            if !window.is_null() {
                sys::gdk_window_raise(window);
            }
        }
    }

    /// ウィンドウの中身を picture(デバイスのピクセル)に替える
    pub fn present(&self, picture: ImageSurface) {
        // SAFETY: widget はこのウィンドウ．作った範囲は渡したあと destroy する
        unsafe {
            if self.state.shaped.get() && self.scale_factor() == 1 {
                let region = sys::gdk_cairo_region_create_from_surface(picture.as_ptr());
                sys::gtk_widget_shape_combine_region(self.widget, region);
                sys::cairo_region_destroy(region);
            }
            *self.state.picture.borrow_mut() = Some(picture);
            sys::gtk_widget_queue_draw(self.widget);
        }
    }
}
