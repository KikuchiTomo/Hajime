//! 設定の画面のウィンドウと，その中の打つ欄(Windows の Win32 のウィンドウと，枠の無い EDIT に当たる)．
//! ウィンドウは最後に描いた画像を持ち，GTK が描き直しを求めたらその画像を出す．ポインター・キー・大きさの変化は Event にして，
//! ウィンドウを作ったときに受け取った関数に渡す．位置と大きさはデバイスのピクセル(GTK のアプリのピクセル × 画面の倍率)で扱う．
//! どの関数も，gtk::init を呼んだスレッド(UI のスレッド)から呼ぶ
#![allow(unsafe_code)]

use crate::cairo::{Context, ImageSurface};
use crate::gtk::ScreenRect;
use crate::sys;
use std::cell::{Cell, RefCell};
use std::ffi::{c_int, CStr, CString};

/// ウィンドウと欄の状態を GObject に結び付ける名前(GObject を消すときに一緒に放す)
const WINDOW_DATA: &CStr = c"hajime-window";
const ENTRY_DATA: &CStr = c"hajime-entry";
/// 打つ欄に付ける CSS のクラス(gtk::set_stylesheet で見た目を決める)
const ENTRY_CLASS: &CStr = c"hajime-field";
/// ホイールの 1 段(Windows の WHEEL_DELTA と同じ)
pub const WHEEL_STEP: i32 = 120;
/// 続けて押したとみなす，2 回の押した位置の隔たり(アプリのピクセル．GTK の gtk-double-click-distance の既定)
const DOUBLE_CLICK_DISTANCE: f64 = 5.0;
/// 続けて押したとみなす間隔(ミリ秒)が読めないときの値(GTK の gtk-double-click-time の既定)
const DOUBLE_CLICK_TIME: u32 = 400;

const KEY_TAB: u32 = 0xff09;
const KEY_LEFT_TAB: u32 = 0xfe20;
const KEY_ESCAPE: u32 = 0xff1b;

/// GTK から呼ばれる関数の中で起きた panic を外(C の呼び出し元)へ出さない
fn guarded<T>(fallback: T, action: impl FnOnce() -> T) -> T {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(action)).unwrap_or(fallback)
}

/// 押したキー
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Key {
    /// GDK のキーの番号(gdk/gdkkeysyms.h)
    pub keyval: u32,
    /// キーの位置(X11 のキーコード)
    pub keycode: u16,
    /// 修飾キーを押していないときにそのキーで打てる文字(無ければ None)
    pub character: Option<char>,
    pub shift: bool,
    pub control: bool,
    pub alt: bool,
}

/// ウィンドウに起きたこと．座標はウィンドウの中のデバイスのピクセル
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Event {
    /// ウィンドウの大きさが変わった
    Resized,
    Motion {
        x: i32,
        y: i32,
    },
    /// ポインターがウィンドウ(か，ウィンドウの中の打つ欄でないところ)から出た
    Leave,
    /// ボタン(1 が左，3 が右)を押した．double は続けて 2 回目に押したとき
    Press {
        x: i32,
        y: i32,
        button: u32,
        double: bool,
    },
    Release {
        x: i32,
        y: i32,
        button: u32,
    },
    /// ホイールを回した．x と y は画面の上の位置，delta は上へ回すと正(1 段が WHEEL_STEP)
    Scroll {
        x: i32,
        y: i32,
        delta: i32,
    },
    /// 打つ欄にフォーカスが無いときに押したキー
    Key(Key),
    /// ウィンドウが前に出た・後ろに回った
    Active(bool),
    /// 閉じるボタンを押した
    Close,
    /// 画面の倍率が変わった
    ScaleChanged,
}

type Handler = Box<dyn Fn(&Event) -> bool>;

/// 前に押したボタン(続けて押したかを決める)
#[derive(Clone, Copy, Default)]
struct LastPress {
    time: u32,
    x: f64,
    y: f64,
    button: u32,
    /// 前の押しを 2 回目として渡した(3 回目を 2 回目にしない)
    doubled: bool,
}

/// ウィンドウが持つもの．GObject に結び付け，ウィンドウを消すときに放す
struct WindowState {
    handler: Handler,
    /// 最後に描いた画像(デバイスのピクセル)
    picture: RefCell<Option<ImageSurface>>,
    /// 打つ欄を置く入れ物(開いた一覧のウィンドウには無い)
    layout: *mut sys::GtkWidget,
    last_press: Cell<LastPress>,
    /// 最後に知らせた大きさ(アプリのピクセル)
    size: Cell<(c_int, c_int)>,
}

/// ウィンドウの種類
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    /// 枠のあるふつうのウィンドウ．resizable なら大きさを変えられる
    Normal { resizable: bool },
    /// 枠の無い，フォーカスを奪わないウィンドウ(開いた一覧)
    Popup,
}

pub struct Window {
    widget: *mut sys::GtkWidget,
    state: *const WindowState,
    kind: Kind,
}

type EventCallback =
    unsafe extern "C" fn(*mut sys::GtkWidget, *mut sys::GdkEvent, sys::gpointer) -> sys::gboolean;

/// 合図に関数をつなぐ
///
/// # Safety
/// widget は生きている部品．handler の形は signal の合図の引数に合っていること．data は部品が生きているあいだ有効なこと
unsafe fn connect(
    widget: *mut sys::GtkWidget,
    signal: &CStr,
    handler: sys::GCallback,
    data: sys::gpointer,
    after: bool,
) {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe {
        sys::g_signal_connect_data(
            widget.cast(),
            signal.as_ptr(),
            handler,
            data,
            None,
            if after { sys::G_CONNECT_AFTER } else { 0 },
        );
    }
}

/// 事象の合図(部品・事象・data)に関数をつなぐ
///
/// # Safety
/// connect と同じ．signal は事象の合図(〜-event)であること
unsafe fn connect_event(
    widget: *mut sys::GtkWidget,
    signal: &CStr,
    handler: EventCallback,
    data: sys::gpointer,
    after: bool,
) {
    // SAFETY: 事象の合図の関数の形に合っている
    unsafe {
        connect(
            widget,
            signal,
            std::mem::transmute::<EventCallback, sys::GCallback>(handler),
            data,
            after,
        );
    }
}

