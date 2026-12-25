//! C の関数(include/hajime_bridge.h)．ポインタを受け取るところだけが unsafe で，中身は Bridge の安全な関数に渡す．
//! panic は C++ をまたがせない．extern "C" の関数から外へ出ようとした panic は，Rust がプロセスを止める．
//! 候補ウィンドウの画像を描く関数(hajime_bridge_popup_*)は中身が大きいので，Bridge の側(popup::Panel)で panic を受け止めて
//! その機能だけを止め，Fcitx 5 は動かし続ける(そのために Cargo.toml の panic は unwind にしてある)

#![allow(unsafe_code)]

use crate::popup::{Appearance, Rendered};
use crate::{Bridge, Display, KeyPress, NativeKey};
use ipc::{FieldContext, InputMode, Key, Modifiers, Rect, TextMark, TextStyle};
use std::ffi::{c_char, c_int, CStr};
use std::os::fd::AsRawFd;
use std::path::Path;
use std::ptr;

/// hajime_bridge.h の HajimeRect と同じ並び
#[repr(C)]
#[derive(Clone, Copy)]
pub struct HajimeRect {
    x: i32,
    y: i32,
    width: i32,
    height: i32,
}

impl From<HajimeRect> for Rect {
    fn from(rect: HajimeRect) -> Self {
        Self {
            x: rect.x,
            y: rect.y,
            width: rect.width,
            height: rect.height,
        }
    }
}

/// hajime_bridge.h の HajimeContext と同じ並び
#[repr(C)]
pub struct HajimeContext {
    application_id: *const c_char,
    secure: c_int,
    is_private: c_int,
    preceding_text: *const c_char,
    caret: *const HajimeRect,
    window_id: *const c_char,
}

/// hajime_bridge.h の HajimeNativeKey と同じ並び
#[repr(C)]
#[derive(Clone, Copy)]
pub struct HajimeNativeKey {
    symbol: u32,
    code: u32,
    state: u32,
}

/// hajime_bridge.h の HajimeKeyKind と同じ順
fn key(kind: u32, text: Option<String>, number: u32) -> Option<Key> {
    Some(match kind {
        0 => Key::Character { text: text? },
        1 => Key::Space,
        2 => Key::Enter,
        3 => Key::Backspace,
        4 => Key::Delete,
        5 => Key::Escape,
        6 => Key::Tab,
        7 => Key::Up,
        8 => Key::Down,
        9 => Key::Left,
        10 => Key::Right,
        11 => Key::Home,
        12 => Key::End,
        13 => Key::PageUp,
        14 => Key::PageDown,
        15 => Key::Eisu,
        16 => Key::Kana,
        17 => Key::Yen,
        18 => Key::Function {
            number: u8::try_from(number).ok()?,
        },
        19 => Key::HankakuZenkaku,
        20 => Key::Henkan,
        21 => Key::Muhenkan,
        22 => Key::LeftAlt,
        23 => Key::RightAlt,
        24 => Key::CapsLock,
        _ => return None,
    })
}

/// hajime_bridge.h の HajimeStyle と同じ値
fn style(style: TextStyle, mark: Option<TextMark>) -> u32 {
    match (style, mark) {
        // 変換の見直しで割れた所．打ち間違いを直した所(3)と見分けたい入力メソッドだけが区別する
        (TextStyle::Correction, Some(TextMark::Disputed)) => 4,
        // 別の候補を出しているあいだの，結果がそろった所．字を薄くできる入力メソッドだけが区別する
        (TextStyle::Converted, Some(TextMark::Agreed)) => 5,
        (TextStyle::Reading, _) => 0,
        (TextStyle::Converted, _) => 1,
        (TextStyle::Focused, _) => 2,
        (TextStyle::Correction, _) => 3,
    }
}

/// hajime_bridge.h の HajimeDisplay と同じ値
fn display(display: u32) -> Display {
    match display {
        1 => Display::Client,
        2 => Display::Popup,
        _ => Display::Window,
    }
}

/// hajime_bridge.h の HajimePicture と同じ並び
#[repr(C)]
pub struct HajimePicture {
    pixels: *const u8,
    width: u32,
    height: u32,
    stride: u32,
    body: HajimeRect,
}

