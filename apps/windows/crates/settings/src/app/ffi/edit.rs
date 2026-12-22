//! 文字を打つ欄．IME・クリップボード・読み上げのために枠の無い標準の EDIT を使い，枠は Direct2D で親が描く．
//! 案内の文字(placeholder)は読める濃さで自分で描き，Tab・Enter・ホイールは親に回す

use super::win32::{colorref, Font};
use std::cell::Cell;
use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows::Win32::Graphics::Gdi::{
    BeginPaint, CreateSolidBrush, DeleteObject, DrawTextW, EndPaint, SelectObject, SetBkMode,
    SetTextColor, DT_LEFT, DT_NOPREFIX, DT_SINGLELINE, DT_VCENTER, HBRUSH, HDC, HGDIOBJ,
    PAINTSTRUCT, TRANSPARENT,
};
use windows::Win32::UI::Controls::{EM_GETSEL, EM_REPLACESEL, EM_SETSEL};
use windows::Win32::UI::Input::Ime::{ImmAssociateContextEx, HIMC, IACE_CHILDREN, IACE_DEFAULT};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    GetKeyState, MapVirtualKeyW, MAPVK_VK_TO_CHAR, VK_CONTROL, VK_ESCAPE, VK_MENU, VK_RETURN,
    VK_SHIFT, VK_TAB,
};
use windows::Win32::UI::Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass};
use windows::Win32::UI::WindowsAndMessaging::{
    GetClientRect, GetParent, GetWindowTextLengthW, PostMessageW, SendMessageW,
    SetLayeredWindowAttributes, ES_AUTOHSCROLL, LWA_ALPHA, PRF_CLIENT, PRF_ERASEBKGND,
    WINDOW_STYLE, WM_APP, WM_CHAR, WM_GETFONT, WM_KEYDOWN, WM_KEYUP, WM_KILLFOCUS, WM_LBUTTONDOWN,
    WM_MOUSEWHEEL, WM_NCDESTROY, WM_PAINT, WM_PRINTCLIENT, WM_SETFOCUS, WM_SYSCHAR, WM_SYSKEYDOWN,
    WM_SYSKEYUP, WS_CHILD, WS_EX_LAYERED, WS_TABSTOP,
};
use windows_core::w;

/// 親に届く知らせ: Tab を押した(wparam は Shift を押していれば 1，lparam は欄)
pub const WM_FIELD_TAB: u32 = WM_APP + 1;
/// 親に届く知らせ: Enter を押した(lparam は欄)
pub const WM_FIELD_ENTER: u32 = WM_APP + 2;
/// 親に届く知らせ: フォーカスが入った・出た(wparam は入ったら 1，lparam は欄)
pub const WM_FIELD_FOCUS: u32 = WM_APP + 3;
/// 親に届く知らせ: キーを記録した(lparam は欄)．wparam が 1 なら欄には入れず，押したキーを持っている(take_captured で受け取る)
pub const WM_FIELD_RECORDED: u32 = WM_APP + 4;
/// 親に届く知らせ: Esc を押した(lparam は欄．シート・カスタムテーマの編集の画面と，書き方のチップを閉じる)
pub const WM_FIELD_ESCAPE: u32 = WM_APP + 5;
/// 親に届く知らせ: キーの記録を始めた・やめた(wparam は始めたら 1，lparam は欄)
pub const WM_FIELD_RECORDING: u32 = WM_APP + 6;

const SUBCLASS: usize = 0x5391;

thread_local! {
    /// 案内の文字の色(テーマが変わったら親が変える)
    static PLACEHOLDER: Cell<COLORREF> = const { Cell::new(COLORREF(0x0080_8080)) };
}

pub fn set_placeholder_color(color: tokens::Rgb) {
    PLACEHOLDER.with(|cell| cell.set(colorref(color)));
}

