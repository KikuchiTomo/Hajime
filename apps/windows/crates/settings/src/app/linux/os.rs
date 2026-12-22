#![forbid(unsafe_code)]

//! ウィンドウの手続き(window.rs・wizard.rs など)が使う Win32 の型・メッセージ・キーの番号と同じ名前のもの(Windows は ffi::os)．
//! ウィンドウの手続きは Win32 のメッセージの形で書いてあるので，Linux では GTK の合図をこの形のメッセージにして同じ手続きに渡す
//! (win32.rs)．番号は Win32 と同じ値にしてあるが，このプロセスの中だけで使う(OS には渡さない)

// Win32 の名前のまま使う
#![allow(non_camel_case_types, clippy::upper_case_acronyms)]

use std::ffi::c_void;

/// ウィンドウか打つ欄を指す番号．Win32 の HWND と同じ形(ポインタ)にしてあるが，中身は win32.rs の表を引く番号で，指す先は無い
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(transparent)]
pub struct HWND(pub *mut c_void);

impl Default for HWND {
    fn default() -> Self {
        Self(std::ptr::null_mut())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
#[repr(transparent)]
pub struct WPARAM(pub usize);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
#[repr(transparent)]
pub struct LPARAM(pub isize);

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
#[repr(transparent)]
pub struct LRESULT(pub isize);

/// ウィンドウの手続き
pub type WNDPROC = Option<extern "system" fn(HWND, u32, WPARAM, LPARAM) -> LRESULT>;

/// ウィンドウの種類の名前(Win32 は UTF-16 の文字列．ここでは手続きを引く名前としてだけ使う)
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct PCWSTR(pub &'static str);

/// ウィンドウの種類の名前を作る(windows の crate の w! と同じ書き方)
macro_rules! w {
    ($name:literal) => {
        $crate::app::ffi::os::PCWSTR($name)
    };
}
pub(crate) use w;

/// キーの番号(Win32 の仮想キー)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct VIRTUAL_KEY(pub u16);

pub const VK_TAB: VIRTUAL_KEY = VIRTUAL_KEY(0x09);
pub const VK_RETURN: VIRTUAL_KEY = VIRTUAL_KEY(0x0D);
pub const VK_ESCAPE: VIRTUAL_KEY = VIRTUAL_KEY(0x1B);
pub const VK_SPACE: VIRTUAL_KEY = VIRTUAL_KEY(0x20);
pub const VK_PRIOR: VIRTUAL_KEY = VIRTUAL_KEY(0x21);
pub const VK_NEXT: VIRTUAL_KEY = VIRTUAL_KEY(0x22);
pub const VK_END: VIRTUAL_KEY = VIRTUAL_KEY(0x23);
pub const VK_HOME: VIRTUAL_KEY = VIRTUAL_KEY(0x24);
pub const VK_LEFT: VIRTUAL_KEY = VIRTUAL_KEY(0x25);
pub const VK_UP: VIRTUAL_KEY = VIRTUAL_KEY(0x26);
pub const VK_RIGHT: VIRTUAL_KEY = VIRTUAL_KEY(0x27);
pub const VK_DOWN: VIRTUAL_KEY = VIRTUAL_KEY(0x28);
pub const VK_DELETE: VIRTUAL_KEY = VIRTUAL_KEY(0x2E);
pub const VK_F4: VIRTUAL_KEY = VIRTUAL_KEY(0x73);

/// ウィンドウの作り方
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct WINDOW_STYLE(pub u32);

impl WINDOW_STYLE {
    pub fn contains(self, other: Self) -> bool {
        self.0 & other.0 == other.0
    }
}

impl std::ops::BitOr for WINDOW_STYLE {
    type Output = Self;

    fn bitor(self, other: Self) -> Self {
        Self(self.0 | other.0)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct WINDOW_EX_STYLE(pub u32);

impl std::ops::BitOr for WINDOW_EX_STYLE {
    type Output = Self;

    fn bitor(self, other: Self) -> Self {
        Self(self.0 | other.0)
    }
}

pub const WS_OVERLAPPED: WINDOW_STYLE = WINDOW_STYLE(0);
pub const WS_POPUP: WINDOW_STYLE = WINDOW_STYLE(0x8000_0000);
pub const WS_CLIPCHILDREN: WINDOW_STYLE = WINDOW_STYLE(0x0200_0000);
pub const WS_CAPTION: WINDOW_STYLE = WINDOW_STYLE(0x00C0_0000);
pub const WS_SYSMENU: WINDOW_STYLE = WINDOW_STYLE(0x0008_0000);
/// 大きさを変えられる枠
pub const WS_THICKFRAME: WINDOW_STYLE = WINDOW_STYLE(0x0004_0000);
pub const WS_MINIMIZEBOX: WINDOW_STYLE = WINDOW_STYLE(0x0002_0000);
pub const WS_MAXIMIZEBOX: WINDOW_STYLE = WINDOW_STYLE(0x0001_0000);
pub const WS_OVERLAPPEDWINDOW: WINDOW_STYLE = WINDOW_STYLE(
    WS_OVERLAPPED.0
        | WS_CAPTION.0
        | WS_SYSMENU.0
        | WS_THICKFRAME.0
        | WS_MINIMIZEBOX.0
        | WS_MAXIMIZEBOX.0,
);
pub const WS_EX_TOPMOST: WINDOW_EX_STYLE = WINDOW_EX_STYLE(0x0000_0008);
pub const WS_EX_TOOLWINDOW: WINDOW_EX_STYLE = WINDOW_EX_STYLE(0x0000_0080);
pub const WS_EX_NOACTIVATE: WINDOW_EX_STYLE = WINDOW_EX_STYLE(0x0800_0000);

/// 位置と大きさを OS に任せる
pub const CW_USEDEFAULT: i32 = i32::MIN;
/// ホイールの 1 段
pub const WHEEL_DELTA: u32 = linux_ui::toplevel::WHEEL_STEP as u32;
/// 打つ欄の中身が変わった知らせ(WM_COMMAND の wparam の上の 16 ビット)
pub const EN_CHANGE: u32 = 0x0300;
pub const WA_INACTIVE: u32 = 0;
pub const MA_NOACTIVATE: u32 = 3;

pub const WM_DESTROY: u32 = 0x0002;
pub const WM_CLOSE: u32 = 0x0010;
pub const WM_SIZE: u32 = 0x0005;
pub const WM_ACTIVATE: u32 = 0x0006;
pub const WM_KILLFOCUS: u32 = 0x0008;
pub const WM_PAINT: u32 = 0x000F;
pub const WM_ERASEBKGND: u32 = 0x0014;
pub const WM_SYSCOLORCHANGE: u32 = 0x0015;
pub const WM_SETTINGCHANGE: u32 = 0x001A;
pub const WM_ACTIVATEAPP: u32 = 0x001C;
pub const WM_CANCELMODE: u32 = 0x001F;
pub const WM_MOUSEACTIVATE: u32 = 0x0021;
pub const WM_GETMINMAXINFO: u32 = 0x0024;
pub const WM_GETOBJECT: u32 = 0x003D;
pub const WM_NCHITTEST: u32 = 0x0084;
pub const WM_KEYDOWN: u32 = 0x0100;
pub const WM_SYSKEYDOWN: u32 = 0x0104;
pub const WM_COMMAND: u32 = 0x0111;
pub const WM_TIMER: u32 = 0x0113;
pub const WM_CTLCOLOREDIT: u32 = 0x0133;
pub const WM_CTLCOLORSTATIC: u32 = 0x0138;
pub const WM_MOUSEMOVE: u32 = 0x0200;
pub const WM_LBUTTONDOWN: u32 = 0x0201;
pub const WM_LBUTTONUP: u32 = 0x0202;
pub const WM_LBUTTONDBLCLK: u32 = 0x0203;
pub const WM_RBUTTONUP: u32 = 0x0205;
pub const WM_MOUSEWHEEL: u32 = 0x020A;
pub const WM_CAPTURECHANGED: u32 = 0x0215;
pub const WM_MOUSELEAVE: u32 = 0x02A3;
pub const WM_DPICHANGED: u32 = 0x02E0;
pub const WM_THEMECHANGED: u32 = 0x031A;
/// アプリが自分で決めるメッセージの始まり
pub const WM_APP: u32 = 0x8000;

/// OS の色の番号(高コントラストのときの色．Linux では GTK のテーマの色を引く．win32::system_color)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SYS_COLOR_INDEX(pub i32);

pub const COLOR_WINDOW: SYS_COLOR_INDEX = SYS_COLOR_INDEX(5);
pub const COLOR_WINDOWTEXT: SYS_COLOR_INDEX = SYS_COLOR_INDEX(8);
pub const COLOR_HIGHLIGHT: SYS_COLOR_INDEX = SYS_COLOR_INDEX(13);
pub const COLOR_HIGHLIGHTTEXT: SYS_COLOR_INDEX = SYS_COLOR_INDEX(14);
pub const COLOR_BTNFACE: SYS_COLOR_INDEX = SYS_COLOR_INDEX(15);
pub const COLOR_GRAYTEXT: SYS_COLOR_INDEX = SYS_COLOR_INDEX(17);
pub const COLOR_BTNTEXT: SYS_COLOR_INDEX = SYS_COLOR_INDEX(18);
pub const COLOR_HOTLIGHT: SYS_COLOR_INDEX = SYS_COLOR_INDEX(26);