/// hajime_bridge.h の HajimePopupResult と同じ値
fn popup_result(rendered: Rendered) -> u32 {
    match rendered {
        Rendered::Hidden => 0,
        Rendered::Unchanged => 1,
        Rendered::Picture => 2,
    }
}

/// SAFETY: text は NULL か，NUL で終わる文字列を指すこと
unsafe fn string(text: *const c_char) -> Option<String> {
    if text.is_null() {
        return None;
    }
    // SAFETY: 呼ぶ側が NUL で終わる文字列を渡す(hajime_bridge.h の約束)
    unsafe { CStr::from_ptr(text) }
        .to_str()
        .ok()
        .map(str::to_owned)
}

/// SAFETY: context は NULL か HajimeContext を指し，その中のポインタは NULL か有効な値を指すこと
unsafe fn context(context: *const HajimeContext) -> FieldContext {
    // SAFETY: 呼ぶ側の約束どおり
    let context = unsafe { context.as_ref() };
    FieldContext {
        // SAFETY: 呼ぶ側の約束どおり
        application_id: context
            .and_then(|context| unsafe { string(context.application_id) })
            .filter(|id| !id.is_empty()),
        is_secure: context.is_some_and(|context| context.secure != 0),
        is_private: Some(context.is_some_and(|context| context.is_private != 0)),
        app_draws_candidates: None,
        // SAFETY: 呼ぶ側の約束どおり
        preceding_text: context.and_then(|context| unsafe { string(context.preceding_text) }),
        // SAFETY: 呼ぶ側の約束どおり
        caret: context
            .and_then(|context| unsafe { context.caret.as_ref() })
            .map(|rect| Rect::from(*rect)),
        // 入力位置の前の文字を消して入力中の文字に置き換えられる(hajime_bridge_replaced_length)
        can_replace_preceding_text: Some(true),
        // 入力メニューは Fcitx 5 のものを使うので，エンジンには入力位置に出させない
        can_show_menu: Some(false),
        can_request_word_registration: Some(true),
        target: None,
        // SAFETY: 呼ぶ側の約束どおり
        window_id: context
            .and_then(|context| unsafe { string(context.window_id) })
            .filter(|id| !id.is_empty()),
    }
}

/// panic の知らせには，起きた場所だけを書く．Rust の既定の知らせは panic の文も書き，文字列の切り出しの失敗などでは
/// その文に入力中の文字が入るので，Fcitx 5 の記録に残さない
fn quiet_panics() {
    std::panic::set_hook(Box::new(|info| {
        if let Some(location) = info.location() {
            eprintln!(
                "Hajime IME: 橋渡しの中で失敗しました({}:{})",
                location.file(),
                location.line()
            );
        }
    }));
}

/// SAFETY: bridge は hajime_bridge_new が返し，まだ hajime_bridge_free していないもの
unsafe fn bridge<'a>(bridge: *mut Bridge) -> Option<&'a mut Bridge> {
    // SAFETY: 呼ぶ側の約束どおり．Fcitx 5 は 1 本のスレッドで呼ぶので，同時に借りない
    unsafe { bridge.as_mut() }
}

/// # Safety
/// engine_path は NULL か，NUL で終わる文字列
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_new(engine_path: *const c_char) -> *mut Bridge {
    quiet_panics();
    // SAFETY: 呼ぶ側の約束どおり
    let engine = unsafe { string(engine_path) };
    match Bridge::new(engine.as_deref().map(Path::new)) {
        Ok(bridge) => Box::into_raw(Box::new(bridge)),
        Err(_) => ptr::null_mut(),
    }
}

/// # Safety
/// bridge は hajime_bridge_new が返したもの(NULL でもよい)．このあと使わない
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_free(bridge: *mut Bridge) {
    if !bridge.is_null() {
        // SAFETY: hajime_bridge_new の Box::into_raw で作ったもの
        drop(unsafe { Box::from_raw(bridge) });
    }
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_window_available(bridge: *mut Bridge) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| c_int::from(bridge.window_available()))
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_notify_fd(bridge: *mut Bridge) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(-1, |bridge| bridge.notify.as_raw_fd())
}