/// ウィンドウの倍率(整数)
///
/// # Safety
/// widget は生きている部品
unsafe fn factor(widget: *mut sys::GtkWidget) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { sys::gtk_widget_get_scale_factor(widget) }.max(1)
}

/// ウィンドウの中の左上の，画面の上の位置(アプリのピクセル)
///
/// # Safety
/// toplevel は生きているウィンドウ
unsafe fn origin(toplevel: *mut sys::GtkWidget) -> (c_int, c_int) {
    let (mut x, mut y) = (0, 0);
    // SAFETY: 呼ぶ側の約束どおり．書き込み先はこの関数の変数
    unsafe {
        let window = sys::gtk_widget_get_window(toplevel);
        if !window.is_null() {
            sys::gdk_window_get_origin(window, &mut x, &mut y);
        }
    }
    (x, y)
}

/// 事象の起きた位置を，toplevel の中のデバイスのピクセルにする．
/// 事象はウィンドウの中の部品(入れ物・打つ欄)の座標で届くことがあるので，画面の上の位置から求める
///
/// # Safety
/// toplevel は生きているウィンドウ，event は合図のあいだ有効な事象
unsafe fn point(toplevel: *mut sys::GtkWidget, event: *const sys::GdkEvent) -> Option<(i32, i32)> {
    let (mut x, mut y) = (0.0, 0.0);
    // SAFETY: 呼ぶ側の約束どおり
    unsafe {
        if sys::gdk_event_get_root_coords(event, &mut x, &mut y) == 0 {
            return None;
        }
        let (left, top) = origin(toplevel);
        let factor = f64::from(factor(toplevel));
        Some((
            ((x - f64::from(left)) * factor).round() as i32,
            ((y - f64::from(top)) * factor).round() as i32,
        ))
    }
}

/// 事象の起きた位置(画面の上のデバイスのピクセル)
///
/// # Safety
/// point と同じ
unsafe fn root_point(
    toplevel: *mut sys::GtkWidget,
    event: *const sys::GdkEvent,
) -> Option<(i32, i32)> {
    let (mut x, mut y) = (0.0, 0.0);
    // SAFETY: 呼ぶ側の約束どおり
    unsafe {
        if sys::gdk_event_get_root_coords(event, &mut x, &mut y) == 0 {
            return None;
        }
        let factor = f64::from(factor(toplevel));
        Some(((x * factor).round() as i32, (y * factor).round() as i32))
    }
}

/// 事象からキーを読む
///
/// # Safety
/// event は合図のあいだ有効なキーの事象
unsafe fn key(event: *const sys::GdkEvent) -> Key {
    let (mut keyval, mut keycode, mut state) = (0, 0u16, 0);
    // SAFETY: 呼ぶ側の約束どおり．書き込み先はこの関数の変数
    unsafe {
        sys::gdk_event_get_keyval(event, &mut keyval);
        sys::gdk_event_get_keycode(event, &mut keycode);
        sys::gdk_event_get_state(event, &mut state);
    }
    // Shift などを押していないときにそのキーで打てる文字(Shift+1 でも「1」)．キーの書き方は修飾キーとキーを分けて書くため
    // SAFETY: init のあとに UI のスレッドで呼ぶ．引く鍵はこの関数の変数
    let base = unsafe {
        let display = sys::gdk_display_get_default();
        if display.is_null() {
            0
        } else {
            sys::gdk_keymap_lookup_key(
                sys::gdk_keymap_get_for_display(display),
                &sys::GdkKeymapKey {
                    keycode: u32::from(keycode),
                    group: 0,
                    level: 0,
                },
            )
        }
    };
    // SAFETY: 引数は値だけ
    let character = char::from_u32(unsafe {
        sys::gdk_keyval_to_unicode(if base == 0 { keyval } else { base })
    })
    .filter(|character| *character != '\0');
    Key {
        keyval,
        keycode,
        character,
        shift: state & sys::GDK_SHIFT_MASK != 0,
        control: state & sys::GDK_CONTROL_MASK != 0,
        alt: state & sys::GDK_MOD1_MASK != 0,
    }
}

/// 続けて押したとみなす間隔(ミリ秒)
fn double_click_time() -> u32 {
    let mut time: c_int = -1;
    // SAFETY: init のあとに UI のスレッドで呼ぶ．g_object_get は名前と書き込み先の組を NULL で終える
    unsafe {
        let settings = sys::gtk_settings_get_default();
        if !settings.is_null() {
            sys::g_object_get(
                settings.cast(),
                c"gtk-double-click-time".as_ptr(),
                &mut time as *mut c_int,
                std::ptr::null::<std::ffi::c_char>(),
            );
        }
    }
    u32::try_from(time).unwrap_or(DOUBLE_CLICK_TIME)
}

/// ウィンドウの合図を受ける関数．data は WindowState(ウィンドウが生きているあいだ有効)
mod window_signals {
    use super::*;

    /// # Safety
    /// data は Window::new が渡した WindowState
    unsafe fn state<'a>(data: sys::gpointer) -> &'a WindowState {
        // SAFETY: 呼ぶ側の約束どおり．状態はウィンドウを消すまで放さない
        unsafe { &*(data as *const WindowState) }
    }

