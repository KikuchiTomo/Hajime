#![forbid(unsafe_code)]

//! 始まりの場面: 文字の帯が目の前をぼけて通り過ぎ，奥を回って戻り，光を引きながら「はじめる」を書く．
//! カーソルが通ると「始める」になり，字の中に光の面が見えて，その中へ飛び込む

use super::field::Rgb3;
use super::glyph::Faces;
use super::motion::Chance;
use super::soft::{heart, Sheet};
use crate::app::paint::{Affine, Canvas, Outline, Picture, Sprite};
use crate::app::theme::Color;
use crate::layout::Rect;
use std::rc::Rc;

const SONG: &str = "いろはにほへとちりぬるをわかよたれそつねならむうゐのおくやまけふこえてあさきゆめみしゑひもせす";
const LINES: usize = 11;
const LENGTH: usize = 118;
const PITCH: f32 = 17.0;
/// 書き終えるまでの秒
pub const WRITING: f32 = 3.5;
/// 大きい字の大きさと，左の端・上下の真ん中
pub const TITLE_SIZE: f32 = 200.0;
const TITLE_LEFT: f32 = 200.0;
const TITLE_MIDDLE: f32 = 430.0;
const TITLE_SPACING: f32 = -0.055;
/// 字を切り分ける短冊の幅
const STRIP: f32 = 5.0;
/// 見る所から，ぼけない面までの距離と，その真ん中
const FOCAL: f32 = 900.0;
const EYE: (f32, f32) = (600.0, 388.0);
/// 飛び込むのにかかる秒
pub const DIVING: f32 = 1.05;

struct Piece {
    character: char,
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
    blur: f32,
    hue: f32,
    alpha: f32,
}

/// 大きい字の 1 つと左の端
type Title = Vec<(char, Rc<Outline>, f32, f32)>;

/// 帯や字から出る光(真ん中・横と縦の広さ・強さ・色の位置)
#[derive(Debug, Clone, Copy)]
pub struct Glow {
    pub x: f32,
    pub y: f32,
    pub wide: f32,
    pub tall: f32,
    pub strength: f32,
    pub hue: f32,
}

pub struct Ribbon {
    pieces: Vec<Piece>,
    /// 帯の通り道(同じ間隔．横・縦・奥行き)
    path: Vec<(f32, f32, f32)>,
    entrance: f32,
    run: f32,
    twist: f32,
    pub time: f32,
    head: f32,
    pen: f32,
    sweep: Option<f32>,
    dive: Option<f32>,
    pub caret_shown: bool,
    before: Title,
    after: Title,
    middle: f32,
    sheet: Rc<Sheet>,
    /// 飛び込む先(「始」の画の中の，いちばん太い所)と，そこの太さ
    door: (f32, f32, f32),
}

fn title(faces: &Faces, text: &str) -> Title {
    let mut left = TITLE_LEFT;
    text.chars()
        .filter_map(|character| {
            let glyph = faces.heavy.glyph(character)?;
            let width = glyph.advance * TITLE_SIZE;
            let placed = (character, glyph.outline, left, width);
            left += width + TITLE_SIZE * TITLE_SPACING;
            Some(placed)
        })
        .collect()
}

/// ぼける字の一覧(帯の字と，大きい字・終わりの字)
pub fn sheet(faces: &Faces) -> Sheet {
    Sheet::new(&faces.heavy, SONG.chars().chain("はじめる始あA".chars()))
}

