#![forbid(unsafe_code)]

//! 返事を待っているキーのあとに打ったキーを，打った順のまま届けるための順番
//!
//! Enter，Tab，矢印，ショートカットなどは，エンジンが使わなければアプリに渡す．渡せるのは返事が届いてからなので，待っているあいだに
//! 打ったキーをエンジンに送ると，順が入れ替わる(Tab のあとに打ったパスワードが，元の欄に入るなど)．そこで，返事が届くまで後のキーを溜め，
//! 届いたら，使われなかったキーと一緒に，打った順でアプリに打ち直す．打ち直したキーは，ふつうに打ったキーと同じ道を通る

use std::collections::VecDeque;
use std::time::{Duration, Instant};

/// 打ち直した打鍵が届くのを待つ長さ．過ぎたら，届かなかったものとして忘れる(IME を通さない欄に移ったときは，届いても分からない)
const WINDOW: Duration = Duration::from_millis(500);
/// 溜める時間と数の上限．超えたら，待つのをやめて，溜めた分を渡す(呼ぶ側)
const LIMIT: Duration = Duration::from_millis(ipc::timing::HOLD_LIMIT_MILLISECONDS);
const MAXIMUM: usize = ipc::timing::MAXIMUM_HELD_KEYS;

/// S は打鍵
#[derive(Debug)]
pub struct Moving<S> {
    /// 返事を待ち始めた時刻
    since: Option<Instant>,
    /// 打ち直して届いたのに，もう一度待つことになった打鍵．held より前に打ったもの
    again: Vec<S>,
    held: Vec<S>,
    /// 打ち直して，まだ届いていない打鍵の仮想キー
    sent: VecDeque<u16>,
    sent_at: Option<Instant>,
}

impl<S> Default for Moving<S> {
    fn default() -> Self {
        Self {
            since: None,
            again: Vec::new(),
            held: Vec::new(),
            sent: VecDeque::new(),
            sent_at: None,
        }
    }
}

impl<S> Moving<S> {
    /// アプリに渡すことになるかもしれないキーの返事を待ち始めた
    pub fn wait(&mut self, now: Instant) {
        self.since.get_or_insert(now);
    }

    pub fn is_waiting(&self) -> bool {
        self.since.is_some()
    }

    /// 届いた打鍵を溜めるか．打ち直した打鍵より先に，利用者が打った打鍵が届いたら，順を守るために溜める．
    /// 同じ打鍵で何度尋ねても，hold か passed を呼ばないうちは同じ答えになる
    pub fn holds(&self, vk: u16, now: Instant) -> bool {
        self.is_waiting() || (self.is_replaying(now) && self.sent.front() != Some(&vk))
    }

    pub fn hold(&mut self, vk: u16, stroke: S) {
        if self.sent.front() == Some(&vk) {
            self.sent.pop_front();
            self.again.push(stroke);
        } else {
            self.held.push(stroke);
        }
    }

    /// 打鍵をふつうに扱った．打ち直した分が全部届いていれば，そのあいだに溜めた打鍵を，次に打ち直すものとして返す
    pub fn passed(&mut self, vk: u16) -> Vec<S> {
        if self.sent.front() == Some(&vk) {
            self.sent.pop_front();
        }
        if self.sent.is_empty() && !self.is_waiting() {
            self.take()
        } else {
            Vec::new()
        }
    }

    /// 返事が届いた．溜めた打鍵を，打った順に返す．打ち直した分が届き終えて(is_replaying が false になって)から呼ぶ
    pub fn release(&mut self) -> Vec<S> {
        self.since = None;
        self.sent.clear();
        self.take()
    }

    /// 打ち直した
    pub fn replayed(&mut self, keys: impl IntoIterator<Item = u16>, now: Instant) {
        self.sent = keys.into_iter().collect();
        self.sent_at = Some(now);
    }

    /// 打ち直した打鍵が，まだ届き終えていないか
    pub fn is_replaying(&self, now: Instant) -> bool {
        !self.sent.is_empty()
            && self
                .sent_at
                .is_some_and(|at| now.saturating_duration_since(at) <= WINDOW)
    }