/// 欄ごとに持つもの(SetWindowSubclass の参照に入れ，WM_NCDESTROY で放す)
struct FieldData {
    placeholder: Vec<u16>,
    /// キーを記録しているときの案内．記録していなければ None
    recording: Option<Vec<u16>>,
    /// 押したらキーを記録し始める欄の案内(キー設定のキーの欄．macOS の KeyField は押して記録する)
    record_on_click: Option<Vec<u16>>,
    /// 記録を始める前の欄の文字．キーを押さずに記録をやめたら戻す(macOS の KeyField は記録をやめても前のキーを残す)
    saved: Option<String>,
    /// 押したキーを欄に入れずに親へ渡す記録か(キー設定の「キーで検索」．欄の文字は記録の前のまま残す)
    capture: bool,
    /// 親へ渡す，押したキーの書き方(capture の記録で押したキー)
    captured: Option<String>,
    /// 記録したキーの文字(WM_CHAR)を 1 回だけ捨てる．キーを記録するのは押したとき(WM_KEYDOWN)で，同じキーの文字がそのあとに届く．
    /// 捨てないと，Space を記録した欄に空白が入る(「キーで検索」では検索欄に空白が入り，どの行も当たらなくなる)
    swallow_char: bool,
}

/// 枠の無い欄を作る(見えない状態で作る．置くときに見せる)
pub fn create(parent: HWND, id: u16, placeholder: &str, font: &Font) -> Option<HWND> {
    // 親のウィンドウの背景が Mica(透明)でも GDI で描いた欄が透けないよう，自分の面を持つウィンドウ(子の WS_EX_LAYERED．
    // Windows 8 からで，マニフェストの宣言が要る．build.rs)にして，不透明に重ねる
    let window = super::win32::create(
        WS_EX_LAYERED,
        w!("EDIT"),
        "",
        WS_CHILD | WS_TABSTOP | WINDOW_STYLE(ES_AUTOHSCROLL as u32),
        (0, 0, 0, 0),
        Some(parent),
        id,
    )?;
    // SAFETY: window はこのスレッドのウィンドウ
    let _ = unsafe { SetLayeredWindowAttributes(window, COLORREF(0), u8::MAX, LWA_ALPHA) };
    super::win32::set_font(window, font);
    let data = Box::new(FieldData {
        placeholder: placeholder.encode_utf16().collect(),
        recording: None,
        record_on_click: None,
        saved: None,
        capture: false,
        captured: None,
        swallow_char: false,
    });
    // SAFETY: window はこのスレッドのウィンドウ．data は WM_NCDESTROY で Box に戻して放す
    unsafe {
        let _ = SetWindowSubclass(
            window,
            Some(procedure),
            SUBCLASS,
            Box::into_raw(data) as usize,
        );
    }
    Some(window)
}

/// 欄で選んでいる範囲(UTF-16 の位置．入力位置なら空の範囲)．欄にフォーカスが無くても前の範囲を返す
pub fn selection(window: HWND) -> std::ops::Range<usize> {
    let (mut start, mut end) = (0u32, 0u32);
    // SAFETY: このスレッドの欄．start と end はこの関数の中の値で，EDIT が書き込む
    unsafe {
        SendMessageW(
            window,
            EM_GETSEL,
            Some(WPARAM((&raw mut start) as usize)),
            Some(LPARAM((&raw mut end) as isize)),
        );
    }
    start as usize..end.max(start) as usize
}

/// 欄の range(UTF-16 の位置)を text に置き換え，入力位置をそのあとに置く．欄の取り消し(Ctrl+Z)で戻せる．
/// 欄は変わったことを知らせる(EN_CHANGE)
pub fn replace(window: HWND, range: std::ops::Range<usize>, text: &str) {
    let text = windows_core::HSTRING::from(text);
    // SAFETY: このスレッドの欄．text は呼び出しのあいだ生きている
    unsafe {
        SendMessageW(
            window,
            EM_SETSEL,
            Some(WPARAM(range.start)),
            Some(LPARAM(range.end as isize)),
        );
        SendMessageW(
            window,
            EM_REPLACESEL,
            Some(WPARAM(1)),
            Some(LPARAM(text.as_ptr() as isize)),
        );
    }
}