/// # Safety
/// bridge は生きているブリッジ．text は NULL か NUL で終わる文字列．native は NULL か有効な HajimeNativeKey．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_key(
    bridge: *mut Bridge,
    display: u32,
    kind: u32,
    text: *const c_char,
    number: u32,
    modifiers: u32,
    keypad: c_int,
    scan: u32,
    time: u32,
    native: *const HajimeNativeKey,
    field: *const HajimeContext,
) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    let (Some(bridge), text) = (unsafe { self::bridge(bridge) }, unsafe { string(text) }) else {
        return 0;
    };
    let Some(key) = key(kind, text, number) else {
        return 0;
    };
    let caps_lock = modifiers & 8 != 0;
    let modifiers = Modifiers {
        shift: modifiers & 1 != 0,
        control: modifiers & 2 != 0,
        alt: modifiers & 4 != 0,
    };
    // CapsLock を切り替えのキーに割り当てているときは，大文字のロックが残っていても，英字をロックの影響を除いた文字にする
    let key = match key {
        Key::Character { text }
            if caps_lock && bridge.assigns_caps_lock(self::display(display)) =>
        {
            Key::Character {
                text: without_caps_lock(&text, modifiers.shift),
            }
        }
        key => key,
    };
    // SAFETY: 呼ぶ側の約束どおり
    let (native, field) = (unsafe { native.as_ref() }, unsafe { context(field) });
    let press = KeyPress {
        native: native.map(|native| NativeKey {
            symbol: native.symbol,
            code: native.code,
            state: native.state,
        }),
        ..key_press(scan, time)
    };
    c_int::from(bridge.key(
        self::display(display),
        key,
        modifiers,
        keypad != 0,
        press,
        field,
    ))
}

/// # Safety
/// bridge は生きているブリッジ．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_solo_key(
    bridge: *mut Bridge,
    display: u32,
    kind: u32,
    released: c_int,
    time: u32,
    field: *const HajimeContext,
) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    let Some(bridge) = (unsafe { self::bridge(bridge) }) else {
        return 0;
    };
    // SAFETY: 呼ぶ側の約束どおり
    let field = unsafe { context(field) };
    c_int::from(bridge.solo_key(
        self::display(display),
        key(kind, None, 0),
        released != 0,
        time,
        field,
    ))
}

/// 大文字のロックの影響を除いた文字．英字 1 文字は，Shift を押していれば大文字，押していなければ小文字にする(ロックがかかっているとき，
/// X11 と Wayland は Shift で小文字にする)．ほかの文字はそのまま
fn without_caps_lock(text: &str, shift: bool) -> String {
    let mut characters = text.chars();
    match (characters.next(), characters.next()) {
        (Some(character), None) if character.is_ascii_alphabetic() => {
            if shift {
                character.to_ascii_uppercase().to_string()
            } else {
                character.to_ascii_lowercase().to_string()
            }
        }
        _ => text.to_string(),
    }
}

/// キーの位置と時刻．どちらも 0 なら分からない
fn key_press(scan: u32, time: u32) -> KeyPress {
    KeyPress {
        scan: u16::try_from(scan).ok().filter(|scan| *scan != 0),
        time: Some(time).filter(|time| *time != 0),
        native: None,
    }
}

/// # Safety
/// bridge は生きているブリッジ．text は NULL か NUL で終わる文字列．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_key_released(
    bridge: *mut Bridge,
    display: u32,
    kind: u32,
    text: *const c_char,
    scan: u32,
    time: u32,
    field: *const HajimeContext,
) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    let (Some(bridge), text) = (unsafe { self::bridge(bridge) }, unsafe { string(text) }) else {
        return 0;
    };
    // SAFETY: 呼ぶ側の約束どおり
    let field = unsafe { context(field) };
    c_int::from(bridge.key_released(
        self::display(display),
        key(kind, text, 0),
        key_press(scan, time),
        field,
    ))
}

/// # Safety
/// bridge は生きているブリッジ．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_wake(
    bridge: *mut Bridge,
    display: u32,
    field: *const HajimeContext,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        // SAFETY: 呼ぶ側の約束どおり
        bridge.wake(self::display(display), unsafe { context(field) });
    }
}

