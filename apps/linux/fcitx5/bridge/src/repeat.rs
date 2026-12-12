#![forbid(unsafe_code)]

//! 押し続けて OS がくり返したキーかを見分ける．親指シフト入力で，押し続けた親指キーを単独の打鍵にしないために使う．
//! IBus はくり返しかを知らせず，Fcitx 5 も入力先によって知らせないので，押した・離したの順から決める

/// 最後に押したキー．OS がくり返すのは，最後に押したキーだけ
#[derive(Debug, Default)]
pub struct RepeatTracker {
    last: Option<Press>,
}

#[derive(Debug)]
struct Press {
    scan: u16,
    /// 離した時刻．押したままなら None．時刻が分からない入力先では Some(None)
    released: Option<Option<u32>>,
}

impl RepeatTracker {
    /// キーを押した．くり返しなら true．
    /// 入力先によっては，くり返しのたびに「離した・押した」の組を同じ時刻で送るので，離したのと同じ時刻に押したものもくり返しにする
    pub fn press(&mut self, scan: u16, time: Option<u32>) -> bool {
        let repeated = self.last.as_ref().is_some_and(|last| {
            last.scan == scan
                && match last.released {
                    None => true,
                    Some(released) => released.is_some() && released == time,
                }
        });
        self.last = Some(Press {
            scan,
            released: None,
        });
        repeated
    }

    pub fn release(&mut self, scan: u16, time: Option<u32>) {
        if let Some(last) = self.last.as_mut().filter(|last| last.scan == scan) {
            last.released = Some(time);
        }
    }

    /// 入力先が変わった．離したことが前の入力先に届いたかもしれないので忘れる
    pub fn reset(&mut self) {
        self.last = None;
    }
}

#[cfg(test)]
mod tests {
    use super::RepeatTracker;

    #[test]
    fn 離さずに同じキーが続けばくり返し() {
        let mut tracker = RepeatTracker::default();
        assert!(!tracker.press(17, Some(100)));
        assert!(tracker.press(17, Some(600)));
        tracker.release(17, Some(700));
        assert!(!tracker.press(17, Some(900)));
    }

    #[test]
    fn ほかのキーを挟んだら押し直し() {
        let mut tracker = RepeatTracker::default();
        assert!(!tracker.press(17, Some(100)));
        assert!(!tracker.press(18, Some(150)));
        assert!(!tracker.press(17, Some(200)));
        // ほかのキーを離しても，最後に押したキーは押したまま
        tracker.release(18, Some(300));
        assert!(tracker.press(17, Some(700)));
    }

    #[test]
    fn 同じ時刻の離した押したの組はくり返し() {
        let mut tracker = RepeatTracker::default();
        assert!(!tracker.press(17, Some(100)));
        tracker.release(17, Some(600));
        assert!(tracker.press(17, Some(600)));
    }

    #[test]
    fn 時刻が分からなければ離したあとは押し直し() {
        let mut tracker = RepeatTracker::default();
        assert!(!tracker.press(17, None));
        assert!(tracker.press(17, None));
        tracker.release(17, None);
        assert!(!tracker.press(17, None));
    }

    #[test]
    fn 入力先が変わったら忘れる() {
        let mut tracker = RepeatTracker::default();
        tracker.press(17, Some(100));
        tracker.reset();
        assert!(!tracker.press(17, Some(200)));
    }
}
