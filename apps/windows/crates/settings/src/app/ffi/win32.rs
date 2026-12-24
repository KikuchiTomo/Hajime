//! Win32 の呼び出し(ウィンドウ・メッセージ・OS の設定・標準のウィンドウ(ファイル・色・知らせ))．
//! ここで扱う HWND は，すべてこのプロセスの UI スレッドで作ったもの

use windows::Win32::Foundation::{
    CloseHandle, GetLastError, COLORREF, ERROR_ALREADY_EXISTS, HWND, LPARAM, LRESULT, POINT, RECT,
    SYSTEMTIME, WPARAM,
};
use windows::Win32::Graphics::Dwm::{
    DwmEnableBlurBehindWindow, DwmExtendFrameIntoClientArea, DwmGetWindowAttribute,
    DwmSetWindowAttribute, DWMSBT_MAINWINDOW, DWMSBT_NONE, DWMWA_EXTENDED_FRAME_BOUNDS,
    DWMWA_SYSTEMBACKDROP_TYPE, DWMWA_USE_IMMERSIVE_DARK_MODE, DWMWA_WINDOW_CORNER_PREFERENCE,
    DWMWCP_ROUND,
};
use windows::Win32::Graphics::Gdi::{
    ClientToScreen, CreateFontIndirectW, CreateRectRgn, DeleteObject, GetMonitorInfoW, GetSysColor,
    InvalidateRect, MonitorFromWindow, ScreenToClient, UpdateWindow, ANTIALIASED_QUALITY,
    FONT_QUALITY, FW_NORMAL, HFONT, HGDIOBJ, LOGFONTW, MONITORINFO, MONITOR_DEFAULTTONEAREST,
    SYS_COLOR_INDEX,
};
use windows::Win32::System::Com::{
    CoCreateInstance, CoInitializeEx, CoTaskMemFree, CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Registry::{
    RegGetValueW, RegSetKeyValueW, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE, REG_DWORD,
    RRF_RT_REG_DWORD, RRF_RT_REG_SZ,
};
use windows::Win32::System::Threading::{CreateMutexW, GetCurrentThreadId};
use windows::Win32::System::Time::SystemTimeToTzSpecificLocalTime;
use windows::Win32::UI::Accessibility::{HCF_HIGHCONTRASTON, HIGHCONTRASTW};
use windows::Win32::UI::Controls::MARGINS;
use windows::Win32::UI::HiDpi::{
    GetDpiForWindow, SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};
use windows::Win32::UI::Input::KeyboardAndMouse::{
    EnableWindow, GetFocus, GetKeyState, ReleaseCapture, SetCapture, SetFocus, TrackMouseEvent,
    TME_LEAVE, TRACKMOUSEEVENT, VK_CONTROL, VK_SHIFT,
};
use windows::Win32::UI::Shell::Common::COMDLG_FILTERSPEC;
use windows::Win32::UI::Shell::{
    FileOpenDialog, FileSaveDialog, IFileDialog, IFileOpenDialog, IShellItem,
    SHCreateItemFromParsingName, ShellExecuteW, FILEOPENDIALOGOPTIONS, FOS_ALLOWMULTISELECT,
    FOS_FORCEFILESYSTEM, FOS_PICKFOLDERS, SIGDN_FILESYSPATH,
};
use windows::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, CreatePopupMenu, DestroyMenu, GetCursorPos, SetForegroundWindow, TrackPopupMenuEx,
    MF_STRING, TPM_LEFTALIGN, TPM_NONOTIFY, TPM_RETURNCMD, TPM_TOPALIGN,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, FindWindowW,
    GetClientRect, GetMessageW, GetWindow, GetWindowRect, GetWindowTextLengthW, GetWindowTextW,
    IsIconic, KillTimer, LoadCursorW, LoadIconW, MessageBoxW, PostMessageW, PostQuitMessage,
    RegisterClassExW, SendMessageW, SetTimer, SetWindowPos, SetWindowTextW, SetWindowsHookExW,
    ShowWindow, SystemParametersInfoW, TranslateMessage, UnhookWindowsHookEx, CS_DBLCLKS,
    CS_DROPSHADOW, CS_HREDRAW, CS_VREDRAW, GW_CHILD, GW_HWNDNEXT, HCBT_ACTIVATE, HHOOK, HMENU,
    IDC_ARROW, IDOK, IDYES, MB_ICONINFORMATION, MB_ICONQUESTION, MB_ICONWARNING, MB_OK,
    MB_OKCANCEL, MB_YESNO, MINMAXINFO, MSG, SPI_GETCLIENTAREAANIMATION, SPI_GETHIGHCONTRAST,
    SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SWP_NOZORDER, SW_HIDE, SW_RESTORE, SW_SHOW, SW_SHOWNA,
    SW_SHOWNORMAL, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, WH_CBT, WINDOW_EX_STYLE, WINDOW_STYLE,
    WM_SETFONT, WNDCLASSEXW, WNDPROC,
};
use windows_core::{w, BOOL, HSTRING, PCWSTR};

pub use windows::Win32::Foundation::HWND as Window;

/// 96dpi のときの 1 ピクセル
pub const BASE_DPI: u32 = 96;

pub fn system_color(index: SYS_COLOR_INDEX) -> tokens::Rgb {
    // SAFETY: 引数は定数の色の番号だけで，戻り値を読むだけ
    let value = unsafe { GetSysColor(index) };
    tokens::Rgb {
        red: (value & 0xff) as u8,
        green: ((value >> 8) & 0xff) as u8,
        blue: ((value >> 16) & 0xff) as u8,
    }
}

pub fn colorref(color: tokens::Rgb) -> COLORREF {
    COLORREF(u32::from(color.red) | (u32::from(color.green) << 8) | (u32::from(color.blue) << 16))
}

fn set_dpi_aware() {
    // SAFETY: プロセスの最初に一度だけ呼ぶ．失敗しても既定の扱いのまま動く
    let _ = unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
}

/// 画面を使う準備をする．プロセスの最初に画面のスレッドで一度だけ呼ぶ(Linux は GTK を使えるようにし，画面につなげなければ false)
pub fn prepare_ui() -> bool {
    set_dpi_aware();
    // ファイルを選ぶウィンドウ(IFileDialog)は COM を使う
    initialize_com();
    true
}

pub fn dpi(window: HWND) -> u32 {
    // SAFETY: このスレッドで作ったウィンドウ
    let dpi = unsafe { GetDpiForWindow(window) };
    if dpi == 0 {
        BASE_DPI
    } else {
        dpi
    }
}

/// 96dpi の値をウィンドウの DPI の値にする
pub fn scale(value: f32, dpi: u32) -> i32 {
    (value * dpi as f32 / BASE_DPI as f32).round() as i32
}

/// ウィンドウの種類を登録する．同じ名前を二度登録したときの失敗は無視する(ウィンドウを作るときに分かる)．
/// アイコンは実行ファイルのリソースの 1 番(無ければ既定)．shadow は影を落とすウィンドウ(開いた一覧)
pub fn register_class(name: PCWSTR, procedure: WNDPROC, shadow: bool) {
    // SAFETY: 名前は静的な文字列，手続きは extern "system" の関数
    unsafe {
        let Ok(instance) = GetModuleHandleW(None) else {
            return;
        };
        // 1 番のアイコン(MAKEINTRESOURCE(1))
        let icon = LoadIconW(
            Some(instance.into()),
            PCWSTR(std::ptr::without_provenance(1)),
        )
        .unwrap_or_default();
        let mut style = CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS;
        if shadow {
            style |= CS_DROPSHADOW;
        }
        let class = WNDCLASSEXW {
            cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
            style,
            lpfnWndProc: procedure,
            hInstance: instance.into(),
            hIcon: icon,
            hIconSm: icon,
            hCursor: LoadCursorW(None, IDC_ARROW).unwrap_or_default(),
            lpszClassName: name,
            ..Default::default()
        };
        RegisterClassExW(&class);
    }
}