/// # Safety
/// bridge は生きているブリッジ．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_activate(
    bridge: *mut Bridge,
    display: u32,
    field: *const HajimeContext,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        // SAFETY: 呼ぶ側の約束どおり
        bridge.activate(self::display(display), unsafe { context(field) });
    }
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_deactivate(bridge: *mut Bridge, display: u32) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        bridge.deactivate(self::display(display));
    }
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_is_preparing(bridge: *mut Bridge, display: u32) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| {
        c_int::from(bridge.is_preparing(self::display(display)))
    })
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_abandon(
    bridge: *mut Bridge,
    display: u32,
    keeps_focus: c_int,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        bridge.abandon(self::display(display), keeps_focus != 0);
    }
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_set_mode(bridge: *mut Bridge, display: u32, direct: c_int) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        let mode = if direct != 0 {
            InputMode::Direct
        } else {
            InputMode::Japanese
        };
        bridge.set_mode(self::display(display), mode);
    }
}

/// # Safety
/// bridge は生きているブリッジ．text は NUL で終わる文字列．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_reconvert(
    bridge: *mut Bridge,
    display: u32,
    text: *const c_char,
    field: *const HajimeContext,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let (Some(bridge), Some(text)) = (unsafe { self::bridge(bridge) }, unsafe { string(text) }) {
        // SAFETY: 呼ぶ側の約束どおり
        bridge.reconvert(self::display(display), text, unsafe { context(field) });
    }
}

/// # Safety
/// bridge は生きているブリッジ．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_open_handwriting(
    bridge: *mut Bridge,
    display: u32,
    field: *const HajimeContext,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        // SAFETY: 呼ぶ側の約束どおり
        bridge.open_handwriting(self::display(display), unsafe { context(field) });
    }
}

/// # Safety
/// bridge は生きているブリッジ．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_open_palette(
    bridge: *mut Bridge,
    display: u32,
    field: *const HajimeContext,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        // SAFETY: 呼ぶ側の約束どおり
        bridge.open_palette(self::display(display), unsafe { context(field) });
    }
}

/// # Safety
/// bridge は生きているブリッジ．rect は有効な HajimeRect，composition は NULL か有効な HajimeRect
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_caret(
    bridge: *mut Bridge,
    display: u32,
    rect: *const HajimeRect,
    composition: *const HajimeRect,
) {
    // SAFETY: 呼ぶ側の約束どおり
    let (Some(bridge), Some(rect)) = (unsafe { self::bridge(bridge) }, unsafe { rect.as_ref() })
    else {
        return;
    };
    // SAFETY: 呼ぶ側の約束どおり
    let composition = unsafe { composition.as_ref() }.map(|rect| Rect::from(*rect));
    bridge.caret(self::display(display), Rect::from(*rect), composition);
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_load_menu(bridge: *mut Bridge) -> usize {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| {
        bridge.load_menu();
        bridge.menu.len()
    })
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_menu_id(bridge: *mut Bridge, index: usize) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.menu.get(index))
        .map_or(0, |item| item.id)
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_menu_label(
    bridge: *mut Bridge,
    index: usize,
) -> *const c_char {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.menu.get(index))
        .map_or(ptr::null(), |item| item.label.as_ptr())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_menu_checkable(bridge: *mut Bridge, index: usize) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.menu.get(index))
        .map_or(0, |item| c_int::from(item.checkable))
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_menu_checked(bridge: *mut Bridge, index: usize) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.menu.get(index))
        .map_or(0, |item| c_int::from(item.checked))
}

/// # Safety
/// bridge は生きているブリッジ．selected は NULL か NUL で終わる文字列．field は NULL か有効な HajimeContext
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_menu_select(
    bridge: *mut Bridge,
    display: u32,
    id: u32,
    selected: *const c_char,
    field: *const HajimeContext,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        // SAFETY: 呼ぶ側の約束どおり
        let selected = unsafe { string(selected) };
        // SAFETY: 呼ぶ側の約束どおり
        bridge.select_menu(self::display(display), id, selected, unsafe {
            context(field)
        });
    }
}

/// キーの位置(scan)で打つ文字の符号位置．OS の配列のまま打つときは 0
/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_layout_character(
    bridge: *mut Bridge,
    display: u32,
    scan: u32,
    shift: c_int,
    caps_lock: c_int,
) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .zip(u16::try_from(scan).ok())
        .and_then(|(bridge, scan)| {
            bridge.layout_character(self::display(display), scan, shift != 0, caps_lock != 0)
        })
        .map_or(0, u32::from)
}

