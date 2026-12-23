#![forbid(unsafe_code)]

//! 光の面に載せる大きい字．字が替わるときは，前の字と次の字の縁までの距離を混ぜ，溶けるように形を変える．
//! 替わり終えたら，輪郭をそのまま塗る(ぼやけない)

use super::field::{noise, smoothstep};
use super::glyph::Faces;
use super::motion::Spring;
use crate::app::paint::{Affine, Canvas, Picture, Segment};
use crate::app::theme::Color;
use crate::layout::Rect;

/// 字を置く所(題・始める・ライブ変換)
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Place {
    Done,
    Hero,
    Live,
}

impl Place {
    /// 字を混ぜる領域
    fn area(self) -> Rect {
        let top = match self {
            Place::Done => 60.0,
            Place::Hero => 305.0,
            Place::Live => 250.0,
        };
        Rect::new(150.0, top, 900.0, 250.0)
    }

    fn left_and_size(self) -> (f32, f32) {
        match self {
            Place::Done => (38.0, 96.0),
            Place::Hero => (50.0, 200.0),
            Place::Live => (44.0, 152.0),
        }
    }
}

const CELL: f32 = 2.0;
const COLUMNS: usize = 450;
const ROWS: usize = 125;
/// 縁までの距離を数える上限(格子の数)
const REACH: f32 = 15.0;
/// 描くときに，格子の 1 目を縦横に分ける数．縁までの距離を補ってから縁を決めるので，縁が格子の段にならない
const FINE: usize = 2;
/// 字の中に入っている割合を数えるときに，格子の 1 行を分ける数
const SCANS: usize = 4;
const SPACING: f32 = -0.055;
const INK: Color = Color::token(tokens::onboarding_sky::WHITE, 1.0);

pub struct Word {
    text: String,
    place: Place,
    from: Vec<f32>,
    to: Vec<f32>,
    share: Spring,
    jitter: f32,
    /// 今の形の，縁までの距離
    now: Vec<f32>,
    picture: Picture,
}

impl Word {
    pub fn new() -> Self {
        Self {
            text: String::new(),
            place: Place::Hero,
            from: vec![REACH; COLUMNS * ROWS],
            to: vec![REACH; COLUMNS * ROWS],
            share: Spring::new(1.0, 260.0, 27.0),
            jitter: 1.0,
            now: vec![REACH; COLUMNS * ROWS],
            picture: Picture::default(),
        }
    }

    pub fn place(&self) -> Place {
        self.place
    }

    pub fn is_empty(&self) -> bool {
        self.text.is_empty()
    }

    /// 動かさずに見せる
    pub fn set(&mut self, faces: &Faces, text: &str, place: Place) {
        self.to = distances(faces, text, place);
        self.text = text.to_string();
        self.place = place;
        self.share.set(1.0);
    }

    pub fn say(&mut self, faces: &Faces, text: &str, place: Place, slow: bool) {
        if self.place == place {
            std::mem::swap(&mut self.from, &mut self.to);
        } else {
            self.from.fill(REACH);
        }
        self.to = distances(faces, text, place);
        self.text = text.to_string();
        self.place = place;
        self.share.set(0.0);
        self.share.tune(
            1.0,
            if slow { 58.0 } else { 330.0 },
            if slow { 12.5 } else { 27.0 },
        );
        self.jitter = if slow { 1.0 } else { 0.55 };
    }

    pub fn step(&mut self, seconds: f32) {
        for _ in 0..2 {
            self.share.step(seconds / 2.0);
        }
        if !self.share.moving() {
            self.share.set(1.0);
        }
    }

    pub fn moving(&self) -> bool {
        self.share.value != 1.0 || self.share.speed != 0.0
    }

