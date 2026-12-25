#![forbid(unsafe_code)]

//! 光の面(なめらかに移る 4 色)と，液体の窓の縁．見本(HTML の WebGL)と同じ式を，小さい画像と折れ線で求める．
//! 色はゆっくり移るだけなので，粗い格子で求めて引き伸ばしても見分けがつかない

use crate::app::paint::Picture;
use crate::layout::Rect;

pub type Rgb3 = [f32; 3];
pub type Palette = [Rgb3; 4];

/// 液体の窓の中心と，半分の幅と高さ
pub const CENTER: (f32, f32) = (600.0, 388.0);
pub const HALF: (f32, f32) = (450.0, 300.0);
const CORNER: f32 = 18.0;
/// 色の画像の外側に足す余白(格子の数)．縁で引き伸ばしがにじまないようにする
const MARGIN: usize = 2;

fn fract(value: f32) -> f32 {
    value - value.floor()
}

fn hash(x: f32, y: f32) -> f32 {
    let (mut px, mut py) = (fract(x * 123.34), fract(y * 456.21));
    let d = px * (px + 45.32) + py * (py + 45.32);
    px += d;
    py += d;
    fract(px * py)
}

/// なめらかな乱れ(0〜1)
pub fn noise(x: f32, y: f32) -> f32 {
    let (ix, iy) = (x.floor(), y.floor());
    let ease = |f: f32| f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
    let (fx, fy) = (ease(x - ix), ease(y - iy));
    let mix = |a: f32, b: f32, t: f32| a + (b - a) * t;
    mix(
        mix(hash(ix, iy), hash(ix + 1.0, iy), fx),
        mix(hash(ix, iy + 1.0), hash(ix + 1.0, iy + 1.0), fx),
        fy,
    )
}

fn layered(x: f32, y: f32) -> f32 {
    let first = 0.55 * noise(x, y);
    0.1 + first + 0.275 * noise(1.6 * x - 1.2 * y + 7.3, 1.2 * x + 1.6 * y + 7.3)
}