/// # Safety
/// bridge は生きているブリッジ．text は NUL で終わる文字列
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_register_word(bridge: *mut Bridge, text: *const c_char) {
    // SAFETY: 呼ぶ側の約束どおり
    if let (Some(bridge), Some(text)) = (unsafe { self::bridge(bridge) }, unsafe { string(text) }) {
        bridge.register_word(text);
    }
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_choose(bridge: *mut Bridge, index: usize) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| c_int::from(bridge.choose(index)))
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_commit(bridge: *mut Bridge) -> *const c_char {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(ptr::null(), |bridge| bridge.commit.as_ptr())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_has_preedit(bridge: *mut Bridge) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| c_int::from(bridge.output.preedit.is_some()))
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_preedit_count(bridge: *mut Bridge) -> usize {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| bridge.preedit.len())
}

/// # Safety
/// bridge は生きているブリッジ．style は NULL か，書き込める u32
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_preedit_text(
    bridge: *mut Bridge,
    index: usize,
    style: *mut u32,
) -> *const c_char {
    // SAFETY: 呼ぶ側の約束どおり
    let Some((text, text_style, text_mark)) =
        unsafe { self::bridge(bridge) }.and_then(|bridge| bridge.preedit.get(index))
    else {
        return ptr::null();
    };
    if !style.is_null() {
        // SAFETY: 呼ぶ側の約束どおり
        unsafe { *style = self::style(*text_style, *text_mark) };
    }
    text.as_ptr()
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_preedit_cursor(bridge: *mut Bridge) -> usize {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| bridge.preedit_cursor())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_follows_cursor(bridge: *mut Bridge) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.output.preedit.as_ref())
        .map_or(0, |preedit| c_int::from(preedit.panel_anchor.is_some()))
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_replaced_length(bridge: *mut Bridge) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| bridge.output.replaced_length)
}

/// # Safety
/// bridge は生きているブリッジ．preceding は NULL か NUL で終わる文字列
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_replaced_characters(
    bridge: *mut Bridge,
    preceding: *const c_char,
) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり
    let (bridge, preceding) = (unsafe { self::bridge(bridge) }, unsafe {
        string(preceding)
    });
    bridge.map_or(0, |bridge| bridge.replaced_characters(preceding.as_deref()))
}

/// # Safety
/// bridge は生きているブリッジ．native は NULL か，書き込める HajimeNativeKey
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_unused_key(
    bridge: *mut Bridge,
    native: *mut HajimeNativeKey,
) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    let Some(key) = unsafe { self::bridge(bridge) }.and_then(|bridge| bridge.output.unused_key)
    else {
        return 0;
    };
    // SAFETY: 呼ぶ側の約束どおり
    let Some(native) = (unsafe { native.as_mut() }) else {
        return 0;
    };
    *native = HajimeNativeKey {
        symbol: key.symbol,
        code: key.code,
        state: key.state,
    };
    1
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_reconversion_length(bridge: *mut Bridge) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.output.reconversion)
        .unwrap_or(0)
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_registration_length(bridge: *mut Bridge) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.output.registration)
        .unwrap_or(0)
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_is_busy(bridge: *mut Bridge, display: u32) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| {
        c_int::from(bridge.is_busy(self::display(display)))
    })
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_is_composing(bridge: *mut Bridge, display: u32) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| {
        c_int::from(bridge.is_composing(self::display(display)))
    })
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_is_direct(bridge: *mut Bridge, display: u32) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| {
        c_int::from(bridge.mode(self::display(display)) == InputMode::Direct)
    })
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_preceding_text_length(
    bridge: *mut Bridge,
    display: u32,
) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| {
        bridge.preceding_text_length(self::display(display))
    })
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_wake_after(bridge: *mut Bridge) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり．0 は「送らない」なので，すぐに送る(0)は 1 にする
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.output.wake_after)
        .map_or(0, |milliseconds| milliseconds.max(1))
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_load_panel(bridge: *mut Bridge) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        bridge.load_panel();
    }
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_candidate_count(bridge: *mut Bridge) -> usize {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| bridge.candidates.len())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_candidate(
    bridge: *mut Bridge,
    index: usize,
) -> *const c_char {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.candidates.get(index))
        .map_or(ptr::null(), |(text, _)| text.as_ptr())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_candidate_comment(
    bridge: *mut Bridge,
    index: usize,
) -> *const c_char {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.candidates.get(index))
        .map_or(ptr::null(), |(_, comment)| comment.as_ptr())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_selected(bridge: *mut Bridge) -> i32 {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(|bridge| bridge.panel.selected)
        .and_then(|index| i32::try_from(index).ok())
        .unwrap_or(-1)
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_note(bridge: *mut Bridge) -> *const c_char {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(ptr::null(), |bridge| bridge.note.as_ptr())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_hints(bridge: *mut Bridge) -> *const c_char {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(ptr::null(), |bridge| bridge.hints.as_ptr())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_popup_supported(bridge: *mut Bridge) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| c_int::from(bridge.popup_supported()))
}

/// accent は 0xRRGGBB(has_accent が 0 なら見ない)
/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_popup_set_appearance(
    bridge: *mut Bridge,
    dark: c_int,
    high_contrast: c_int,
    has_accent: c_int,
    accent: u32,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        bridge.set_popup_appearance(Appearance {
            dark: dark != 0,
            high_contrast: high_contrast != 0,
            accent: (has_accent != 0).then_some((
                (accent >> 16) as u8,
                (accent >> 8) as u8,
                accent as u8,
            )),
        });
    }
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_popup_set_reduce_motion(
    bridge: *mut Bridge,
    reduce_motion: c_int,
) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        bridge.set_popup_reduce_motion(reduce_motion != 0);
    }
}