#[allow(clippy::too_many_arguments)]
pub fn create(
    ex_style: WINDOW_EX_STYLE,
    class: PCWSTR,
    text: &str,
    style: WINDOW_STYLE,
    rect: (i32, i32, i32, i32),
    parent: Option<HWND>,
    id: u16,
) -> Option<HWND> {
    let (x, y, width, height) = rect;
    let child = style.contains(windows::Win32::UI::WindowsAndMessaging::WS_CHILD);
    // SAFETY: class は登録済みか標準の部品の名前．親はこのスレッドのウィンドウ．id は子のウィンドウだけに使う
    unsafe {
        let instance = GetModuleHandleW(None).ok()?;
        CreateWindowExW(
            ex_style,
            class,
            &HSTRING::from(text),
            style,
            x,
            y,
            width,
            height,
            parent,
            (child && parent.is_some()).then(|| HMENU(usize::from(id) as *mut _)),
            Some(instance.into()),
            None,
        )
        .ok()
    }
}

pub fn send(window: HWND, message: u32, wparam: usize, lparam: isize) -> isize {
    // SAFETY: 送る値はポインタを含まない(文字列を送るときは send_text を使う)
    unsafe { SendMessageW(window, message, Some(WPARAM(wparam)), Some(LPARAM(lparam))) }.0
}

/// 自分のウィンドウにメッセージを置く(手続きの外で処理させる)
pub fn post(window: HWND, message: u32, wparam: usize, lparam: isize) {
    // SAFETY: 送る値はポインタを含まない
    let _ = unsafe { PostMessageW(Some(window), message, WPARAM(wparam), LPARAM(lparam)) };
}

pub fn default_procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    // SAFETY: ウィンドウの手続きが受けたものをそのまま渡す
    unsafe { DefWindowProcW(window, message, wparam, lparam) }
}

pub fn set_font(window: HWND, font: &Font) {
    send(window, WM_SETFONT, font.0 .0 as usize, 1);
}

pub fn set_text(window: HWND, text: &str) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe { SetWindowTextW(window, &HSTRING::from(text)) };
}

pub fn window_text(window: HWND) -> String {
    // SAFETY: このスレッドのウィンドウ
    let length = unsafe { GetWindowTextLengthW(window) };
    let mut buffer = vec![0u16; usize::try_from(length).unwrap_or(0) + 1];
    // SAFETY: buffer はこの関数の中の値で，長さを渡す
    let copied = unsafe { GetWindowTextW(window, &mut buffer) };
    String::from_utf16_lossy(&buffer[..usize::try_from(copied).unwrap_or(0).min(buffer.len())])
}

pub fn place(window: HWND, x: i32, y: i32, width: i32, height: i32) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe {
        SetWindowPos(
            window,
            None,
            x,
            y,
            width,
            height,
            SWP_NOZORDER | SWP_NOACTIVATE,
        )
    };
}

/// 枠を外し，タスクバーを除いた画面いっぱいに広げる(初期設定の舞台)
pub fn fill_screen(window: HWND) {
    use windows::Win32::UI::WindowsAndMessaging::{
        SetWindowLongPtrW, GWL_STYLE, SWP_FRAMECHANGED, WS_MINIMIZEBOX, WS_POPUP, WS_SYSMENU,
    };
    let (left, top, right, bottom) = work_area(window);
    let style = WS_POPUP | WS_SYSMENU | WS_MINIMIZEBOX;
    // SAFETY: このスレッドのウィンドウ．見せる前に形を替え，枠の計算をやり直させる
    unsafe {
        SetWindowLongPtrW(window, GWL_STYLE, style.0 as isize);
        let _ = SetWindowPos(
            window,
            None,
            left,
            top,
            right - left,
            bottom - top,
            SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED,
        );
    }
}

/// 位置を変えずに大きさだけを変える
pub fn resize(window: HWND, width: i32, height: i32) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe {
        SetWindowPos(
            window,
            None,
            0,
            0,
            width,
            height,
            SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE,
        )
    };
}

pub fn show(window: HWND, visible: bool) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe { ShowWindow(window, if visible { SW_SHOW } else { SW_HIDE }) };
}

/// ほかのウィンドウの上に重ねる(キーボードの入力先は変えない)．ログオンのときのように，利用者の操作でなく開いたウィンドウは，
/// 前に出す許しが無く，ほかのアプリのウィンドウの後ろに隠れることがある．いちばん手前の印を付けてすぐ外すと，許しが無くても上に重なる
pub fn raise(window: HWND) {
    use windows::Win32::UI::WindowsAndMessaging::{HWND_NOTOPMOST, HWND_TOPMOST};
    for order in [HWND_TOPMOST, HWND_NOTOPMOST] {
        // SAFETY: このスレッドのウィンドウ
        let _ = unsafe {
            SetWindowPos(
                window,
                Some(order),
                0,
                0,
                0,
                0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
            )
        };
    }
}

/// 描き直しを待っている子のウィンドウ(入力欄)を，今すぐ描かせる．待っていない子には何もしない．
/// WM_PAINT は，ほかにすることが無いときに親から順に 1 つずつ届く．親が動き(スクロールバーが消えるまでなど)で毎フレーム
/// 描き直しているあいだは子に届かず，欄に案内の文字が出ないか，使い回す前の文字が残る．親が描いたあとに呼ぶ．
/// 子は色を親に聞く(WM_CTLCOLOREDIT)ので，画面の状態(APP)を借りていないときに呼ぶ
pub fn paint_children(window: HWND) {
    // SAFETY: このスレッドのウィンドウの子を順に見て，描き直しを頼むだけ
    unsafe {
        let mut child = GetWindow(window, GW_CHILD);
        while let Ok(current) = child {
            let _ = UpdateWindow(current);
            child = GetWindow(current, GW_HWNDNEXT);
        }
    }
}

/// 起動した側が決めた見せ方で見せる(最初に見せるとき)
pub fn show_default(window: HWND) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe {
        ShowWindow(
            window,
            windows::Win32::UI::WindowsAndMessaging::SW_SHOWDEFAULT,
        )
    };
}

/// 前に出さずに見せる(開いた一覧)
pub fn show_inactive(window: HWND) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe { ShowWindow(window, SW_SHOWNA) };
}

pub fn enable(window: HWND, enabled: bool) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe { EnableWindow(window, enabled) };
}

pub fn destroy(window: HWND) {
    // SAFETY: このスレッドのウィンドウ．子のウィンドウも一緒に消える
    let _ = unsafe { DestroyWindow(window) };
}

pub fn invalidate(window: HWND) {
    // SAFETY: このスレッドのウィンドウ．背景は自分で塗るので消さない
    let _ = unsafe { InvalidateRect(Some(window), None, false) };
}

/// 描き直しの求めを済んだことにする(WM_PAINT の中で自分で描いたあと)
pub fn validate(window: HWND) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe { windows::Win32::Graphics::Gdi::ValidateRect(Some(window), None) };
}

