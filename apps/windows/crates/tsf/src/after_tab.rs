#![forbid(unsafe_code)]

//! 返事を待っているあいだに押した Tab と，そのあとに打ったキーの順番
//!
//! Tab から後ろを溜め，返事が全部届いたら，打った順にアプリへ打ち直す．Tab まで打ち直したら，欄が移るのを待ってから残りを打ち直す．
//! 打ち直した打鍵も IME に届くので，利用者の打鍵と見分ける．取り違えて溜め直すと，欄が移らないまま，続けて打った字(パスワードかも
//! しれない)が元の見える欄に入る

use std::time::{Duration, Instant};

/// Tab を打ち直してから，欄が移るのを待つ時間の上限．Tab で欄が移らないアプリでは，これだけ待って残りを打ち直す．
/// 短すぎると，移る前の見える欄に残りが入る．エンジンの CPU を 1% に絞った試しで，移ったと分かるまで最大 1.8 秒かかったので，それより長くする
pub const TAB_SETTLE: Duration = Duration::from_millis(3000);
/// 印を取れない入力先で，打ち直した打鍵とみなす時間．TAB_SETTLE より短いと，遅れて届いた Tab を溜め直し，残りが元の欄に入る
const WINDOW: Duration = TAB_SETTLE;

/// 届いた打鍵
#[derive(Debug, Clone, Copy)]
pub struct Arrival {
    pub vk: u16,
    /// 打ち直した打鍵の印があるか．印を取れない入力先では，打ち直した打鍵でも false
    pub is_marked: bool,
}

/// S は打鍵
#[derive(Debug)]
pub struct AfterTab<S> {
    /// 打ち直したのに，もう一度待つことになった打鍵．held より前に打ったもの
    again: Vec<(u16, S)>,
    held: Vec<(u16, S)>,
    /// 最後に打ち直した打鍵と時刻．印を取れない入力先で見分けるのに使う
    sent: Vec<u16>,
    sent_at: Option<Instant>,
    /// 印を取れる入力先と分かったか
    reads_marks: bool,
}

impl<S> Default for AfterTab<S> {
    fn default() -> Self {
        Self {
            again: Vec::new(),
            held: Vec::new(),
            sent: Vec::new(),
            sent_at: None,
            reads_marks: false,
        }
    }
}

impl<S> AfterTab<S> {
    pub fn is_empty(&self) -> bool {
        self.again.is_empty() && self.held.is_empty()
    }

    /// 溜めている打鍵(打った順)
    pub fn strokes(&self) -> impl Iterator<Item = &S> {
        let all = self.again.iter().chain(&self.held);
        all.map(|(_, stroke)| stroke)
    }

    /// 自分が打ち直した打鍵か．印を取れるか分からないあいだは，打ち直した直後の同じキーを，自分のものとみなす
    /// (溜め直して見える欄に入れるより，溜めずに通すほうが害が少ない)
    fn is_ours(&self, key: Arrival, now: Instant) -> bool {
        let is_recent = self
            .sent_at
            .is_some_and(|at| now.saturating_duration_since(at) <= WINDOW);
        key.is_marked || (!self.reads_marks && is_recent && self.sent.contains(&key.vk))
    }

    /// 届いた打鍵を溜めるか．starts は，この打鍵から溜め始めるか(返事を待っているあいだの Tab など)，
    /// follows は，利用者の打鍵なら溜めた打鍵のあとに続くものか(同じ欄か，欄が移るのを待っているあいだ)
    pub fn holds(&self, key: Arrival, now: Instant, starts: bool, follows: bool) -> bool {
        if self.is_ours(key, now) {
            starts || !self.again.is_empty()
        } else {
            starts || (follows && !self.is_empty())
        }
    }

    pub fn hold(&mut self, key: Arrival, now: Instant, stroke: S) {
        if self.is_ours(key, now) {
            self.again.push((key.vk, stroke));
        } else {
            self.held.push((key.vk, stroke));
        }
        self.reads_marks |= key.is_marked;
    }

    /// 溜めずに扱った打鍵
    pub fn passed(&mut self, key: Arrival) {
        self.reads_marks |= key.is_marked;
    }

    /// 次に打ち直す打鍵を取り出す．初めの Tab(vk が tab)までで，無ければ全部
    pub fn next(&mut self, tab: u16, now: Instant) -> Vec<S> {
        let mut all = std::mem::take(&mut self.again);
        all.append(&mut self.held);
        let end = all
            .iter()
            .position(|(vk, _)| *vk == tab)
            .map_or(all.len(), |index| index + 1);
        self.held = all.split_off(end);
        self.sent = all.iter().map(|(vk, _)| *vk).collect();
        self.sent_at = Some(now);
        all.into_iter().map(|(_, stroke)| stroke).collect()
    }

