//! エンジン(hajime-engine-host)とのつなぎ方(Windows の名前付きパイプ)．
//! 候補の指示(.ui)は読むだけ，押した候補などの知らせ(.engine)は要求として送る

use ipc::windows::pipe_name;
use std::fs::{File, OpenOptions};
use std::os::windows::fs::OpenOptionsExt;

pub use ipc::windows::EngineClient;

const SECURITY_IDENTIFICATION: u32 = 0x0001_0000;

/// エンジンが候補の指示を送ってくる接続につなぐ．エンジンが動いていなければ None
pub fn commands() -> Option<File> {
    let name = pipe_name("ui").ok()?;
    OpenOptions::new()
        .read(true)
        .write(true)
        .security_qos_flags(SECURITY_IDENTIFICATION)
        .open(name)
        .ok()
}

/// エンジンに知らせる接続
pub fn engine() -> Option<EngineClient> {
    pipe_name("engine")
        .ok()
        .and_then(|name| EngineClient::start(name).ok())
}