pub fn client_size(window: HWND) -> (i32, i32) {
    let mut rect = RECT::default();
    // SAFETY: rect はこの関数の中の値
    let _ = unsafe { GetClientRect(window, &mut rect) };
    (rect.right - rect.left, rect.bottom - rect.top)
}

/// ウィンドウの中の点を画面の点にする
pub fn to_screen(window: HWND, x: i32, y: i32) -> (i32, i32) {
    let mut point = POINT { x, y };
    // SAFETY: point はこの関数の中の値
    let _ = unsafe { ClientToScreen(window, &mut point) };
    (point.x, point.y)
}

/// 画面の点をウィンドウの中の点にする
pub fn to_client(window: HWND, x: i32, y: i32) -> (i32, i32) {
    let mut point = POINT { x, y };
    // SAFETY: point はこの関数の中の値
    let _ = unsafe { ScreenToClient(window, &mut point) };
    (point.x, point.y)
}

/// 枠とタイトルバーを含む，ウィンドウの大きさ
pub fn outer_size(window: HWND) -> Option<(i32, i32)> {
    let mut rect = RECT::default();
    // SAFETY: rect はこの関数の中の値
    unsafe { GetWindowRect(window, &mut rect) }.ok()?;
    Some((rect.right - rect.left, rect.bottom - rect.top))
}

/// 枠を含むウィンドウの，左上の画面の上の位置
pub fn outer_corner(window: HWND) -> (i32, i32) {
    let mut rect = RECT::default();
    // SAFETY: rect はこの関数の中の値
    let _ = unsafe { GetWindowRect(window, &mut rect) };
    (rect.left, rect.top)
}

/// 枠とタイトルバーが，中身のほかに使う幅と高さ
pub fn frame_size(window: HWND) -> (i32, i32) {
    let (width, height) = client_size(window);
    outer_size(window).map_or((0, 0), |outer| (outer.0 - width, outer.1 - height))
}

/// ウィンドウのある画面の作業領域(左・上・右・下)
pub fn work_area(window: HWND) -> (i32, i32, i32, i32) {
    let mut info = MONITORINFO {
        cbSize: std::mem::size_of::<MONITORINFO>() as u32,
        ..Default::default()
    };
    // SAFETY: info はこの関数の中の値で，cbSize を正しく入れている
    unsafe {
        let monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
        let _ = GetMonitorInfoW(monitor, &mut info);
    }
    let rect = info.rcWork;
    (rect.left, rect.top, rect.right, rect.bottom)
}

pub fn set_dark_title_bar(window: HWND, dark: bool) {
    let value = BOOL::from(dark);
    // SAFETY: value はこの関数の中の値で，大きさを正しく渡す
    let _ = unsafe {
        DwmSetWindowAttribute(
            window,
            DWMWA_USE_IMMERSIVE_DARK_MODE,
            (&raw const value).cast(),
            std::mem::size_of::<BOOL>() as u32,
        )
    };
}

/// ウィンドウの背景を Windows 11 の Mica にする(on が偽なら戻す)．枠をウィンドウの中まで広げ，背景を透明で描いたところに Mica が見える．
/// Mica を使えない Windows(22H2 より前)では偽を返し，枠も広げない
pub fn set_mica(window: HWND, on: bool) -> bool {
    let backdrop = if on { DWMSBT_MAINWINDOW } else { DWMSBT_NONE };
    // SAFETY: backdrop はこの関数の中の値で，大きさを正しく渡す
    let applied = unsafe {
        DwmSetWindowAttribute(
            window,
            DWMWA_SYSTEMBACKDROP_TYPE,
            (&raw const backdrop).cast(),
            std::mem::size_of_val(&backdrop) as u32,
        )
    }
    .is_ok();
    let extend = on && applied;
    let margin = if extend { -1 } else { 0 };
    let margins = MARGINS {
        cxLeftWidth: margin,
        cxRightWidth: margin,
        cyTopHeight: margin,
        cyBottomHeight: margin,
    };
    // SAFETY: margins はこの関数の中の値
    let _ = unsafe { DwmExtendFrameIntoClientArea(window, &margins) };
    extend
}

/// 透明に描いた所に，後ろの画面がそのまま見えるウィンドウにする(初期設定の舞台)．
/// 「透明効果」を切っているときと，使えないときは偽を返す(不透明に描く)
pub fn see_through(window: HWND) -> bool {
    use windows::Win32::Graphics::Dwm::{DWM_BB_BLURREGION, DWM_BB_ENABLE, DWM_BLURBEHIND};
    let on = !high_contrast() && registry_dword(w!("EnableTransparency")) != Some(0);
    // SAFETY: 空の範囲を渡すと，ぼかさずに，描いたアルファのとおりに後ろと重なる．範囲は呼び出しのあとに消す
    unsafe {
        let region = CreateRectRgn(0, 0, -1, -1);
        let blur = DWM_BLURBEHIND {
            dwFlags: DWM_BB_ENABLE | DWM_BB_BLURREGION,
            fEnable: BOOL::from(on),
            hRgnBlur: region,
            ..Default::default()
        };
        let applied = DwmEnableBlurBehindWindow(window, &blur).is_ok();
        let _ = DeleteObject(HGDIOBJ(region.0));
        on && applied
    }
}

/// ウィンドウを [左, 上, 幅, 高さ](ウィンドウの中のピクセル)の所だけにし，ほかの所を押すと後ろのアプリに届くようにする．
/// キーの入力も，後ろのウィンドウへ返す
pub fn keep_only(window: HWND, [left, top, width, height]: [i32; 4]) {
    use windows::Win32::Graphics::Gdi::SetWindowRgn;
    use windows::Win32::UI::WindowsAndMessaging::GetForegroundWindow;
    // SAFETY: このスレッドのウィンドウ．範囲は，渡したあとは OS が持つ．次のウィンドウは読むだけで，前に出すのは文字を打てるものだけ
    unsafe {
        let region = CreateRectRgn(left, top, left + width, top + height);
        SetWindowRgn(window, Some(region), true);
        if GetForegroundWindow() != window {
            return;
        }
        let mut next = GetWindow(window, GW_HWNDNEXT);
        while let Ok(behind) = next {
            if takes_keys(behind) {
                let _ = SetForegroundWindow(behind);
                return;
            }
            next = GetWindow(behind, GW_HWNDNEXT);
        }
    }
}

/// 利用者が前に出して使うウィンドウか(Alt + Tab に並ぶもの)．ほかのアプリの重ね表示や，OS が隠しているウィンドウに
/// 前を渡すと，打った文字がどこにも入らない
fn takes_keys(window: HWND) -> bool {
    use windows::Win32::Graphics::Dwm::DWMWA_CLOAKED;
    use windows::Win32::UI::WindowsAndMessaging::{
        GetWindowLongPtrW, IsWindowVisible, GWL_EXSTYLE, WS_EX_APPWINDOW, WS_EX_NOACTIVATE,
        WS_EX_TOOLWINDOW, WS_EX_TRANSPARENT,
    };
    let mut cloaked = 0_u32;
    // SAFETY: どれも読むだけ．ウィンドウが途中で閉じても，失敗か 0 が返る．cloaked はこの関数の中の値で，大きさを正しく渡す
    unsafe {
        let style = WINDOW_EX_STYLE(GetWindowLongPtrW(window, GWL_EXSTYLE) as u32);
        let is_tool = style.contains(WS_EX_TOOLWINDOW) && !style.contains(WS_EX_APPWINDOW);
        if is_tool || style.contains(WS_EX_NOACTIVATE) || style.contains(WS_EX_TRANSPARENT) {
            return false;
        }
        let _ = DwmGetWindowAttribute(
            window,
            DWMWA_CLOAKED,
            (&raw mut cloaked).cast(),
            std::mem::size_of_val(&cloaked) as u32,
        );
        cloaked == 0
            && IsWindowVisible(window).as_bool()
            && GetWindowTextLengthW(window) > 0
            && !IsIconic(window).as_bool()
    }
}