pub fn smoothstep(from: f32, to: f32, value: f32) -> f32 {
    let t = ((value - from) / (to - from)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// 広がる波(押した所や，ページを替えたとき)
#[derive(Debug, Clone, Copy)]
pub struct Ripple {
    pub x: f32,
    pub y: f32,
    pub age: f32,
    pub strength: f32,
}

/// 波で動いたあとの位置
fn rippled(ripples: &[Ripple], at: (f32, f32), size: f32) -> (f32, f32) {
    let mut moved = (0.0, 0.0);
    for ripple in ripples {
        let (dx, dy) = (at.0 - ripple.x, at.1 - ripple.y);
        let distance = dx.hypot(dy);
        let front = (distance - ripple.age * 820.0) / 82.0;
        let wave = (-front * front).exp() * ripple.strength * (-ripple.age * 2.4).exp() * size;
        let length = distance.max(1.0);
        moved.0 += dx / length * wave;
        moved.1 += dy / length * wave;
    }
    (at.0 - moved.0, at.1 - moved.1)
}

/// 光の面の様子
#[derive(Debug, Clone, Copy)]
pub struct Light {
    pub time: f32,
    pub seed: f32,
    /// 日の高さ(-0.32 は夜明け前，0.3 が昼)
    pub day: f32,
    pub center_x: f32,
    /// 色を置く広さ(半分の幅と高さ)．窓では窓の，始まりでは画面の広さに合わせる
    pub width: f32,
    pub height: f32,
    /// 全体を明るくする割合
    pub flash: f32,
    /// 光の当たっていない所の濃さ(1 より小さいと，後ろのデスクトップが透ける)
    pub veil: f32,
}

/// 光の面の色と，光の当たっている割合
fn sky(light: &Light, ripples: &[Ripple], at: (f32, f32), palette: &Palette) -> (Rgb3, f32) {
    let (time, seed) = (light.time, light.seed);
    let moved = rippled(ripples, at, 46.0);
    let limit = |value: f32| value.clamp(-1.25, 1.25);
    let mut q = (
        limit((moved.0 - light.center_x) / light.width.max(250.0)),
        limit((moved.1 - CENTER.1) / light.height.max(200.0)),
    );
    let drift = (
        layered(q.0 * 0.55 + time * 0.045, q.1 * 0.55 + seed) - 0.47,
        layered(q.0 * 0.55 + seed + 4.0, q.1 * 0.55 - time * 0.04) - 0.47,
    );
    q.0 += drift.0 * 1.15;
    q.1 += drift.1 * 1.15;
    let lit = smoothstep(-0.25, 0.3, light.day);
    let u = light.day - 0.3;
    let near =
        |x: f32, y: f32, sharp: f32| (-((q.0 - x).powi(2) + (q.1 - y).powi(2)) * sharp).exp();
    let w1 = near(
        -0.62 + 0.16 * (time * 0.23 + u * 3.0).sin(),
        -0.72 - 0.2 * u,
        1.15,
    ) * 1.25;
    let w2 = near(0.74 + 0.14 * (time * 0.19).cos(), -0.42 + 0.9 * u, 1.35);
    let w3 = near(
        0.5 + 0.2 * (time * 0.16 + 2.0).sin(),
        0.86 - 1.15 * u + (1.0 - lit) * 0.75,
        1.2,
    ) * 1.1;
    let w4 = near(
        -0.78 + 1.35 * u + 0.12 * (time * 0.21).cos(),
        0.92 - 0.35 * u + (1.0 - lit) * 0.9,
        1.5,
    );
    let w5 = near(0.05 + 0.3 * (time * 0.13).sin(), 0.16 - 0.3 * u, 1.9) * 0.55;
    let sum = w1 + w2 + w3 + w4 + w5 + 1e-4;
    let night = ((w3 * 0.42 + w4 * 0.42) * (0.35 + lit)).clamp(0.0, 1.0);
    let shown = night + (1.0 - night) * lit;
    let color = std::array::from_fn(|index| {
        let [a, b, c, d] = [
            palette[0][index],
            palette[1][index],
            palette[2][index],
            palette[3][index],
        ];
        let color = (a * w1 + b * w2 + c * w3 + d * w4 + (b + c) / 2.0 * w5) / sum;
        let dark = a * 0.085 + [0.004, 0.005, 0.02][index];
        dark + (color - dark) * shown
    });
    (color, shown)
}

/// 別の配色が，1 点から広がって替わる途中
#[derive(Debug, Clone, Copy)]
pub struct Flood {
    pub x: f32,
    pub y: f32,
    pub radius: f32,
    pub to: Palette,
}

/// 光の面を，area を覆う画像にする．cell は格子の幅
pub fn paint_sky(
    picture: &mut Picture,
    area: Rect,
    cell: f32,
    light: &Light,
    ripples: &[Ripple],
    from: &Palette,
    flood: Option<&Flood>,
) -> Rect {
    let columns = (area.width / cell).ceil() as usize + MARGIN * 2;
    let rows = (area.height / cell).ceil() as usize + MARGIN * 2;
    let origin = (area.x - cell * MARGIN as f32, area.y - cell * MARGIN as f32);
    picture.resize(columns, rows);
    for row in 0..rows {
        for column in 0..columns {
            let at = (
                origin.0 + (column as f32 + 0.5) * cell,
                origin.1 + (row as f32 + 0.5) * cell,
            );
            let (mut color, shown) = sky(light, ripples, at, from);
            if let Some(flood) = flood {
                let edge = (at.0 - flood.x).hypot(at.1 - flood.y)
                    + (noise(
                        at.0 * 0.0026 + light.time * 0.2,
                        at.1 * 0.0026 + light.time * 0.2,
                    ) - 0.5)
                        * 260.0
                    - flood.radius;
                let share = smoothstep(190.0, -190.0, edge);
                if share > 0.0 {
                    let (next, _) = sky(light, ripples, at, &flood.to);
                    for (value, other) in color.iter_mut().zip(next) {
                        *value += (other - *value) * share;
                    }
                }
            }
            let bright = 1.0
                + light.flash
                    * 0.22
                    * (-(at.0 - light.center_x).hypot(at.1 - CENTER.1) * 0.003).exp();
            let solid = light.veil + (1.0 - light.veil) * shown;
            picture.set(column, row, color.map(|value| value * bright), solid);
        }
    }
    Rect::new(
        origin.0,
        origin.1,
        columns as f32 * cell,
        rows as f32 * cell,
    )
}

/// 液体のかたまり
#[derive(Debug, Clone, Copy, Default)]
pub struct Blob {
    pub x: f32,
    pub y: f32,
    pub vx: f32,
    pub vy: f32,
    pub radius: f32,
    pub target_radius: f32,
    pub goal: (f32, f32),
    pub pull: f32,
    pub drag: f32,
    pub wander: f32,
    pub growth: f32,
}

/// 液体の窓の形
pub struct Shape<'a> {
    pub blobs: &'a [Blob],
    /// 窓の形になっている割合(0 はかたまり，1 は角の丸い四角)
    pub united: f32,
    /// 揺れの大きさ
    pub sway: f32,
    pub time: f32,
    pub seed: f32,
    pub ripples: &'a [Ripple],
    /// カメラの動き(ずれと倍率)
    pub shift: (f32, f32),
    pub zoom: f32,
}

fn blend(a: f32, b: f32, width: f32) -> f32 {
    let x = (width - (a - b).abs()).max(0.0) / width;
    a.min(b) - x * x * width * 0.25
}

fn capsule(p: (f32, f32), blob: &Blob) -> f32 {
    let tail = (-blob.vx * 0.13, -blob.vy * 0.13);
    let from = (p.0 - blob.x, p.1 - blob.y);
    let square = tail.0 * tail.0 + tail.1 * tail.1;
    let along = ((from.0 * tail.0 + from.1 * tail.1) / square.max(1.0)).clamp(0.0, 1.0);
    let thin = 1.0 + (0.05 - 1.0) * along.powf(0.7);
    let share = smoothstep(0.0, blob.radius * 2.0 + 1.0, square.sqrt());
    (from.0 - tail.0 * along).hypot(from.1 - tail.1 * along)
        - blob.radius * (1.0 + (thin - 1.0) * share)
}

pub fn rounded(p: (f32, f32), center: (f32, f32), half: (f32, f32), corner: f32) -> f32 {
    let x = (p.0 - center.0).abs() - half.0 + corner;
    let y = (p.1 - center.1).abs() - half.1 + corner;
    x.max(0.0).hypot(y.max(0.0)) + x.max(y).min(0.0) - corner
}

impl Shape<'_> {
    fn moved(&self, at: (f32, f32)) -> (f32, f32) {
        let mut p = (
            (at.0 - CENTER.0 - self.shift.0) / self.zoom + CENTER.0,
            (at.1 - CENTER.1 - self.shift.1) / self.zoom + CENTER.1,
        );
        let sway = (1.0 - self.united) * self.sway;
        if sway.abs() > 0.01 {
            let shaken = (
                noise(p.0 * 0.0052 + self.time * 0.5, p.1 * 0.0052 + self.seed) - 0.5,
                noise(p.0 * 0.0052 + self.seed, p.1 * 0.0052 - self.time * 0.45) - 0.5,
            );
            p.0 += shaken.0 * sway * 1.9;
            p.1 += shaken.1 * sway * 1.9;
        }
        let waved = rippled(self.ripples, at, 34.0);
        (p.0 + waved.0 - at.0, p.1 + waved.1 - at.1)
    }

    /// 縁までの距離(中が負)
    pub fn distance(&self, at: (f32, f32)) -> f32 {
        let p = self.moved(at);
        let united = self.united.clamp(0.0, 1.0);
        let grown = 1.0 + (self.united - 1.0) * 0.16 * if self.united >= 0.5 { 1.0 } else { 0.0 };
        let window = rounded(p, CENTER, (HALF.0 * grown, HALF.1 * grown), CORNER);
        if united >= 1.0 {
            return window;
        }
        let width = 24.0 + 60.0 * (self.sway * 0.01).clamp(0.0, 1.0);
        let drops = self
            .blobs
            .iter()
            .filter(|blob| blob.radius > 0.1)
            .fold(1e5, |near, blob| blend(near, capsule(p, blob), width));
        drops + (window - drops) * united
    }

    /// 縁の折れ線．窓の形に落ち着いているときは，四角の縁を波のぶんだけ動かす．かたまりのときは，格子の上で縁を探す
    pub fn outline(&self, area: Rect, cell: f32) -> Vec<Vec<(f32, f32)>> {
        if self.united >= 0.999 {
            return vec![self.window_outline()];
        }
        contours(area, cell, |at| self.distance(at))
    }

    fn window_outline(&self) -> Vec<(f32, f32)> {
        let grown = 1.0 + (self.united - 1.0) * 0.16;
        let (w, h) = (HALF.0 * grown, HALF.1 * grown);
        let mut points = Vec::with_capacity(400);
        let still = self.ripples.is_empty();
        let mut side = |from: (f32, f32), to: (f32, f32)| {
            let steps = if still {
                1
            } else {
                ((to.0 - from.0).hypot(to.1 - from.1) / 9.0).ceil().max(1.0) as usize
            };
            for step in 0..=steps {
                let t = step as f32 / steps as f32;
                points.push((from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t));
            }
        };
        let corner = CORNER;
        let round = |cx: f32, cy: f32, start: f32, step: usize| {
            let angle = (start + 90.0 * step as f32 / 10.0).to_radians();
            (cx + corner * angle.cos(), cy + corner * angle.sin())
        };
        let (cx, cy) = CENTER;
        let corners = [
            (cx + w - corner, cy - h + corner, -90.0),
            (cx + w - corner, cy + h - corner, 0.0),
            (cx - w + corner, cy + h - corner, 90.0),
            (cx - w + corner, cy - h + corner, 180.0),
        ];
        let mut last = (cx - w + corner, cy - h);
        for (x, y, start) in corners {
            let first = round(x, y, start, 0);
            side(last, first);
            for step in 0..10 {
                side(round(x, y, start, step), round(x, y, start, step + 1));
            }
            last = round(x, y, start, 10);
        }
        // 縁の点が，波とカメラの動きでどこに見えるか(moved の逆．動きは小さいので 1 回の近似で足りる)
        points
            .iter()
            .map(|point| {
                let moved = self.moved(*point);
                (point.0 * 2.0 - moved.0, point.1 * 2.0 - moved.1)
            })
            .collect()
    }
}