/// # Safety
/// bridge は生きているブリッジ．picture は NULL か，書き込める HajimePicture
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_popup_render(
    bridge: *mut Bridge,
    scale: u32,
    force: c_int,
    picture: *mut HajimePicture,
) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり
    let Some(bridge) = (unsafe { self::bridge(bridge) }) else {
        return popup_result(Rendered::Hidden);
    };
    let rendered = bridge.render_popup(scale, force != 0);
    if rendered == Rendered::Picture && !picture.is_null() {
        let drawn = bridge.popup_picture();
        let (x, y, width, height) = drawn.body;
        // SAFETY: 呼ぶ側の約束どおり．画素はブリッジが持ち，次に描くまで動かさない
        unsafe {
            *picture = HajimePicture {
                pixels: drawn.pixels.as_ptr(),
                width: drawn.width,
                height: drawn.height,
                stride: drawn.width.saturating_mul(4),
                body: HajimeRect {
                    x,
                    y,
                    width,
                    height,
                },
            };
        }
    }
    popup_result(rendered)
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_popup_wake_after(bridge: *mut Bridge) -> u32 {
    // SAFETY: 呼ぶ側の約束どおり．0 は「出していない」なので，すぐに消す(0)は 1 にする
    unsafe { self::bridge(bridge) }
        .and_then(Bridge::popup_expires_after)
        .map_or(0, |milliseconds| milliseconds.max(1))
}

/// # Safety
/// bridge は生きているブリッジ．返した文字列は，次にこの関数を呼ぶまで有効
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_popup_announcement(bridge: *mut Bridge) -> *const c_char {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }
        .and_then(Bridge::popup_announcement)
        .map_or(ptr::null(), |text| text.as_ptr())
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_popup_announce(bridge: *mut Bridge) {
    // SAFETY: 呼ぶ側の約束どおり
    if let Some(bridge) = unsafe { self::bridge(bridge) } {
        bridge.announce_popup();
    }
}

/// # Safety
/// bridge は生きているブリッジ
#[no_mangle]
pub unsafe extern "C" fn hajime_bridge_popup_choose(bridge: *mut Bridge, x: f64, y: f64) -> c_int {
    // SAFETY: 呼ぶ側の約束どおり
    unsafe { self::bridge(bridge) }.map_or(0, |bridge| {
        c_int::from(bridge.choose_popup(x as f32, y as f32))
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 大文字のロックの影響を除いて英字を読む() {
        // ロックがかかっていると，Shift を押さない英字は大文字で，押した英字は小文字で届く
        assert_eq!(without_caps_lock("A", false), "a");
        assert_eq!(without_caps_lock("a", true), "A");
        assert_eq!(without_caps_lock("k", true), "K");
        // 英字でない文字と，2 文字以上の文字列はそのまま
        assert_eq!(without_caps_lock("1", true), "1");
        assert_eq!(without_caps_lock("あ", false), "あ");
        assert_eq!(without_caps_lock("ab", false), "ab");
    }

    #[test]
    fn キーの種類の_24_は_capslock() {
        assert_eq!(key(24, None, 0), Some(Key::CapsLock));
        assert_eq!(key(25, None, 0), None);
    }
}