    pub unsafe extern "C" fn draw(
        widget: *mut sys::GtkWidget,
        cr: *mut sys::cairo_t,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態．cr は GTK が描くあいだ有効．widget は合図を出した部品
            unsafe {
                let state = state(data);
                let Some(context) = Context::borrow(cr) else {
                    return 0;
                };
                if let Some(picture) = state.picture.borrow().as_ref() {
                    let factor = f64::from(factor(widget));
                    // GTK の描き先はアプリのピクセル．画像はデバイスのピクセルなので，倍率で割って重ねる
                    context.save();
                    context.scale(1.0 / factor, 1.0 / factor);
                    context.draw_surface(picture, 0.0, 0.0, 1.0);
                    context.restore();
                }
            }
            // ウィンドウの中の打つ欄は，このあと GTK が画像の上に描く
            0
        })
    }

    pub unsafe extern "C" fn size_allocate(
        widget: *mut sys::GtkWidget,
        _allocation: *mut sys::GdkRectangle,
        data: sys::gpointer,
    ) {
        guarded((), || {
            // SAFETY: data はウィンドウの状態．widget は合図を出した部品
            unsafe {
                let state = state(data);
                let size = (
                    sys::gtk_widget_get_allocated_width(widget),
                    sys::gtk_widget_get_allocated_height(widget),
                );
                if state.size.replace(size) != size {
                    (state.handler)(&Event::Resized);
                }
            }
        });
    }

    pub unsafe extern "C" fn motion(
        widget: *mut sys::GtkWidget,
        event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態．widget は合図を出したウィンドウ，event は合図のあいだ有効
            unsafe {
                if let Some((x, y)) = point(widget, event) {
                    (state(data).handler)(&Event::Motion { x, y });
                }
            }
            1
        })
    }

    pub unsafe extern "C" fn leave(
        _widget: *mut sys::GtkWidget,
        _event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態
            unsafe { (state(data).handler)(&Event::Leave) };
            0
        })
    }

    pub unsafe extern "C" fn press(
        widget: *mut sys::GtkWidget,
        event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態．widget は合図を出したウィンドウ，event は合図のあいだ有効
            unsafe {
                let state = state(data);
                // GDK は 2 回目の押しのあとに「2 回押した」の事象も送る．押した回数は自分で数えるので，それは捨てる
                if sys::gdk_event_get_event_type(event) != sys::GDK_BUTTON_PRESS {
                    return 1;
                }
                let mut button = 0;
                let (mut root_x, mut root_y) = (0.0, 0.0);
                if sys::gdk_event_get_button(event, &mut button) == 0
                    || sys::gdk_event_get_root_coords(event, &mut root_x, &mut root_y) == 0
                {
                    return 0;
                }
                let Some((x, y)) = point(widget, event) else {
                    return 0;
                };
                let time = sys::gdk_event_get_time(event);
                let last = state.last_press.get();
                let double = !last.doubled
                    && last.button == button
                    && time.wrapping_sub(last.time) <= double_click_time()
                    && (root_x - last.x).abs() <= DOUBLE_CLICK_DISTANCE
                    && (root_y - last.y).abs() <= DOUBLE_CLICK_DISTANCE;
                state.last_press.set(LastPress {
                    time,
                    x: root_x,
                    y: root_y,
                    button,
                    doubled: double,
                });
                (state.handler)(&Event::Press {
                    x,
                    y,
                    button,
                    double,
                });
            }
            1
        })
    }

    pub unsafe extern "C" fn release(
        widget: *mut sys::GtkWidget,
        event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態．widget は合図を出したウィンドウ，event は合図のあいだ有効
            unsafe {
                let mut button = 0;
                if sys::gdk_event_get_button(event, &mut button) == 0 {
                    return 0;
                }
                if let Some((x, y)) = point(widget, event) {
                    (state(data).handler)(&Event::Release { x, y, button });
                }
            }
            1
        })
    }

    pub unsafe extern "C" fn scroll(
        widget: *mut sys::GtkWidget,
        event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態．widget は合図を出したウィンドウ，event は合図のあいだ有効
            unsafe {
                let mut direction = 0;
                let (mut delta_x, mut delta_y) = (0.0, 0.0);
                let delta =
                    if sys::gdk_event_get_scroll_deltas(event, &mut delta_x, &mut delta_y) != 0 {
                        // なめらかに送る装置(タッチパッド)は，1 段に満たない量を何度も知らせる．下へ送ると正
                        (-delta_y * f64::from(WHEEL_STEP)).round() as i32
                    } else if sys::gdk_event_get_scroll_direction(event, &mut direction) != 0 {
                        match direction {
                            sys::GDK_SCROLL_UP => WHEEL_STEP,
                            sys::GDK_SCROLL_DOWN => -WHEEL_STEP,
                            _ => 0,
                        }
                    } else {
                        0
                    };
                if delta == 0 {
                    return 0;
                }
                if let Some((x, y)) = root_point(widget, event) {
                    (state(data).handler)(&Event::Scroll { x, y, delta });
                }
            }
            1
        })
    }

    /// ウィンドウのキーの合図．GTK がフォーカスのある部品に渡す前に呼ばれる
    pub unsafe extern "C" fn key_press(
        widget: *mut sys::GtkWidget,
        event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態．widget は合図を出したウィンドウ，event は合図のあいだ有効
            unsafe {
                let focus = sys::gtk_window_get_focus(widget);
                if let Some(entry) = entry_state(focus) {
                    // キーを記録しているあいだは，入力メソッドと欄より先に受け取る
                    if entry.capture.get() {
                        (entry.handler)(&FieldEvent::Key(key(event)));
                        return 1;
                    }
                    // 打つ欄にフォーカスがあれば，欄(と入力メソッド)に任せる
                    return 0;
                }
                (state(data).handler)(&Event::Key(key(event)));
            }
            // フォーカスの移り方は自分で持つので，GTK の既定の扱い(Tab で部品を移るなど)には渡さない
            1
        })
    }

    /// 打つ欄が使わなかったキー(ウィンドウの中の入れ物に回ってくる)
    pub unsafe extern "C" fn unused_key(
        widget: *mut sys::GtkWidget,
        event: *mut sys::GdkEvent,
        _data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: widget は合図を出した入れ物，event は合図のあいだ有効
            unsafe {
                let toplevel = sys::gtk_widget_get_toplevel(widget);
                let Some(entry) = entry_state(sys::gtk_window_get_focus(toplevel)) else {
                    return 0;
                };
                let key = key(event);
                match key.keyval {
                    KEY_TAB | KEY_LEFT_TAB => {
                        (entry.handler)(&FieldEvent::Tab {
                            shift: key.shift || key.keyval == KEY_LEFT_TAB,
                        });
                    }
                    KEY_ESCAPE => {
                        (entry.handler)(&FieldEvent::Escape);
                    }
                    _ => {}
                }
            }
            // 欄が使わなかった矢印のキーなどで，GTK がフォーカスをほかの欄へ移さないようにする
            1
        })
    }

    pub unsafe extern "C" fn focus_in(
        _widget: *mut sys::GtkWidget,
        _event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態
            unsafe { (state(data).handler)(&Event::Active(true)) };
            0
        })
    }

    pub unsafe extern "C" fn focus_out(
        _widget: *mut sys::GtkWidget,
        _event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data はウィンドウの状態
            unsafe { (state(data).handler)(&Event::Active(false)) };
            0
        })
    }

    pub unsafe extern "C" fn delete(
        _widget: *mut sys::GtkWidget,
        _event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(1, || {
            // SAFETY: data はウィンドウの状態
            unsafe { (state(data).handler)(&Event::Close) };
            // ウィンドウを消すのは受け取った側(Window を drop する)．GTK の既定の扱いでは消さない
            1
        })
    }

    pub unsafe extern "C" fn scale_changed(
        _object: sys::gpointer,
        _spec: sys::gpointer,
        data: sys::gpointer,
    ) {
        guarded((), || {
            // SAFETY: data はウィンドウの状態
            unsafe { (state(data).handler)(&Event::ScaleChanged) };
        });
    }

    pub unsafe extern "C" fn free(data: sys::gpointer) {
        // SAFETY: data は Window::new が Box::into_raw で渡した状態．GObject を消すときに 1 度だけ呼ばれる
        drop(unsafe { Box::from_raw(data as *mut WindowState) });
    }
}