    pub fn paint(&mut self, canvas: &mut dyn Canvas, faces: &Faces, time: f32) {
        if !self.moving() {
            let (left, size) = self.place.left_and_size();
            let area = self.place.area();
            line(
                canvas,
                faces,
                &self.text,
                area.x + left,
                area.y + area.height / 2.0,
                size,
                INK,
            );
            return;
        }
        let share = self.share.value.clamp(0.0, 1.0);
        let shake = (4.0 * share * (1.0 - share)).max(0.0) * self.jitter;
        let area = self.place.area();
        for row in 0..ROWS {
            for column in 0..COLUMNS {
                let (mut x, mut y) = (column as f32, row as f32);
                if shake > 0.01 {
                    let (px, py) = ((area.x + x * CELL) * 0.008, (area.y + y * CELL) * 0.008);
                    x += (noise(px + time * 1.2, py + time * 1.2) - 0.5)
                        * shake
                        * 0.03
                        * COLUMNS as f32;
                    y += (noise(px - time * 1.1 + 4.0, py - time * 1.1 + 4.0) - 0.5)
                        * shake
                        * 0.1
                        * ROWS as f32;
                }
                let (before, after) = (sample(&self.from, x, y), sample(&self.to, x, y));
                self.now[row * COLUMNS + column] =
                    (before + (after - before) * share) * CELL - shake * 5.0;
            }
        }
        self.draw_edges();
        canvas.fill_picture(&self.picture, area, None);
    }

    /// 縁までの距離を細かく補い，縁の前後 1 をなめらかに塗る
    fn draw_edges(&mut self) {
        let (width, height) = (COLUMNS * FINE, ROWS * FINE);
        self.picture.resize(width, height);
        self.picture.pixels.fill(0);
        // 細かい格子の真ん中が，元の格子のどこに当たるか
        let place = |at: usize, count: usize| {
            let at = ((at as f32 + 0.5) / FINE as f32 - 0.5).clamp(0.0, (count - 1) as f32);
            let first = (at as usize).min(count - 2);
            (first, at - first as f32)
        };
        let columns: Vec<(usize, f32)> = (0..width).map(|x| place(x, COLUMNS)).collect();
        let mut line = vec![0.0; COLUMNS];
        for y in 0..height {
            let (row, t) = place(y, ROWS);
            let (above, below) = (
                &self.now[row * COLUMNS..(row + 1) * COLUMNS],
                &self.now[(row + 1) * COLUMNS..(row + 2) * COLUMNS],
            );
            let mut nearest = f32::MAX;
            for ((value, above), below) in line.iter_mut().zip(above).zip(below) {
                *value = above + (below - above) * t;
                nearest = nearest.min(*value);
            }
            if nearest >= 1.0 {
                continue;
            }
            for (x, (column, t)) in columns.iter().enumerate() {
                let distance = line[*column] + (line[column + 1] - line[*column]) * t;
                if distance < 1.0 {
                    self.picture.set(
                        x,
                        y,
                        [INK.red, INK.green, INK.blue],
                        smoothstep(1.0, -1.0, distance),
                    );
                }
            }
        }
    }
}

fn sample(values: &[f32], x: f32, y: f32) -> f32 {
    if x < 0.0 || y < 0.0 || x >= (COLUMNS - 1) as f32 || y >= (ROWS - 1) as f32 {
        return REACH;
    }
    let (column, row) = (x as usize, y as usize);
    let (fx, fy) = (x - column as f32, y - row as f32);
    let at = row * COLUMNS + column;
    let mix = |a: f32, b: f32, t: f32| a + (b - a) * t;
    mix(
        mix(values[at], values[at + 1], fx),
        mix(values[at + COLUMNS], values[at + COLUMNS + 1], fx),
        fy,
    )
}

/// 1 行の大きい字を塗り，右の端を返す
pub fn line(
    canvas: &mut dyn Canvas,
    faces: &Faces,
    text: &str,
    left: f32,
    middle: f32,
    size: f32,
    color: Color,
) -> f32 {
    let mut x = left;
    for character in text.chars() {
        let Some(glyph) = faces.heavy.glyph(character) else {
            continue;
        };
        canvas.fill_outline(
            &glyph.outline,
            Affine::placed(x, middle + faces.heavy.middle() * size, size),
            color,
        );
        x += (glyph.advance + SPACING) * size;
    }
    x
}

