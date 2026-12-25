#![forbid(unsafe_code)]

//! 動きの部品: ばね・予定・決まった種から作る乱れ

/// 0 から 1 までを，出だしと終わりをゆるめて進める
pub fn eased(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// ばねで目標に寄る値．硬さと抵抗で，弾み方を決める
#[derive(Debug, Clone, Copy)]
pub struct Spring {
    pub value: f32,
    pub speed: f32,
    pub goal: f32,
    pub stiffness: f32,
    pub drag: f32,
}

impl Spring {
    pub const fn new(value: f32, stiffness: f32, drag: f32) -> Self {
        Self {
            value,
            speed: 0.0,
            goal: value,
            stiffness,
            drag,
        }
    }

    pub fn step(&mut self, seconds: f32) {
        self.speed +=
            ((self.goal - self.value) * self.stiffness - self.speed * self.drag) * seconds;
        self.value += self.speed * seconds;
    }

    /// 動かずに value にする
    pub fn set(&mut self, value: f32) {
        self.value = value;
        self.goal = value;
        self.speed = 0.0;
    }

    pub fn tune(&mut self, goal: f32, stiffness: f32, drag: f32) {
        self.goal = goal;
        self.stiffness = stiffness;
        self.drag = drag;
    }

    pub fn moving(&self) -> bool {
        (self.goal - self.value).abs() > 0.002 * self.goal.abs().max(1.0)
            || self.speed.abs() > 0.01 * self.goal.abs().max(1.0)
    }
}

/// 乱れ(開くたびに違う形にする．同じ種からは同じ並びになるので，画像の書き出しで比べられる)
#[derive(Debug, Clone)]
pub struct Chance(u64);

impl Chance {
    pub fn new(seed: u64) -> Self {
        Self(seed ^ 0x9E37_79B9_7F4A_7C15)
    }

    pub fn unit(&mut self) -> f32 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        ((self.0 >> 40) as f32) / (1u32 << 24) as f32
    }

    pub fn between(&mut self, low: f32, high: f32) -> f32 {
        low + (high - low) * self.unit()
    }

    pub fn around(&mut self, middle: f32, reach: f32) -> f32 {
        self.between(middle - reach, middle + reach)
    }
}

/// 時刻の来たことを，早い順に取り出す予定
#[derive(Debug, Clone)]
pub struct Agenda<T> {
    items: Vec<(f64, u64, T)>,
    count: u64,
}

impl<T> Default for Agenda<T> {
    fn default() -> Self {
        Self {
            items: Vec::new(),
            count: 0,
        }
    }
}

impl<T> Agenda<T> {
    pub fn add(&mut self, at: f64, item: T) {
        self.count += 1;
        self.items.push((at, self.count, item));
    }

    pub fn clear(&mut self) {
        self.items.clear();
    }

    /// now までに来た予定のうち，いちばん早いもの(同じ時刻なら足した順)
    pub fn due(&mut self, now: f64) -> Option<(f64, T)> {
        let index = (0..self.items.len())
            .filter(|index| self.items[*index].0 <= now)
            .min_by(|a, b| {
                self.items[*a]
                    .0
                    .total_cmp(&self.items[*b].0)
                    .then(self.items[*a].1.cmp(&self.items[*b].1))
            })?;
        let (at, _, item) = self.items.swap_remove(index);
        Some((at, item))
    }

    /// 次の予定の時刻
    pub fn next(&self) -> Option<f64> {
        self.items.iter().map(|item| item.0).reduce(f64::min)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ばねは目標で止まる() {
        let mut spring = Spring::new(0.0, 170.0, 11.0);
        spring.goal = 1.0;
        for _ in 0..600 {
            spring.step(1.0 / 120.0);
        }
        assert!((spring.value - 1.0).abs() < 0.001 && !spring.moving());
    }

    #[test]
    fn 予定は早い順に出る() {
        let mut agenda = Agenda::default();
        agenda.add(30.0, 'c');
        agenda.add(10.0, 'a');
        agenda.add(10.0, 'b');
        assert_eq!(agenda.next(), Some(10.0));
        assert_eq!(agenda.due(5.0), None);
        let order: String = std::iter::from_fn(|| agenda.due(40.0))
            .map(|item| item.1)
            .collect();
        assert_eq!(order, "abc");
    }

    #[test]
    fn 乱れは範囲に収まり同じ種で同じになる() {
        let (mut a, mut b) = (Chance::new(7), Chance::new(7));
        for _ in 0..1000 {
            let value = a.between(-2.0, 3.0);
            assert!((-2.0..3.0).contains(&value));
            assert_eq!(value, b.between(-2.0, 3.0));
        }
    }
}
