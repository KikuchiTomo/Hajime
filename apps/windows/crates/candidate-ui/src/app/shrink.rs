#![forbid(unsafe_code)]

//! 分岐図の枝が小さくなったとき，すぐには縮めず，大きいほうの大きさと位置を保つ覚え書き(R-17．macOS の BranchShrinkHold と同じ決まり)．
//!
//! - 大きくなるとき(窓や枝が広がる・伸びるとき)はすぐ反映する．小さくなる分だけを遅らせる
//! - 最後の操作から delay が過ぎたら，保っていた大きさと位置から新しい大きさと位置へ，motion.branch-map.shrink の時間で動かす．
//!   アニメーション効果がオフなら，delay が過ぎたときにすぐ切り替える
//! - delay が 0 なら保たない(今までの動き)
//! - 動いている途中に操作があれば，その時点の大きさから保ち直す
//!
//! 時計は表示の側だけで持つ．エンジンとのやり取りやキーの処理は待たせない

use crate::scene::{self, Extent, Look, Measure};
use ipc::BranchMap;
use std::time::{Duration, Instant};

/// 大きさの比較で，同じとみなす差
const TOLERANCE: f32 = 0.01;

impl Extent {
    fn exceeds(self, other: Self) -> bool {
        self.width > other.width + TOLERANCE
            || self.height > other.height + TOLERANCE
            || self.top > other.top + TOLERANCE
    }

    fn larger(self, other: Self) -> Self {
        Self {
            width: self.width.max(other.width),
            height: self.height.max(other.height),
            top: self.top.max(other.top),
        }
    }

    fn moved(self, to: Self, fraction: f32) -> Self {
        let step = |from: f32, to: f32| (from + (to - from) * fraction).round();
        Self {
            width: step(self.width, to.width),
            height: step(self.height, to.height),
            top: step(self.top, to.top),
        }
    }
}

/// 呼び出し側が次にすること
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Wake {
    /// 保っているものも動いているものも無い
    None,
    /// この時間のあとにもう一度 floor を呼ぶ(縮め始める時刻)
    After(Duration),
    /// 動いている途中．毎フレーム floor を呼ぶ
    Frame,
}

#[derive(Debug, Clone, Copy)]
struct Glide {
    from: Extent,
    start: Instant,
}

#[derive(Debug, Default)]
pub struct Shrink {
    held: Option<Extent>,
    shown: Option<Extent>,
    touched: Option<Instant>,
    glide: Option<Glide>,
    pending: bool,
    /// 出している分岐図の変換(BranchMap.conversion_id)．変わったら変換を始め直したので，保った大きさを捨てる
    conversion: Option<u32>,
}

/// 速さの曲線(3 次ベジェ．制御点は design/tokens の motion.branch-map.shrink-ease-*)．time(0〜1)に対する動きの進み
pub fn ease(time: f32) -> f32 {
    use tokens::motion::branch_map::{
        SHRINK_EASE_X1 as X1, SHRINK_EASE_X2 as X2, SHRINK_EASE_Y1 as Y1, SHRINK_EASE_Y2 as Y2,
    };
    bezier(X1, Y1, X2, Y2, time)
}

fn bezier(x1: f32, y1: f32, x2: f32, y2: f32, time: f32) -> f32 {
    let time = time.clamp(0.0, 1.0);
    let coordinate = |s: f32, p1: f32, p2: f32| {
        let inverse = 1.0 - s;
        3.0 * inverse * inverse * s * p1 + 3.0 * inverse * s * s * p2 + s * s * s
    };
    // 時間(x)が time になる媒介変数を二分法で求める(x は媒介変数について増える)
    let (mut low, mut high) = (0.0_f32, 1.0_f32);
    for _ in 0..30 {
        let middle = (low + high) / 2.0;
        if coordinate(middle, x1, x2) < time {
            low = middle;
        } else {
            high = middle;
        }
    }
    coordinate((low + high) / 2.0, y1, y2)
}

pub fn duration() -> Duration {
    Duration::from_secs_f32(tokens::motion::branch_map::SHRINK / 1000.0)
}

impl Shrink {
    /// 保っている大きさと動きを捨てる(変換を始め直したとき・確定したとき・窓を閉じたとき)
    pub fn reset(&mut self) {
        *self = Self::default();
    }

    /// 分岐図が届いた(操作があった)．変換が前と違えば(始め直し・確定のあとの次の変換)保った大きさを捨て，
    /// 同じ変換なら保つ時間を数え直す
    pub fn arrived(&mut self, conversion: Option<u32>, now: Instant) {
        if self.conversion != conversion {
            self.reset();
        }
        self.conversion = conversion;
        self.touch(now);
    }