/// 字の縁までの距離(中が負．格子の数)
fn distances(faces: &Faces, text: &str, place: Place) -> Vec<f32> {
    if text.is_empty() {
        return vec![REACH; COLUMNS * ROWS];
    }
    let (left, size) = place.left_and_size();
    let (mut x, scale) = (left / CELL, size / CELL);
    let middle = ROWS as f32 / 2.0 + faces.heavy.middle() * scale;
    // 輪郭を短い線に分け，行ごとに横切る所を集める(巻いた数が 0 でない所が字の中)
    let mut edges: Vec<((f32, f32), (f32, f32))> = Vec::new();
    for character in text.chars() {
        let Some(glyph) = faces.heavy.glyph(character) else {
            continue;
        };
        let at = |px: f32, py: f32| (x + px * scale, middle + py * scale);
        let (mut start, mut last) = ((0.0, 0.0), (0.0, 0.0));
        for segment in glyph.outline.segments() {
            match *segment {
                Segment::Move(px, py) => {
                    start = at(px, py);
                    last = start;
                }
                Segment::Line(px, py) => {
                    let next = at(px, py);
                    edges.push((last, next));
                    last = next;
                }
                Segment::Curve(cx, cy, px, py) => {
                    let (control, next, from) = (at(cx, cy), at(px, py), last);
                    for step in 1..=6 {
                        let t = step as f32 / 6.0;
                        let u = 1.0 - t;
                        let point = (
                            u * u * from.0 + 2.0 * u * t * control.0 + t * t * next.0,
                            u * u * from.1 + 2.0 * u * t * control.1 + t * t * next.1,
                        );
                        edges.push((last, point));
                        last = point;
                    }
                }
                Segment::Close => {
                    edges.push((last, start));
                    last = start;
                }
            }
        }
        x += (glyph.advance + SPACING) * scale;
    }
    // 格子の 1 目ずつの，字の中に入っている割合
    let mut covered = vec![0.0f32; COLUMNS * ROWS];
    let mut crossings: Vec<Vec<(f32, i32)>> = vec![Vec::new(); ROWS * SCANS];
    let scans = SCANS as f32;
    for (from, to) in edges {
        let (top, bottom, winding) = if from.1 < to.1 {
            (from, to, 1)
        } else {
            (to, from, -1)
        };
        let mut scan = (top.1 * scans - 0.5).ceil().max(0.0) as usize;
        while scan < ROWS * SCANS && (scan as f32 + 0.5) / scans < bottom.1 {
            let t = ((scan as f32 + 0.5) / scans - top.1) / (bottom.1 - top.1);
            crossings[scan].push((top.0 + (bottom.0 - top.0) * t, winding));
            scan += 1;
        }
    }
    for (scan, found) in crossings.iter_mut().enumerate() {
        let row = scan / SCANS;
        found.sort_by(|a, b| a.0.total_cmp(&b.0));
        let mut winding = 0;
        for pair in 0..found.len().saturating_sub(1) {
            winding += found[pair].1;
            if winding != 0 {
                let limit = COLUMNS as f32;
                let (from, to) = (
                    found[pair].0.clamp(0.0, limit),
                    found[pair + 1].0.clamp(0.0, limit),
                );
                for column in from as usize..(to.ceil() as usize).min(COLUMNS) {
                    let left = (column as f32).max(from);
                    let right = (column as f32 + 1.0).min(to);
                    covered[row * COLUMNS + column] += (right - left).max(0.0) / scans;
                }
            }
        }
    }
    // 縁が通る目では，入っている割合から縁の場所を細かく決める
    let start = |share: f32| {
        if share <= 0.001 {
            1.0e6
        } else {
            (0.5 - share).max(0.0).powi(2)
        }
    };
    let outer = spread(covered.iter().map(|share| start(*share)).collect());
    let inner = spread(covered.iter().map(|share| start(1.0 - share)).collect());
    let far = outer
        .iter()
        .zip(inner)
        .map(|(outer, inner)| outer.sqrt().min(REACH) - inner.sqrt().min(REACH))
        .collect();
    smooth(far)
}

