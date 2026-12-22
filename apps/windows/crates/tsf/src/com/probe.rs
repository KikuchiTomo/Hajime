//! 実機で，キーがどう届くかを調べるための記録と試し(確認用の版だけ．製品には入れない)．
//! C:\Users\Public\HajimeProbe があるときだけ働く．打った文字は書かず，文字のキーは「字」とだけ書く

use crate::key;
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::sync::{Mutex, OnceLock};
use std::time::Instant;
use windows::Win32::Foundation::{HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, GetFocus, GetKeyState};
use windows::Win32::UI::Shell::{DefSubclassProc, SetWindowSubclass};
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, GetAncestor, GetClassNameW, GetMessageTime, SetWindowsHookExW,
    UnhookWindowsHookEx, CWPSTRUCT, GA_ROOT, HC_ACTION, HHOOK, HOOKPROC, MSG, PM_REMOVE,
    SC_KEYMENU, WH_CALLWNDPROC, WH_GETMESSAGE, WH_KEYBOARD, WINDOWS_HOOK_ID, WM_CANCELMODE,
    WM_ENTERMENULOOP, WM_KEYDOWN, WM_KEYUP, WM_NULL, WM_SYSCOMMAND, WM_SYSKEYDOWN, WM_SYSKEYUP,
};
use windows_core::{Result, BOOL};

const DIRECTORY: &str = r"C:\Users\Public\HajimeProbe";

/// 割り当てた Alt でメニューを動かさないための試し
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Trial {
    /// 0.4.14 の作り(キーボードのフックで，取り出すときに取り除く)
    Action,
    /// キーボードのフックで，のぞかれたとき(HC_NOREMOVE)にも取り除く
    Peek,
    /// メッセージのフック(WH_GETMESSAGE)で，Alt のメッセージを空のメッセージに替える
    Message,
    /// Alt は渡し，メニューに移る指示(WM_SYSCOMMAND の SC_KEYMENU)だけを，窓が受ける前に捨てる
    Menu,
    /// 何もしない(届き方だけを見る)
    None,
}

struct Probe {
    trial: Trial,
    start: Instant,
    file: Mutex<File>,
}

fn probe() -> Option<&'static Probe> {
    static PROBE: OnceLock<Option<Probe>> = OnceLock::new();
    PROBE
        .get_or_init(|| {
            let mode = std::fs::read_to_string(format!(r"{DIRECTORY}\mode.txt")).ok()?;
            let trial = match mode.trim().trim_start_matches('\u{feff}') {
                "peek" => Trial::Peek,
                "message" => Trial::Message,
                "menu" => Trial::Menu,
                "none" => Trial::None,
                _ => Trial::Action,
            };
            let application = std::env::current_exe().ok()?;
            let application = application.file_stem()?.to_string_lossy().into_owned();
            let path = format!(
                r"{DIRECTORY}\{application}-{}-{trial:?}.txt",
                std::process::id()
            );
            let file = OpenOptions::new()
                .create(true)
                .append(true)
                .open(path)
                .ok()?;
            Some(Probe {
                trial,
                start: Instant::now(),
                file: Mutex::new(file),
            })
        })
        .as_ref()
}

/// 試しの種類．調べていなければ今の作り
pub fn trial() -> Trial {
    probe().map_or(Trial::Action, |probe| probe.trial)
}

pub fn line(text: &str) {
    let Some(probe) = probe() else { return };
    // SAFETY: 引数は無い
    let thread = unsafe { GetCurrentThreadId() };
    if let Ok(mut file) = probe.file.lock() {
        let _ = writeln!(
            file,
            "{:>8.1}ms スレッド{thread} {text}",
            probe.start.elapsed().as_secs_f64() * 1000.0
        );
    }
}

/// 仮想キーの名前．文字を打つキーは区別しない
fn name(vk: usize) -> String {
    match vk {
        0x30..=0x5A | 0x60..=0x6F | 0xBA..=0xC0 | 0xDB..=0xDF | 0xE2 | 0xE7 => "字".to_string(),
        _ => format!("{vk:#04X}"),
    }
}

