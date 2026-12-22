//! 実機で，キーがどう届くかを調べるための記録と試し(確認用の版だけ．製品には入れない)．
//! C:\Users\Public\HajimeProbe があるときだけ働く．打った文字は書かず，文字のキーは「字」とだけ書く

use crate::key;
use std::fs::{File, OpenOptions};
use std::io::Write;
use std::sync::{Mutex, OnceLock};
use std::time::Instant;
use windows::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetAsyncKeyState, GetKeyState};
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, GetMessageTime, SetWindowsHookExW, UnhookWindowsHookEx, HC_ACTION, HHOOK,
    WH_KEYBOARD,
};
use windows_core::{Result, BOOL};

const DIRECTORY: &str = r"C:\Users\Public\HajimeProbe";

/// 割り当てた Alt でメニューを動かさないための試し
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Trial {
    /// 今の作り(0xE8 を挟む)
    E8,
    /// 0xFF を挟む
    Ff,
    /// Ctrl を挟む
    Ctrl,
    /// スレッドのキーボードのフックで，Alt の押し・離しをアプリに届く前に取り除く
    Hook,
    /// 何も挟まない(届き方だけを見る)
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
                "ff" => Trial::Ff,
                "ctrl" => Trial::Ctrl,
                "hook" => Trial::Hook,
                "none" => Trial::None,
                _ => Trial::E8,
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
    probe().map_or(Trial::E8, |probe| probe.trial)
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

/// このスレッドのキーボードのフックを付ける
pub fn hook() -> Option<HHOOK> {
    probe()?;
    line(&format!("始め 試し={:?}", trial()));
    // SAFETY: このスレッドだけのフック．手続きはこの DLL にあり，DLL は降ろさない(DllCanUnloadNow)
    let hook =
        unsafe { SetWindowsHookExW(WH_KEYBOARD, Some(procedure), None, GetCurrentThreadId()) };
    if let Err(error) = &hook {
        line(&format!("フックを付けられない {:#X}", error.code().0));
    }
    hook.ok()
}

pub fn unhook(hook: HHOOK) {
    // SAFETY: hook() で付けたフック
    let _ = unsafe { UnhookWindowsHookEx(hook) };
}

unsafe extern "system" fn procedure(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    let swallowed = std::panic::catch_unwind(|| {
        if code != HC_ACTION as i32 {
            return false;
        }
        let swallows = trial() == Trial::Hook && super::text_service::hooked_key(wparam, lparam);
        line(&format!(
            "フック   {} → {}",
            describe(wparam.0, lparam.0),
            if swallows { "取り除く" } else { "渡す" }
        ));
        swallows
    })
    .unwrap_or(false);
    if swallowed {
        return LRESULT(1);
    }
    // SAFETY: 受け取った引数をそのまま次のフックに渡す
    unsafe { CallNextHookEx(None, code, wparam, lparam) }
}
