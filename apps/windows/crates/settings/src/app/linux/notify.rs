#![forbid(unsafe_code)]

//! 更新の自動の確認の知らせ(Linux)．Windows の app/ffi/notify.rs と同じ名前と形．
//! 新しい依存を増やさないため，外部コマンドの `notify-send`(libnotify)を，シェルを通さず固定の引数で呼ぶ．
//! まずアクション付き(`--action`・`--wait`．libnotify 0.8 以降)で呼び，使えなければアクション無しで呼び直す(本文は同じ)

use crate::notice::Notified;
use std::io::Read;
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

const PROGRAM: &str = "notify-send";
/// 選ばれたときに標準出力へ出るアクションの名前
const ACTION_NAME: &str = "open";
/// 起動してからこの時間が経っても終わっていなければ，通知が出ているとみなす(アクションを待っている)
const GRACE: Duration = Duration::from_secs(1);
const POLL: Duration = Duration::from_millis(100);
/// 標準出力から読む大きさの上限(アクションの名前だけ)
const OUTPUT_BYTES: u64 = 256;

fn find_in_path(name: &str, path: Option<std::ffi::OsString>) -> Option<PathBuf> {
    std::env::split_paths(&path?)
        .map(|folder| folder.join(name))
        .find(|candidate| candidate.is_file())
}

/// 通知の道具(notify-send)があるか
pub fn available() -> bool {
    find_in_path(PROGRAM, std::env::var_os("PATH")).is_some()
}

/// 通知を出し，選ばれるか lifetime が過ぎるまで待つ．出せたら，待つ前に shown を 1 度だけ呼ぶ．
/// action は通知に付ける操作の名前(選ぶと Chosen)
pub fn show(
    title: &str,
    body: &str,
    action: &str,
    lifetime: Duration,
    shown: &mut dyn FnMut(),
) -> Notified {
    let mut announced = false;
    let mut announce = || {
        if !std::mem::replace(&mut announced, true) {
            shown();
        }
    };
    let with_action = [
        format!("--expire-time={}", lifetime.as_millis()),
        format!("--action={ACTION_NAME}={action}"),
        "--wait".to_string(),
    ];
    match wait(title, body, &with_action, lifetime, &mut announce) {
        Notified::Failed => {}
        result => return result,
    }
    // 古い notify-send(--action・--wait が無い)でも，通知だけは出す
    let plain = [format!("--expire-time={}", lifetime.as_millis())];
    match command(title, body, &plain).status() {
        Ok(status) if status.success() => {
            announce();
            Notified::Dismissed
        }
        _ => Notified::Failed,
    }
}

fn command(title: &str, body: &str, options: &[String]) -> Command {
    let mut command = Command::new(PROGRAM);
    command
        .arg(format!(
            "--app-name={}",
            crate::strings::auto_update::APP_NAME
        ))
        .args(options)
        .arg(title)
        .arg(body)
        .stdin(Stdio::null())
        .stderr(Stdio::null());
    command
}

/// アクション付きで呼び，終わる(選ばれる・閉じる)か lifetime が過ぎるまで待つ
fn wait(
    title: &str,
    body: &str,
    options: &[String],
    lifetime: Duration,
    announce: &mut dyn FnMut(),
) -> Notified {
    let Ok(mut child) = command(title, body, options).stdout(Stdio::piped()).spawn() else {
        return Notified::Failed;
    };
    let started = Instant::now();
    let mut announced = false;
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                if !status.success() {
                    // 出したあとに終わり方が悪くても，二度出さない
                    return if announced {
                        Notified::Dismissed
                    } else {
                        Notified::Failed
                    };
                }
                announce();
                return if chosen(&mut child) {
                    Notified::Chosen
                } else {
                    Notified::Dismissed
                };
            }
            Ok(None) => {}
            Err(_) => {
                finish(&mut child);
                return Notified::Failed;
            }
        }
        let elapsed = started.elapsed();
        if !announced && elapsed >= GRACE {
            announced = true;
            announce();
        }
        if elapsed >= lifetime {
            finish(&mut child);
            announce();
            return Notified::Dismissed;
        }
        std::thread::sleep(POLL);
    }
}

/// 標準出力に，付けたアクションの名前が出たか
fn chosen(child: &mut Child) -> bool {
    let Some(output) = child.stdout.take() else {
        return false;
    };
    let mut text = String::new();
    output.take(OUTPUT_BYTES).read_to_string(&mut text).is_ok() && text.trim() == ACTION_NAME
}

fn finish(child: &mut Child) {
    let _ = child.kill();
    let _ = child.wait();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn path_から道具を探す() {
        let folder =
            std::env::temp_dir().join(format!("hajime-notify-test-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        std::fs::write(folder.join(PROGRAM), b"").unwrap();
        let path = std::env::join_paths([PathBuf::from("/nonexistent"), folder.clone()]).unwrap();
        assert_eq!(
            find_in_path(PROGRAM, Some(path.clone())),
            Some(folder.join(PROGRAM))
        );
        assert_eq!(find_in_path("none-such-tool", Some(path)), None);
        assert_eq!(find_in_path(PROGRAM, None), None);
        let _ = std::fs::remove_dir_all(&folder);
    }
}
