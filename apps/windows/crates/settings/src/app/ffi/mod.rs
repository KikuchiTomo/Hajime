#![allow(unsafe_code)]

//! OS の呼び出し．unsafe はこのモジュールの中だけに置き，ほかのモジュールは安全な関数として使う

pub mod d2d;
pub mod edit;
pub mod frame;
pub mod hash;
#[allow(dead_code, reason = "初期設定ウィザードにつなぐまで使わない")]
pub mod keyboard;
pub mod net;
pub mod notify;
pub mod uia;
mod win32;

pub use win32::*;

/// ウィンドウの手続き(window.rs・wizard.rs など)が使う Win32 の型・メッセージ・キーの番号．
/// Linux では同じ名前のものを app/linux/os.rs が持ち，GTK の合図をこの形のメッセージにして同じ手続きに渡す．
/// 手続きの側はここから読み，windows の crate を直接は使わない(OS ごとの差し替えをこのモジュールだけにする)
pub mod os {
    pub use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
    pub use windows::Win32::Graphics::Gdi::{
        COLOR_BTNFACE, COLOR_BTNTEXT, COLOR_GRAYTEXT, COLOR_HIGHLIGHT, COLOR_HIGHLIGHTTEXT,
        COLOR_HOTLIGHT, COLOR_WINDOW, COLOR_WINDOWTEXT,
    };
    pub use windows::Win32::UI::Controls::WM_MOUSELEAVE;
    pub use windows::Win32::UI::Input::KeyboardAndMouse::{
        VK_DELETE, VK_DOWN, VK_END, VK_ESCAPE, VK_F4, VK_HOME, VK_LEFT, VK_NEXT, VK_PRIOR,
        VK_RETURN, VK_RIGHT, VK_SPACE, VK_TAB, VK_UP,
    };
    pub use windows::Win32::UI::WindowsAndMessaging::{
        CW_USEDEFAULT, EN_CHANGE, MA_NOACTIVATE, WA_INACTIVE, WHEEL_DELTA, WINDOW_EX_STYLE,
        WM_ACTIVATE, WM_ACTIVATEAPP, WM_APP, WM_CANCELMODE, WM_CAPTURECHANGED, WM_CLOSE,
        WM_COMMAND, WM_CTLCOLOREDIT, WM_CTLCOLORSTATIC, WM_DESTROY, WM_DPICHANGED, WM_ERASEBKGND,
        WM_GETMINMAXINFO, WM_GETOBJECT, WM_KEYDOWN, WM_KILLFOCUS, WM_LBUTTONDBLCLK, WM_LBUTTONDOWN,
        WM_LBUTTONUP, WM_MOUSEACTIVATE, WM_MOUSEMOVE, WM_MOUSEWHEEL, WM_NCHITTEST, WM_PAINT,
        WM_RBUTTONUP, WM_SETTINGCHANGE, WM_SIZE, WM_SYSCOLORCHANGE, WM_SYSKEYDOWN, WM_THEMECHANGED,
        WM_TIMER, WS_CAPTION, WS_CLIPCHILDREN, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST,
        WS_MINIMIZEBOX, WS_OVERLAPPED, WS_OVERLAPPEDWINDOW, WS_POPUP, WS_SYSMENU,
    };
    pub use windows_core::{w, PCWSTR};
}
