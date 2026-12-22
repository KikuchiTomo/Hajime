#![forbid(unsafe_code)]

//! 返事の遅いエンジンが，計算しているのか止まっているのかを，別の接続で見分ける
//!
//! 遅い PC では，1 つのキーの返事に何秒もかかることがある．計算が進んでいるあいだは何秒でも待ち，
//! 進みが STALL のあいだまったく無いときだけ，止まったとみなす

use crate::client::{EngineClient, Outcome, Pending};
use crate::{RequestBody, ResponseBody};
use std::time::{Duration, Instant};

/// 進みがこれだけ無ければ，止まったとみなす
const STALL: Duration = Duration::from_millis(crate::timing::ENGINE_STALL_MILLISECONDS);
/// 進みを尋ねる間隔
const INTERVAL: Duration = Duration::from_millis(500);

/// 返事を待ち始めたときに作り，待ち終えたら捨てる
pub struct Liveness {
    client: Option<EngineClient>,
    asked: Option<Pending>,
    clock: Clock,
}

impl Liveness {
    /// client は，キーを送る接続とは別のもの
    pub fn new(client: Option<EngineClient>, now: Instant) -> Self {
        Self {
            client,
            asked: None,
            clock: Clock::new(now),
        }
    }

    /// 進みを確かめ，止まったとみなすなら true．待たずに戻るので，待っているあいだくり返し呼ぶ
    pub fn is_stalled(&mut self, now: Instant) -> bool {
        match self.asked.take() {
            Some(asked) => match asked.outcome(Duration::ZERO) {
                Outcome::Reply(ResponseBody::Progress { value }) => self.clock.answered(value),
                Outcome::TimedOut => self.asked = Some(asked),
                Outcome::Reply(_) | Outcome::Unavailable => {}
            },
            None if self.clock.should_ask(now) => {
                self.asked = self
                    .client
                    .as_ref()
                    .map(|client| client.send(RequestBody::Progress));
            }
            None => {}
        }
        self.clock.passed(now)
    }

    /// 待っていた返事の 1 つが届いた
    pub fn replied(&mut self) {
        self.clock.quiet = Duration::ZERO;
    }
}

struct Clock {
    value: Option<u32>,
    /// 進みの無い時間
    quiet: Duration,
    seen_at: Instant,
    asked_at: Option<Instant>,
}

impl Clock {
    fn new(now: Instant) -> Self {
        Self {
            value: None,
            quiet: Duration::ZERO,
            seen_at: now,
            asked_at: None,
        }
    }

    fn should_ask(&mut self, now: Instant) -> bool {
        let asks = self
            .asked_at
            .is_none_or(|at| now.saturating_duration_since(at) >= INTERVAL);
        if asks {
            self.asked_at = Some(now);
        }
        asks
    }

    fn answered(&mut self, value: u32) {
        if self.value != Some(value) {
            self.value = Some(value);
            self.quiet = Duration::ZERO;
        }
    }

    /// 前に確かめてからの時間を足す．アプリが止まっていたあいだや PC の休止のあいだは，エンジンの進みも見ていないので，
    /// 1 回に足すのは INTERVAL まで
    fn passed(&mut self, now: Instant) -> bool {
        self.quiet += now.saturating_duration_since(self.seen_at).min(INTERVAL);
        self.seen_at = now;
        self.quiet >= STALL
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const STEP: Duration = Duration::from_millis(50);

    /// seconds 秒のあいだ 50 ミリ秒ごとに確かめる．value が Some なら，その時刻に答えが届いたとする
    fn run(
        clock: &mut Clock,
        now: &mut Instant,
        seconds: u64,
        value: impl Fn(u32) -> Option<u32>,
    ) -> bool {
        (0..seconds as u32 * 20).any(|step| {
            *now += STEP;
            if let Some(value) = value(step) {
                clock.answered(value);
            }
            clock.passed(*now)
        })
    }

    #[test]
    fn 計算が進んでいれば何分でも待つ() {
        let mut now = Instant::now();
        let mut clock = Clock::new(now);
        assert!(!run(&mut clock, &mut now, 600, |step| (step % 20 == 0)
            .then_some(step)));
    }

    #[test]
    fn 答えがあっても進みが無ければ止まったとみなす() {
        let mut now = Instant::now();
        let mut clock = Clock::new(now);
        assert!(!run(&mut clock, &mut now, 9, |_| Some(7)));
        assert!(run(&mut clock, &mut now, 2, |_| Some(7)));
    }

    #[test]
    fn 答えが無ければ止まったとみなす() {
        let mut now = Instant::now();
        let mut clock = Clock::new(now);
        assert!(!run(&mut clock, &mut now, 9, |_| None));
        assert!(run(&mut clock, &mut now, 2, |_| None));
    }

    #[test]
    fn 見ていなかった時間は数えない() {
        let mut now = Instant::now();
        let mut clock = Clock::new(now);
        now += Duration::from_secs(3600);
        assert!(!clock.passed(now));
    }
}