impl Window {
    /// ウィンドウを作る(見せるのは show)．parent は開いた一覧の持ち主のウィンドウ．handler はウィンドウに起きたことを受け取り，扱ったら true を返す
    pub fn new(
        kind: Kind,
        title: &str,
        parent: Option<&Window>,
        handler: impl Fn(&Event) -> bool + 'static,
    ) -> Option<Self> {
        let title = CString::new(title).ok()?;
        let popup = kind == Kind::Popup;
        // SAFETY: init のあとに UI のスレッドで呼ぶ．作ったウィンドウは Window が参照を持ち，drop で消す．
        // 状態はウィンドウに結び付け，ウィンドウを消すときに放す．合図の関数の形は，それぞれの合図の引数に合わせてある
        unsafe {
            let widget = sys::gtk_window_new(if popup {
                sys::GTK_WINDOW_POPUP
            } else {
                sys::GTK_WINDOW_TOPLEVEL
            });
            if widget.is_null() {
                return None;
            }
            sys::g_object_ref(widget.cast());
            let layout = if popup {
                std::ptr::null_mut()
            } else {
                sys::gtk_layout_new(std::ptr::null_mut(), std::ptr::null_mut())
            };
            let state = Box::into_raw(Box::new(WindowState {
                handler: Box::new(handler),
                picture: RefCell::new(None),
                layout,
                last_press: Cell::new(LastPress::default()),
                size: Cell::new((0, 0)),
            }));
            let data: sys::gpointer = state.cast();
            sys::g_object_set_data_full(
                widget.cast(),
                WINDOW_DATA.as_ptr(),
                data,
                Some(window_signals::free),
            );
            let pointer_events = sys::GDK_POINTER_MOTION_MASK
                | sys::GDK_BUTTON_PRESS_MASK
                | sys::GDK_BUTTON_RELEASE_MASK
                | sys::GDK_SCROLL_MASK
                | sys::GDK_LEAVE_NOTIFY_MASK;
            sys::gtk_widget_add_events(
                widget,
                pointer_events | sys::GDK_KEY_PRESS_MASK | sys::GDK_FOCUS_CHANGE_MASK,
            );
            let draw = std::mem::transmute::<
                unsafe extern "C" fn(
                    *mut sys::GtkWidget,
                    *mut sys::cairo_t,
                    sys::gpointer,
                ) -> sys::gboolean,
                sys::GCallback,
            >(window_signals::draw);
            if popup {
                sys::gtk_window_set_accept_focus(widget, 0);
                sys::gtk_window_set_focus_on_map(widget, 0);
                sys::gtk_window_set_type_hint(widget, sys::GDK_WINDOW_TYPE_HINT_COMBO);
                sys::gtk_widget_set_app_paintable(widget, 1);
                if let Some(parent) = parent {
                    sys::gtk_window_set_transient_for(widget, parent.widget);
                }
                connect(widget, c"draw", draw, data, false);
            } else {
                sys::gtk_window_set_title(widget, title.as_ptr());
                if let Kind::Normal { resizable } = kind {
                    sys::gtk_window_set_resizable(widget, sys::gboolean::from(resizable));
                }
                sys::gtk_widget_add_events(layout, pointer_events);
                sys::gtk_container_add(widget, layout);
                sys::gtk_widget_show(layout);
                connect(layout, c"draw", draw, data, false);
                connect_event(
                    layout,
                    c"leave-notify-event",
                    window_signals::leave,
                    data,
                    false,
                );
                connect_event(
                    layout,
                    c"key-press-event",
                    window_signals::unused_key,
                    data,
                    false,
                );
                connect_event(
                    widget,
                    c"key-press-event",
                    window_signals::key_press,
                    data,
                    false,
                );
                connect_event(
                    widget,
                    c"focus-in-event",
                    window_signals::focus_in,
                    data,
                    false,
                );
                connect_event(
                    widget,
                    c"focus-out-event",
                    window_signals::focus_out,
                    data,
                    false,
                );
                connect_event(widget, c"delete-event", window_signals::delete, data, false);
                connect(
                    widget,
                    c"notify::scale-factor",
                    std::mem::transmute::<
                        unsafe extern "C" fn(sys::gpointer, sys::gpointer, sys::gpointer),
                        sys::GCallback,
                    >(window_signals::scale_changed),
                    data,
                    false,
                );
            }
            connect(
                widget,
                c"size-allocate",
                std::mem::transmute::<
                    unsafe extern "C" fn(
                        *mut sys::GtkWidget,
                        *mut sys::GdkRectangle,
                        sys::gpointer,
                    ),
                    sys::GCallback,
                >(window_signals::size_allocate),
                data,
                false,
            );
            connect_event(
                widget,
                c"motion-notify-event",
                window_signals::motion,
                data,
                false,
            );
            connect_event(
                widget,
                c"leave-notify-event",
                window_signals::leave,
                data,
                false,
            );
            connect_event(
                widget,
                c"button-press-event",
                window_signals::press,
                data,
                false,
            );
            connect_event(
                widget,
                c"button-release-event",
                window_signals::release,
                data,
                false,
            );
            connect_event(widget, c"scroll-event", window_signals::scroll, data, false);
            sys::gtk_widget_realize(widget);
            Some(Self {
                widget,
                state,
                kind,
            })
        }
    }