/// ウィンドウを画面に出さずに隠しておく(true)・出す(false)．出したあと最初に描くまでの白いフレームを見せないため，
/// 隠したまま見せて 1 枚描いてから出す
pub fn cloak(window: HWND, on: bool) {
    let value = windows_core::BOOL::from(on);
    // SAFETY: value はこの関数の中の値で，大きさを正しく渡す
    let _ = unsafe {
        DwmSetWindowAttribute(
            window,
            windows::Win32::Graphics::Dwm::DWMWA_CLOAK,
            (&raw const value).cast(),
            std::mem::size_of_val(&value) as u32,
        )
    };
}

/// 次の画面の合成まで待つ(動きのフレームを画面の更新に揃える)
pub fn wait_for_compositor() {
    // SAFETY: 引数なし．合成が止まっていればすぐ戻る
    let _ = unsafe { windows::Win32::Graphics::Dwm::DwmFlush() };
}

/// ウィンドウの角を丸める(Windows 11．開いた一覧)
pub fn set_round_corners(window: HWND) {
    let corner = DWMWCP_ROUND;
    // SAFETY: corner はこの関数の中の値で，大きさを正しく渡す
    let _ = unsafe {
        DwmSetWindowAttribute(
            window,
            DWMWA_WINDOW_CORNER_PREFERENCE,
            (&raw const corner).cast(),
            std::mem::size_of_val(&corner) as u32,
        )
    };
}

fn registry_dword(name: PCWSTR) -> Option<u32> {
    let mut value = 0u32;
    let mut size = std::mem::size_of::<u32>() as u32;
    // SAFETY: value と size はこの関数の中の値で，DWORD を 1 つ受ける大きさ
    let result = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            w!("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"),
            name,
            RRF_RT_REG_DWORD,
            None,
            Some((&raw mut value).cast()),
            Some(&mut size),
        )
    };
    result.is_ok().then_some(value)
}

/// 利用者ごとの印を書く場所(エンジンの設定のファイルには書かない)
const USER_KEY: PCWSTR = w!("Software\\haji.men\\IME");
/// 初期設定ウィザードを済ませた印
const SETUP_VALUE: &str = "SetupCompleted";
/// 利用者の入力方式に Hajime IME を加えた印．一度だけ加え，利用者があとで外したら加え直さない
const INPUT_METHOD_VALUE: &str = "InputMethodAdded";

/// 初期設定ウィザードを済ませたか
pub fn setup_completed() -> bool {
    user_flag(PCWSTR(installed_name(SETUP_VALUE).as_ptr()))
}

/// 今までに一度でも，初期設定ウィザードを済ませたか(入れ直した人には，今のキー設定を残して見せる)
pub fn setup_completed_before() -> bool {
    user_flag(PCWSTR(HSTRING::from(SETUP_VALUE).as_ptr()))
}

/// 初期設定ウィザードを済ませたことを書く
pub fn set_setup_completed() -> bool {
    set_user_flag(PCWSTR(HSTRING::from(SETUP_VALUE).as_ptr()))
        && set_user_flag(PCWSTR(installed_name(SETUP_VALUE).as_ptr()))
}

/// この利用者の入力方式に Hajime IME をまだ加えていなければ加える(既定の入力方式の上書きの一覧に出すため)
pub fn add_input_method_once() {
    let name = installed_name(INPUT_METHOD_VALUE);
    if !user_flag(PCWSTR(name.as_ptr())) && hajime_tsf::add_to_user_input_methods() {
        set_user_flag(PCWSTR(name.as_ptr()));
    }
}

/// 利用者ごとの印の，この入れ方での名前(アンインストールして入れ直すと変わる．crate::install_mark)
fn installed_name(name: &str) -> HSTRING {
    HSTRING::from(crate::install_mark::name_for(name, install_id().as_deref()))
}

/// 初めて入れたときにインストーラーが書いた番号(hajime.wxs の InstallMark)．無ければ None
fn install_id() -> Option<String> {
    let mut buffer = [0_u16; 64];
    let mut size = std::mem::size_of_val(&buffer) as u32;
    // SAFETY: buffer と size はこの関数の中の値で，大きさを正しく渡す．収まらない値は失敗になる．終わりの 0 は OS が付ける
    let result = unsafe {
        RegGetValueW(
            HKEY_LOCAL_MACHINE,
            USER_KEY,
            w!("InstallId"),
            RRF_RT_REG_SZ,
            None,
            Some(buffer.as_mut_ptr().cast()),
            Some(&mut size),
        )
    };
    if result.is_err() {
        return None;
    }
    let length = buffer
        .iter()
        .position(|unit| *unit == 0)
        .unwrap_or(buffer.len());
    String::from_utf16(&buffer[..length]).ok()
}

/// この利用者の画面の状態(書き方のチップを開いているかなど)．HKCU の Hajime IME のキーの DWORD．無ければ false
pub fn user_switch(name: &str) -> bool {
    user_flag(PCWSTR(windows_core::HSTRING::from(name).as_ptr()))
}

/// この利用者の画面の状態を書く(user_switch)
pub fn set_user_switch(name: &str, on: bool) {
    let name = windows_core::HSTRING::from(name);
    let value = u32::from(on);
    // SAFETY: name と value はこの関数の中の値で，大きさを正しく渡す．キーが無ければ作る
    let _ = unsafe {
        RegSetKeyValueW(
            HKEY_CURRENT_USER,
            USER_KEY,
            PCWSTR(name.as_ptr()),
            REG_DWORD.0,
            Some((&raw const value).cast()),
            std::mem::size_of::<u32>() as u32,
        )
    };
}

fn user_flag(name: PCWSTR) -> bool {
    let mut value = 0u32;
    let mut size = std::mem::size_of::<u32>() as u32;
    // SAFETY: value と size はこの関数の中の値で，DWORD を 1 つ受ける大きさ
    let result = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            USER_KEY,
            name,
            RRF_RT_REG_DWORD,
            None,
            Some((&raw mut value).cast()),
            Some(&mut size),
        )
    };
    result.is_ok() && value != 0
}

fn set_user_flag(name: PCWSTR) -> bool {
    let value = 1u32;
    // SAFETY: value はこの関数の中の値で，大きさを正しく渡す．キーが無ければ作る
    let result = unsafe {
        RegSetKeyValueW(
            HKEY_CURRENT_USER,
            USER_KEY,
            name,
            REG_DWORD.0,
            Some((&raw const value).cast()),
            std::mem::size_of::<u32>() as u32,
        )
    };
    result.is_ok()
}

/// 設定の画面が 1 つだけ動くための名前付きミューテックスの名前．Local\ はログオンのセッションごと(利用者ごと)に別になる
pub const SETTINGS_INSTANCE: PCWSTR = w!("Local\\hajime.settings.instance");
/// 初期設定ウィザードが 1 つだけ動くための名前付きミューテックスの名前
pub const SETUP_INSTANCE: PCWSTR = w!("Local\\hajime.setup.instance");