/// 欄の文字が変わった(親が EN_CHANGE で呼ぶ)．EDIT は打った字と消した字を WM_PAINT を通さずにその場で描くので，
/// 空になったときは描き直しを求めて，案内の文字をもう一度出す
pub fn changed(window: HWND) {
    // SAFETY: このスレッドのウィンドウ
    if unsafe { GetWindowTextLengthW(window) } == 0 {
        super::win32::invalidate(window);
    }
}

/// 案内の文字を変える
pub fn set_placeholder(window: HWND, placeholder: &str) {
    with_data(window, |data| {
        data.placeholder = placeholder.encode_utf16().collect();
    });
    super::win32::invalidate(window);
}

/// 欄にフォーカスを入れて，次に押したキーを受け取る(キー設定の「キーで検索」)．prompt は記録しているあいだの案内．
/// 押したキーは欄に入れず(欄は記録の前の文字に戻す)，WM_FIELD_RECORDED(wparam は 1)で親に知らせる
pub fn start_recording(window: HWND, prompt: &str) {
    let before = super::win32::window_text(window);
    with_data(window, |data| {
        // 記録しているあいだにもう一度始めたら，初めの文字を残す
        if data.recording.is_none() {
            data.saved = Some(before);
        }
        data.recording = Some(prompt.encode_utf16().collect());
        data.capture = true;
        data.captured = None;
    });
    // IME が「かな」「変換」などのキーを先に取ると欄に届かないので，記録しているあいだはこの欄で IME を使わない
    set_ime(window, false);
    super::win32::set_text(window, "");
    super::win32::focus(window);
    super::win32::invalidate(window);
    notify_parent(window, WM_FIELD_RECORDING, 1);
}

/// キーを押さずに記録をやめ，欄を記録の前の文字に戻す(キーの欄の「記録を停止」)．記録していなければ何もしない
pub fn stop_recording(window: HWND) {
    let mut stopped = None;
    with_data(window, |data| {
        if data.recording.take().is_some() {
            data.capture = false;
            stopped = Some(data.saved.take());
        }
    });
    if let Some(saved) = stopped {
        restore(window, saved);
    }
}

/// start_recording の記録で押したキーの書き方を受け取る(一度だけ)
pub fn take_captured(window: HWND) -> Option<String> {
    let mut captured = None;
    with_data(window, |data| captured = data.captured.take());
    captured
}

/// 記録をやめたあとの欄を元に戻す．IME を使えるようにし，記録の前の文字を入れ直して，親に知らせる
fn restore(window: HWND, saved: Option<String>) {
    set_ime(window, true);
    if let Some(saved) = saved {
        super::win32::set_text(window, &saved);
    }
    super::win32::invalidate(window);
    notify_parent(window, WM_FIELD_RECORDING, 0);
}

/// 押したらキーを記録し始める欄にする(prompt は記録しているあいだの案内)．None なら普通の欄に戻す
/// (欄は前のページの欄を使い回すので，取り出すたびに決め直す)
pub fn set_record_on_click(window: HWND, prompt: Option<&str>) {
    with_data(window, |data| {
        data.record_on_click = prompt.map(|prompt| prompt.encode_utf16().collect());
        data.recording = None;
        data.saved = None;
        data.capture = false;
        data.captured = None;
    });
}

/// 欄で IME を使うか(記録しているあいだだけ使わない)
fn set_ime(window: HWND, enabled: bool) {
    let flags = if enabled { IACE_DEFAULT } else { IACE_CHILDREN };
    // SAFETY: このスレッドのウィンドウ．使わないときは入力のコンテキストを外し，使うときは既定のものに戻す
    let _ = unsafe { ImmAssociateContextEx(window, HIMC::default(), flags) };
}

fn with_data(window: HWND, f: impl FnOnce(&mut FieldData)) {
    use windows::Win32::UI::Shell::GetWindowSubclass;
    let mut pointer = 0usize;
    // SAFETY: この欄に付けた手続きの参照を読む．付けていなければ false が返る
    let found = unsafe { GetWindowSubclass(window, Some(procedure), SUBCLASS, Some(&mut pointer)) };
    if !found.as_bool() || pointer == 0 {
        return;
    }
    // SAFETY: pointer は create で Box::into_raw した FieldData．UI スレッドだけで使い，ここでは借りるだけ
    let data = unsafe { &mut *(pointer as *mut FieldData) };
    f(data);
}