    fn state(&self) -> &WindowState {
        // SAFETY: 状態はウィンドウに結び付けてあり，この型がウィンドウの参照を持つあいだ放されない
        unsafe { &*self.state }
    }

    /// 画面の倍率(整数)
    pub fn scale_factor(&self) -> i32 {
        // SAFETY: widget はこのウィンドウ
        unsafe { factor(self.widget) }
    }

    /// ウィンドウの中の大きさ(デバイスのピクセル)
    pub fn size(&self) -> (i32, i32) {
        let factor = self.scale_factor();
        // SAFETY: widget はこのウィンドウ
        unsafe {
            (
                sys::gtk_widget_get_allocated_width(self.widget) * factor,
                sys::gtk_widget_get_allocated_height(self.widget) * factor,
            )
        }
    }

    /// ウィンドウの中の大きさ(デバイスのピクセル)を決める．大きさを変えられないウィンドウは，この大きさのままになる
    pub fn resize(&self, width: i32, height: i32) {
        let factor = self.scale_factor();
        let (width, height) = (
            ((width + factor - 1) / factor).max(1),
            ((height + factor - 1) / factor).max(1),
        );
        // SAFETY: widget はこのウィンドウ．layout はこのウィンドウの入れ物(無ければ NULL)
        unsafe {
            let layout = self.state().layout;
            if !layout.is_null() && self.kind == (Kind::Normal { resizable: false }) {
                // 大きさを変えられないウィンドウは中身の求める大きさになるので，入れ物に大きさを求めさせる
                sys::gtk_widget_set_size_request(layout, width, height);
            }
            sys::gtk_window_set_default_size(self.widget, width, height);
            sys::gtk_window_resize(self.widget, width, height);
        }
    }

    /// 透明に描いた所に，後ろの画面が見えるか(fill_screen のあとに，画面を重ね合わせるデスクトップで見せたとき)
    pub fn is_sheer(&self) -> bool {
        // SAFETY: widget はこのウィンドウ．画面と見え方は GTK が持つ
        unsafe {
            let screen = sys::gtk_widget_get_screen(self.widget);
            sys::gdk_screen_is_composited(screen) != 0
                && sys::gtk_widget_get_visual(self.widget)
                    == sys::gdk_screen_get_rgba_visual(screen)
        }
    }

    /// (x, y) から width × height(デバイスのピクセル)のほかでは，押したことを受け取らない(後ろのウィンドウに届く)
    pub fn take_input_only(&self, x: i32, y: i32, width: i32, height: i32) {
        let factor = self.scale_factor();
        let area = sys::GdkRectangle {
            x: x / factor,
            y: y / factor,
            width: width / factor,
            height: height / factor,
        };
        // SAFETY: widget はこのウィンドウ．region は GTK が写して持つので，渡したあとに放す
        unsafe {
            let region = sys::cairo_region_create_rectangle(&area);
            sys::gtk_widget_input_shape_combine_region(self.widget, region);
            sys::cairo_region_destroy(region);
        }
    }

    /// 枠とタイトルバーを外し，パネルを除いた画面いっぱいに広げる(初期設定の舞台)．
    /// 透けるウィンドウにするので，画面に出す前に呼ぶ
    pub fn fill_screen(&self) {
        // SAFETY: widget はこのウィンドウ．layout はその子
        unsafe {
            let visual = sys::gdk_screen_get_rgba_visual(sys::gtk_widget_get_screen(self.widget));
            if !visual.is_null() && sys::gtk_widget_get_visual(self.widget) != visual {
                // 見え方(アルファを持つか)は GDK のウィンドウを作るときに決まり，あとから替えても効かない．
                // new で GDK のウィンドウまで作ってあるので，画面に出す前なら作り直して替える(出したあとは替えない)
                let rebuilt = sys::gtk_widget_get_realized(self.widget) != 0
                    && sys::gtk_widget_get_mapped(self.widget) == 0;
                if rebuilt {
                    sys::gtk_widget_unrealize(self.widget);
                }
                sys::gtk_widget_set_visual(self.widget, visual);
                if rebuilt {
                    sys::gtk_widget_realize(self.widget);
                }
            }
            // テーマの背景を塗らせない(中身は，全部を自分で描く)
            sys::gtk_widget_set_app_paintable(self.widget, 1);
            sys::gtk_window_set_resizable(self.widget, sys::gboolean::from(true));
            sys::gtk_window_set_decorated(self.widget, sys::gboolean::from(false));
            sys::gtk_window_maximize(self.widget);
        }
    }

    /// ウィンドウの中の大きさの下限(デバイスのピクセル)
    pub fn set_min_size(&self, width: i32, height: i32) {
        let factor = self.scale_factor();
        let geometry = sys::GdkGeometry {
            min_width: width / factor,
            min_height: height / factor,
            ..Default::default()
        };
        // SAFETY: widget はこのウィンドウ．geometry は呼び出しのあいだ有効(GTK が写して持つ)
        unsafe {
            sys::gtk_window_set_geometry_hints(
                self.widget,
                std::ptr::null_mut(),
                &geometry,
                sys::GDK_HINT_MIN_SIZE,
            );
        }
    }

    /// ウィンドウを画面の上の (x, y)(デバイスのピクセル)に動かす
    pub fn move_to(&self, x: i32, y: i32) {
        let factor = self.scale_factor();
        // SAFETY: widget はこのウィンドウ
        unsafe { sys::gtk_window_move(self.widget, x / factor, y / factor) };
    }

    pub fn show(&self) {
        // SAFETY: widget はこのウィンドウ
        unsafe {
            sys::gtk_widget_show(self.widget);
            if self.kind != Kind::Popup {
                // GTK はウィンドウを見せるときに初めの打つ欄へフォーカスを入れる．フォーカスの移り方は自分で持つので外す
                sys::gtk_window_set_focus(self.widget, std::ptr::null_mut());
            }
        }
    }

    pub fn hide(&self) {
        // SAFETY: widget はこのウィンドウ
        unsafe { sys::gtk_widget_hide(self.widget) };
    }

    /// 最小化していれば元に戻して，ウィンドウを前に出す(ほかのウィンドウの上に出し，フォーカスを求める)．
    /// 前に出せるかはウィンドウマネージャーが決める(GNOME は，入力した直後でなければタスクバーの点滅にとどめることがある)
    pub fn raise(&self) {
        // SAFETY: widget はこのウィンドウ
        unsafe {
            sys::gtk_window_deiconify(self.widget);
            sys::gtk_window_present(self.widget);
        }
    }

