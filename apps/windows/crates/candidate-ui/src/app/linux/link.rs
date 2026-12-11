#![forbid(unsafe_code)]

//! エンジン(hajime-engine-host)とのつなぎ方(Linux の Unix ドメインソケット)．
//! 候補の指示(candidate-window)は読むだけ，押した候補などの知らせ(engine)は要求として送る

use std::os::unix::net::UnixStream;

pub use ipc::client::EngineClient;

/// エンジンが候補の指示を送ってくる接続につなぐ．エンジンが動いていなければ None
pub fn commands() -> Option<UnixStream> {
    let path = ipc::unix::socket_path("candidate-window").ok()?;
    ipc::unix::connect(&path).ok()
}

/// エンジンに知らせる接続
pub fn engine() -> Option<EngineClient> {
    let path = ipc::unix::socket_path("engine").ok()?;
    EngineClient::start_unix(path).ok()
}