    /// 溜めているか，打ち直した分を待っているか(時計で見に来続ける)
    pub fn is_active(&self) -> bool {
        self.is_waiting() || !self.sent.is_empty() || !self.held.is_empty()
    }

    /// 打ち直した分を待つ時間が過ぎたのに残っている打鍵．無ければ空
    pub fn overdue(&mut self, now: Instant) -> Vec<S> {
        if self.is_waiting() || self.is_replaying(now) {
            return Vec::new();
        }
        self.sent.clear();
        self.take()
    }

    /// 溜める時間か数の上限を超えたか
    pub fn is_over_limit(&self, now: Instant) -> bool {
        self.since
            .is_some_and(|since| now.saturating_duration_since(since) >= LIMIT)
            || self.again.len() + self.held.len() >= MAXIMUM
    }

    fn take(&mut self) -> Vec<S> {
        let mut strokes = std::mem::take(&mut self.again);
        strokes.append(&mut self.held);
        strokes
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TAB: u16 = 9;
    const ENTER: u16 = 13;

    #[test]
    fn 返事を待つあいだのキーを溜めて順に返す() {
        let now = Instant::now();
        let mut moving = Moving::default();
        assert!(!moving.holds(65, now));
        moving.wait(now);
        for vk in [65, ENTER, TAB, 67] {
            assert!(moving.holds(vk, now));
            moving.hold(vk, vk);
        }
        assert_eq!(moving.release(), vec![65, ENTER, TAB, 67]);
        assert!(!moving.holds(65, now));
        assert!(!moving.is_active());
    }

    #[test]
    fn 打ち直した分より先に届いた打鍵はあとに回す() {
        let now = Instant::now();
        let mut moving = Moving::default();
        moving.replayed([TAB, 65, 66], now);
        assert!(moving.holds(67, now));
        moving.hold(67, 67);
        assert!(moving.passed(TAB).is_empty());
        assert!(moving.passed(65).is_empty());
        assert_eq!(moving.passed(66), vec![67]);
    }

    #[test]
    fn 打ち直したキーの返事をまた待っても順を保つ() {
        let now = Instant::now();
        let mut moving = Moving::default();
        moving.replayed([ENTER, 65, 66], now);
        assert!(!moving.holds(ENTER, now));
        assert!(moving.passed(ENTER).is_empty());
        // Enter の返事をまた待つ．そこへ，利用者が新しく打った 67 が，打ち直した 65 と 66 より先に届く
        moving.wait(now);
        for vk in [67, 65, 66] {
            assert!(moving.holds(vk, now));
            moving.hold(vk, vk);
        }
        assert_eq!(moving.release(), vec![65, 66, 67]);
    }

    #[test]
    fn 同じ打鍵を二度尋ねられても順は変わらない() {
        let now = Instant::now();
        let mut moving: Moving<u16> = Moving::default();
        moving.replayed([TAB, 65], now);
        moving.passed(TAB);
        moving.passed(TAB);
        assert!(!moving.holds(65, now));
        assert!(moving.holds(66, now));
    }

    #[test]
    fn 届かなければ待ち続けない() {
        let now = Instant::now();
        let mut moving = Moving::default();
        moving.replayed([TAB, 65], now);
        moving.hold(66, 66);
        assert!(moving.overdue(now).is_empty());
        let later = now + WINDOW * 2;
        assert!(!moving.holds(67, later));
        assert_eq!(moving.overdue(later), vec![66]);
        assert!(!moving.is_active());
    }

    #[test]
    fn 溜める時間と数に上限がある() {
        let now = Instant::now();
        let mut moving = Moving::default();
        moving.wait(now);
        assert!(!moving.is_over_limit(now));
        assert!(moving.is_over_limit(now + LIMIT));
        for _ in 0..MAXIMUM {
            moving.hold(65, 65);
        }
        assert!(moving.is_over_limit(now));
        assert_eq!(moving.release().len(), MAXIMUM);
    }
}
