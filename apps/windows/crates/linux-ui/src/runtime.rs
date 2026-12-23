//! イベントループへの頼み(ほかのスレッドからの知らせ・1 度だけの時計)と，アプリ全体に効く GTK の設定(部品の見た目の CSS・テーマの色)，
//! 地方時(Windows の PostMessage・SetTimer・GetSysColor・SystemTimeToTzSpecificLocalTime に当たる)
#![allow(unsafe_code)]

use crate::sys;
use std::cell::Cell;
use std::ffi::{CStr, CString};

/// GTK から呼ばれる関数の中で起きた panic を外(C の呼び出し元)へ出さない
fn guarded(action: impl FnOnce()) {
    let _ = std::panic::catch_unwind(std::panic::AssertUnwindSafe(action));
}

type Posted = Box<dyn FnOnce() + Send>;

/// action を UI のスレッドのイベントループで 1 度呼ぶ．どのスレッドからも呼べる
pub fn post(action: impl FnOnce() + Send + 'static) {
    unsafe extern "C" fn run(data: sys::gpointer) -> sys::gboolean {
        // SAFETY: data は post が Box::into_raw で渡したもの．1 度だけ呼ばれる(0 を返して輪から外す)
        let action = unsafe { Box::from_raw(data as *mut Posted) };
        guarded(action);
        0
    }
    let action: Box<Posted> = Box::new(Box::new(action));
    // SAFETY: g_idle_add_full はどのスレッドからも呼べる．data は run が受け取って放す
    unsafe {
        sys::g_idle_add_full(
            sys::G_PRIORITY_DEFAULT,
            run,
            Box::into_raw(action).cast(),
            None,
        );
    }
}

type Delayed = Box<dyn FnOnce()>;

/// milliseconds のあとに，action を UI のスレッドで 1 度呼ぶ．UI のスレッドから呼ぶ
pub fn after(milliseconds: u32, action: impl FnOnce() + 'static) {
    schedule(milliseconds, sys::G_PRIORITY_DEFAULT, action);
}

/// after と同じだが，GTK がウィンドウを並べて画面に出す処理(優先度 110 と 120)に先を譲る．続けて描くときに使う．
/// 描くのに 1 フレームより長くかかる PC でも，描いたものが画面に出る
pub fn after_presenting(milliseconds: u32, action: impl FnOnce() + 'static) {
    schedule(milliseconds, sys::G_PRIORITY_DEFAULT_IDLE, action);
}

fn schedule(milliseconds: u32, priority: std::ffi::c_int, action: impl FnOnce() + 'static) {
    unsafe extern "C" fn run(data: sys::gpointer) -> sys::gboolean {
        // SAFETY: data は schedule が渡した Cell<Option<Delayed>>．時計が生きているあいだ有効
        let slot = unsafe { &*(data as *const Cell<Option<Delayed>>) };
        if let Some(action) = slot.take() {
            guarded(action);
        }
        0
    }
    unsafe extern "C" fn free(data: sys::gpointer) {
        // SAFETY: data は schedule が Box::into_raw で渡したもの．GLib が時計を消すときに 1 度だけ呼ぶ
        drop(unsafe { Box::from_raw(data as *mut Cell<Option<Delayed>>) });
    }
    let slot: Box<Cell<Option<Delayed>>> = Box::new(Cell::new(Some(Box::new(action))));
    // SAFETY: UI のスレッドで呼ぶ(action は Send でなくてよい)．data は free で解放する
    unsafe {
        sys::g_timeout_add_full(
            priority,
            milliseconds,
            run,
            Box::into_raw(slot).cast(),
            Some(free),
        );
    }
}

thread_local! {
    /// set_stylesheet の CSS を持つオブジェクト(初めて呼んだときに作り，画面に結び付ける)
    static PROVIDER: Cell<*mut sys::GtkCssProvider> = const { Cell::new(std::ptr::null_mut()) };
}

