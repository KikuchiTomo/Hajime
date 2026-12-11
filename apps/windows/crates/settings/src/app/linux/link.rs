#![forbid(unsafe_code)]

//! エンジン(hajime-engine-host)とのつなぎ方(Linux の Unix ドメインソケット)と，エンジンの起動(Windows は app/link.rs)．
//! ソケットは `$XDG_RUNTIME_DIR/haji.men/engine.sock`．つなぐ前に，フォルダが本人のもので，ほかの人が読み書きできないことを
//! ipc::unix が確かめる

use std::process::{Command, Stdio};

pub use ipc::client::EngineClient;

/// 設定の画面と同じフォルダに置いたエンジン
const ENGINE_FILE: &str = "hajime-engine-host";

/// エンジンに頼む接続．ソケットの場所を決められなければ None(つながるのは初めて頼んだとき)
pub fn engine() -> Option<EngineClient> {
    let path = ipc::unix::socket_path("engine").ok()?;
    EngineClient::start_unix(path).ok()
}

/// エンジンが落ちていても設定の画面を開けば戻るよう，同じフォルダのエンジンを起動する．
/// すでに動いていれば，起動したほうはソケットを作れずにすぐ終わる．つながるまではウィンドウがつなぎ直す
pub fn start_engine() {
    let Some(engine) = std::env::current_exe()
        .ok()
        .and_then(|exe| Some(exe.parent()?.join(ENGINE_FILE)))
    else {
        return;
    };
    if engine.is_file() {
        let _ = Command::new(engine)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn();
    }
}
