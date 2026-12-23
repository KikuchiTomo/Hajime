use crate::names;
use std::ffi::OsStr;
use std::os::windows::ffi::OsStrExt;
use std::panic::catch_unwind;
use std::time::{Duration, Instant};
use windows::Win32::Foundation::{
    CloseHandle, ERROR_MORE_DATA, ERROR_SUCCESS, HANDLE, WAIT_OBJECT_0,
};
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
    OpenProcessToken, OpenThreadToken, QueryFullProcessImageNameW, TerminateProcess,
    WaitForSingleObject, CREATE_UNICODE_ENVIRONMENT, PROCESS_CREATION_FLAGS, PROCESS_INFORMATION,
    PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_SYNCHRONIZE, PROCESS_TERMINATE,
    STARTUPINFOW,
};
use windows_core::{w, Result, PCWSTR, PWSTR};

/// 止めたプロセスが終わるのを待つ上限(ミリ秒)
const EXIT_WAIT: u32 = 10_000;
/// 始めた前の版のエンジンが，これだけ動き続けたら，始まったとみなす(ミリ秒)．もう動いていると見たエンジンは，すぐ終わる
const STAY: u32 = 3_000;
/// すぐ終わったとき，始め直すまでの間隔と，始め直すのをやめるまでの時間．やめるときも，最後に 1 度始める
const RETRY_INTERVAL: Duration = Duration::from_millis(500);
const RETRY_LIMIT: Duration = Duration::from_secs(30);

/// 失敗しても，入れる処理は止めない(panic を Windows Installer に渡さない)
fn run(action: impl FnOnce() + std::panic::UnwindSafe) -> u32 {
    let _ = catch_unwind(action);
    ERROR_SUCCESS.0
}

/// 新しい版のエンジンと候補ウィンドウを止め，終わるのを待つ
#[no_mangle]
pub extern "system" fn StopEngine(_install: MSIHANDLE) -> u32 {
    run(|| stop(&names::ENGINE))
}

/// 前の版のエンジンを起動する．CustomActionData は，ログオンのときに起動する登録の値
#[no_mangle]
pub extern "system" fn StartPreviousEngine(install: MSIHANDLE) -> u32 {
    run(move || {
        let value = data(install);
        if let Some(path) = names::engine_path(&value) {
            start_until_running(path);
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

/// プロセスが動き続けているか．止められて消えかけているものは，まだ一覧に出ることがあるので，名前があるだけでは動いているとみなさない
fn stays(identifier: u32) -> bool {
    // SAFETY: 開けたハンドルは Handle が閉じる
    unsafe {
        OpenProcess(PROCESS_SYNCHRONIZE, false, identifier)
            .is_ok_and(|process| WaitForSingleObject(Handle(process).0, STAY) != WAIT_OBJECT_0)
    }
}

/// プロセスの実行ファイルの場所
fn image_path(identifier: u32) -> Option<String> {
    let mut buffer = vec![0u16; 1024];
    let mut length = buffer.len() as u32;
    // SAFETY: 開けたハンドルは Handle が閉じる．buffer と length は呼び出しのあいだ生きている
    unsafe {
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, identifier).ok()?;
        let process = Handle(process);
        QueryFullProcessImageNameW(
            process.0,
            PROCESS_NAME_WIN32,
            PWSTR(buffer.as_mut_ptr()),
            &mut length,
        )
        .ok()?;
    }
    Some(String::from_utf16_lossy(buffer.get(..length as usize)?))
}

/// path を始め，すぐ終わったら，動き続けるまで始め直す．エンジンは 1 つしか動かないので，新しい版が残っていると前の版はすぐ終わる．
/// 始め直す前に，新しい版をもう一度止める
fn start_until_running(path: &str) {
    let began = Instant::now();
    loop {
        let is_last = began.elapsed() >= RETRY_LIMIT;
        let is_running = start(path).is_ok_and(|process| {
            // SAFETY: start が返した，まだ閉じていないハンドル
            unsafe { WaitForSingleObject(process.0, STAY) != WAIT_OBJECT_0 }
        });
        // 切り替える前に失敗したときのように，前の版がもう動いているなら，それでよい(新しい版と名前が同じことがあるので，場所で見る)
        let is_previous = |identifier: &u32| {
            image_path(*identifier).is_some_and(|image| image.eq_ignore_ascii_case(path))
        };
        let mut others = find(&[names::file_name(path)])
            .into_iter()
            .filter(is_previous);
        if is_running || others.any(stays) || is_last {
            return;
        }
        stop(&names::ENGINE);
        std::thread::sleep(RETRY_INTERVAL);
    }
}

/// names のプロセスのうち，この処理の権限で止められるものを止め，終わるのを待つ
fn stop(names: &[&str]) {
    let mut stopped = Vec::new();
    for identifier in find(names) {
        // SAFETY: 開けたハンドルは Handle が閉じる
        unsafe {
            if let Ok(process) =
                OpenProcess(PROCESS_TERMINATE | PROCESS_SYNCHRONIZE, false, identifier)
            {
                let process = Handle(process);
                let _ = TerminateProcess(process.0, 1);
                stopped.push(process);
            }
        }
    }
    for process in &stopped {
        // SAFETY: 上で開いたハンドル
        unsafe { WaitForSingleObject(process.0, EXIT_WAIT) };
    }
}

/// names のプロセスの番号
fn find(names: &[&str]) -> Vec<u32> {
    // SAFETY: 返ったハンドルは Handle が閉じる
    let Ok(snapshot) = (unsafe { CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) }) else {
        return Vec::new();
    };
    let snapshot = Handle(snapshot);
    let mut entry = PROCESSENTRY32W {
        dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32,
        ..Default::default()
    };
    let mut identifiers = Vec::new();
    // SAFETY: entry は dwSize を入れてあり，呼び出しのあいだ生きている
    let mut found = unsafe { Process32FirstW(snapshot.0, &mut entry) }.is_ok();
    while found {
        let end = entry
            .szExeFile
            .iter()
            .position(|unit| *unit == 0)
            .unwrap_or(entry.szExeFile.len());
        let name = String::from_utf16_lossy(&entry.szExeFile[..end]);
        if names::is_named(&name, names) {
            identifiers.push(entry.th32ProcessID);
        }
        // SAFETY: 上と同じ
        found = unsafe { Process32NextW(snapshot.0, &mut entry) }.is_ok();
    }
    identifiers
}

/// path を，インストーラーを動かした利用者として起動する．
/// Windows Installer は，利用者の権限を「スレッド」に付けてこの処理を呼ぶことがある．CreateProcessW はプロセスの権限で起動するので，
/// プロセスが SYSTEM なら，スレッドの権限を使って起動する．それができなければ起動しない(SYSTEM のエンジンを利用者に使わせない．
/// TSF の DLL はエンジンを起動しないので，そのときは，次にサインインするか設定の画面を開くまで入力できない)
fn start(path: &str) -> Result<Handle> {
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
    drop(Handle(information.hThread));
    Ok(Handle(information.hProcess))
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
