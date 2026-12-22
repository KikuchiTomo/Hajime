#![forbid(unsafe_code)]

//! エンジン(hajime-engine.exe．core の hajime-engine-host)とのつなぎ方(Windows の名前付きパイプ)と，エンジンの起動．
//! Linux は同じ名前の関数を app/linux/link.rs が持つ(Unix ドメインソケット)

use ipc::windows::pipe_name;
use std::os::windows::process::CommandExt;
use std::process::{Command, Stdio};

pub use ipc::windows::EngineClient;

/// 設定の画面と同じ版のエンジン(ipc::installation のフォルダ)
const ENGINE_FILE: &str = "hajime-engine.exe";
/// エンジンはコンソールのアプリなので，ウィンドウを出さずに起動する
const CREATE_NO_WINDOW: u32 = 0x0800_0000;

/// エンジンに頼む接続．名前を作れなければ None(つながるのは初めて頼んだとき)
pub fn engine() -> Option<EngineClient> {
    let name = pipe_name("engine").ok()?;
    EngineClient::start(name).ok()
}

/// エンジンが落ちていても設定の画面を開けば戻るよう，同じ版のエンジンを起動する．
/// すでに動いていれば，起動したほうはパイプを作れずにすぐ終わる．つながるまではウィンドウがつなぎ直す
pub fn start_engine() {
    let Some(engine) = ipc::installation::program_folder().map(|folder| folder.join(ENGINE_FILE))
    else {
        return;
    };
    if engine.is_file() {
        let _ = Command::new(engine)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .creation_flags(CREATE_NO_WINDOW)
            .spawn();
    }
}