/// 入力欄の背景の塗り(WM_CTLCOLOREDIT で返す)．色を変えたら作り直す
pub struct Brush(HBRUSH);

impl Brush {
    pub fn new(color: tokens::Rgb) -> Self {
        // SAFETY: 色を渡して作るだけ
        Self(unsafe { CreateSolidBrush(colorref(color)) })
    }

    pub fn handle(&self) -> isize {
        self.0 .0 as isize
    }
}

impl Drop for Brush {
    fn drop(&mut self) {
        // SAFETY: new で作った塗り
        let _ = unsafe { DeleteObject(HGDIOBJ(self.0 .0)) };
    }
}

/// WM_CTLCOLOREDIT の DC に文字と背景の色を付ける
pub fn color_field(hdc: usize, text: tokens::Rgb, background: tokens::Rgb) {
    use windows::Win32::Graphics::Gdi::{SetBkColor, HDC};
    let hdc = HDC(hdc as *mut _);
    // SAFETY: WM_CTLCOLOREDIT で受けた描いている途中の DC
    unsafe {
        SetTextColor(hdc, colorref(text));
        SetBkColor(hdc, colorref(background));
    }
}

fn notify_parent(window: HWND, message: u32, wparam: usize) {
    // SAFETY: このスレッドのウィンドウの親に知らせを置くだけ
    unsafe {
        if let Ok(parent) = GetParent(window) {
            let _ = PostMessageW(
                Some(parent),
                message,
                WPARAM(wparam),
                LPARAM(window.0 as isize),
            );
        }
    }
}

fn pressed(key: u16) -> bool {
    // SAFETY: 引数は定数のキーの番号
    unsafe { GetKeyState(i32::from(key)) < 0 }
}

extern "system" fn procedure(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
    _id: usize,
    data: usize,
) -> LRESULT {
    probe(window, message, "in");
    let result = std::panic::catch_unwind(|| handle(window, message, wparam, lparam, data));
    let result = match result {
        Ok(Some(result)) => result,
        // SAFETY: Windows が渡したウィンドウと引数をそのまま既定の手続きに渡す
        _ => unsafe { DefSubclassProc(window, message, wparam, lparam) },
    };
    if message != WM_NCDESTROY {
        probe(window, message, "out");
    }
    result
}

/// 調べるための一時の記録(あとで消す)
fn probe(window: HWND, message: u32, when: &str) {
    use std::io::Write;
    use windows::Win32::Graphics::Gdi::{GetDC, GetPixel, ReleaseDC};
    use windows::Win32::UI::WindowsAndMessaging::IsWindowVisible;
    let Ok(path) = std::env::var("HAJIME_FIELD_LOG") else {
        return;
    };
    // SAFETY: 調べるための読み取りだけ
    unsafe {
        if !IsWindowVisible(window).as_bool() && !matches!(message, 0x18 | 0x46 | 0x47) {
            return;
        }
        let hdc = GetDC(Some(window));
        let back = GetPixel(hdc, 100, 1);
        let ink = (4..90)
            .step_by(2)
            .filter(|x| (4..16).step_by(3).any(|y| GetPixel(hdc, *x, y) != back))
            .count();
        ReleaseDC(Some(window), hdc);
        let time = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map_or(0, |time| time.as_millis() % 1_000_000);
        if let Ok(mut file) = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(path)
        {
            let _ = writeln!(
                file,
                "{time} {:?} {message:#06x} {when} ink={ink}",
                window.0
            );
        }
    }
}