    /// ウィンドウの中身を picture(デバイスのピクセル)に替える
    pub fn present(&self, picture: ImageSurface) {
        *self.state().picture.borrow_mut() = Some(picture);
        // SAFETY: widget はこのウィンドウ
        unsafe { sys::gtk_widget_queue_draw(self.widget) };
    }

    /// ウィンドウの中の左上の，画面の上の位置(デバイスのピクセル)
    pub fn origin(&self) -> (i32, i32) {
        let factor = self.scale_factor();
        // SAFETY: widget はこのウィンドウ
        let (x, y) = unsafe { origin(self.widget) };
        (x * factor, y * factor)
    }

    /// ウィンドウのある画面の，パネルを除いた広さ(デバイスのピクセル)．分からなければ None
    pub fn work_area(&self) -> Option<ScreenRect> {
        // SAFETY: init のあとに UI のスレッドで呼ぶ．widget はこのウィンドウ．返った画面は GDK が持つ
        unsafe {
            let display = sys::gdk_display_get_default();
            let window = sys::gtk_widget_get_window(self.widget);
            if display.is_null() {
                return None;
            }
            // まだ出していないウィンドウには画面が無いので，左上の画面で見込む
            let monitor = if window.is_null() {
                sys::gdk_display_get_monitor_at_point(display, 0, 0)
            } else {
                sys::gdk_display_get_monitor_at_window(display, window)
            };
            if monitor.is_null() {
                return None;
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

    /// ウィンドウが前に出ているか
    pub fn is_active(&self) -> bool {
        // SAFETY: widget はこのウィンドウ
        unsafe { sys::gtk_window_is_active(self.widget) != 0 }
    }

    /// スクリーンリーダーに text を読み上げてもらう(gtk::announce)
    pub fn announce(&self, text: &str) {
        crate::gtk::announce(self.widget, text);
    }

    /// キーをウィンドウで受ける(打つ欄からフォーカスを外す)
    pub fn take_focus(&self) {
        // SAFETY: widget はこのウィンドウ
        unsafe { sys::gtk_window_set_focus(self.widget, std::ptr::null_mut()) };
    }

    /// キーをウィンドウで受けているか(どの打つ欄にもフォーカスが無い)
    pub fn has_focus(&self) -> bool {
        // SAFETY: widget はこのウィンドウ
        unsafe { sys::gtk_window_get_focus(self.widget).is_null() }
    }

    pub(crate) fn widget(&self) -> *mut sys::GtkWidget {
        self.widget
    }
}

impl Drop for Window {
    fn drop(&mut self) {
        // SAFETY: widget はこの型が参照を持つウィンドウ．消してから参照を返す(合図の途中で消しても，GTK が合図の終わりまでウィンドウを持つ)
        unsafe {
            sys::gtk_widget_destroy(self.widget);
            sys::g_object_unref(self.widget.cast());
        }
    }
}

/// 打つ欄に起きたこと
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FieldEvent {
    /// 中の文字が変わった
    Changed,
    /// フォーカスが入った・出た
    Focus(bool),
    /// Enter を押した(入力メソッドが使わなかったとき)
    Activate,
    /// Tab を押した(欄と入力メソッドが使わなかったとき)
    Tab {
        shift: bool,
    },
    Escape,
    /// 欄を押した
    Pressed,
    /// キーを記録しているあいだに押したキー(欄には入らない)
    Key(Key),
}

type FieldHandler = Box<dyn Fn(&FieldEvent)>;

struct EntryState {
    handler: FieldHandler,
    /// キーを記録している(押したキーを欄と入力メソッドに渡さず，handler に渡す)
    capture: Cell<bool>,
    /// 空のときに出す案内の文字．GTK はフォーカスのある欄に案内を出さないので，そのときは自分で描く
    placeholder: RefCell<CString>,
    /// 入力メソッドが変換中の文字を欄に出しているか(まだ欄の文字ではないので，gtk_entry_get_text では分からない)
    composing: Cell<bool>,
    /// 決めた位置と大きさ(入れ物の中のアプリのピクセル)
    rect: Cell<sys::GdkRectangle>,
}

/// widget が打つ欄なら，その状態
///
/// # Safety
/// widget は NULL か生きている部品．返した参照は，その部品が生きているあいだだけ使う
unsafe fn entry_state<'a>(widget: *mut sys::GtkWidget) -> Option<&'a EntryState> {
    if widget.is_null() {
        return None;
    }
    // SAFETY: 呼ぶ側の約束どおり．ENTRY_DATA には Entry::new が EntryState を結び付けている
    unsafe {
        (sys::g_object_get_data(widget.cast(), ENTRY_DATA.as_ptr()) as *const EntryState).as_ref()
    }
}

mod entry_signals {
    use super::*;

    /// # Safety
    /// data は Entry::new が渡した EntryState
    unsafe fn state<'a>(data: sys::gpointer) -> &'a EntryState {
        // SAFETY: 呼ぶ側の約束どおり．状態は欄を消すまで放さない
        unsafe { &*(data as *const EntryState) }
    }

    pub unsafe extern "C" fn changed(_widget: *mut sys::GtkWidget, data: sys::gpointer) {
        guarded((), || {
            // SAFETY: data は欄の状態
            unsafe { (state(data).handler)(&FieldEvent::Changed) };
        });
    }

    pub unsafe extern "C" fn activate(_widget: *mut sys::GtkWidget, data: sys::gpointer) {
        guarded((), || {
            // SAFETY: data は欄の状態
            unsafe { (state(data).handler)(&FieldEvent::Activate) };
        });
    }

    /// 入力メソッドの変換中の文字が変わった(空なら変換が終わった)
    pub unsafe extern "C" fn preedit(
        _widget: *mut sys::GtkWidget,
        text: *const std::ffi::c_char,
        data: sys::gpointer,
    ) {
        guarded((), || {
            // SAFETY: data は欄の状態．text は合図のあいだ有効な文字列
            unsafe { state(data).composing.set(!text.is_null() && *text != 0) };
        });
    }

    pub unsafe extern "C" fn focus_in(
        _widget: *mut sys::GtkWidget,
        _event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data は欄の状態
            unsafe { (state(data).handler)(&FieldEvent::Focus(true)) };
            0
        })
    }

    pub unsafe extern "C" fn focus_out(
        _widget: *mut sys::GtkWidget,
        _event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data は欄の状態
            unsafe { (state(data).handler)(&FieldEvent::Focus(false)) };
            0
        })
    }

    pub unsafe extern "C" fn press(
        _widget: *mut sys::GtkWidget,
        _event: *mut sys::GdkEvent,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data は欄の状態
            unsafe { (state(data).handler)(&FieldEvent::Pressed) };
            // 欄の既定の扱い(フォーカスを入れ，入力位置を置く)に続ける
            0
        })
    }

    /// フォーカスのある空の欄に案内の文字を描く(欄が自分を描いたあとに呼ばれる)．
    /// GTK はフォーカスの無い欄にだけ案内を出す．Windows の欄と同じく，打ち始めるまで出しておく
    pub unsafe extern "C" fn draw(
        widget: *mut sys::GtkWidget,
        cr: *mut sys::cairo_t,
        data: sys::gpointer,
    ) -> sys::gboolean {
        guarded(0, || {
            // SAFETY: data は欄の状態．widget は合図を出した欄，cr は GTK が描くあいだ有効．
            // 作った配置は描いたあと unref する．欄の文字列は欄が持つので，読むだけにする
            unsafe {
                let state = state(data);
                let placeholder = state.placeholder.borrow();
                let text = sys::gtk_entry_get_text(widget);
                let empty = text.is_null() || *text == 0;
                if !empty
                    || state.composing.get()
                    || placeholder.as_bytes().is_empty()
                    || sys::gtk_widget_has_focus(widget) == 0
                {
                    return 0;
                }
                let mut color = sys::GdkRGBA::default();
                if sys::gtk_style_context_lookup_color(
                    sys::gtk_widget_get_style_context(widget),
                    c"placeholder_text_color".as_ptr(),
                    &mut color,
                ) == 0
                {
                    return 0;
                }
                let layout = sys::gtk_widget_create_pango_layout(widget, placeholder.as_ptr());
                if layout.is_null() {
                    return 0;
                }
                let (mut width, mut height) = (0, 0);
                sys::pango_layout_get_pixel_size(layout, &mut width, &mut height);
                let top = (sys::gtk_widget_get_allocated_height(widget) - height) / 2;
                sys::cairo_set_source_rgba(cr, color.red, color.green, color.blue, color.alpha);
                sys::cairo_move_to(cr, 0.0, f64::from(top));
                sys::pango_cairo_show_layout(cr, layout);
                sys::g_object_unref(layout.cast());
            }
            0
        })
    }

    /// 欄の上のポインターの動きを，ウィンドウ(の画像)に回さない
    pub unsafe extern "C" fn motion(
        _widget: *mut sys::GtkWidget,
        _event: *mut sys::GdkEvent,
        _data: sys::gpointer,
    ) -> sys::gboolean {
        1
    }

    pub unsafe extern "C" fn free(data: sys::gpointer) {
        // SAFETY: data は Entry::new が Box::into_raw で渡した状態．GObject を消すときに 1 度だけ呼ばれる
        drop(unsafe { Box::from_raw(data as *mut EntryState) });
    }
}