    /// 操作があった．保つ時間を数え直し，動いている途中なら今の大きさで止める
    pub fn touch(&mut self, now: Instant) {
        self.touched = Some(now);
        if self.glide.take().is_some() {
            self.held = self.shown;
        }
    }

    /// 窓の大きさと幹の位置の下限．natural は，保たずに決めた今の大きさと位置
    pub fn floor(
        &mut self,
        natural: Extent,
        now: Instant,
        delay: Duration,
        animates: bool,
    ) -> Extent {
        self.floor_with(natural, now, delay, duration(), animates, ease)
    }

    fn floor_with(
        &mut self,
        natural: Extent,
        now: Instant,
        delay: Duration,
        total: Duration,
        animates: bool,
        curve: impl Fn(f32) -> f32,
    ) -> Extent {
        if delay.is_zero() {
            self.reset();
            return natural;
        }
        let Some(current) = self.held else {
            self.held = Some(natural);
            self.shown = Some(natural);
            self.touched = Some(now);
            self.pending = false;
            return natural;
        };
        if let Some(glide) = self.glide {
            let fraction = if total.is_zero() {
                1.0
            } else {
                (now.saturating_duration_since(glide.start).as_secs_f32() / total.as_secs_f32())
                    .clamp(0.0, 1.0)
            };
            if fraction >= 1.0 {
                return self.settle(natural);
            }
            // 動いている途中に大きくなる分は待たずに反映する
            let value = glide.from.moved(natural, curve(fraction)).larger(natural);
            self.shown = Some(value);
            self.held = Some(value);
            self.pending = value.exceeds(natural);
            return value;
        }
        let kept = current.larger(natural);
        self.held = Some(kept);
        self.shown = Some(kept);
        if !kept.exceeds(natural) {
            return self.settle(natural);
        }
        self.pending = true;
        let touched = self.touched.unwrap_or(now);
        if now.saturating_duration_since(touched) < delay {
            return kept;
        }
        if !animates || total.is_zero() {
            return self.settle(natural);
        }
        self.glide = Some(Glide {
            from: kept,
            start: now,
        });
        kept
    }

    /// 分岐図 map の保たない大きさと位置を決め，保つ分を look の下限(幅・高さ・幹の位置)に入れる．
    /// 候補ウィンドウと Wayland の表示(popup)で同じ判定を使う．返すのは，次にすることと，保たない幅(影を含む．同じ文節の幅の下限に使う)
    pub fn apply(
        &mut self,
        map: &BranchMap,
        look: &mut Look,
        measure: &dyn Measure,
        now: Instant,
        delay: Duration,
        animates: bool,
    ) -> (Wake, f32) {
        let natural = scene::branch_extent(map, look, measure);
        let floor = self.floor(natural, now, delay, animates);
        look.min_width = look.min_width.max(floor.width);
        look.min_height = floor.height;
        look.min_top = floor.top;
        (self.wake(now, delay), natural.width)
    }

    /// 呼び出し側が次にすること．floor を呼んだあとに調べる
    pub fn wake(&self, now: Instant, delay: Duration) -> Wake {
        if self.glide.is_some() {
            return Wake::Frame;
        }
        if !self.pending || delay.is_zero() {
            return Wake::None;
        }
        let due = self.touched.unwrap_or(now) + delay;
        Wake::After(due.saturating_duration_since(now))
    }

    /// 動いている途中か
    pub fn is_gliding(&self) -> bool {
        self.glide.is_some()
    }