fn handle(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
    data: usize,
) -> Option<LRESULT> {
    // SAFETY: data は create で Box::into_raw した FieldData(WM_NCDESTROY までは生きている)
    let field = unsafe { (data as *mut FieldData).as_mut() }?;
    match message {
        WM_KEYDOWN | WM_SYSKEYDOWN if field.recording.is_some() => {
            let vk = (wparam.0 & 0xffff) as u16;
            let scan = ((lparam.0 >> 16) & 0xff) as u16;
            // 修飾キーを除いたそのキーの文字(記号のキーの文字を書くため)
            // SAFETY: キーの番号を渡して文字を引くだけ
            let character =
                char::from_u32(unsafe { MapVirtualKeyW(u32::from(vk), MAPVK_VK_TO_CHAR) } & 0xffff)
                    .filter(|character| *character != '\0');
            if let Some(notation) = crate::keys::from_key(
                vk,
                scan,
                character,
                pressed(VK_CONTROL.0),
                pressed(VK_MENU.0),
                pressed(VK_SHIFT.0),
            ) {
                field.recording = None;
                field.swallow_char = true;
                set_ime(window, true);
                let saved = field.saved.take();
                if std::mem::take(&mut field.capture) {
                    // 押したキーは親に渡し，欄は記録の前の文字に戻す
                    field.captured = Some(notation);
                    super::win32::set_text(window, &saved.unwrap_or_default());
                    super::win32::invalidate(window);
                    notify_parent(window, WM_FIELD_RECORDED, 1);
                } else {
                    super::win32::set_text(window, &crate::keys::display(&notation));
                    notify_parent(window, WM_FIELD_RECORDED, 0);
                }
                notify_parent(window, WM_FIELD_RECORDING, 0);
            }
            Some(LRESULT(0))
        }
        // 記録しているあいだは文字を入れない
        WM_CHAR | WM_SYSCHAR if field.recording.is_some() => Some(LRESULT(0)),
        // 記録したキーの文字は入れない(1 回だけ)
        WM_CHAR | WM_SYSCHAR if std::mem::take(&mut field.swallow_char) => Some(LRESULT(0)),
        // 文字にならないキーを記録したあとは，次に打つ文字を捨てない(キーを離したら終わり)
        WM_KEYUP | WM_SYSKEYUP if field.swallow_char => {
            field.swallow_char = false;
            None
        }
        // キーの欄は押したら記録し始める(打って書くこともできる)．次に押したキーをキー設定の書き方
        // (crate::keys::from_key)にして入れ，押すまでは案内を出す．修飾キーだけを押しているあいだは待つ．
        // フォーカスが外れたらやめる(WM_KILLFOCUS)
        WM_LBUTTONDOWN if field.recording.is_none() && field.record_on_click.is_some() => {
            field.recording = field.record_on_click.clone();
            field.capture = false;
            field.saved = Some(super::win32::window_text(window));
            // IME が「かな」「変換」などのキーを先に取ると欄に届かないので，記録しているあいだはこの欄で IME を使わない
            set_ime(window, false);
            super::win32::set_text(window, "");
            super::win32::invalidate(window);
            notify_parent(window, WM_FIELD_RECORDING, 1);
            // SAFETY: ウィンドウの手続きが受けたものをそのまま渡す(フォーカスを入れる)
            Some(unsafe { DefSubclassProc(window, message, wparam, lparam) })
        }
        WM_KEYDOWN if wparam.0 == usize::from(VK_TAB.0) => {
            notify_parent(window, WM_FIELD_TAB, usize::from(pressed(VK_SHIFT.0)));
            Some(LRESULT(0))
        }
        WM_KEYDOWN if wparam.0 == usize::from(VK_RETURN.0) => {
            notify_parent(window, WM_FIELD_ENTER, 0);
            Some(LRESULT(0))
        }
        // Tab・Enter・Esc の文字は入れない(EDIT が鳴らす音も止める)
        WM_CHAR if matches!(wparam.0, 0x09 | 0x0D | 0x1B) => Some(LRESULT(0)),
        WM_KEYDOWN if wparam.0 == usize::from(VK_ESCAPE.0) => {
            notify_parent(window, WM_FIELD_ESCAPE, 0);
            Some(LRESULT(0))
        }
        WM_SETFOCUS | WM_KILLFOCUS => {
            // フォーカスが外れたら記録をやめ，欄を記録の前の文字に戻す
            if message == WM_KILLFOCUS && field.recording.take().is_some() {
                field.capture = false;
                let saved = field.saved.take();
                restore(window, saved);
            }
            notify_parent(window, WM_FIELD_FOCUS, usize::from(message == WM_SETFOCUS));
            None
        }
        WM_MOUSEWHEEL => {
            // 欄の上でもページを送る
            // SAFETY: このスレッドのウィンドウの親にそのまま渡す
            unsafe {
                if let Ok(parent) = GetParent(window) {
                    SendMessageW(parent, message, Some(wparam), Some(lparam));
                }
            }
            Some(LRESULT(0))
        }
        WM_PAINT => {
            // SAFETY: このスレッドのウィンドウ．空でなければ既定の描き方に任せる
            if unsafe { GetWindowTextLengthW(window) } != 0 {
                return Some(unsafe { DefSubclassProc(window, message, wparam, lparam) });
            }
            // 空なら，既定の描き方(WM_PRINTCLIENT)と案内の文字を同じ描画の中で描く．
            // 欄は自分の面を持つウィンドウなので，描画を終えたあとに DC を借りて重ねた分は画面に出ない
            let text = field
                .recording
                .as_ref()
                .unwrap_or(&field.placeholder)
                .clone();
            let mut paint = PAINTSTRUCT::default();
            // SAFETY: BeginPaint と EndPaint を対にする．hdc は描画のあいだだけ使う
            unsafe {
                let hdc = BeginPaint(window, &mut paint);
                DefSubclassProc(
                    window,
                    WM_PRINTCLIENT,
                    WPARAM(hdc.0 as usize),
                    LPARAM((PRF_CLIENT | PRF_ERASEBKGND) as isize),
                );
                paint_placeholder(window, hdc, text);
                let _ = EndPaint(window, &paint);
            }
            Some(LRESULT(0))
        }
        WM_NCDESTROY => {
            // SAFETY: create で付けた手続きを外し，Box に戻して放す
            unsafe {
                let _ = RemoveWindowSubclass(window, Some(procedure), SUBCLASS);
                drop(Box::from_raw(data as *mut FieldData));
                Some(DefSubclassProc(window, message, wparam, lparam))
            }
        }
        _ => None,
    }
}