/// 隣の目とならす(1・2・1 の重みで，横と縦に 1 回ずつ)．縁が通る目から数えた距離のわずかなずれが，形を変えるあいだに，縁の細かい凹凸になるのを防ぐ．
/// 距離はなだらかに変わる値なので，縁の場所はほとんど動かない
fn smooth(values: Vec<f32>) -> Vec<f32> {
    let mut across = values.clone();
    for row in 0..ROWS {
        for column in 1..COLUMNS - 1 {
            let at = row * COLUMNS + column;
            across[at] = (values[at - 1] + values[at] * 2.0 + values[at + 1]) / 4.0;
        }
    }
    let mut made = across.clone();
    for at in COLUMNS..COLUMNS * (ROWS - 1) {
        made[at] = (across[at - COLUMNS] + across[at] * 2.0 + across[at + COLUMNS]) / 4.0;
    }
    made
}

/// 始めの値(縁までの距離の 2 乗)から，どの格子からも，いちばん近い縁までの距離の 2 乗を求める(縦と横に 1 回ずつ，放物線の下側をたどる)
fn spread(mut values: Vec<f32>) -> Vec<f32> {
    let mut pass = |count: usize, length: usize, index: &dyn Fn(usize, usize) -> usize| {
        let (mut line, mut roots, mut bounds) = (
            vec![0.0f32; length],
            vec![0usize; length],
            vec![0.0f32; length + 1],
        );
        for item in 0..count {
            for (step, value) in line.iter_mut().enumerate() {
                *value = values[index(item, step)];
            }
            let mut last = 0;
            roots[0] = 0;
            bounds[0] = f32::MIN;
            bounds[1] = f32::MAX;
            for at in 1..length {
                loop {
                    let root = roots[last];
                    let meet = ((line[at] + (at * at) as f32)
                        - (line[root] + (root * root) as f32))
                        / (2.0 * (at as f32 - root as f32));
                    if meet <= bounds[last] && last > 0 {
                        last -= 1;
                        continue;
                    }
                    last += 1;
                    roots[last] = at;
                    bounds[last] = meet;
                    bounds[last + 1] = f32::MAX;
                    break;
                }
            }
            let mut at_root = 0;
            for step in 0..length {
                while bounds[at_root + 1] < step as f32 {
                    at_root += 1;
                }
                let root = roots[at_root];
                values[index(item, step)] = (step as f32 - root as f32).powi(2) + line[root];
            }
        }
    };
    pass(COLUMNS, ROWS, &|column, row| row * COLUMNS + column);
    pass(ROWS, COLUMNS, &|row, column| row * COLUMNS + column);
    values
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 字の中は負で外は正になる() {
        let faces = Faces::load().unwrap();
        let values = distances(&faces, "始める", Place::Hero);
        let inside = values.iter().filter(|value| **value < 0.0).count();
        assert!(inside > 4000 && inside < 20000, "{inside}");
        // 字から遠い所は上限で，隣り合う目の差は 1 目の長さほどに収まる(段があると，形を変えるあいだに縁がぎざぎざになる)
        assert_eq!(values[0], REACH);
        for row in 0..ROWS {
            for column in 1..COLUMNS {
                let at = row * COLUMNS + column;
                assert!((values[at] - values[at - 1]).abs() < 1.3, "{row} {column}");
            }
        }
        assert!(distances(&faces, "", Place::Hero)
            .iter()
            .all(|value| *value == REACH));
    }

    #[test]
    fn 替わり終えたら止まる() {
        let faces = Faces::load().unwrap();
        let mut word = Word::new();
        word.say(&faces, "始める", Place::Hero, true);
        assert!(word.moving());
        for _ in 0..240 {
            word.step(1.0 / 60.0);
        }
        assert!(!word.moving());
    }
}