/// name の名前付きミューテックスを取り，この利用者のセッションで動くのがこのプロセスだけになるようにする(二重に開かない)．
/// 取れれば true．すでにほかのプロセスが持っていれば false．ミューテックスはプロセスが終わるまで持つ(終われば OS が放す)．
/// 作れなかったときは，開けなくならないよう true を返す
pub fn claim_instance(name: PCWSTR) -> bool {
    // SAFETY: name は静的な文字列．GetLastError は CreateMutexW の直後に読む．ハンドルは閉じず，プロセスの終わりまで持つ
    unsafe {
        match CreateMutexW(None, false, name) {
            Ok(handle) => {
                let existed = GetLastError() == ERROR_ALREADY_EXISTS;
                if existed {
                    let _ = CloseHandle(handle);
                }
                !existed
            }
            Err(_) => true,
        }
    }
}

/// すでに動いているプロセスの class のウィンドウを前に出す．最小化していれば元に戻す．
/// 前に出せるのは，起動した側(入力先のアプリの TSF，または TSF から許しを受けたエンジン)が AllowSetForegroundWindow で
/// このプロセスに許したときだけ(Windows の決まり)．ウィンドウは 1 つ目のプロセスが作る途中のことがあるので，少し待って探す．
/// 前に出した(出すよう頼んだ)ら true
pub fn activate_existing(_name: PCWSTR, class: PCWSTR) -> bool {
    for _ in 0..ACTIVATE_ATTEMPTS {
        // SAFETY: class は静的な文字列
        if let Ok(window) = unsafe { FindWindowW(class, PCWSTR::null()) } {
            if !window.is_invalid() {
                bring_to_front(window);
                return true;
            }
        }
        std::thread::sleep(ACTIVATE_INTERVAL);
    }
    false
}

/// window を前に出す．最小化していれば元に戻す
pub fn bring_to_front(window: HWND) {
    // SAFETY: window はウィンドウの印．失敗しても(前に出す許しが無いときは)タスクバーが点滅するだけ
    unsafe {
        if IsIconic(window).as_bool() {
            let _ = ShowWindow(window, SW_RESTORE);
        }
        let _ = SetForegroundWindow(window);
    }
}

/// 1 つ目のウィンドウを探す回数と間(1 つ目がウィンドウを作るまでの待ち)
const ACTIVATE_ATTEMPTS: u32 = 30;
const ACTIVATE_INTERVAL: std::time::Duration = std::time::Duration::from_millis(100);

/// アプリをダークで描くか(設定 > 個人用設定 > 色 > アプリ モード)
pub fn apps_use_dark() -> bool {
    registry_dword(w!("AppsUseLightTheme")) == Some(0)
}

pub fn high_contrast() -> bool {
    let mut info = HIGHCONTRASTW {
        cbSize: std::mem::size_of::<HIGHCONTRASTW>() as u32,
        ..Default::default()
    };
    // SAFETY: info はこの関数の中の値で，cbSize を正しく入れている
    let result = unsafe {
        SystemParametersInfoW(
            SPI_GETHIGHCONTRAST,
            info.cbSize,
            Some((&raw mut info).cast()),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        )
    };
    result.is_ok() && info.dwFlags.contains(HCF_HIGHCONTRASTON)
}

/// 動きを見せるか(設定 > アクセシビリティ > 視覚効果 > アニメーション効果)
pub fn animations_enabled() -> bool {
    let mut enabled = BOOL::from(true);
    // SAFETY: enabled はこの関数の中の値
    let result = unsafe {
        SystemParametersInfoW(
            SPI_GETCLIENTAREAANIMATION,
            0,
            Some((&raw mut enabled).cast()),
            SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
        )
    };
    result.is_err() || enabled.as_bool()
}

/// Ctrl・Shift を押しているか
pub fn modifiers() -> (bool, bool) {
    // SAFETY: 引数は定数のキーの番号
    unsafe {
        (
            GetKeyState(i32::from(VK_CONTROL.0)) < 0,
            GetKeyState(i32::from(VK_SHIFT.0)) < 0,
        )
    }
}

/// ポインターがウィンドウから出たら WM_MOUSELEAVE が届くようにする
pub fn track_leave(window: HWND) {
    let mut track = TRACKMOUSEEVENT {
        cbSize: std::mem::size_of::<TRACKMOUSEEVENT>() as u32,
        dwFlags: TME_LEAVE,
        hwndTrack: window,
        dwHoverTime: 0,
    };
    // SAFETY: track はこの関数の中の値
    let _ = unsafe { TrackMouseEvent(&mut track) };
}

pub fn capture(window: HWND) {
    // SAFETY: このスレッドのウィンドウ
    unsafe { SetCapture(window) };
}

pub fn release_capture() {
    // SAFETY: 引数なし
    let _ = unsafe { ReleaseCapture() };
}

pub fn focus(window: HWND) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe { SetFocus(Some(window)) };
}

pub fn focused() -> Option<HWND> {
    // SAFETY: 引数なし
    let window = unsafe { GetFocus() };
    (!window.is_invalid()).then_some(window)
}

/// この(画面の)スレッドで COM を使えるようにする．失敗したらファイルを選ぶウィンドウが出ないだけで，ほかは動く
fn initialize_com() {
    // SAFETY: プロセスの最初に画面のスレッドで一度だけ呼ぶ
    let _ = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
}

/// ファイルを選ぶウィンドウ(開く・保存)を出し，選んだファイルの場所を返す．キャンセルしたら None
pub fn choose_file(
    owner: HWND,
    open: bool,
    name: &str,
    filter_name: &str,
    pattern: &str,
) -> Option<String> {
    let filter_name = HSTRING::from(filter_name);
    let pattern = HSTRING::from(pattern);
    let filters = [COMDLG_FILTERSPEC {
        pszName: PCWSTR(filter_name.as_ptr()),
        pszSpec: PCWSTR(pattern.as_ptr()),
    }];
    let class = if open {
        &FileOpenDialog
    } else {
        &FileSaveDialog
    };
    // SAFETY: 引数は定数だけ
    let dialog: IFileDialog =
        unsafe { CoCreateInstance(class, None, CLSCTX_INPROC_SERVER) }.ok()?;
    // SAFETY: filters の文字列は呼び出しの間生きている
    unsafe { dialog.SetFileTypes(&filters) }.ok()?;
    if !open && !name.is_empty() {
        // SAFETY: 文字列は呼び出しの間生きている
        unsafe { dialog.SetFileName(&HSTRING::from(name)) }.ok()?;
        if let Some((_, extension)) = name.rsplit_once('.') {
            // SAFETY: 同上
            unsafe { dialog.SetDefaultExtension(&HSTRING::from(extension)) }.ok()?;
        }
    }
    show_dialog(&dialog, owner, FOS_FORCEFILESYSTEM)
}