/// 空の欄に案内の文字を描く
fn paint_placeholder(window: HWND, hdc: HDC, mut text: Vec<u16>) {
    if text.is_empty() {
        return;
    }
    // SAFETY: hdc は描画のあいだの DC．書体は選んで戻す
    unsafe {
        let font = SendMessageW(window, WM_GETFONT, None, None).0;
        let old = SelectObject(hdc, HGDIOBJ(font as *mut _));
        SetBkMode(hdc, TRANSPARENT);
        SetTextColor(hdc, PLACEHOLDER.with(Cell::get));
        let mut rect = RECT::default();
        let _ = GetClientRect(window, &mut rect);
        // EDIT の文字の左の余白(EC_LEFTMARGIN の既定)に合わせる
        rect.left += 1;
        DrawTextW(
            hdc,
            &mut text,
            &mut rect,
            DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX,
        );
        SelectObject(hdc, old);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use windows::Win32::Graphics::Gdi::{GetDC, GetPixel, ReleaseDC};
    use windows::Win32::UI::WindowsAndMessaging::{
        DispatchMessageW, PeekMessageW, TranslateMessage, EN_CHANGE, MSG, PM_REMOVE, WM_COMMAND,
        WS_EX_TOOLWINDOW, WS_POPUP, WS_VISIBLE,
    };

    const WIDTH: i32 = 240;
    const HEIGHT: i32 = 24;

    /// たまっているメッセージ(描き直しを含む)を処理する
    fn pump() {
        let mut message = MSG::default();
        // SAFETY: このスレッドのメッセージを取り出して渡すだけ
        unsafe {
            while PeekMessageW(&mut message, None, 0, 0, PM_REMOVE).as_bool() {
                let _ = TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
    }

    /// 画面に出ている案内の文字の色の点の数(縦の線(カーソル)の出る左の端は数えない)
    fn ink(field: HWND) -> usize {
        pump();
        // SAFETY: このスレッドのウィンドウの DC を借りて読み，返す
        unsafe {
            let hdc = GetDC(Some(field));
            let background = GetPixel(hdc, WIDTH - 2, 1);
            let count = (4..WIDTH - 2)
                .flat_map(|x| (1..HEIGHT - 1).map(move |y| (x, y)))
                .filter(|(x, y)| GetPixel(hdc, *x, *y) != background)
                .count();
            ReleaseDC(Some(field), hdc);
            count
        }
    }

    /// 設定の画面のウィンドウと同じく，欄の文字が変わった知らせを changed に渡す親
    extern "system" fn parent_procedure(
        window: HWND,
        message: u32,
        wparam: WPARAM,
        lparam: LPARAM,
        _id: usize,
        _data: usize,
    ) -> LRESULT {
        if message == WM_COMMAND && (wparam.0 >> 16) as u32 == EN_CHANGE {
            changed(HWND(lparam.0 as *mut _));
        }
        // SAFETY: Windows が渡したものをそのまま既定の手続きに渡す
        unsafe { DefSubclassProc(window, message, wparam, lparam) }
    }

    fn type_character(field: HWND, code: usize) {
        super::super::win32::send(field, WM_CHAR, code, 0);
    }

    #[test]
    fn 空の欄の案内の文字は_何をしたあとも消えない() {
        use super::super::win32::{destroy, enable, focus, place, set_text, show};
        let parent = super::super::win32::create(
            WS_EX_TOOLWINDOW,
            w!("STATIC"),
            "",
            WS_POPUP | WS_VISIBLE,
            (40, 40, WIDTH + 20, HEIGHT * 3),
            None,
            0,
        )
        .unwrap();
        // SAFETY: このスレッドのウィンドウに，参照を持たない手続きを付ける
        let _ = unsafe { SetWindowSubclass(parent, Some(parent_procedure), 1, 0) };
        let font = Font::new("Yu Gothic UI", 14).unwrap();
        let field = create(parent, 1, "実行ファイル名", &font).unwrap();
        let other = create(parent, 2, "直前の文字列", &font).unwrap();
        place(field, 0, 0, WIDTH, HEIGHT);
        place(other, 0, HEIGHT, WIDTH, HEIGHT);
        show(field, true);
        show(other, true);
        let steps: [(&str, &dyn Fn()); 12] = [
            ("出した直後", &|| {}),
            ("フォーカスを入れた", &|| focus(field)),
            ("1 字打って消した", &|| {
                type_character(field, 'a' as usize);
                pump();
                type_character(field, 8);
            }),
            ("フォーカスを外した", &|| focus(other)),
            ("もう一度フォーカスを入れた", &|| focus(field)),
            ("全部選んで置き換えた", &|| {
                replace(field, 0..0, "abc");
                pump();
                replace(field, 0..3, "");
            }),
            ("中身を空にした", &|| {
                set_text(field, "abc");
                pump();
                set_text(field, "");
            }),
            ("使えなくして戻した", &|| {
                enable(field, false);
                pump();
                enable(field, true);
            }),
            ("隠して出した", &|| {
                show(field, false);
                pump();
                show(field, true);
            }),
            ("案内を変えた", &|| set_placeholder(field, "英字の文")),
            ("書体を入れ直した", &|| {
                super::super::win32::set_font(field, &font)
            }),
            ("動かした", &|| {
                place(field, 0, HEIGHT * 2, WIDTH, HEIGHT)
            }),
        ];
        let counts: Vec<(&str, usize)> = steps
            .iter()
            .map(|(name, step)| {
                step();
                (*name, ink(field))
            })
            .collect();
        // ページを替えたときと同じく，隠しているあいだに案内を変えて出す
        show(other, false);
        pump();
        set_placeholder(other, "英字か読み");
        show(other, true);
        let reused = ink(other);
        super::super::win32::invalidate(other);
        let redrawn = ink(other);
        destroy(parent);
        assert_eq!(reused, redrawn, "使い回した欄に前の案内が残っている");
        assert!(counts.iter().all(|(_, count)| *count > 40), "{counts:?}");
    }
}
