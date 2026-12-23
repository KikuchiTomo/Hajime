#![forbid(unsafe_code)]

//! 始まりの場面: 文字の列が 1 本の帯になり，ひねりながら画面を 1 周して，「はじめる」を書く．
//! カーソルが通ると，書いた字が「始める」になって起き上がる

use super::glyph::Faces;
use super::motion::Chance;
use crate::app::paint::{Affine, Canvas, Outline};
use crate::app::theme::Color;
use std::rc::Rc;

const SONG: &str = "いろはにほへとちりぬるをわかよたれそつねならむうゐのおくやまけふこえてあさきゆめみしゑひもせす";
const LINES: usize = 11;
const LENGTH: usize = 118;
const PITCH: f32 = 17.0;
/// 書き終えるまでの秒
const WRITING: f32 = 3.15;
/// 大きい字の大きさと，左の端・上下の真ん中
pub const TITLE_SIZE: f32 = 200.0;
const TITLE_LEFT: f32 = 200.0;
const TITLE_MIDDLE: f32 = 430.0;
const TITLE_SPACING: f32 = -0.055;
/// 字を切り分ける短冊の幅
const STRIP: f32 = 5.0;

struct Piece {
    outline: Rc<Outline>,
    lane: f32,
    back: f32,
    landing: f32,
    height: f32,
    x: f32,
    y: f32,
    depth: f32,
    turn: f32,
    twist: f32,
    size: f32,
    alpha: f32,
}

/// 大きい字の 1 つと左の端
type Title = Vec<(Rc<Outline>, f32, f32)>;

pub struct Ribbon {
    pieces: Vec<Piece>,
    path: Vec<(f32, f32, f32)>,
    entrance: f32,
    run: f32,
    twist: f32,
    pub time: f32,
    head: f32,
    pen: f32,
    sweep: Option<f32>,
    pub caret_shown: bool,
    before: Title,
    after: Title,
    middle: f32,
}

fn title(faces: &Faces, text: &str) -> Title {
    let mut left = TITLE_LEFT;
    text.chars()
        .filter_map(|character| {
            let glyph = faces.heavy.glyph(character)?;
            let width = glyph.advance * TITLE_SIZE;
            let placed = (glyph.outline, left, width);
            left += width + TITLE_SIZE * TITLE_SPACING;
            Some(placed)
        })
        .collect()
}

impl Ribbon {
    pub fn new(faces: &Faces, chance: &mut Chance) -> Self {
        // 帯の通り道．左の下から入り，大きく 1 周して，字を書く行に入る．形は毎回少し変わる
        let mut near =
            |x: f32, dx: f32, y: f32, dy: f32| (chance.around(x, dx), chance.around(y, dy));
        let knots = [
            near(-700.0, 0.0, 760.0, 60.0),
            near(-120.0, 0.0, 700.0, 50.0),
            near(330.0, 50.0, 330.0, 40.0),
            near(760.0, 50.0, 150.0, 30.0),
            near(1090.0, 30.0, 330.0, 40.0),
            near(860.0, 50.0, 610.0, 25.0),
            near(430.0, 50.0, 620.0, 25.0),
            near(70.0, 20.0, 540.0, 20.0),
            near(60.0, 15.0, 440.0, 0.0),
            (260.0, 428.0),
            (640.0, 430.0),
            (1300.0, 430.0),
        ];
        let mut rough: Vec<(f32, f32, f32)> = Vec::new();
        let mut entrance = 0.0;
        for index in 1..knots.len() - 2 {
            for step in 0..40 {
                let t = step as f32 / 40.0;
                let curve = |pick: fn(&(f32, f32)) -> f32| {
                    let [a, b, c, d] =
                        [index - 1, index, index + 1, index + 2].map(|at| pick(&knots[at]));
                    0.5 * (2.0 * b
                        + (c - a) * t
                        + (2.0 * a - 5.0 * b + 4.0 * c - d) * t * t
                        + (3.0 * b - a - 3.0 * c + d) * t * t * t)
                };
                let point = (curve(|knot| knot.0), curve(|knot| knot.1));
                let length = rough.last().map_or(0.0, |last| {
                    last.2 + (point.0 - last.0).hypot(point.1 - last.1)
                });
                if entrance == 0.0 && rough.len() > 300 && point.0 > 190.0 {
                    entrance = length;
                }
                rough.push((point.0, point.1, length));
            }
        }
        // 同じ間隔に並べ直す(6 ピクセルごと)
        let mut path = Vec::new();
        let mut at = 1;
        let total = rough[rough.len() - 1].2;
        let mut distance = 0.0;
        while distance < total {
            while rough[at].2 < distance {
                at += 1;
            }
            let (a, b) = (rough[at - 1], rough[at]);
            let t = (distance - a.2) / (b.2 - a.2).max(1e-3);
            path.push((
                a.0 + (b.0 - a.0) * t,
                a.1 + (b.1 - a.1) * t,
                (b.1 - a.1).atan2(b.0 - a.0),
            ));
            distance += 6.0;
        }
        let song: Vec<_> = SONG
            .chars()
            .filter_map(|character| faces.bold.glyph(character))
            .collect();
        let mut pieces = Vec::with_capacity(LINES * LENGTH);
        for line in 0..LINES {
            for index in 0..LENGTH {
                let Some(glyph) = song.get((index + line * 17) % song.len().max(1)) else {
                    continue;
                };
                pieces.push(Piece {
                    outline: Rc::clone(&glyph.outline),
                    lane: line as f32 / (LINES - 1) as f32 * 2.0 - 1.0,
                    back: index as f32 * PITCH + (line % 2) as f32 * 8.0,
                    landing: index as f32 / LENGTH as f32 * 800.0,
                    height: chance.around(0.0, 62.0),
                    x: 0.0,
                    y: 0.0,
                    depth: 0.0,
                    turn: 0.0,
                    twist: 1.0,
                    size: 0.0,
                    alpha: 0.0,
                });
            }
        }
        Self {
            pieces,
            path,
            entrance,
            run: entrance + LENGTH as f32 * PITCH + 860.0,
            twist: chance.between(0.0, std::f32::consts::TAU),
            time: 0.0,
            head: 0.0,
            pen: 0.0,
            sweep: None,
            caret_shown: false,
            before: title(faces, "はじめる"),
            after: title(faces, "始める"),
            middle: faces.heavy.middle(),
        }
    }

