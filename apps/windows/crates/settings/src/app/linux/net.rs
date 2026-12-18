#![forbid(unsafe_code)]

//! 更新の自動の確認の通信(Linux)．Windows の app/ffi/net.rs と同じ名前と形で，`curl` を呼んで https の URL を GET する．
//! 新しい依存を増やさないため，シェルを通さず固定の引数で呼ぶ．何も送らない(本文・Cookie・入力の中身・追加のヘッダーを付けない)．
//! 設定のファイル(~/.curlrc)は読まない(`--disable`)

use std::io::Read;
use std::process::{Command, Stdio};
use std::time::Duration;

/// 一度に読む大きさ
const CHUNK: usize = 64 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NetError {
    /// https://<ホスト>/<道筋> の形でない
    Url,
    /// curl が無い・つながらない・200 以外が返った・読めない(時間切れを含む)
    Connection,
    /// 上限より大きい
    TooLarge,
    /// 受け取った側がやめた
    Stopped,
}

/// curl に渡す引数．先頭は `--disable`(設定のファイルを読ませない)．転送は受けない(-L を付けない)．
/// 時間と大きさの上限は curl に守らせ，URL は最後に 1 つだけ渡す
fn arguments(url: &str, agent: &str, limit: u64, total: Duration) -> Vec<String> {
    vec![
        "--disable".into(),
        "--silent".into(),
        "--show-error".into(),
        "--fail".into(),
        "--proto".into(),
        "=https".into(),
        "--max-filesize".into(),
        limit.to_string(),
        "--max-time".into(),
        total.as_secs_f64().to_string(),
        "--user-agent".into(),
        agent.into(),
        url.into(),
    ]
}

/// url(https のみ)を GET し，届いた分を順に receive(届いた分，届いた合計，全体の大きさ)に渡す．
/// limit バイトを超えたらやめる．全体の時間は total で打ち切る(operation は使わない．curl の --max-time は全体の上限)
pub fn get(
    url: &str,
    agent: &str,
    limit: u64,
    _operation: Duration,
    total: Duration,
    mut receive: impl FnMut(&[u8], u64, Option<u64>) -> bool,
) -> Result<(), NetError> {
    crate::update::split_https(url).ok_or(NetError::Url)?;
    let mut child = Command::new("curl")
        .args(arguments(url, agent, limit, total))
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| NetError::Connection)?;
    let Some(mut output) = child.stdout.take() else {
        let _ = child.kill();
        let _ = child.wait();
        return Err(NetError::Connection);
    };
    let mut buffer = vec![0u8; CHUNK];
    let mut received = 0u64;
    let failure = loop {
        match output.read(&mut buffer) {
            Ok(0) => break None,
            Ok(read) => {
                received += read as u64;
                if received > limit {
                    break Some(NetError::TooLarge);
                }
                if !receive(&buffer[..read], received, None) {
                    break Some(NetError::Stopped);
                }
            }
            Err(error) if error.kind() == std::io::ErrorKind::Interrupted => {}
            Err(_) => break Some(NetError::Connection),
        }
    };
    drop(output);
    if let Some(failure) = failure {
        let _ = child.kill();
        let _ = child.wait();
        return Err(failure);
    }
    match child.wait() {
        Ok(status) if status.success() => Ok(()),
        _ => Err(NetError::Connection),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 引数は固定で_先頭は_disable_で_url_は最後() {
        let list = arguments(
            "https://haji.men/download/latest.json",
            "Hajime/0.4.4 (Linux)",
            262144,
            Duration::from_secs(30),
        );
        assert_eq!(
            list,
            [
                "--disable",
                "--silent",
                "--show-error",
                "--fail",
                "--proto",
                "=https",
                "--max-filesize",
                "262144",
                "--max-time",
                "30",
                "--user-agent",
                "Hajime/0.4.4 (Linux)",
                "https://haji.men/download/latest.json"
            ]
        );
    }

    #[test]
    fn https_でない_url_は送らない() {
        let result = get(
            "http://haji.men/download/latest.json",
            "x",
            10,
            Duration::from_secs(1),
            Duration::from_secs(1),
            |_, _, _| true,
        );
        assert_eq!(result, Err(NetError::Url));
    }
}