/// 枠の無い打つ欄．ウィンドウの画像の上に重ねて置く(枠と背景はウィンドウの画像が描く)．
/// 入力メソッド・クリップボード・取り消しは GTK の欄が受け持つ
pub struct Entry {
    widget: *mut sys::GtkWidget,
    layout: *mut sys::GtkWidget,
    state: *const EntryState,
}

impl Entry {
    /// parent の中に，見えない状態で作る(置くときに見せる)
    pub fn new(parent: &Window, handler: impl Fn(&FieldEvent) + 'static) -> Option<Self> {
        let layout = parent.state().layout;
        if layout.is_null() {
            return None;
        }
        // SAFETY: init のあとに UI のスレッドで呼ぶ．作った欄は Entry が参照を持ち，drop で消す．
        // 状態は欄に結び付け，欄を消すときに放す．合図の関数の形は，それぞれの合図の引数に合わせてある
        unsafe {
            let widget = sys::gtk_entry_new();
            if widget.is_null() {
                return None;
            }
            let state = Box::into_raw(Box::new(EntryState {
                handler: Box::new(handler),
                capture: Cell::new(false),
                placeholder: RefCell::new(CString::default()),
                composing: Cell::new(false),
                rect: Cell::new(sys::GdkRectangle::default()),
            }));
            let data: sys::gpointer = state.cast();
            sys::g_object_set_data_full(
                widget.cast(),
                ENTRY_DATA.as_ptr(),
                data,
                Some(entry_signals::free),
            );
            sys::gtk_entry_set_has_frame(widget, 0);
            sys::gtk_entry_set_width_chars(widget, 0);
            sys::gtk_style_context_add_class(
                sys::gtk_widget_get_style_context(widget),
                ENTRY_CLASS.as_ptr(),
            );
            type Plain = unsafe extern "C" fn(*mut sys::GtkWidget, sys::gpointer);
            connect(
                widget,
                c"changed",
                std::mem::transmute::<Plain, sys::GCallback>(entry_signals::changed),
                data,
                false,
            );
            connect(
                widget,
                c"activate",
                std::mem::transmute::<Plain, sys::GCallback>(entry_signals::activate),
                data,
                false,
            );
            connect(
                widget,
                c"preedit-changed",
                std::mem::transmute::<
                    unsafe extern "C" fn(
                        *mut sys::GtkWidget,
                        *const std::ffi::c_char,
                        sys::gpointer,
                    ),
                    sys::GCallback,
                >(entry_signals::preedit),
                data,
                false,
            );
            connect_event(
                widget,
                c"focus-in-event",
                entry_signals::focus_in,
                data,
                false,
            );
            connect_event(
                widget,
                c"focus-out-event",
                entry_signals::focus_out,
                data,
                false,
            );
            connect_event(
                widget,
                c"button-press-event",
                entry_signals::press,
                data,
                false,
            );
            connect(
                widget,
                c"draw",
                std::mem::transmute::<
                    unsafe extern "C" fn(
                        *mut sys::GtkWidget,
                        *mut sys::cairo_t,
                        sys::gpointer,
                    ) -> sys::gboolean,
                    sys::GCallback,
                >(entry_signals::draw),
                data,
                true,
            );
            // 欄が自分で使ったあと(文字を選ぶなど)に呼ばれるよう，あとにつなぐ
            connect_event(
                widget,
                c"motion-notify-event",
                entry_signals::motion,
                data,
                true,
            );
            // 入れ物に入れると，入れ物が欄の参照を持つ．自分の参照も 1 つ持つ
            sys::gtk_layout_put(layout, widget, 0, 0);
            sys::g_object_ref(widget.cast());
            Some(Self {
                widget,
                layout,
                state,
            })
        }
    }