fn eased(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// 帯の色．淡い光の色を順に通る
pub fn tint(colors: &[Rgb3; 4], hue: f32, white: f32) -> Rgb3 {
    let at = hue.rem_euclid(3.0);
    let (from, share) = (at as usize, at.fract());
    let order = [1, 2, 3];
    let (a, b) = (colors[order[from % 3]], colors[order[(from + 1) % 3]]);
    std::array::from_fn(|part| {
        let color = a[part] + (b[part] - a[part]) * eased(share);
        color + (1.0 - color) * white
    })
}

fn color([red, green, blue]: Rgb3, alpha: f32) -> Color {
    Color {
        red,
        green,
        blue,
        alpha,
    }
}

impl Ribbon {
    pub fn new(faces: &Faces, sheet: Rc<Sheet>, chance: &mut Chance) -> Self {
        // 帯の通り道．目の前を横切り，右の奥へ回り込んで，左から字を書く行に入る．形は毎回少し変わる
        let mut near = |x: f32, dx: f32, y: f32, dy: f32, z: f32| {
            (chance.around(x, dx), chance.around(y, dy), z)
        };
        let knots = [
            near(-700.0, 0.0, 860.0, 40.0, -520.0),
            near(120.0, 0.0, 620.0, 30.0, -610.0),
            near(480.0, 30.0, 470.0, 25.0, -590.0),
            near(860.0, 30.0, 330.0, 25.0, -400.0),
            near(1230.0, 40.0, 190.0, 25.0, 60.0),
            near(1090.0, 40.0, 40.0, 25.0, 620.0),
            near(480.0, 60.0, 60.0, 25.0, 760.0),
            near(-60.0, 40.0, 300.0, 25.0, 420.0),
            near(-40.0, 20.0, 480.0, 15.0, 90.0),
            (120.0, 440.0, 0.0),
            (330.0, 430.0, 0.0),
            (700.0, 430.0, 0.0),
            (1300.0, 430.0, 0.0),
        ];
        let mut rough: Vec<(f32, f32, f32, f32)> = Vec::new();
        let mut entrance = 0.0;
        for index in 1..knots.len() - 2 {
            for step in 0..40 {
                let t = step as f32 / 40.0;
                let curve = |pick: fn(&(f32, f32, f32)) -> f32| {
                    let [a, b, c, d] =
                        [index - 1, index, index + 1, index + 2].map(|at| pick(&knots[at]));
                    0.5 * (2.0 * b
                        + (c - a) * t
                        + (2.0 * a - 5.0 * b + 4.0 * c - d) * t * t
                        + (3.0 * b - a - 3.0 * c + d) * t * t * t)
                };
                let point = (curve(|k| k.0), curve(|k| k.1), curve(|k| k.2));
                let length = rough.last().map_or(0.0, |last| {
                    let flat = (point.0 - last.0).hypot(point.1 - last.1);
                    last.3 + flat.hypot(point.2 - last.2)
                });
                if entrance == 0.0 && index >= 8 && point.0 > 190.0 {
                    entrance = length;
                }
                rough.push((point.0, point.1, point.2, length));
            }
        }
        // 同じ間隔に並べ直す(6 ピクセルごと)
        let mut path = Vec::new();
        let mut at = 1;
        let total = rough[rough.len() - 1].3;
        let mut distance = 0.0;
        while distance < total {
            while rough[at].3 < distance {
                at += 1;
            }
            let (a, b) = (rough[at - 1], rough[at]);
            let t = (distance - a.3) / (b.3 - a.3).max(1e-3);
            path.push((
                a.0 + (b.0 - a.0) * t,
                a.1 + (b.1 - a.1) * t,
                a.2 + (b.2 - a.2) * t,
            ));
            distance += 6.0;
        }
        let song: Vec<_> = SONG
            .chars()
            .filter_map(|character| Some((character, faces.heavy.glyph(character)?)))
            .collect();
        let mut pieces = Vec::with_capacity(LINES * LENGTH);
        for line in 0..LINES {
            for index in 0..LENGTH {
                let Some((character, glyph)) = song.get((index + line * 17) % song.len().max(1))
                else {
                    continue;
                };
                pieces.push(Piece {
                    character: *character,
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
                    blur: 0.0,
                    hue: index as f32 / 46.0 + line as f32 * 0.05,
                    alpha: 0.0,
                });
            }
        }
        let after = title(faces, "始める");
        let door = faces
            .heavy
            .glyph('始')
            .map(|glyph| heart(&glyph, &faces.heavy))
            .unwrap_or((0.5, -0.4, 0.05));
        let left = after.first().map_or(TITLE_LEFT, |first| first.2);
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
            dive: None,
            caret_shown: false,
            before: title(faces, "はじめる"),
            after,
            middle: faces.heavy.middle(),
            sheet,
            door: (
                left + door.0 * TITLE_SIZE,
                TITLE_MIDDLE + (faces.heavy.middle() + door.1) * TITLE_SIZE,
                door.2 * TITLE_SIZE,
            ),
        }
    }

    /// カーソルを走らせ始める
    pub fn sweep(&mut self) {
        self.sweep = Some(0.0);
    }

    /// 字の中の光へ飛び込み始める
    pub fn dive(&mut self) {
        self.dive = Some(0.0);
        self.caret_shown = false;
    }

    /// 字の中の光が見えている割合
    pub fn lit(&self) -> f32 {
        self.sweep.map_or(0.0, |time| eased((time - 1.0) / 0.6))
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

    /// 飛び込む途中の，見る所の倍率と，画面の中の行き先．少し引いてから，一気に近づく
    fn camera(&self, reach: f32) -> (f32, (f32, f32)) {
        let Some(time) = self.dive else {
            // 字に光が入ってから，ゆっくり近づき始める
            let near = 1.0 + 0.035 * self.lit();
            return (near, (600.0, TITLE_MIDDLE));
        };
        let t = (time / DIVING).min(1.0);
        let pull = -0.09 * (std::f32::consts::PI * (t / 0.34).min(1.0)).sin();
        let rush = ((t - 0.2) / 0.8).max(0.0).powf(2.1);
        let full = (reach / self.door.2.max(1.0) * 1.25).max(2.0);
        ((1.035 + pull) * full.powf(rush), {
            let moved = eased((t - 0.12) / 0.75);
            (
                600.0 + (self.door.0 - 600.0) * moved,
                TITLE_MIDDLE + (self.door.1 - TITLE_MIDDLE) * moved,
            )
        })
    }

    pub fn step(&mut self, seconds: f32) {
        self.time += seconds;
        if let Some(sweep) = &mut self.sweep {
            *sweep += seconds;
        }
        if let Some(dive) = &mut self.dive {
            *dive += seconds;
        }
        let t = (self.time / WRITING).min(1.0);
        self.head = self.run * (t - 0.07 * (2.0 * std::f32::consts::PI * t).sin());
        self.pen = 200.0
            + 800.0
                * ((self.head - self.entrance) / (self.run - self.entrance - 60.0)).clamp(0.0, 1.0);
        if t >= 1.0 {
            self.pieces.clear();
            return;
        }
        let last = self.path.len() - 2;
        for piece in &mut self.pieces {
            let distance = self.head - piece.back;
            let at = distance / 6.0;
            if distance < 0.0 || at >= last as f32 {
                piece.alpha = 0.0;
                continue;
            }
            let (here, next) = (self.path[at as usize], self.path[at as usize + 1]);
            let twist = distance * 0.0017 + self.time * 0.5 + self.twist;
            let near = ((distance - self.entrance + 420.0) / 420.0).clamp(0.0, 1.0);
            let (sin, cos) = twist.sin_cos();
            let across = piece.lane * 122.0 * (1.0 - 0.45 * near);
            let past = distance - self.entrance - piece.landing;
            let landed = eased((past + 260.0) / 260.0);
            // 見る所からの遠さで，大きさと位置を決める
            let see = |(x, y, z): (f32, f32, f32)| {
                let scale = FOCAL / (FOCAL + z).max(160.0);
                (
                    EYE.0 + (x - EYE.0) * scale,
                    EYE.1 + (y - EYE.1) * scale,
                    scale,
                )
            };
            let (from, to) = (see(here), see(next));
            let angle = (to.1 - from.1).atan2(to.0 - from.0);
            let depth = here.2 + across * sin * (1.0 - landed);
            let scale = FOCAL / (FOCAL + depth).max(160.0);
            let side = across * cos * scale;
            piece.depth = -depth;
            piece.twist = cos;
            piece.turn = angle * (1.0 - landed);
            piece.x = from.0 - angle.sin() * side;
            piece.y = (from.1 + angle.cos() * side) * (1.0 - landed)
                + (TITLE_MIDDLE + piece.height) * landed;
            piece.size = 23.0 * scale * (1.0 - 0.4 * landed);
            // 手前は大きくぼけ，奥は少しだけぼける
            let far = if scale > 1.35 {
                (scale - 1.35) * 0.075
            } else {
                (0.8 - scale).max(0.0) * 0.12
            };
            piece.blur = (far * (1.0 - landed)).min(0.14);
            piece.alpha = (0.62 + 0.3 * (piece.lane * -sin))
                * (distance / 160.0).min(1.0)
                * if past > 0.0 {
                    (1.0 - past / 60.0).max(0.0)
                } else {
                    1.0
                };
        }
        self.pieces.sort_by(|a, b| a.depth.total_cmp(&b.depth));
    }

    /// 帯の先・書いている所・カーソルから出る光
    pub fn glows(&self) -> Vec<Glow> {
        let mut glows = Vec::new();
        if self.time < WRITING {
            for step in 0..13 {
                let distance = self.head - step as f32 * 150.0;
                let at = distance / 6.0;
                if distance < 0.0 || at >= self.path.len() as f32 || distance > self.entrance {
                    continue;
                }
                let (x, y, z) = self.path[at as usize];
                let scale = FOCAL / (FOCAL + z).max(160.0);
                glows.push(Glow {
                    x: EYE.0 + (x - EYE.0) * scale,
                    y: EYE.1 + (y - EYE.1) * scale,
                    wide: 210.0 * scale,
                    tall: 150.0 * scale,
                    strength: 0.34 * (1.0 - step as f32 / 13.0).powf(0.7) / scale.max(0.8),
                    hue: distance / 900.0,
                });
            }
        }
        let writing = self.time - WRITING * 0.62;
        if writing > 0.0 && self.pen < 1000.0 {
            glows.push(Glow {
                x: self.pen,
                y: TITLE_MIDDLE,
                wide: 150.0,
                tall: 170.0,
                strength: 0.5 * (writing / 0.3).min(1.0),
                hue: 2.0,
            });
        }
        // 書いた字のうしろに残る光
        let warm = ((self.pen - 200.0) / 800.0).clamp(0.0, 1.0);
        if warm > 0.02 {
            let fade = 1.0 - self.dive.map_or(0.0, |time| eased(time / 0.5));
            glows.push(Glow {
                x: 200.0 + 400.0 * warm,
                y: TITLE_MIDDLE + 20.0,
                wide: 90.0 + 420.0 * warm,
                tall: 190.0,
                strength: (0.2 + 0.3 * self.lit()) * fade,
                hue: 0.6 + self.time * 0.16,
            });
        }
        if let Some((caret, time)) = self.caret().zip(self.sweep) {
            let light = (time / 0.12).min(1.0) * (1.0 - eased((time - 0.7) / 0.6));
            glows.push(Glow {
                x: caret - 40.0,
                y: TITLE_MIDDLE,
                wide: 130.0,
                tall: 320.0,
                strength: 0.75 * light,
                hue: 2.0,
            });
        }
        glows
    }

    /// light は，字の中に見える光の面(絵と，画面の中の範囲)．reach は，画面のいちばん遠い角までの長さ
    pub fn paint(
        &self,
        canvas: &mut dyn Canvas,
        colors: &[Rgb3; 4],
        light: Option<(&Picture, Rect)>,
        reach: f32,
    ) {
        const INK: Color = Color::token(tokens::onboarding_sky::WHITE, 1.0);
        const CARET: Color = Color::token(tokens::onboarding_sky::RIBBON_CARET, 1.0);
        self.paint_pieces(canvas, colors);
        let (scale, focus) = self.camera(reach);
        let view = |x: f32, y: f32| {
            (
                600.0 + (x - focus.0) * scale,
                TITLE_MIDDLE + (y - focus.1) * scale,
            )
        };
        let caret = self.caret();
        let settled = self.sweep.is_some_and(|sweep| sweep > 1.05);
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
            let lit = self.lit();
            if lit > 0.0 {
                // 字のまわりにもれる光
                let mut bloom = Vec::new();
                for (character, _, left, width) in &self.after {
                    let (x, y) = view(left + width / 2.0, TITLE_MIDDLE);
                    let size = TITLE_SIZE * scale;
                    let fade = 1.0 - eased((scale - 1.6) / 3.0);
                    for (blur, strength) in [(0.07, 0.5), (0.2, 0.55)] {
                        self.sheet.put(
                            &mut bloom,
                            *character,
                            x,
                            y,
                            (size, size),
                            0.0,
                            blur,
                            color(
                                tint(colors, 1.6 + left * 0.0014, 0.25),
                                strength * lit * fade,
                            ),
                        );
                    }
                }
                canvas.draw_sprites(&self.sheet.sprites, &bloom);
            }
            if settled || self.dive.is_some() || lit >= 1.0 {
                self.window(canvas, light, view, scale, lit, INK);
            } else {
                self.strips(
                    canvas,
                    &self.after,
                    100.0,
                    caret,
                    INK,
                    // カーソルが右の端で止まったあとも，字の起き上がりは進める
                    |x| {
                        (caret
                            + self
                                .sweep
                                .map_or(0.0, |time| (time - 0.8).max(0.0) * 1300.0)
                            - x)
                            / 34.0
                    },
                    |age| {
                        if age > 9.0 {
                            0.0
                        } else {
                            -44.0 * (-age * 0.55).exp() * (age * 0.95).cos()
                        }
                    },
                );
                if lit > 0.0 {
                    self.window(canvas, light, view, scale, lit, INK);
                }
            }
        }
        if self.caret_shown {
            let running = self.sweep.is_some_and(|sweep| sweep < 0.8);
            let after = self
                .sweep
                .map_or(1.0, |sweep| 1.0 - eased((sweep - 0.8) / 0.4));
            if running || (self.time * 1.9).fract() < 0.55 {
                canvas.fill_round(
                    Rect::new(caret.unwrap_or(986.0), 334.0, 6.0, 192.0),
                    3.0,
                    CARET.with_alpha(after),
                );
            }
        }
    }

    /// 帯の字．ぼけたものは，ぼかした絵で置く
    fn paint_pieces(&self, canvas: &mut dyn Canvas, colors: &[Rgb3; 4]) {
        let mut soft = Vec::new();
        for piece in &self.pieces {
            if piece.alpha < 0.01 {
                continue;
            }
            let (white, dim) = if piece.twist < 0.0 {
                (0.12, 0.75)
            } else {
                (0.62, 1.0)
            };
            let tone = tint(colors, piece.hue + self.time * 0.5, white);
            let tall = piece.size * (0.18 + 0.82 * piece.twist.abs());
            if piece.blur > 0.02 {
                let spread = 1.0 / (1.0 + piece.blur * 1.5);
                self.sheet.put(
                    &mut soft,
                    piece.character,
                    piece.x,
                    piece.y,
                    (piece.size, tall),
                    piece.turn,
                    piece.blur,
                    color(tone, piece.alpha * dim * spread),
                );
                continue;
            }
            // 手前の字の順を守るため，ここまでのぼけた字を先に描く
            if !soft.is_empty() {
                canvas.draw_sprites(&self.sheet.sprites, &soft);
                soft.clear();
            }
            // 字の真ん中を中心に回す
            let place = Affine::turned(piece.x, piece.y, piece.size, tall, piece.turn);
            let (dx, dy) = place.apply(-0.5, self.middle);
            canvas.fill_outline(
                &piece.outline,
                Affine { dx, dy, ..place },
                color(tone, piece.alpha * dim),
            );
        }
        if !soft.is_empty() {
            let soft: &[Sprite] = &soft;
            canvas.draw_sprites(&self.sheet.sprites, soft);
        }
    }

    /// 「始める」を，光の面の見える窓として描く．lit までは白い字を重ねる
    fn window(
        &self,
        canvas: &mut dyn Canvas,
        light: Option<(&Picture, Rect)>,
        view: impl Fn(f32, f32) -> (f32, f32),
        scale: f32,
        lit: f32,
        ink: Color,
    ) {
        for (_, outline, left, _) in &self.after {
            let (x, y) = view(*left, TITLE_MIDDLE + self.middle * TITLE_SIZE);
            let place = Affine::placed(x, y, TITLE_SIZE * scale);
            if let Some((picture, area)) = light {
                canvas.fill_outline_picture(outline, place, picture, area);
            }
            if lit < 1.0 {
                canvas.fill_outline(outline, place, ink.with_alpha(1.0 - lit));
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
        for (_, outline, left, width) in title {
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
        canvas.push_clip(Rect::new(from, 200.0, to - from, 460.0));
        self.title(canvas, title, Some((from, to)), rise, color);
        canvas.pop_clip();
    }
}