    /// 溜めた打鍵を取り出して忘れる
    pub fn take(&mut self) -> Vec<S> {
        let mut all = std::mem::take(&mut self.again);
        all.append(&mut self.held);
        all.into_iter().map(|(_, stroke)| stroke).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const TAB: u16 = 9;
    const A: u16 = 65;
    const B: u16 = 66;
    const C: u16 = 67;

    fn user(vk: u16) -> Arrival {
        Arrival {
            vk,
            is_marked: false,
        }
    }

    fn ours(vk: u16) -> Arrival {
        Arrival {
            vk,
            is_marked: true,
        }
    }

    /// 返事を待っているあいだに keys を打った
    fn typed(keys: &[u16], now: Instant) -> AfterTab<u16> {
        let mut after = AfterTab::default();
        for vk in keys {
            assert!(after.holds(user(*vk), now, *vk == TAB, true));
            after.hold(user(*vk), now, *vk);
        }
        after
    }

    /// 打ち直した打鍵が 2 度ずつ尋ねられて届き，溜めずに通ることを確かめる
    fn arrive(after: &mut AfterTab<u16>, keys: &[Arrival], now: Instant) {
        for key in keys {
            for _ in 0..2 {
                assert!(!after.holds(*key, now, false, true), "{key:?} を溜めた");
                after.passed(*key);
            }
        }
    }

    #[test]
    fn 打ち直した_tab_を溜め直さない() {
        let now = Instant::now();
        let mut after = typed(&[TAB, A, B], now);
        assert_eq!(after.next(TAB, now), [TAB]);
        arrive(&mut after, &[ours(TAB)], now);
        assert_eq!(after.next(TAB, now), [A, B]);
        arrive(&mut after, &[ours(A), ours(B)], now);
        assert!(after.is_empty());
    }

    #[test]
    fn 残りがあるときに打ち直した分の順が変わらない() {
        let now = Instant::now();
        let mut after = typed(&[TAB, A, TAB, C], now);
        assert_eq!(after.next(TAB, now), [TAB]);
        arrive(&mut after, &[ours(TAB)], now);
        assert_eq!(after.next(TAB, now), [A, TAB]);
        arrive(&mut after, &[ours(A), ours(TAB)], now);
        assert_eq!(after.next(TAB, now), [C]);
    }

    #[test]
    fn 印を取れない入力先でも溜め直さない() {
        let now = Instant::now();
        let mut after = typed(&[TAB, A, TAB, C], now);
        assert_eq!(after.next(TAB, now), [TAB]);
        arrive(&mut after, &[user(TAB)], now);
        assert_eq!(after.next(TAB, now), [A, TAB]);
        arrive(&mut after, &[user(A), user(TAB)], now);
        assert_eq!(after.next(TAB, now), [C]);
    }

    #[test]
    fn 打ち直した字の返事を待つあいだの_tab_は残りより前に並ぶ() {
        let now = Instant::now();
        let mut after = typed(&[TAB, A, TAB, B, C], now);
        after.next(TAB, now);
        arrive(&mut after, &[ours(TAB)], now);
        assert_eq!(after.next(TAB, now), [A, TAB]);
        arrive(&mut after, &[ours(A)], now);
        // 移った先はふつうの欄で，A の返事がまだ届かない
        assert!(after.holds(ours(TAB), now, true, true));
        after.hold(ours(TAB), now, TAB);
        assert_eq!(after.next(TAB, now), [TAB]);
        assert_eq!(after.next(TAB, now), [B, C]);
    }

    #[test]
    fn 欄が移るのを待つあいだの利用者の字は残りの後ろに並ぶ() {
        let now = Instant::now();
        let mut after = typed(&[TAB, A], now);
        after.next(TAB, now);
        arrive(&mut after, &[ours(TAB)], now);
        assert!(after.holds(user(B), now, false, true));
        after.hold(user(B), now, B);
        assert_eq!(after.next(TAB, now), [A, B]);
    }

    #[test]
    fn 溜めていなければ利用者の打鍵はそのまま通す() {
        let now = Instant::now();
        let after: AfterTab<u16> = AfterTab::default();
        assert!(!after.holds(user(A), now, false, true));
        assert!(!after.holds(user(TAB), now, false, true));
    }
}