fn describe(vk: usize, lparam: isize) -> String {
    let character = name(vk) == "字";
    // SAFETY: 引数は仮想キーの番号だけ
    let (alt, caps, lock, time) = unsafe {
        (
            GetAsyncKeyState(i32::from(key::VK_MENU)) < 0,
            GetAsyncKeyState(i32::from(key::VK_CAPITAL)) < 0,
            GetKeyState(i32::from(key::VK_CAPITAL)) & 1 != 0,
            GetMessageTime(),
        )
    };
    format!(
        "vk={} scan={} 拡張={} くり返し={} 離す={} | 今 Alt={alt} Caps={caps} ロック={lock} | 時刻={time}",
        name(vk),
        if character { "-".to_string() } else { format!("{:#04X}", (lparam >> 16) & 0xff) },
        (lparam >> 24) & 1,
        (lparam >> 30) & 1,
        (lparam >> 31) & 1,
    )
}

/// シンクに届いたキーと，返した値を書く
pub fn sink(name: &str, wparam: WPARAM, lparam: LPARAM, result: &Result<BOOL>) {
    if probe().is_none() {
        return;
    }
    let answer = match result {
        Ok(eaten) if eaten.as_bool() => "受け取る",
        Ok(_) => "渡す",
        Err(_) => "失敗",
    };
    line(&format!(
        "{name:<8} {} → {answer}",
        describe(wparam.0, lparam.0)
    ));
}

/// このスレッドのフックを付ける(割り当ての有無によらず，届き方を見る)
pub fn hooks() -> Vec<HHOOK> {
    if probe().is_none() {
        return Vec::new();
    }
    line(&format!("始め 試し={:?}", trial()));
    // SAFETY: 引数は無い
    let thread = unsafe { GetCurrentThreadId() };
    let procedures: [(WINDOWS_HOOK_ID, HOOKPROC); 3] = [
        (WH_KEYBOARD, Some(keyboard)),
        (WH_GETMESSAGE, Some(message)),
        (WH_CALLWNDPROC, Some(sent)),
    ];
    procedures
        .into_iter()
        .filter_map(|(kind, procedure)| {
            // SAFETY: このスレッドだけのフック．手続きはこの DLL にあり，DLL は降ろさない(DllCanUnloadNow)
            let hook = unsafe { SetWindowsHookExW(kind, procedure, None, thread) };
            line(&format!("フック {} {:?}", kind.0, hook.is_ok()));
            hook.ok()
        })
        .collect()
}

pub fn unhook(hooks: Vec<HHOOK>) {
    line("終わり");
    for hook in hooks {
        // SAFETY: hooks() で付けたフック
        let _ = unsafe { UnhookWindowsHookEx(hook) };
    }
}

/// Alt のキーか．TSF が受け取ったキーは VK_PROCESSKEY になるので，キーの位置でも見る
fn is_alt(vk: usize, lparam: isize) -> bool {
    vk == usize::from(key::VK_MENU) || (vk == 0xE5 && (lparam >> 16) & 0xff == 0x38)
}

unsafe extern "system" fn keyboard(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    let takes = std::panic::catch_unwind(|| {
        let removed = code == HC_ACTION as i32;
        let takes = match trial() {
            Trial::Action => removed && super::text_service::hooked_key(wparam, lparam),
            Trial::Peek => code >= 0 && super::text_service::hooked_key(wparam, lparam),
            _ => false,
        };
        line(&format!(
            "キーのフック({}) {} → {}",
            if removed { "取り出し" } else { "のぞき" },
            describe(wparam.0, lparam.0),
            if takes { "取り除く" } else { "渡す" }
        ));
        takes
    })
    .unwrap_or(false);
    if takes {
        return LRESULT(1);
    }
    // SAFETY: 受け取った引数をそのまま次のフックに渡す
    unsafe { CallNextHookEx(None, code, wparam, lparam) }
}