/// 開くファイルをいくつも選べるウィンドウを出し，選んだファイルの場所を返す．キャンセルしたら空
/// (除外設定のアプリを追加…．macOS の NSOpenPanel の allowsMultipleSelection)
pub fn choose_files(owner: HWND, filter_name: &str, pattern: &str) -> Vec<String> {
    let filter_name = HSTRING::from(filter_name);
    let pattern = HSTRING::from(pattern);
    let filters = [COMDLG_FILTERSPEC {
        pszName: PCWSTR(filter_name.as_ptr()),
        pszSpec: PCWSTR(pattern.as_ptr()),
    }];
    // SAFETY: 引数は定数だけ
    let Ok(dialog) = (unsafe {
        CoCreateInstance::<_, IFileOpenDialog>(&FileOpenDialog, None, CLSCTX_INPROC_SERVER)
    }) else {
        return Vec::new();
    };
    // SAFETY: dialog はこの関数の間生きている COM のオブジェクト．filters の文字列は呼び出しの間生きている．
    // owner はこのスレッドのウィンドウ．返された場所の文字列は CoTaskMemFree で放す
    unsafe {
        let shown = dialog.SetFileTypes(&filters).and_then(|()| {
            let current = dialog.GetOptions()?;
            dialog.SetOptions(current | FOS_FORCEFILESYSTEM | FOS_ALLOWMULTISELECT)?;
            dialog.Show(Some(owner))
        });
        // キャンセルは Err で返る
        if shown.is_err() {
            return Vec::new();
        }
        let Ok(items) = dialog.GetResults() else {
            return Vec::new();
        };
        let count = items.GetCount().unwrap_or(0);
        (0..count)
            .filter_map(|index| {
                let item = items.GetItemAt(index).ok()?;
                let path = item.GetDisplayName(SIGDN_FILESYSPATH).ok()?;
                let text = path.to_string().ok();
                CoTaskMemFree(Some(path.0 as *const _));
                text
            })
            .collect()
    }
}

/// 項目を選ぶメニューを出し，選んだ項目の番号を返す．選ばずに閉じたら None
/// (英語と日本語の試した結果のタグを押したとき．macOS は SwiftUI のボタンのメニュー)．
/// anchor(画面の座標)があればそこを左上に，無ければポインターの位置に出す(キーボードで開いたときは部品の下に出すため)
pub fn choose_menu(owner: HWND, items: &[&str], anchor: Option<(i32, i32)>) -> Option<usize> {
    // SAFETY: メニューはこの関数の中で作って壊す．文字列は AppendMenuW の呼び出しのあいだ生きている．owner はこのスレッドのウィンドウ
    unsafe {
        let menu = CreatePopupMenu().ok()?;
        for (index, item) in items.iter().enumerate() {
            let text = HSTRING::from(*item);
            let _ = AppendMenuW(menu, MF_STRING, index + 1, &text);
        }
        let mut point = POINT::default();
        match anchor {
            Some((x, y)) => point = POINT { x, y },
            None => {
                let _ = GetCursorPos(&mut point);
            }
        }
        // ウィンドウを前に出しておかないと，メニューの外を押しても閉じない
        let _ = SetForegroundWindow(owner);
        let chosen = TrackPopupMenuEx(
            menu,
            (TPM_RETURNCMD | TPM_NONOTIFY | TPM_LEFTALIGN | TPM_TOPALIGN).0,
            point.x,
            point.y,
            owner,
            None,
        );
        let _ = DestroyMenu(menu);
        usize::try_from(chosen.0)
            .ok()
            .filter(|id| *id > 0)
            .map(|id| id - 1)
    }
}

/// フォルダを選ぶウィンドウを出し，選んだフォルダの場所を返す．キャンセルしたら None．
/// start があれば，そのフォルダから開く(同期のフォルダは OneDrive から．macOS は iCloud Drive から)
pub fn choose_folder(owner: HWND, start: Option<&str>) -> Option<String> {
    // SAFETY: 引数は定数だけ
    let dialog: IFileDialog =
        unsafe { CoCreateInstance(&FileOpenDialog, None, CLSCTX_INPROC_SERVER) }.ok()?;
    if let Some(start) = start {
        let start = HSTRING::from(start);
        // SAFETY: start の文字列は呼び出しの間生きている
        let item: windows::core::Result<IShellItem> =
            unsafe { SHCreateItemFromParsingName(&start, None) };
        if let Ok(item) = item {
            // SAFETY: dialog と item は生きている COM のオブジェクト．開く場所を決められなくてもウィンドウは出す
            let _ = unsafe { dialog.SetFolder(&item) };
        }
    }
    show_dialog(&dialog, owner, FOS_FORCEFILESYSTEM | FOS_PICKFOLDERS)
}

/// ウィンドウを出して選んだ場所を返す．返された場所の文字列は CoTaskMemFree で放す
fn show_dialog(
    dialog: &IFileDialog,
    owner: HWND,
    options: FILEOPENDIALOGOPTIONS,
) -> Option<String> {
    // SAFETY: dialog はこの関数の間生きている COM のオブジェクト．owner はこのスレッドのウィンドウ
    unsafe {
        let current = dialog.GetOptions().ok()?;
        dialog.SetOptions(current | options).ok()?;
        // キャンセルは Err で返る
        dialog.Show(Some(owner)).ok()?;
        let item = dialog.GetResult().ok()?;
        let path = item.GetDisplayName(SIGDN_FILESYSPATH).ok()?;
        let text = path.to_string().ok();
        CoTaskMemFree(Some(path.0 as *const _));
        text
    }
}

/// 色を選ぶウィンドウを出し，選んだ色を返す．キャンセルしたら None
pub fn choose_color(owner: HWND, current: Option<(u8, u8, u8)>) -> Option<(u8, u8, u8)> {
    use windows::Win32::UI::Controls::Dialogs::{
        ChooseColorW, CC_FULLOPEN, CC_RGBINIT, CHOOSECOLORW,
    };
    thread_local! {
        /// ウィンドウの「作成した色」(ウィンドウを開き直しても残す)
        static CUSTOM: std::cell::RefCell<[COLORREF; 16]> = const { std::cell::RefCell::new([COLORREF(0x00FF_FFFF); 16]) };
    }
    CUSTOM.with(|custom| {
        let mut custom = custom.borrow_mut();
        let mut dialog = CHOOSECOLORW {
            lStructSize: std::mem::size_of::<CHOOSECOLORW>() as u32,
            hwndOwner: owner,
            rgbResult: COLORREF(crate::themes::colorref(current.unwrap_or((0, 0, 0)))),
            lpCustColors: custom.as_mut_ptr(),
            Flags: CC_FULLOPEN | CC_RGBINIT,
            ..Default::default()
        };
        // SAFETY: dialog と custom は呼び出しのあいだ生きている
        let chosen = unsafe { ChooseColorW(&mut dialog) }.as_bool();
        chosen.then(|| crate::themes::from_colorref(dialog.rgbResult.0))
    })
}

/// UTC の年・月・日・時・分・秒を，この PC の地方時にする
pub fn local_time([year, month, day, hour, minute, second]: [u16; 6]) -> Option<[u16; 6]> {
    let universal = SYSTEMTIME {
        wYear: year,
        wMonth: month,
        wDay: day,
        wHour: hour,
        wMinute: minute,
        wSecond: second,
        ..Default::default()
    };
    let mut local = SYSTEMTIME::default();
    // SAFETY: 2 つの値はこの関数の中の値で，呼び出しの間生きている
    unsafe { SystemTimeToTzSpecificLocalTime(None, &universal, &mut local) }.ok()?;
    Some([
        local.wYear,
        local.wMonth,
        local.wDay,
        local.wHour,
        local.wMinute,
        local.wSecond,
    ])
}

/// ファイルを既定のアプリで開く
pub fn open_with_default_app(path: &std::path::Path) {
    let path = HSTRING::from(path.as_os_str());
    // SAFETY: path は呼び出しの間生きている
    unsafe {
        ShellExecuteW(None, w!("open"), &path, None, None, SW_SHOWNORMAL);
    }
}