    fn state(&self) -> &EntryState {
        // SAFETY: 状態は欄に結び付けてあり，この型が欄の参照を持つあいだ放されない
        unsafe { &*self.state }
    }

    pub fn text(&self) -> String {
        // SAFETY: widget はこの欄．返った文字列は欄が持つので，すぐに写す
        unsafe {
            let text = sys::gtk_entry_get_text(self.widget);
            if text.is_null() {
                String::new()
            } else {
                CStr::from_ptr(text).to_string_lossy().into_owned()
            }
        }
    }

    /// 中の文字を替える(変わったことを handler に知らせる)
    pub fn set_text(&self, text: &str) {
        let Ok(text) = CString::new(text) else { return };
        // SAFETY: widget はこの欄．text は呼び出しのあいだ有効(欄が写して持つ)
        unsafe { sys::gtk_entry_set_text(self.widget, text.as_ptr()) };
    }

    /// 空のときに出す案内の文字
    pub fn set_placeholder(&self, text: &str) {
        let Ok(text) = CString::new(text) else { return };
        // SAFETY: widget はこの欄．text は呼び出しのあいだ有効(欄が写して持つ)
        unsafe {
            sys::gtk_entry_set_placeholder_text(self.widget, text.as_ptr());
            sys::gtk_widget_queue_draw(self.widget);
        }
        *self.state().placeholder.borrow_mut() = text;
    }

    /// ウィンドウの中の位置と大きさ(デバイスのピクセル)
    pub fn place(&self, x: i32, y: i32, width: i32, height: i32) {
        // SAFETY: widget はこの欄
        let factor = unsafe { factor(self.widget) };
        let rect = sys::GdkRectangle {
            x: x / factor,
            y: y / factor,
            width: (width / factor).max(1),
            height: (height / factor).max(1),
        };
        if self.state().rect.replace(rect) == rect {
            return;
        }
        // SAFETY: widget はこの欄，layout はその入れ物
        unsafe {
            sys::gtk_layout_move(self.layout, self.widget, rect.x, rect.y);
            sys::gtk_widget_set_size_request(self.widget, rect.width, rect.height);
        }
        self.allocate();
    }

    /// 見えている欄を，決めた位置と大きさに置く．
    /// 入れ物(GtkLayout)は，ウィンドウを見せたあとに見せた欄や動かした欄を置き直さないことがあるので，自分で置く
    /// (入れ物があとで置き直しても，同じ位置と大きさになる)
    fn allocate(&self) {
        let rect = self.state().rect.get();
        // SAFETY: widget はこの欄．rect は呼び出しのあいだ有効
        unsafe {
            if sys::gtk_widget_get_visible(self.widget) != 0 && rect.width > 0 {
                sys::gtk_widget_size_allocate(self.widget, &rect);
            }
        }
    }

    pub fn show(&self, visible: bool) {
        // SAFETY: widget はこの欄
        unsafe {
            if visible {
                if sys::gtk_widget_get_visible(self.widget) == 0 {
                    sys::gtk_widget_show(self.widget);
                    self.allocate();
                }
            } else {
                sys::gtk_widget_hide(self.widget);
            }
        }
    }

    pub fn enable(&self, enabled: bool) {
        // SAFETY: widget はこの欄
        unsafe { sys::gtk_widget_set_sensitive(self.widget, sys::gboolean::from(enabled)) };
    }

    /// フォーカスを入れる(中の文字は選ばない)
    pub fn focus(&self) {
        // SAFETY: widget はこの欄
        unsafe { sys::gtk_entry_grab_focus_without_selecting(self.widget) };
    }

    pub fn has_focus(&self) -> bool {
        // SAFETY: widget はこの欄
        unsafe { sys::gtk_widget_has_focus(self.widget) != 0 }
    }

    /// 選んでいる範囲(文字の数で数えた位置．入力位置なら空の範囲)
    pub fn selection(&self) -> std::ops::Range<usize> {
        let (mut start, mut end) = (0, 0);
        // SAFETY: widget はこの欄．書き込み先はこの関数の変数
        unsafe {
            if sys::gtk_editable_get_selection_bounds(self.widget, &mut start, &mut end) == 0 {
                start = sys::gtk_editable_get_position(self.widget);
                end = start;
            }
        }
        let start = usize::try_from(start).unwrap_or(0);
        start..usize::try_from(end).unwrap_or(0).max(start)
    }

    /// range(文字の数で数えた位置)を text に置き換え，入力位置をそのあとに置く
    pub fn replace(&self, range: std::ops::Range<usize>, text: &str) {
        let (Ok(start), Ok(end), Ok(length)) = (
            c_int::try_from(range.start),
            c_int::try_from(range.end),
            c_int::try_from(text.len()),
        ) else {
            return;
        };
        let mut position = start;
        // SAFETY: widget はこの欄．text は長さを渡すので NUL で終わらなくてよい．position はこの関数の変数
        unsafe {
            sys::gtk_editable_delete_text(self.widget, start, end);
            sys::gtk_editable_insert_text(self.widget, text.as_ptr().cast(), length, &mut position);
            sys::gtk_editable_set_position(self.widget, position);
        }
    }

    /// 押したキーを欄と入力メソッドに渡さず，FieldEvent::Key で受け取る(キーの記録)
    pub fn set_capture(&self, capture: bool) {
        self.state().capture.set(capture);
    }
}

impl Drop for Entry {
    fn drop(&mut self) {
        // SAFETY: widget はこの型が参照を持つ欄．消してから参照を返す
        unsafe {
            sys::gtk_widget_destroy(self.widget);
            sys::g_object_unref(self.widget.cast());
        }
    }
}