/// 距離が 0 になる線(中を左に見て回る折れ線)を，格子の上で探してつなぐ
fn contours(area: Rect, cell: f32, distance: impl Fn((f32, f32)) -> f32) -> Vec<Vec<(f32, f32)>> {
    let columns = (area.width / cell).ceil() as usize + 1;
    let rows = (area.height / cell).ceil() as usize + 1;
    let place =
        |column: usize, row: usize| (area.x + column as f32 * cell, area.y + row as f32 * cell);
    let values: Vec<f32> = (0..rows)
        .flat_map(|row| (0..columns).map(move |column| (column, row)))
        .map(|(column, row)| {
            // 端は必ず外にして，線を閉じる
            let edge = column == 0 || row == 0 || column + 1 == columns || row + 1 == rows;
            let value = distance(place(column, row));
            if edge {
                value.max(0.01)
            } else {
                value
            }
        })
        .collect();
    let value = |column: usize, row: usize| values[row * columns + column];
    // 線が横切る辺の番号: 横の辺は 2 × 点の番号，縦の辺は 2 × 点の番号 + 1
    let mut next = std::collections::HashMap::new();
    let cross = |edge: usize| -> (f32, f32) {
        let (column, row) = (edge / 2 % columns, edge / 2 / columns);
        let (other_column, other_row) = if edge.is_multiple_of(2) {
            (column + 1, row)
        } else {
            (column, row + 1)
        };
        let (a, b) = (value(column, row), value(other_column, other_row));
        let t = if (a - b).abs() < 1e-6 {
            0.5
        } else {
            a / (a - b)
        };
        let (from, to) = (place(column, row), place(other_column, other_row));
        (from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t)
    };
    for row in 0..rows - 1 {
        for column in 0..columns - 1 {
            let corner = [
                value(column, row),
                value(column + 1, row),
                value(column + 1, row + 1),
                value(column, row + 1),
            ]
            .map(|value| value < 0.0);
            let index = row * columns + column;
            // 上・右・下・左の辺
            let edges = [
                index * 2,
                (index + 1) * 2 + 1,
                (index + columns) * 2,
                index * 2 + 1,
            ];
            // 中から外へ替わる辺と，外から中へ替わる辺を，回りながらつなぐ
            let leaves: Vec<usize> = (0..4)
                .filter(|side| corner[*side] && !corner[(side + 1) % 4])
                .collect();
            for leave in leaves {
                let enter = (1..4)
                    .map(|step| (leave + step) % 4)
                    .find(|side| !corner[*side] && corner[(side + 1) % 4]);
                if let Some(enter) = enter {
                    next.insert(edges[enter], edges[leave]);
                }
            }
        }
    }
    let mut lines = Vec::new();
    while let Some(start) = next.keys().next().copied() {
        let mut line = Vec::new();
        let mut edge = start;
        while let Some(following) = next.remove(&edge) {
            line.push(cross(edge));
            edge = following;
        }
        if line.len() > 2 {
            lines.push(line);
        }
    }
    lines
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shape<'a>(blobs: &'a [Blob], ripples: &'a [Ripple], united: f32) -> Shape<'a> {
        Shape {
            blobs,
            united,
            sway: 20.0,
            time: 1.0,
            seed: 3.0,
            ripples,
            shift: (0.0, 0.0),
            zoom: 1.0,
        }
    }

    #[test]
    fn 落ち着いた窓は角の丸い四角になる() {
        let lines = shape(&[], &[], 1.0).outline(Rect::new(0.0, 0.0, 1200.0, 760.0), 12.0);
        assert_eq!(lines.len(), 1);
        let xs = lines[0].iter().map(|point| point.0);
        assert!((xs.clone().fold(f32::MAX, f32::min) - 150.0).abs() < 0.5);
        assert!((xs.fold(f32::MIN, f32::max) - 1050.0).abs() < 0.5);
        for point in &lines[0] {
            assert!(rounded(*point, CENTER, HALF, 18.0).abs() < 0.5);
        }
    }

    #[test]
    fn かたまりの縁は閉じた線になる() {
        let blob = Blob {
            x: 600.0,
            y: 380.0,
            radius: 80.0,
            ..Blob::default()
        };
        let far = Blob {
            x: 200.0,
            y: 200.0,
            radius: 40.0,
            ..Blob::default()
        };
        let blobs = [blob, far];
        let made = shape(&blobs, &[], 0.0);
        let lines = made.outline(Rect::new(0.0, 0.0, 1200.0, 760.0), 10.0);
        assert_eq!(lines.len(), 2);
        for line in lines {
            for point in &line {
                assert!(made.distance(*point).abs() < 2.0, "{point:?}");
            }
            let (first, last) = (line[0], line[line.len() - 1]);
            assert!((first.0 - last.0).hypot(first.1 - last.1) < 30.0);
        }
    }

    #[test]
    fn 光の面は不透明で領域を覆う() {
        let mut picture = Picture::default();
        let light = Light {
            time: 2.0,
            seed: 1.0,
            day: 0.3,
            center_x: 600.0,
            width: 450.0,
            height: 330.0,
            flash: 0.0,
            veil: 1.0,
        };
        let palette = [
            [0.2, 0.1, 0.8],
            [0.5, 0.4, 1.0],
            [1.0, 0.4, 0.5],
            [1.0, 0.8, 0.6],
        ];
        let area = Rect::new(150.0, 88.0, 900.0, 600.0);
        let covered = paint_sky(&mut picture, area, 12.0, &light, &[], &palette, None);
        assert!(
            covered.x <= area.x
                && covered.y <= area.y
                && covered.max_x() >= area.max_x()
                && covered.max_y() >= area.max_y()
        );
        assert!(picture.pixels.chunks(4).all(|pixel| pixel[3] == 255));
        // 始まりの夜(日が低い)は，光の当たらない所で，後ろのデスクトップが透ける
        let veiled = Light {
            veil: 0.4,
            day: -0.2,
            ..light
        };
        paint_sky(&mut picture, area, 12.0, &veiled, &[], &palette, None);
        assert!(picture.pixels.chunks(4).any(|pixel| pixel[3] < 255));
        assert!(picture.pixels.chunks(4).all(|pixel| pixel[3] >= 101));
    }
}