    fn settle(&mut self, natural: Extent) -> Extent {
        self.held = Some(natural);
        self.shown = Some(natural);
        self.glide = None;
        self.pending = false;
        natural
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const BIG: Extent = Extent {
        width: 300.0,
        height: 200.0,
        top: 60.0,
    };
    const SMALL: Extent = Extent {
        width: 240.0,
        height: 120.0,
        top: 40.0,
    };
    const DELAY: Duration = Duration::from_secs(3);

    fn at(start: Instant, seconds: f32) -> Instant {
        start + Duration::from_secs_f32(seconds)
    }

    fn floor(
        hold: &mut Shrink,
        natural: Extent,
        now: Instant,
        delay: Duration,
        animates: bool,
    ) -> Extent {
        hold.floor_with(
            natural,
            now,
            delay,
            Duration::from_millis(250),
            animates,
            ease,
        )
    }

    #[test]
    fn 小さくなっても待つあいだは大きいほうを保ち_大きくなる分はすぐ反映する() {
        let t = Instant::now();
        let mut hold = Shrink::default();
        assert_eq!(floor(&mut hold, BIG, t, DELAY, true), BIG);
        assert_eq!(floor(&mut hold, SMALL, at(t, 1.0), DELAY, true), BIG);
        let wide = Extent {
            width: 400.0,
            height: 100.0,
            top: 40.0,
        };
        let kept = floor(&mut hold, wide, at(t, 2.0), DELAY, true);
        assert_eq!(
            kept,
            Extent {
                width: 400.0,
                height: 200.0,
                top: 60.0
            }
        );
    }

    #[test]
    fn 最後の操作から待つ時間が過ぎたら動かし_終わったら新しい大きさになる() {
        let t = Instant::now();
        let mut hold = Shrink::default();
        floor(&mut hold, BIG, t, DELAY, true);
        floor(&mut hold, SMALL, at(t, 1.0), DELAY, true);
        hold.touch(at(t, 1.0));
        assert_eq!(
            hold.wake(at(t, 2.0), DELAY),
            Wake::After(Duration::from_secs(2))
        );
        assert_eq!(floor(&mut hold, SMALL, at(t, 3.9), DELAY, true), BIG);
        assert_eq!(floor(&mut hold, SMALL, at(t, 4.0), DELAY, true), BIG);
        assert_eq!(hold.wake(at(t, 4.0), DELAY), Wake::Frame);
        let middle = floor(&mut hold, SMALL, at(t, 4.1), DELAY, true);
        assert!(middle.width < 300.0 && middle.width > 240.0);
        assert_eq!(floor(&mut hold, SMALL, at(t, 4.25), DELAY, true), SMALL);
        assert_eq!(hold.wake(at(t, 4.25), DELAY), Wake::None);
    }

    #[test]
    fn 動いている途中の操作は_その時点の大きさから保ち直す() {
        let t = Instant::now();
        let mut hold = Shrink::default();
        floor(&mut hold, BIG, t, DELAY, true);
        floor(&mut hold, SMALL, at(t, 3.0), DELAY, true);
        let middle = floor(&mut hold, SMALL, at(t, 3.1), DELAY, true);
        hold.touch(at(t, 3.1));
        assert_eq!(floor(&mut hold, SMALL, at(t, 3.2), DELAY, true), middle);
    }

    #[test]
    fn 待つ時間が_0_なら保たず_動かさない設定では待ったあとすぐ切り替える() {
        let t = Instant::now();
        let mut hold = Shrink::default();
        floor(&mut hold, BIG, t, Duration::ZERO, true);
        assert_eq!(
            floor(&mut hold, SMALL, at(t, 0.1), Duration::ZERO, true),
            SMALL
        );
        let mut still = Shrink::default();
        floor(&mut still, BIG, t, DELAY, false);
        assert_eq!(floor(&mut still, SMALL, at(t, 1.0), DELAY, false), BIG);
        assert_eq!(floor(&mut still, SMALL, at(t, 3.0), DELAY, false), SMALL);
        assert!(!still.is_gliding());
    }

    #[test]
    fn 変換を始め直したら_保った大きさを待たずに捨てる() {
        let t = Instant::now();
        let mut hold = Shrink::default();
        hold.arrived(Some(1), t);
        floor(&mut hold, BIG, t, DELAY, true);
        // 同じ変換のあいだは保つ
        hold.arrived(Some(1), at(t, 1.0));
        assert_eq!(floor(&mut hold, SMALL, at(t, 1.0), DELAY, true), BIG);
        // 変換が変われば，待つ時間の前でも新しい大きさになる
        hold.arrived(Some(2), at(t, 1.5));
        assert_eq!(floor(&mut hold, SMALL, at(t, 1.5), DELAY, true), SMALL);
        assert_eq!(hold.wake(at(t, 1.5), DELAY), Wake::None);
        // 番号が無い(古いエンジン)ときは番号では捨てない
        let mut old = Shrink::default();
        old.arrived(None, t);
        floor(&mut old, BIG, t, DELAY, true);
        old.arrived(None, at(t, 1.0));
        assert_eq!(floor(&mut old, SMALL, at(t, 1.0), DELAY, true), BIG);
    }

    #[test]
    fn 曲線は始まりと終わりで_0_と_1_になり_途中で先へ進む() {
        assert!(ease(0.0).abs() < 1e-4);
        assert!((ease(1.0) - 1.0).abs() < 1e-4);
        assert!(ease(0.5) > 0.5);
    }
}
