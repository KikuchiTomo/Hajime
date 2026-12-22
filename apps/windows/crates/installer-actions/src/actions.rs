use crate::names;
use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::panic::catch_unwind;
use windows::Win32::Foundation::{CloseHandle, ERROR_MORE_DATA, ERROR_SUCCESS, HANDLE};
use windows::Win32::Security::{
    DuplicateTokenEx, GetTokenInformation, IsWellKnownSid, SecurityImpersonation, TokenPrimary,
    TokenUser, WinLocalSystemSid, TOKEN_ALL_ACCESS, TOKEN_DUPLICATE, TOKEN_QUERY, TOKEN_USER,
};
use windows::Win32::System::ApplicationInstallationAndServicing::{MsiGetPropertyW, MSIHANDLE};
use windows::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS,
};
use windows::Win32::System::Environment::{CreateEnvironmentBlock, DestroyEnvironmentBlock};
use windows::Win32::System::Threading::{
    CreateProcessAsUserW, CreateProcessW, GetCurrentProcess, GetCurrentThread, OpenProcess,
    OpenProcessToken, OpenThreadToken, TerminateProcess, WaitForSingleObject,
    CREATE_UNICODE_ENVIRONMENT, PROCESS_CREATION_FLAGS, PROCESS_INFORMATION, PROCESS_SYNCHRONIZE,
    PROCESS_TERMINATE, STARTUPINFOW,
};
use windows_core::{w, Result, PCWSTR, PWSTR};

/// 止めたプロセスが終わるのを待つ上限(ミリ秒)
const EXIT_WAIT: u32 = 2000;

/// 失敗しても，入れる処理は止めない(panic を Windows Installer に渡さない)
fn run(action: impl FnOnce() + std::panic::UnwindSafe) -> u32 {
    let _ = catch_unwind(action);
    ERROR_SUCCESS.0
}

/// エンジンと候補ウィンドウを止める
#[no_mangle]
pub extern "system" fn StopEngine(_install: MSIHANDLE) -> u32 {
    run(|| stop(&names::ENGINE))
}

/// エンジンと候補ウィンドウと設定の画面を止める
#[no_mangle]
pub extern "system" fn StopEverything(_install: MSIHANDLE) -> u32 {
    run(|| {
        stop(&names::SETTINGS);
        stop(&names::ENGINE);
    })
}

/// 設定の画面を閉じる
#[no_mangle]
pub extern "system" fn CloseSettings(_install: MSIHANDLE) -> u32 {
    run(|| stop(&names::SETTINGS))
}

/// 前の版のエンジンを起動する．CustomActionData は，ログオンのときに起動する登録の値
#[no_mangle]
pub extern "system" fn StartPreviousEngine(install: MSIHANDLE) -> u32 {
    run(move || {
        let value = data(install);
        if let Some(path) = names::engine_path(&value) {
            let _ = start(path);
        }
    })
}

/// モデルと辞書を確かめた記録を消す．CustomActionData は，その場所
#[no_mangle]
pub extern "system" fn DeleteVerificationRecord(install: MSIHANDLE) -> u32 {
    run(move || {
        let path = std::path::PathBuf::from(data(install));
        if path
            .file_name()
            .is_some_and(|name| name == "verification-record.json")
        {
            let _ = std::fs::remove_file(path);
        }
    })
}

/// あとで動く処理に渡された値(CustomActionData)．読めなければ空
fn data(install: MSIHANDLE) -> String {
    let mut buffer = vec![0u16; 1024];
    loop {
        let mut length = buffer.len() as u32;
        // SAFETY: buffer と length は呼び出しのあいだ生きている
        let result = unsafe {
            MsiGetPropertyW(
                install,
                w!("CustomActionData"),
                Some(PWSTR(buffer.as_mut_ptr())),
                Some(&mut length),
            )
        };
        if result == ERROR_MORE_DATA.0 && (length as usize) < 32768 {
            buffer.resize(length as usize + 1, 0);
        } else if result == ERROR_SUCCESS.0 {
            return String::from_utf16_lossy(&buffer[..length as usize]);
        } else {
            return String::new();
        }
    }
}

/// names のプロセスのうち，この処理の権限で止められるものを止め，終わるのを待つ
fn stop(names: &[&str]) {
    // SAFETY: 返ったハンドルは下で閉じる
    let Ok(snapshot) = (unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) }) else {
        return;
    };
    let mut entry = PROCESSENTRY32W {
        dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32,
        ..Default::default()
    };
    let mut stopped = Vec::new();
    // SAFETY: entry は dwSize を入れてあり，呼び出しのあいだ生きている
    let mut found = unsafe { Process32FirstW(snapshot, &mut entry) }.is_ok();
    while found {
        let end = entry
            .szExeFile
            .iter()
            .position(|unit| *unit == 0)
            .unwrap_or(entry.szExeFile.len());
        let name = String::from_utf16_lossy(&entry.szExeFile[..end]);
        if names::is_named(&name, names) {
            // SAFETY: 開けたハンドルは，終わるのを待ってから閉じる
            unsafe {
                if let Ok(process) = OpenProcess(
                    PROCESS_TERMINATE | PROCESS_SYNCHRONIZE,
                    false,
                    entry.th32ProcessID,
                ) {
                    let _ = TerminateProcess(process, 1);
                    stopped.push(process);
                }
            }
        }
        // SAFETY: 上と同じ
        found = unsafe { Process32NextW(snapshot, &mut entry) }.is_ok();
    }
    for process in stopped {
        // SAFETY: 上で開いたハンドル．このあと使わない
        unsafe {
            WaitForSingleObject(process, EXIT_WAIT);
            let _ = CloseHandle(process);
        }
    }
    // SAFETY: 上で作ったハンドル．このあと使わない
    let _ = unsafe { CloseHandle(snapshot) };
}