/// URL を既定のブラウザで開く．https の URL だけを渡す(ファイルや実行ファイルを開かない)
pub fn open_url(url: &str) {
    if !url.starts_with("https://") {
        return;
    }
    let url = HSTRING::from(url);
    // SAFETY: url は呼び出しの間生きている
    unsafe {
        ShellExecuteW(None, w!("open"), &url, None, None, SW_SHOWNORMAL);
    }
}

/// Windows Installer で path の MSI を入れる．進み具合だけを出し(/passive)，終わっても再起動しない(/norestart)．
/// /passive では，/promptrestart を付けても，尋ねずに再起動してしまう．尋ねるのは，入れ終えた新しい版の --updated(update.rs の ask_restart)．
/// 動いているアプリが DLL を読んでいても閉じさせない(MSIRESTARTMANAGERCONTROL=Disable)．
/// 管理者の権限は msiexec が UAC で求める．起動できたら true
pub fn run_installer(path: &std::path::Path) -> bool {
    use std::os::windows::ffi::OsStringExt;
    let mut buffer = [0u16; 260];
    // SAFETY: buffer の大きさを渡し，書かれた長さだけを読む
    let length = unsafe {
        windows::Win32::System::SystemInformation::GetSystemDirectoryW(Some(&mut buffer))
    } as usize;
    if length == 0 || length >= buffer.len() {
        return false;
    }
    // 探す場所に置かれた別の msiexec を起動しないよう，システムのフォルダのものを場所で指す
    let msiexec = std::path::PathBuf::from(std::ffi::OsString::from_wide(&buffer[..length]))
        .join("msiexec.exe");
    let parameters = format!(
        "/i \"{}\" /passive /norestart MSIRESTARTMANAGERCONTROL=Disable",
        path.display()
    );
    // SAFETY: 文字列は呼び出しの間生きている
    let result = unsafe {
        ShellExecuteW(
            None,
            w!("open"),
            &HSTRING::from(msiexec.as_os_str()),
            &HSTRING::from(parameters),
            None,
            SW_SHOWNORMAL,
        )
    };
    // 32 より大きければ起動できた(ShellExecuteW の決まり)
    result.0 as isize > 32
}

thread_local! {
    /// 次に出す知らせのウィンドウを真ん中に置く持ち主のウィンドウ(centered の中だけ)
    static CENTER_ON: std::cell::Cell<Option<HWND>> = const { std::cell::Cell::new(None) };
}

/// 知らせのウィンドウ(MessageBox)を出すとき，持ち主のウィンドウの見えている枠の真ん中に置く．
/// MessageBox は画面の作業領域の真ん中に出るので，出る直前(HCBT_ACTIVATE)に動かす．画面からはみ出す分は戻す
fn centered<T>(owner: HWND, show: impl FnOnce() -> T) -> T {
    CENTER_ON.with(|cell| cell.set(Some(owner)));
    // SAFETY: このスレッドだけのフックで，show が終わったら外す
    let hook =
        unsafe { SetWindowsHookExW(WH_CBT, Some(center_dialog), None, GetCurrentThreadId()) };
    let result = show();
    if let Ok(hook) = hook {
        // SAFETY: 上で付けたフック
        let _ = unsafe { UnhookWindowsHookEx(hook) };
    }
    CENTER_ON.with(|cell| cell.set(None));
    result
}

extern "system" fn center_dialog(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if code == HCBT_ACTIVATE as i32 {
        if let Some(owner) = CENTER_ON.with(std::cell::Cell::take) {
            let dialog = HWND(wparam.0 as *mut _);
            let mut frame = RECT::default();
            let mut bounds = RECT::default();
            // SAFETY: どちらもこのスレッドのウィンドウ．矩形はこの関数の中の値で，大きさを正しく渡す
            let read = unsafe {
                DwmGetWindowAttribute(
                    owner,
                    DWMWA_EXTENDED_FRAME_BOUNDS,
                    (&raw mut bounds).cast(),
                    std::mem::size_of::<RECT>() as u32,
                )
                .is_ok()
                    || GetWindowRect(owner, &mut bounds).is_ok()
            };
            // SAFETY: 上と同じ
            if read && unsafe { GetWindowRect(dialog, &mut frame) }.is_ok() {
                let width = frame.right - frame.left;
                let height = frame.bottom - frame.top;
                let mut x = bounds.left + (bounds.right - bounds.left - width) / 2;
                let mut y = bounds.top + (bounds.bottom - bounds.top - height) / 2;
                let mut monitor = MONITORINFO {
                    cbSize: std::mem::size_of::<MONITORINFO>() as u32,
                    ..Default::default()
                };
                // SAFETY: monitor はこの関数の中の値で，cbSize を正しく入れている
                if unsafe {
                    GetMonitorInfoW(
                        MonitorFromWindow(owner, MONITOR_DEFAULTTONEAREST),
                        &mut monitor,
                    )
                }
                .as_bool()
                {
                    let work = monitor.rcWork;
                    x = x.clamp(work.left, (work.right - width).max(work.left));
                    y = y.clamp(work.top, (work.bottom - height).max(work.top));
                }
                // SAFETY: 出ようとしている知らせのウィンドウ(このスレッド)
                let _ = unsafe {
                    SetWindowPos(
                        dialog,
                        None,
                        x,
                        y,
                        0,
                        0,
                        SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
                    )
                };
            }
        }
    }
    // SAFETY: フックの手続きが受けたものをそのまま次に渡す
    unsafe { CallNextHookEx(None::<HHOOK>, code, wparam, lparam) }
}

/// はい・いいえで尋ねるウィンドウ．はいなら true
pub fn ask(owner: HWND, title: &str, text: &str) -> bool {
    // SAFETY: owner はこのスレッドのウィンドウ．文字列は呼び出しの間生きている
    let result = centered(owner, || unsafe {
        MessageBoxW(
            Some(owner),
            &HSTRING::from(text),
            &HSTRING::from(title),
            MB_YESNO | MB_ICONQUESTION,
        )
    });
    result == IDYES
}

/// 名前を付けた 2 つのボタンで尋ねるウィンドウ．accept を押したら true．
/// ほかのアプリで打っている最中に手前に出ることがあるので，文字のキーでは押せない名前にし(MessageBox の「はい(Y)」は y で押せてしまう)，
/// Enter と Space で押されるのは dismiss の側にする
pub fn choose(title: &str, heading: &str, text: &str, accept: &str, dismiss: &str) -> bool {
    use windows::Win32::UI::Controls::{
        TaskDialogIndirect, TASKDIALOGCONFIG, TASKDIALOG_BUTTON, TDF_ALLOW_DIALOG_CANCELLATION,
    };
    const ACCEPT: i32 = 101;
    const DISMISS: i32 = 102;
    let (title, heading, text) = (
        HSTRING::from(title),
        HSTRING::from(heading),
        HSTRING::from(text),
    );
    let (accept, dismiss) = (HSTRING::from(accept), HSTRING::from(dismiss));
    let buttons = [
        TASKDIALOG_BUTTON {
            nButtonID: ACCEPT,
            pszButtonText: PCWSTR(accept.as_ptr()),
        },
        TASKDIALOG_BUTTON {
            nButtonID: DISMISS,
            pszButtonText: PCWSTR(dismiss.as_ptr()),
        },
    ];
    let config = TASKDIALOGCONFIG {
        cbSize: std::mem::size_of::<TASKDIALOGCONFIG>() as u32,
        dwFlags: TDF_ALLOW_DIALOG_CANCELLATION,
        pszWindowTitle: PCWSTR(title.as_ptr()),
        pszMainInstruction: PCWSTR(heading.as_ptr()),
        pszContent: PCWSTR(text.as_ptr()),
        cButtons: buttons.len() as u32,
        pButtons: buttons.as_ptr(),
        nDefaultButton: DISMISS,
        pfCallback: Some(raise_dialog),
        ..Default::default()
    };
    let mut pressed = 0;
    // SAFETY: config と，それが指す文字列とボタンは，呼び出しの間生きている
    let shown = unsafe { TaskDialogIndirect(&config, Some(&mut pressed), None, None) };
    shown.is_ok() && pressed == ACCEPT
}

