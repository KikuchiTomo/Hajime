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

/// 届いた打鍵
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Arrival {
    pub vk: u16,
    /// 打ち直した打鍵に付けた番号．利用者の打鍵か，番号を取れない入力先なら None
    pub mark: Option<u16>,
}

/// S は打鍵
#[derive(Debug)]
pub struct Moving<S> {
    /// 返事を待ち始めた時刻
    since: Option<Instant>,
    /// 打ち直して届いたのに，もう一度待つことになった打鍵．held より前に打ったもの
    again: Vec<S>,
    held: Vec<S>,
    /// 打ち直して，まだ届いていない打鍵
    sent: VecDeque<(u16, u16)>,
    sent_at: Option<Instant>,
    next_mark: u16,
    /// 番号を取れる入力先か．取れると分かるまでは，仮想キーの並びで見分ける
    reads_marks: bool,
}

impl<S> Default for Moving<S> {
    fn default() -> Self {
        Self {
            since: None,
            again: Vec::new(),
            held: Vec::new(),
            sent: VecDeque::new(),
            sent_at: None,
            next_mark: 0,
            reads_marks: false,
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

    /// 打ち直した打鍵か(もう 1 度尋ねられたものも含む)
    fn is_ours(&self, key: Arrival) -> bool {
        let is_next = self.sent.front().is_some_and(|(_, vk)| *vk == key.vk);
        key.mark.is_some() || (!self.reads_marks && is_next)
    }

    /// 届いた打鍵を溜めるか．打ち直した打鍵や，前に溜めた打鍵より先に，利用者が打った打鍵が届いたら，順を守るために溜める．
    /// 同じ打鍵で何度尋ねても，hold か passed を呼ばないうちは同じ答えになる
    pub fn holds(&self, key: Arrival, now: Instant) -> bool {
        let is_behind = self.is_replaying(now) || self.strokes().next().is_some();
        self.is_waiting() || (is_behind && !self.is_ours(key))
    }

    pub fn hold(&mut self, key: Arrival, stroke: S) {
        if self.is_ours(key) {
            self.arrive(key);
            self.again.push(stroke);
        } else {
            self.held.push(stroke);
        }
    }

    /// 打鍵をふつうに扱った．同じ打鍵で 2 度呼ばれてもよい
    pub fn passed(&mut self, key: Arrival) {
        if self.is_ours(key) {
            self.arrive(key);
        }
    }

    fn arrive(&mut self, key: Arrival) {
        match key.mark {
            Some(mark) => {
                self.reads_marks = true;
                if let Some(index) = self.sent.iter().position(|(sent, _)| *sent == mark) {
                    self.sent.drain(..=index);
                }
            }
            None => {
                self.sent.pop_front();
            }
        }
    }

    /// 溜めた打鍵を取り出せるか(返事を待たず，打ち直した分も届き終えている)．届かない分は，待つ時間が過ぎたら忘れる
    pub fn is_ready(&self, now: Instant) -> bool {
        !self.is_waiting() && !self.is_replaying(now) && self.strokes().next().is_some()
    }

    /// 打ち直した打鍵を，番号で見分けられる入力先か
    pub fn reads_marks(&self) -> bool {
        self.reads_marks
    }

    /// 溜めている打鍵(打った順)
    pub fn strokes(&self) -> impl Iterator<Item = &S> {
        self.again.iter().chain(&self.held)
    }

    /// 待つのを終え，溜めた打鍵を，打った順に取り出す
    pub fn release(&mut self) -> Vec<S> {
        self.since = None;
        self.sent.clear();
        let mut strokes = std::mem::take(&mut self.again);
        strokes.append(&mut self.held);
        strokes
    }

    /// 溜めたのが，返事を待っているためではなく，打ち直した分より先に届いたためか．すぐに打ち直せば，その分の後ろに並ぶ
    /// (IME を通さない欄に移っていると，打ち直した分が届いたか分からないので，届くのを待ってからでは，あとの打鍵に追い越される)．
    /// 番号を取れない入力先では，打ち直した打鍵が利用者の打鍵に見えて，打ち直しをくり返すので，届くのを待つ
    pub fn can_follow(&self) -> bool {
        self.reads_marks && !self.is_waiting() && self.strokes().next().is_some()
    }

    /// can_follow の打鍵を取り出す．打ち直した分は，まだ待つ
    pub fn follow(&mut self) -> Vec<S> {
        let mut strokes = std::mem::take(&mut self.again);
        strokes.append(&mut self.held);
        strokes
    }

    /// 打ち直せなかった
    pub fn forget_sent(&mut self) {
        self.sent.clear();
    }

    /// 打ち直す．前に打ち直した分がまだ届いていなければ，その後ろに並ぶ．打鍵ごとに付ける番号を返す
    pub fn replayed(&mut self, keys: impl IntoIterator<Item = u16>, now: Instant) -> Vec<u16> {
        // 前の分を待っているあいだは，時刻を書き換えない(初めの打ち直しから WINDOW で，必ず待つのを終える)
        if !self.is_replaying(now) {
            self.sent.clear();
            self.sent_at = Some(now);
        }
        let mut marks = Vec::new();
        for vk in keys {
            marks.push(self.next_mark);
            self.sent.push_back((self.next_mark, vk));
            self.next_mark = self.next_mark.wrapping_add(1);
        }
        marks
    }

    /// 打ち直した打鍵が，まだ届き終えていないか
    pub fn is_replaying(&self, now: Instant) -> bool {
        !self.sent.is_empty()
            && self
                .sent_at
                .is_some_and(|at| now.saturating_duration_since(at) <= WINDOW)
    }

    /// 溜めているか，打ち直した分を待っているか(時計で見に来続ける)
    pub fn is_active(&self, now: Instant) -> bool {
        self.is_waiting() || self.is_replaying(now) || self.strokes().next().is_some()
    }

    /// 溜める時間か数の上限を超えたか
    pub fn is_over_limit(&self, now: Instant) -> bool {
        self.since
            .is_some_and(|since| now.saturating_duration_since(since) >= LIMIT)
            || self.strokes().count() >= MAXIMUM
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TAB: u16 = 9;
    const ENTER: u16 = 13;

    /// 利用者の打鍵
    fn user(vk: u16) -> Arrival {
        Arrival { vk, mark: None }
    }

    fn ours(vk: u16, mark: u16) -> Arrival {
        Arrival {
            vk,
            mark: Some(mark),
        }
    }

    #[test]
    fn 返事を待つあいだのキーを溜めて順に返す() {
        let now = Instant::now();
        let mut moving = Moving::default();
        assert!(!moving.holds(user(65), now));
        moving.wait(now);
        for vk in [65, ENTER, TAB, 67] {
            assert!(moving.holds(user(vk), now));
            moving.hold(user(vk), vk);
        }
        assert_eq!(moving.release(), vec![65, ENTER, TAB, 67]);
        assert!(!moving.holds(user(65), now));
        assert!(!moving.is_active(now));
    }

    #[test]
    fn 打ち直した分より先に届いた打鍵はあとに回す() {
        let now = Instant::now();
        let mut moving = Moving::default();
        let marks = moving.replayed([TAB, 65, 66], now);
        assert!(moving.holds(user(67), now));
        moving.hold(user(67), 67);
        for (vk, mark) in [TAB, 65, 66].into_iter().zip(marks) {
            assert!(!moving.is_ready(now));
            assert!(!moving.holds(ours(vk, mark), now));
            moving.passed(ours(vk, mark));
        }
        assert!(moving.is_ready(now));
        assert!(
            moving.holds(user(68), now),
            "溜めた分を渡すまでは追い越さない"
        );
        assert_eq!(moving.release(), vec![67]);
    }

    #[test]
    fn 打ち直したキーの返事をまた待っても順を保つ() {
        let now = Instant::now();
        let mut moving = Moving::default();
        let marks = moving.replayed([ENTER, 65, 66], now);
        moving.passed(ours(ENTER, marks[0]));
        // Enter の返事をまた待つ．そこへ，利用者が新しく打った 67 が，打ち直した 65 と 66 より先に届く
        moving.wait(now);
        for (key, stroke) in [
            (user(67), 67),
            (ours(65, marks[1]), 65),
            (ours(66, marks[2]), 66),
        ] {
            assert!(moving.holds(key, now));
            moving.hold(key, stroke);
        }
        assert_eq!(moving.release(), vec![65, 66, 67]);
    }

    #[test]
    fn 同じ字が続いても二度尋ねられても順は変わらない() {
        let now = Instant::now();
        let mut moving: Moving<u16> = Moving::default();
        let marks = moving.replayed([65, 65, 66], now);
        moving.passed(ours(65, marks[0]));
        moving.passed(ours(65, marks[0]));
        assert!(!moving.holds(ours(65, marks[1]), now));
        assert!(moving.holds(user(65), now), "利用者の同じ字と取り違えない");
        moving.passed(ours(65, marks[1]));
        assert!(moving.is_replaying(now));
        moving.passed(ours(66, marks[2]));
        assert!(!moving.is_replaying(now));
    }

    #[test]
    fn 番号を取れない入力先では仮想キーの並びで見分ける() {
        let now = Instant::now();
        let mut moving: Moving<u16> = Moving::default();
        moving.replayed([TAB, 65], now);
        assert!(!moving.holds(user(TAB), now));
        moving.passed(user(TAB));
        assert!(moving.holds(user(66), now));
        moving.passed(user(65));
        assert!(!moving.is_active(now));
    }

    #[test]
    fn 打ち直した分が届かなくても溜めた分を追い越さない() {
        let now = Instant::now();
        let mut moving = Moving::default();
        moving.replayed([TAB, 65], now);
        moving.hold(user(66), 66);
        assert!(!moving.is_ready(now));
        let later = now + WINDOW * 2;
        assert!(moving.holds(user(67), later));
        moving.hold(user(67), 67);
        assert!(moving.is_ready(later));
        assert_eq!(moving.release(), vec![66, 67]);
        assert!(!moving.is_active(later));
    }

    #[test]
    fn 先に届いた打鍵はすぐ打ち直した分の後ろに並ぶ() {
        let now = Instant::now();
        let mut moving = Moving::default();
        let first = moving.replayed([TAB, 65, 68], now);
        moving.hold(user(66), 66);
        assert!(!moving.can_follow(), "番号を取れると分かるまでは待つ");
        moving.passed(ours(TAB, first[0]));
        assert!(moving.can_follow());
        assert_eq!(moving.follow(), vec![66]);
        let second = moving.replayed([66], now);
        assert_eq!(
            moving.sent,
            [(first[1], 65), (first[2], 68), (second[0], 66)]
        );
        assert!(moving.holds(user(67), now));
        // 返事を待っているあいだは，まだ打ち直さない
        moving.wait(now);
        moving.hold(user(67), 67);
        assert!(!moving.can_follow());
    }

    #[test]
    fn 番号を取れず一部が届かなくても打ち直しは終わる() {
        let start = Instant::now();
        let mut moving = Moving::default();
        moving.replayed([TAB, 65], start);
        moving.passed(user(TAB));
        // 65 は IME を通さない欄に入って届かない．利用者の 81 を，溜めては打ち直す
        let mut now = start;
        let mut rounds = 0;
        while moving.holds(user(81), now) {
            moving.hold(user(81), 81);
            if moving.can_follow() || moving.is_ready(now) {
                let strokes = moving.follow();
                moving.replayed(strokes, now);
            }
            now += Duration::from_millis(5);
            rounds += 1;
            assert!(rounds < 300, "打ち直しが終わらない");
        }
        assert!(now.duration_since(start) <= WINDOW * 2);
    }

    #[test]
    fn 溜める時間と数に上限がある() {
        let now = Instant::now();
        let mut moving = Moving::default();
        moving.wait(now);
        assert!(!moving.is_over_limit(now));
        assert!(moving.is_over_limit(now + LIMIT));
        for _ in 0..MAXIMUM {
            moving.hold(user(65), 65);
        }
        assert!(moving.is_over_limit(now));
        assert_eq!(moving.release().len(), MAXIMUM);
    }
}