/// path を，インストーラーを動かした利用者として起動する．
/// Windows Installer は，利用者の権限を「スレッド」に付けてこの処理を呼ぶことがある．CreateProcessW はプロセスの権限で起動するので，
/// プロセスが SYSTEM なら，スレッドの権限を使って起動する．それができなければ起動しない(SYSTEM のエンジンを利用者に使わせない．
/// 起動しなくても，次にキーを打ったときに TSF の DLL が起動する)
fn start(path: &str) -> Result<()> {
    let application = wide(path);
    let mut line = wide(&format!("\"{path}\""));
    let mut desktop = wide("winsta0\\default");
    let startup = STARTUPINFOW {
        cb: std::mem::size_of::<STARTUPINFOW>() as u32,
        lpDesktop: PWSTR(desktop.as_mut_ptr()),
        ..Default::default()
    };
    let mut information = PROCESS_INFORMATION::default();
    if runs_as_system()? {
        let token = Handle(thread_token()?);
        let mut environment = std::ptr::null_mut();
        // SAFETY: 渡す文字列と構造体は，どれも呼び出しのあいだ生きている．環境の値は，作れたときだけ渡して消す
        unsafe {
            CreateEnvironmentBlock(&mut environment, Some(token.0), false)?;
            let result = CreateProcessAsUserW(
                Some(token.0),
                PCWSTR(application.as_ptr()),
                Some(PWSTR(line.as_mut_ptr())),
                None,
                None,
                false,
                CREATE_UNICODE_ENVIRONMENT,
                Some(environment as *const _),
                None,
                &startup,
                &mut information,
            );
            let _ = DestroyEnvironmentBlock(environment);
            result?;
        }
    } else {
        // SAFETY: 渡す文字列と構造体は，どれも呼び出しのあいだ生きている
        unsafe {
            CreateProcessW(
                PCWSTR(application.as_ptr()),
                Some(PWSTR(line.as_mut_ptr())),
                None,
                None,
                false,
                PROCESS_CREATION_FLAGS::default(),
                None,
                None,
                &startup,
                &mut information,
            )?;
        }
    }
    drop((Handle(information.hThread), Handle(information.hProcess)));
    Ok(())
}

/// このプロセスが SYSTEM で動いているか
fn runs_as_system() -> Result<bool> {
    let mut token = HANDLE::default();
    // SAFETY: token はすぐ下で Handle に入れて閉じる
    unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token)? };
    let token = Handle(token);
    // TOKEN_USER の後ろに SID が続く．8 バイトの境目にそろえる
    let mut buffer = [0u64; 32];
    let mut length = 0u32;
    // SAFETY: buffer は大きさを渡してあり，読んだ SID は buffer の中を指す
    unsafe {
        GetTokenInformation(
            token.0,
            TokenUser,
            Some(buffer.as_mut_ptr().cast()),
            std::mem::size_of_val(&buffer) as u32,
            &mut length,
        )?;
        let user = &*buffer.as_ptr().cast::<TOKEN_USER>();
        Ok(IsWellKnownSid(user.User.Sid, WinLocalSystemSid).as_bool())
    }
}

/// スレッドに付いた利用者の権限から，プロセスを起動できるトークンを作る
fn thread_token() -> Result<HANDLE> {
    let mut thread = HANDLE::default();
    // SAFETY: thread はすぐ下で Handle に入れて閉じる
    unsafe {
        OpenThreadToken(
            GetCurrentThread(),
            TOKEN_DUPLICATE | TOKEN_QUERY,
            true,
            &mut thread,
        )?
    };
    let thread = Handle(thread);
    let mut token = HANDLE::default();
    // SAFETY: token は呼んだ側が閉じる
    unsafe {
        DuplicateTokenEx(
            thread.0,
            TOKEN_ALL_ACCESS,
            None,
            SecurityImpersonation,
            TokenPrimary,
            &mut token,
        )?
    };
    Ok(token)
}

/// 使い終えたら閉じるハンドル
struct Handle(HANDLE);

impl Drop for Handle {
    fn drop(&mut self) {
        // SAFETY: 自分だけが持つハンドルを 1 度だけ閉じる
        let _ = unsafe { CloseHandle(self.0) };
    }
}

fn wide(text: &str) -> Vec<u16> {
    OsStr::new(text).encode_wide().chain(Some(0)).collect()
}