unsafe extern "system" fn message(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    let _ = std::panic::catch_unwind(|| {
        if code != HC_ACTION as i32 || lparam.0 == 0 {
            return;
        }
        // SAFETY: WH_GETMESSAGE の lparam は，書き換えてよい MSG を指す
        let current = unsafe { &mut *(lparam.0 as *mut MSG) };
        if !(WM_KEYDOWN..=WM_KEYUP).contains(&current.message)
            && !(WM_SYSKEYDOWN..=WM_SYSKEYUP).contains(&current.message)
        {
            return;
        }
        let removed = wparam.0 as u32 & PM_REMOVE.0 != 0;
        let mut takes = false;
        if removed && trial() == Trial::Message && is_alt(current.wParam.0, current.lParam.0) {
            takes =
                super::text_service::hooked_key(WPARAM(usize::from(key::VK_MENU)), current.lParam);
        }
        line(&format!(
            "メッセージ({}) {:#06X} 窓={} {} → {}",
            if removed { "取り出し" } else { "のぞき" },
            current.message,
            class_name(current.hwnd),
            describe(current.wParam.0, current.lParam.0),
            if takes { "空にする" } else { "渡す" }
        ));
        if takes {
            current.message = WM_NULL;
        }
    });
    // SAFETY: 受け取った引数をそのまま次のフックに渡す
    unsafe { CallNextHookEx(None, code, wparam, lparam) }
}

unsafe extern "system" fn sent(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    let _ = std::panic::catch_unwind(|| {
        if code != HC_ACTION as i32 || lparam.0 == 0 {
            return;
        }
        // SAFETY: WH_CALLWNDPROC の lparam は CWPSTRUCT を指す
        let current = unsafe { &*(lparam.0 as *const CWPSTRUCT) };
        let is_key = matches!(current.message, WM_SYSKEYDOWN | WM_SYSKEYUP)
            && is_alt(current.wParam.0, current.lParam.0);
        let is_menu =
            current.message == WM_SYSCOMMAND && current.wParam.0 as u32 & 0xFFF0 == SC_KEYMENU;
        if is_key || is_menu || matches!(current.message, WM_ENTERMENULOOP | WM_CANCELMODE) {
            line(&format!(
                "窓に届く {:#06X} 窓={} w={:#X}",
                current.message,
                class_name(current.hwnd),
                current.wParam.0
            ));
        }
    });
    // SAFETY: 受け取った引数をそのまま次のフックに渡す
    unsafe { CallNextHookEx(None, code, wparam, lparam) }
}

fn class_name(window: HWND) -> String {
    let mut name = [0u16; 128];
    // SAFETY: name はこの呼び出しのあいだ生きている
    let length = unsafe { GetClassNameW(window, &mut name) };
    String::from_utf16_lossy(&name[..usize::try_from(length).unwrap_or(0)])
}

/// 注目のある窓の一番外側の窓が，Alt だけでメニューに移る指示を受けないようにする
pub fn guard_menu() {
    if trial() != Trial::Menu {
        return;
    }
    // SAFETY: このスレッドの注目のある窓と，その一番外側の窓．手続きはこの DLL の中にある
    let done = unsafe {
        let root = GetAncestor(GetFocus(), GA_ROOT);
        SetWindowSubclass(root, Some(menu_guard), 0x48414A49, 0)
    };
    line(&format!("メニューの指示を見張る {}", done.as_bool()));
}

unsafe extern "system" fn menu_guard(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
    _id: usize,
    _data: usize,
) -> LRESULT {
    if message == WM_SYSCOMMAND && wparam.0 as u32 & 0xFFF0 == SC_KEYMENU && lparam.0 == 0 {
        line("メニューに移る指示を捨てる");
        return LRESULT(0);
    }
    // SAFETY: 受け取った引数をそのまま元の手続きに渡す
    unsafe { DefSubclassProc(window, message, wparam, lparam) }
}
