//! 単独で押す Alt を切り替えなどのキーに割り当てているあいだだけ付ける，このスレッドのキーボードのフック(R-09)．
//! TSF のキーのシンクで Alt を受け取ると答えても，Alt だけの押し・離しは OS とアプリの標準の処理に届き，メニューやアクセスキーに移る．
//! メッセージがアプリに渡る前に取り除けるのは，フックだけ

use super::text_service;
use windows::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, SetWindowsHookExW, UnhookWindowsHookEx, HC_ACTION, HHOOK, WH_KEYBOARD,
};

/// 付けたフック．捨てると外す．付けられなかったときは中が None で，Alt はキーのシンクが受ける(付け直しを繰り返さない)
pub struct KeyboardHook(Option<HHOOK>);

impl KeyboardHook {
    pub fn install() -> Self {
        // SAFETY: 引数は無い
        let thread = unsafe { GetCurrentThreadId() };
        // SAFETY: このスレッドだけのフック．手続きはこの DLL の中にあり，DLL は降ろさない(DllCanUnloadNow)
        let hook = unsafe { SetWindowsHookExW(WH_KEYBOARD, Some(procedure), None, thread) };
        Self(hook.ok())
    }
}

impl Drop for KeyboardHook {
    fn drop(&mut self) {
        if let Some(hook) = self.0.take() {
            // SAFETY: install で付けたフック
            let _ = unsafe { UnhookWindowsHookEx(hook) };
        }
    }
}

unsafe extern "system" fn procedure(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    // のぞいただけの知らせ(HC_NOREMOVE)では何もしない．同じキーが，取り出すときにもう一度来る
    let takes = code == HC_ACTION as i32
        && std::panic::catch_unwind(|| text_service::hooked_key(wparam, lparam)).unwrap_or(false);
    if takes {
        return LRESULT(1);
    }
    // SAFETY: 受け取った引数をそのまま次のフックに渡す
    unsafe { CallNextHookEx(None, code, wparam, lparam) }
}