    /// カーソルを走らせ始める
    pub fn sweep(&mut self) {
        self.sweep = Some(0.0);
    }

    /// 書き終えて，「始める」だけになった形にする
    pub fn finish(&mut self) {
        self.pieces.clear();
        self.pen = 1000.0;
        self.time = self.time.max(WRITING);
        self.sweep = Some(9.0);
        self.caret_shown = false;
    }

    fn caret(&self) -> Option<f32> {
        self.sweep.map(|time| {
            let t = (time / 0.8).min(1.0);
            let eased = if t < 0.5 {
                8.0 * t.powi(4)
            } else {
                1.0 - (-2.0 * t + 2.0).powi(4) / 2.0
            };
            190.0 + 790.0 * eased
        })
    }

    pub fn step(&mut self, seconds: f32) {
        self.time += seconds;
        if let Some(sweep) = &mut self.sweep {
            *sweep += seconds;
        }
        let t = (self.time / WRITING).min(1.0);
        self.head = self.run * (t - 0.092 * (3.0 * std::f32::consts::PI * t).sin());
        self.pen = 200.0
            + 800.0
                * ((self.head - self.entrance) / (self.run - self.entrance - 60.0)).clamp(0.0, 1.0);
        if t >= 1.0 {
            self.pieces.clear();
            return;
        }
        for piece in &mut self.pieces {
            let distance = self.head - piece.back;
            let at = distance / 6.0;
            if distance < 0.0 || at >= (self.path.len() - 1) as f32 {
                piece.alpha = 0.0;
                continue;
            }
            let (x, y, angle) = self.path[at as usize];
            let twist = distance * 0.0019 + self.time * 0.55 + self.twist;
            let near = ((distance - self.entrance + 420.0) / 420.0).clamp(0.0, 1.0);
            let (sin, cos) = twist.sin_cos();
            let across = piece.lane * 118.0 * (1.0 - 0.45 * near) * cos;
            let past = distance - self.entrance - piece.landing;
            let landed = ((past + 260.0) / 260.0).clamp(0.0, 1.0);
            let landed = landed * landed * (3.0 - 2.0 * landed);
            piece.depth = piece.lane * sin;
            piece.twist = cos;
            piece.turn = angle * (1.0 - landed);
            piece.x = x - angle.sin() * across;
            piece.y = (y + angle.cos() * across) * (1.0 - landed)
                + (TITLE_MIDDLE + piece.height) * landed;
            piece.size = 21.0 * (1.0 + 0.5 * piece.depth) * (1.0 - 0.35 * landed);
            piece.alpha = (0.3 + 0.35 * (piece.depth + 1.0))
                * (distance / 200.0).min(1.0)
                * if past > 0.0 {
                    (1.0 - past / 60.0).max(0.0)
                } else {
                    1.0
                };
        }
        self.pieces.sort_by(|a, b| a.depth.total_cmp(&b.depth));
    }

