//! 更新の自動の確認の知らせ(Windows)．メッセージ専用のウィンドウを作って通知アイコンを足し，
//! Shell_NotifyIconW の NIF_INFO で風船(トースト)を出す．選ばれたら(NIN_BALLOONUSERCLICK)Chosen，
//! 閉じたとき・時間切れ(NIN_BALLOONTIMEOUT・NIN_BALLOONHIDE・lifetime)は Dismissed で，通知アイコンを消して終わる．
//! 風船は入力先のウィンドウの注目を奪わない

use crate::notice::Notified;
use std::cell::Cell;
use std::time::Duration;
use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Shell::{
    Shell_NotifyIconW, NIF_ICON, NIF_INFO, NIF_MESSAGE, NIIF_INFO, NIIF_USER, NIM_ADD, NIM_DELETE,
    NIM_MODIFY, NIM_SETVERSION, NIN_BALLOONHIDE, NIN_BALLOONTIMEOUT, NIN_BALLOONUSERCLICK,
    NOTIFYICONDATAW, NOTIFYICON_VERSION_4,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, GetMessageW, KillTimer,
    LoadIconW, PostQuitMessage, RegisterClassExW, SetTimer, TranslateMessage, HICON, HWND_MESSAGE,
    MSG, WINDOW_EX_STYLE, WINDOW_STYLE, WM_APP, WM_TIMER, WNDCLASSEXW,
};
use windows_core::{w, PCWSTR};

/// 通知アイコンの知らせを受けるメッセージ(NOTIFYICON_VERSION_4 では lParam の下位 16 ビットが出来事)
const CALLBACK: u32 = WM_APP + 1;
/// 通知アイコンの番号(このウィンドウの中で 1 つだけ)
const ICON_ID: u32 = 1;
/// 時間切れの時計の番号
const TIMER_ID: usize = 1;
const CLASS: PCWSTR = w!("HajimeSettingsUpdateNotice");

thread_local! {
    /// ウィンドウの手続きが決めた結果
    static OUTCOME: Cell<Option<Notified>> = const { Cell::new(None) };
}

/// 通知を出す道具はいつもある
pub fn available() -> bool {
    true
}

fn finish(outcome: Notified) {
    OUTCOME.with(|cell| {
        if cell.get().is_none() {
            cell.set(Some(outcome));
        }
    });
    // SAFETY: このスレッドのメッセージの繰り返しを終える
    unsafe { PostQuitMessage(0) };
}

unsafe extern "system" fn procedure(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        CALLBACK => {
            match (lparam.0 as u32) & 0xffff {
                NIN_BALLOONUSERCLICK => finish(Notified::Chosen),
                NIN_BALLOONTIMEOUT | NIN_BALLOONHIDE => finish(Notified::Dismissed),
                _ => {}
            }
            LRESULT(0)
        }
        WM_TIMER => {
            finish(Notified::Dismissed);
            LRESULT(0)
        }
        // SAFETY: 受け取った引数をそのまま既定の手続きに渡す
        _ => unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
}

/// UTF-16 にして，終端を含めて入れ物の長さに収める
fn fill<const N: usize>(text: &str) -> [u16; N] {
    let mut buffer = [0u16; N];
    for (slot, unit) in buffer.iter_mut().zip(text.encode_utf16().take(N - 1)) {
        *slot = unit;
    }
    buffer
}

/// 風船を出し，選ばれるか lifetime が過ぎるまで待つ．出せたら，待つ前に shown を呼ぶ．action は使わない(風船の本文を選ぶ)
pub fn show(
    title: &str,
    body: &str,
    _action: &str,
    lifetime: Duration,
    shown: &mut dyn FnMut(),
) -> Notified {
    OUTCOME.with(|cell| cell.set(None));
    // SAFETY: 登録するのはこのモジュールの手続きと静的な名前．作るウィンドウはメッセージ専用でこのスレッドだけが使い，
    // 通知アイコンを消してから壊す．NOTIFYICONDATAW は呼び出しのあいだ生きていて，文字列は入れ物の長さに収めてある
    unsafe {
        let Ok(instance) = GetModuleHandleW(None) else {
            return Notified::Failed;
        };
        // 実行ファイルのリソースの 1 番のアイコン(MAKEINTRESOURCE(1))
        let icon = LoadIconW(
            Some(instance.into()),
            PCWSTR(std::ptr::without_provenance(1)),
        )
        .unwrap_or(HICON::default());
        let class = WNDCLASSEXW {
            cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
            lpfnWndProc: Some(procedure),
            hInstance: instance.into(),
            lpszClassName: CLASS,
            ..Default::default()
        };
        RegisterClassExW(&class);
        let Ok(window) = CreateWindowExW(
            WINDOW_EX_STYLE(0),
            CLASS,
            w!(""),
            WINDOW_STYLE(0),
            0,
            0,
            0,
            0,
            Some(HWND_MESSAGE),
            None,
            Some(instance.into()),
            None,
        ) else {
            return Notified::Failed;
        };
        let mut data = NOTIFYICONDATAW {
            cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32,
            hWnd: window,
            uID: ICON_ID,
            uFlags: NIF_MESSAGE | NIF_ICON,
            uCallbackMessage: CALLBACK,
            hIcon: icon,
            ..Default::default()
        };
        let added = Shell_NotifyIconW(NIM_ADD, &data).as_bool();
        let outcome = if added {
            data.Anonymous.uVersion = NOTIFYICON_VERSION_4;
            let _ = Shell_NotifyIconW(NIM_SETVERSION, &data);
            data.uFlags = NIF_INFO;
            data.szInfoTitle = fill(title);
            data.szInfo = fill(body);
            data.dwInfoFlags = if icon.is_invalid() {
                NIIF_INFO
            } else {
                NIIF_USER
            };
            if Shell_NotifyIconW(NIM_MODIFY, &data).as_bool() {
                shown();
                wait(window, lifetime)
            } else {
                Notified::Failed
            }
        } else {
            Notified::Failed
        };
        if added {
            let _ = Shell_NotifyIconW(NIM_DELETE, &data);
        }
        let _ = DestroyWindow(window);
        outcome
    }
}

/// 選ばれる・閉じる・時間切れのどれかになるまでメッセージを処理する
///
/// # Safety
/// window はこのスレッドで作った，まだ壊していないウィンドウ
unsafe fn wait(window: HWND, lifetime: Duration) -> Notified {
    let milliseconds = u32::try_from(lifetime.as_millis()).unwrap_or(u32::MAX);
    // SAFETY: window は呼び出し側が保証する．手続きはウィンドウのものを使う
    unsafe { SetTimer(Some(window), TIMER_ID, milliseconds, None) };
    let mut message = MSG::default();
    // SAFETY: このスレッドのメッセージを受けて配る
    unsafe {
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&message);
            DispatchMessageW(&message);
        }
        let _ = KillTimer(Some(window), TIMER_ID);
    }
    OUTCOME.with(Cell::get).unwrap_or(Notified::Dismissed)
}
