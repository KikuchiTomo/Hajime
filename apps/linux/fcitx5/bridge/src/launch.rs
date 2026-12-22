//! 変換エンジン(hajime-engine-host)を起動する．つながらないとき(落ちたとき)は，間隔を空けて，回数を決めて起動し直す

use std::cell::Cell;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

/// 続けて起動し直すときの間隔．この回数だけ起動し直しても続けて使えなければ，RECOVERY が過ぎるまで起動しない
const INTERVALS: [Duration; 5] = [
    Duration::from_secs(1),
    Duration::from_secs(2),
    Duration::from_secs(5),
    Duration::from_secs(15),
    Duration::from_secs(60),
];
/// 最後の起動からこれだけ過ぎていたら，続けて落ちているとはみなさず，回数を数え直す
const RECOVERY: Duration = Duration::from_secs(600);

pub struct Launcher {
    /// エンジンの実行ファイル．None なら起動しない(試すとき)
    engine: Option<PathBuf>,
    /// 最後に起動した時刻と，続けて起動し直した回数
    launched: Cell<Option<(Instant, usize)>>,
    /// 最後に起動してから，エンジンにつながったか
    connected: Cell<bool>,
}

impl Launcher {
    /// エンジンを起動しておく(もう動いていれば，起動したものはすぐ終わる)
    pub fn start(engine: Option<&Path>) -> Self {
        let launcher = Self {
            engine: engine.map(Path::to_path_buf),
            launched: Cell::new(None),
            connected: Cell::new(false),
        };
        launcher.spawn();
        launcher.launched.set(Some((Instant::now(), 0)));
        launcher
    }

    /// エンジンにつながった
    pub fn connected(&self) {
        self.connected.set(true);
    }

    /// エンジンにつながらない．起動し直してよい時機なら起動する(起動の途中は，つながるまで待つ)
    pub fn launch(&self) {
        let Some(count) = next_launch(self.launched.get(), self.connected.get(), Instant::now())
        else {
            return;
        };
        self.launched.set(Some((Instant::now(), count)));
        self.connected.set(false);
        self.spawn();
    }

    fn spawn(&self) {
        let Some(engine) = &self.engine else { return };
        // 起動できなくても入力は続ける(あとでつながれば使う)
        if let Ok(mut child) = Command::new(engine)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
        {
            // 終わったエンジン(もう動いていて，すぐ終わったものを含む)を引き取る．引き取らないと，終わったプロセスが残り続ける
            let _ = std::thread::Builder::new()
                .name("hajime-engine-wait".into())
                .spawn(move || {
                    let _ = child.wait();
                });
        }
    }
}

/// いま起動し直してよければ，続けて起動し直した回数(これを含む)を返す．
/// 前に起動したエンジンに一度つながっていれば，1 回目はすぐに起動し直す
fn next_launch(launched: Option<(Instant, usize)>, connected: bool, now: Instant) -> Option<usize> {
    let Some((last, count)) = launched else {
        return Some(1);
    };
    let elapsed = now.saturating_duration_since(last);
    if elapsed >= RECOVERY {
        return Some(1);
    }
    let interval = *INTERVALS.get(count)?;
    (elapsed >= interval || (connected && count == 0)).then_some(count + 1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 間隔を空けて決めた回数だけ起動し直す() {
        let start = Instant::now();
        let after = |seconds| start + Duration::from_secs(seconds);
        assert_eq!(next_launch(None, false, start), Some(1));
        // 起動の途中は待つ．つながったあとに落ちたら，すぐに起動し直す
        assert_eq!(next_launch(Some((start, 0)), false, start), None);
        assert_eq!(next_launch(Some((start, 0)), true, start), Some(1));
        // 続けて落ちたら，だんだん間隔を空ける
        assert_eq!(next_launch(Some((start, 1)), true, after(1)), None);
        assert_eq!(next_launch(Some((start, 1)), true, after(2)), Some(2));
        assert_eq!(next_launch(Some((start, 4)), true, after(59)), None);
        assert_eq!(next_launch(Some((start, 4)), true, after(60)), Some(5));
        // 上限まで起動し直したら，しばらく起動しない
        assert_eq!(next_launch(Some((start, 5)), true, after(599)), None);
        assert_eq!(next_launch(Some((start, 5)), true, after(600)), Some(1));
    }
}