/// 尋ねるウィンドウが，ほかのウィンドウの後ろに隠れないようにする(手前に出すだけで，キーボードの入力先は変えない)
extern "system" fn raise_dialog(
    dialog: HWND,
    event: windows::Win32::UI::Controls::TASKDIALOG_NOTIFICATIONS,
    _: WPARAM,
    _: LPARAM,
    _: isize,
) -> windows_core::HRESULT {
    use windows::Win32::UI::WindowsAndMessaging::HWND_TOPMOST;
    if event == windows::Win32::UI::Controls::TDN_CREATED {
        // SAFETY: dialog は，この呼び出しを受けているあいだ生きているウィンドウ
        let _ = unsafe {
            SetWindowPos(
                dialog,
                Some(HWND_TOPMOST),
                0,
                0,
                0,
                0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE,
            )
        };
    }
    windows_core::HRESULT(0)
}

/// PC を再起動する．開いているアプリには保存する機会を与え，止めるアプリがあれば Windows が利用者に知らせる(強制しない)
pub fn restart_computer() {
    use windows::Win32::Foundation::{HANDLE, LUID};
    use windows::Win32::Security::{
        AdjustTokenPrivileges, LookupPrivilegeValueW, LUID_AND_ATTRIBUTES, SE_PRIVILEGE_ENABLED,
        SE_SHUTDOWN_NAME, TOKEN_ADJUST_PRIVILEGES, TOKEN_PRIVILEGES, TOKEN_QUERY,
    };
    use windows::Win32::System::Shutdown::{
        ExitWindowsEx, EWX_REBOOT, SHTDN_REASON_FLAG_PLANNED, SHTDN_REASON_MAJOR_APPLICATION,
        SHTDN_REASON_MINOR_UPGRADE,
    };
    use windows::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};
    let mut token = HANDLE::default();
    // SAFETY: token はこの関数の中の値で，開けたら最後に閉じる．ほかの引数は呼び出しの間生きている
    unsafe {
        if OpenProcessToken(
            GetCurrentProcess(),
            TOKEN_ADJUST_PRIVILEGES | TOKEN_QUERY,
            &mut token,
        )
        .is_ok()
        {
            let mut privilege = LUID::default();
            if LookupPrivilegeValueW(None, SE_SHUTDOWN_NAME, &mut privilege).is_ok() {
                let wanted = TOKEN_PRIVILEGES {
                    PrivilegeCount: 1,
                    Privileges: [LUID_AND_ATTRIBUTES {
                        Luid: privilege,
                        Attributes: SE_PRIVILEGE_ENABLED,
                    }],
                };
                let _ = AdjustTokenPrivileges(token, false, Some(&wanted), 0, None, None);
            }
            let _ = CloseHandle(token);
        }
        let _ = ExitWindowsEx(
            EWX_REBOOT,
            SHTDN_REASON_MAJOR_APPLICATION | SHTDN_REASON_MINOR_UPGRADE | SHTDN_REASON_FLAG_PLANNED,
        );
    }
}

/// 確かめるウィンドウ(OK とキャンセル)．OK なら true
pub fn confirm(owner: HWND, title: &str, text: &str) -> bool {
    // SAFETY: owner はこのスレッドのウィンドウ．文字列は呼び出しの間生きている
    let result = centered(owner, || unsafe {
        MessageBoxW(
            Some(owner),
            &HSTRING::from(text),
            &HSTRING::from(title),
            MB_OKCANCEL | MB_ICONQUESTION,
        )
    });
    result == IDOK
}

pub fn message(owner: HWND, title: &str, text: &str, warning: bool) {
    let icon = if warning {
        MB_ICONWARNING
    } else {
        MB_ICONINFORMATION
    };
    // SAFETY: owner はこのスレッドのウィンドウ．文字列は呼び出しの間生きている
    centered(owner, || unsafe {
        MessageBoxW(
            Some(owner),
            &HSTRING::from(text),
            &HSTRING::from(title),
            MB_OK | icon,
        )
    });
}

/// 最小の大きさを WM_GETMINMAXINFO に書く
pub fn set_min_size(lparam: LPARAM, width: i32, height: i32) {
    // SAFETY: WM_GETMINMAXINFO の lparam は MINMAXINFO を指す
    if let Some(info) = unsafe { (lparam.0 as *mut MINMAXINFO).as_mut() } {
        info.ptMinTrackSize = POINT {
            x: width,
            y: height,
        };
    }
}

/// WM_DPICHANGED の lparam が指す，ウィンドウの新しい位置
pub fn suggested_rect(lparam: LPARAM) -> Option<(i32, i32, i32, i32)> {
    // SAFETY: WM_DPICHANGED の lparam は RECT を指す
    unsafe { (lparam.0 as *const RECT).as_ref() }.map(|rect| {
        (
            rect.left,
            rect.top,
            rect.right - rect.left,
            rect.bottom - rect.top,
        )
    })
}

pub fn run_message_loop() {
    let mut message = MSG::default();
    // SAFETY: このスレッドのメッセージを受けて配る
    unsafe {
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

/// ウィンドウに時計を付ける(WM_TIMER が届く)．同じ番号なら置き換える
pub fn set_timer(window: HWND, id: usize, milliseconds: u32) {
    // SAFETY: このスレッドのウィンドウ．手続きはウィンドウのものを使う
    unsafe { SetTimer(Some(window), id, milliseconds, None) };
}

pub fn kill_timer(window: HWND, id: usize) {
    // SAFETY: このスレッドのウィンドウ
    let _ = unsafe { KillTimer(Some(window), id) };
}

pub fn quit() {
    // SAFETY: このスレッドのメッセージの繰り返しを終える
    unsafe { PostQuitMessage(0) };
}

/// 標準の入力欄に付ける書体．画面のほかの文字(Direct2D のグレースケール)と揃えるため，色ずれのしない滑らかさにする
pub struct Font(HFONT);

impl Font {
    pub fn new(face: &str, height: i32) -> Option<Self> {
        let mut name = [0u16; 32];
        for (slot, unit) in name.iter_mut().zip(face.encode_utf16().take(31)) {
            *slot = unit;
        }
        // SAFETY: LOGFONTW はこの関数の中の値
        let font = unsafe {
            CreateFontIndirectW(&LOGFONTW {
                lfHeight: -height,
                lfWeight: FW_NORMAL.0 as i32,
                lfQuality: FONT_QUALITY(ANTIALIASED_QUALITY.0),
                lfFaceName: name,
                ..Default::default()
            })
        };
        (!font.is_invalid()).then_some(Self(font))
    }
}

impl Drop for Font {
    fn drop(&mut self) {
        // SAFETY: new で作った書体．選んでいる部品は先に消える(ウィンドウを消してから書体を消す)
        let _ = unsafe { DeleteObject(HGDIOBJ(self.0 .0)) };
    }
}