    pub fn paint(&self, canvas: &mut dyn Canvas) {
        const FRONT: Color = Color {
            red: 0.957,
            green: 0.945,
            blue: 1.0,
            alpha: 1.0,
        };
        const BACK: Color = Color {
            red: 1.0,
            green: 0.612,
            blue: 0.576,
            alpha: 1.0,
        };
        const INK: Color = Color {
            red: 1.0,
            green: 0.992,
            blue: 0.98,
            alpha: 1.0,
        };
        const CARET: Color = Color {
            red: 1.0,
            green: 0.498,
            blue: 0.529,
            alpha: 1.0,
        };
        for piece in &self.pieces {
            if piece.alpha < 0.01 {
                continue;
            }
            let color = if piece.twist < 0.0 { BACK } else { FRONT };
            let tall = piece.size * (0.18 + 0.82 * piece.twist.abs());
            // 字の真ん中を中心に回す
            let place = Affine::turned(piece.x, piece.y, piece.size, tall, piece.turn);
            let (dx, dy) = (
                place.apply(-0.5, self.middle).0 - piece.x,
                place.apply(-0.5, self.middle).1 - piece.y,
            );
            canvas.fill_outline(
                &piece.outline,
                Affine {
                    dx: piece.x + dx,
                    dy: piece.y + dy,
                    ..place
                },
                color.with_alpha(piece.alpha),
            );
        }
        let caret = self.caret();
        let settled = self.sweep.is_some_and(|sweep| sweep > 1.6);
        let written = self.pen >= 1000.0;
        // 字は，縦の細い短冊に分けて描く．書いた所・カーソルが通った所から，順に起き上がる
        if !settled {
            let from = caret.unwrap_or(0.0);
            if written && caret.is_none() {
                self.title(canvas, &self.before, None, 0.0, INK);
            } else {
                self.strips(
                    canvas,
                    &self.before,
                    from,
                    1100.0,
                    INK,
                    |x| if written { 1.0 } else { (self.pen - x) / 150.0 },
                    |age| 26.0 * (1.0 - age.min(1.0)).powi(2),
                );
            }
        }
        if let Some(caret) = caret {
            if settled {
                self.title(canvas, &self.after, None, 0.0, INK);
            } else {
                self.strips(
                    canvas,
                    &self.after,
                    100.0,
                    caret,
                    INK,
                    |x| (caret - x) / 34.0,
                    |age| {
                        if age > 9.0 {
                            0.0
                        } else {
                            -44.0 * (-age * 0.55).exp() * (age * 0.95).cos()
                        }
                    },
                );
            }
        }
        if self.caret_shown {
            let running = self.sweep.is_some_and(|sweep| sweep < 0.8);
            if running || (self.time * 1.9).fract() < 0.55 {
                canvas.fill_round(
                    crate::layout::Rect::new(caret.unwrap_or(986.0), 334.0, 6.0, 192.0),
                    3.0,
                    CARET,
                );
            }
        }
    }

    fn title(
        &self,
        canvas: &mut dyn Canvas,
        title: &Title,
        clip: Option<(f32, f32)>,
        rise: f32,
        color: Color,
    ) {
        for (outline, left, width) in title {
            if clip.is_none_or(|(from, to)| *left < to && left + width > from) {
                canvas.fill_outline(
                    outline,
                    Affine::placed(
                        *left,
                        TITLE_MIDDLE + self.middle * TITLE_SIZE + rise,
                        TITLE_SIZE,
                    ),
                    color,
                );
            }
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn strips(
        &self,
        canvas: &mut dyn Canvas,
        title: &Title,
        from: f32,
        to: f32,
        color: Color,
        age: impl Fn(f32) -> f32,
        rise: impl Fn(f32) -> f32,
    ) {
        let mut x = from.max(100.0);
        // 落ち着いた所は，まとめて 1 枚で描く
        let mut steady: Option<f32> = None;
        while x < to {
            let width = STRIP.min(to - x);
            let old = age(x);
            let (alpha, lift) = (old.clamp(0.0, 1.0), rise(old));
            if old > 0.0 && alpha >= 1.0 && lift.abs() < 0.3 {
                steady.get_or_insert(x);
            } else {
                if let Some(start) = steady.take() {
                    self.strip(canvas, title, start, x, 0.0, color);
                }
                if old > 0.0 {
                    self.strip(canvas, title, x, x + width, lift, color.with_alpha(alpha));
                }
            }
            x += STRIP;
        }
        if let Some(start) = steady {
            self.strip(canvas, title, start, to, 0.0, color);
        }
    }

    fn strip(
        &self,
        canvas: &mut dyn Canvas,
        title: &Title,
        from: f32,
        to: f32,
        rise: f32,
        color: Color,
    ) {
        canvas.push_clip(crate::layout::Rect::new(from, 200.0, to - from, 460.0));
        self.title(canvas, title, Some((from, to)), rise, color);
        canvas.pop_clip();
    }
}