/// このアプリの部品の見た目を決める CSS を替える(打つ欄の色と書体)．UI のスレッドから呼ぶ
pub fn set_stylesheet(css: &str) {
    let Ok(length) = isize::try_from(css.len()) else {
        return;
    };
    // SAFETY: init のあとに UI のスレッドで呼ぶ．作ったオブジェクトは画面が参照を持ち，プロセスが終わるまで使う．
    // css は長さを渡すので NUL で終わらなくてよい．誤りの知らせは受け取らない(NULL)
    unsafe {
        let mut provider = PROVIDER.with(Cell::get);
        if provider.is_null() {
            let screen = sys::gdk_screen_get_default();
            if screen.is_null() {
                return;
            }
            provider = sys::gtk_css_provider_new();
            if provider.is_null() {
                return;
            }
            sys::gtk_style_context_add_provider_for_screen(
                screen,
                provider,
                sys::GTK_STYLE_PROVIDER_PRIORITY_APPLICATION,
            );
            PROVIDER.with(|cell| cell.set(provider));
        }
        sys::gtk_css_provider_load_from_data(
            provider,
            css.as_ptr().cast(),
            length,
            std::ptr::null_mut(),
        );
    }
}

/// GTK のテーマが決めている色(theme_bg_color・theme_selected_bg_color など)．無ければ None
pub fn theme_color(name: &CStr) -> Option<(u8, u8, u8)> {
    let mut color = sys::GdkRGBA::default();
    // SAFETY: init のあとに UI のスレッドで呼ぶ．色を引くためだけの部品を作り，引いたら放す．color はこの関数の変数
    let found = unsafe {
        let widget = sys::gtk_entry_new();
        if widget.is_null() {
            return None;
        }
        sys::g_object_ref_sink(widget.cast());
        let found = sys::gtk_style_context_lookup_color(
            sys::gtk_widget_get_style_context(widget),
            name.as_ptr(),
            &mut color,
        ) != 0;
        sys::g_object_unref(widget.cast());
        found
    };
    let channel = |value: f64| (value.clamp(0.0, 1.0) * 255.0).round() as u8;
    found.then(|| {
        (
            channel(color.red),
            channel(color.green),
            channel(color.blue),
        )
    })
}

/// UTC の年・月・日・時・分・秒を，この PC の地方時にする
pub fn local_time([year, month, day, hour, minute, second]: [u16; 6]) -> Option<[u16; 6]> {
    // SAFETY: 引数は値だけ．作った時刻は，読んだら unref する
    unsafe {
        let universal = sys::g_date_time_new_utc(
            i32::from(year),
            i32::from(month),
            i32::from(day),
            i32::from(hour),
            i32::from(minute),
            f64::from(second),
        );
        if universal.is_null() {
            return None;
        }
        let local = sys::g_date_time_to_local(universal);
        sys::g_date_time_unref(universal);
        if local.is_null() {
            return None;
        }
        let fields = [
            sys::g_date_time_get_year(local),
            sys::g_date_time_get_month(local),
            sys::g_date_time_get_day_of_month(local),
            sys::g_date_time_get_hour(local),
            sys::g_date_time_get_minute(local),
            sys::g_date_time_get_second(local),
        ];
        sys::g_date_time_unref(local);
        let mut converted = [0u16; 6];
        for (slot, field) in converted.iter_mut().zip(fields) {
            *slot = u16::try_from(field).ok()?;
        }
        Some(converted)
    }
}

/// プログラムの名前(X11 のウィンドウの種類の名前になる．デスクトップがアイコンと結び付ける)．gtk::init の前に呼ぶ
pub fn set_program_name(name: &str) {
    let Ok(name) = CString::new(name) else { return };
    // SAFETY: name は呼び出しのあいだ有効(GLib が写して持つ)
    unsafe { sys::g_set_prgname(name.as_ptr()) };
}
