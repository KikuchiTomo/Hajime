#![forbid(unsafe_code)]

//! 機能の紹介で，製品に部品の無いことを見せる絵(変換モード・手書き・ゲーム・入力した文字の扱い・同期・電卓)．
//! 光の面の上に，大きい字と，透ける白い面だけで描く．座標は窓の左上を (0, 0) とする 900 × 600．
//! 動きは，コマを見せ始めてからの時間(ミリ秒)だけで決まる．core の StageArt と同じ式と数で動く

use super::glyph::Faces;
use super::soft_shadow;
use crate::app::paint::{Canvas, Picture};
use crate::app::theme::Color;
use crate::app::wizard::scene::Text;
use crate::layout::Rect;
use tokens::onboarding_sky as sky;

const WHITE: Color = Color::token(sky::WHITE, 1.0);
const INK: Color = Color::token(sky::INK, 1.0);
const PAPER: Color = Color::token(sky::PAPER, 1.0);

/// 描くものと，その文
#[derive(Debug, Clone, PartialEq)]
pub enum Art {
    /// 打った文と，1 番目の語の候補．step は 0 読み，1 調べているところ，2 選んだところ
    Mode {
        line: String,
        /// 打ち終えた読み(字の大きさを，途中で変えないために測る)
        reading: String,
        words: Vec<String>,
        chosen: usize,
        step: usize,
    },
    /// 「田」を drawn 画目まで書く．最後の画のあとに candidate を出す
    Handwriting {
        drawn: usize,
        candidate: String,
    },
    /// 文字キーで動かしているか，チャットに打っているか，送ったところ
    Game {
        pressed: bool,
        japanese: bool,
        chat: String,
        sent: String,
    },
    /// パソコンの中に残るもの
    Privacy {
        device: String,
        kept: Vec<String>,
    },
    /// 共有フォルダを通して，2 台を同じにする
    Sync {
        device: String,
        other: String,
        folder: String,
        items: Vec<String>,
        synced: bool,
    },
    Calculator {
        title: String,
    },
}

/// 0 から 1 までを，出だしと終わりをゆるめて進める
fn eased(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// 行き過ぎてから戻る
fn springy(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    1.0 - (-6.0 * t).exp() * (t * 9.0).cos() * (1.0 - t)
}

fn center(rect: Rect) -> (f32, f32) {
    (rect.x + rect.width / 2.0, rect.y + rect.height / 2.0)
}

fn around(middle: (f32, f32), width: f32, height: f32) -> Rect {
    Rect::new(
        middle.0 - width / 2.0,
        middle.1 - height / 2.0,
        width,
        height,
    )
}

fn heavy(faces: &Faces, size: f32) -> Text<'_> {
    Text {
        face: &faces.heavy,
        size,
        spacing: -0.03,
    }
}

fn bold(faces: &Faces, size: f32) -> Text<'_> {
    Text {
        face: &faces.bold,
        size,
        spacing: 0.0,
    }
}

/// 折れ線で囲んだ中を 1 色で塗る
fn fill_shape(canvas: &mut dyn Canvas, outline: &[(f32, f32)], color: Color) {
    let mut picture = Picture::default();
    picture.resize(1, 1);
    picture.set(0, 0, [color.red, color.green, color.blue], color.alpha);
    let (mut low, mut high) = (outline[0], outline[0]);
    for point in outline {
        low = (low.0.min(point.0), low.1.min(point.1));
        high = (high.0.max(point.0), high.1.max(point.1));
    }
    let area = Rect::new(low.0, low.1, high.0 - low.0, high.1 - low.1);
    canvas.fill_picture(&picture, area, Some(outline));
}

/// 透ける白い面
fn glass(canvas: &mut dyn Canvas, rect: Rect, corner: f32, strength: f32) {
    canvas.fill_round(rect, corner, WHITE.with_alpha(strength));
    let edge = WHITE.with_alpha((strength * 1.6).min(1.0));
    canvas.stroke_round(rect, corner, 1.2, edge);
}

/// 札．on は，選んだ見え方(白い地に濃い字)の割合
fn pill(canvas: &mut dyn Canvas, text: &Text, label: &str, rect: Rect, on: f32, alpha: f32) {
    let corner = rect.height / 2.0;
    if on > 0.0 {
        soft_shadow(canvas, rect, corner, 16.0, 6.0, 0.24 * on * alpha);
    }
    canvas.fill_round(rect, corner, WHITE.with_alpha((0.18 + 0.82 * on) * alpha));
    let (x, y) = center(rect);
    text.centered(canvas, label, x, y, WHITE.mix(INK, on).with_alpha(alpha));
}

/// room に art を描く．elapsed はコマを見せ始めてからのミリ秒，now はページを開いてからのミリ秒
pub fn paint(
    canvas: &mut dyn Canvas,
    faces: &Faces,
    art: &Art,
    room: Rect,
    elapsed: f32,
    now: f32,
) {
    match art {
        Art::Mode {
            line,
            reading,
            words,
            chosen,
            step,
        } => {
            let lines = (line.as_str(), reading.as_str());
            paint_mode(canvas, faces, room, lines, words, (*chosen, *step), elapsed)
        }
        Art::Handwriting { drawn, candidate } => {
            paint_handwriting(canvas, faces, room, *drawn, candidate, elapsed)
        }
        Art::Game {
            pressed,
            japanese,
            chat,
            sent,
        } => paint_game(
            canvas,
            faces,
            room,
            (*pressed, *japanese),
            chat,
            sent,
            elapsed,
        ),
        Art::Privacy { device, kept } => paint_privacy(canvas, faces, room, device, kept, now),
        Art::Sync {
            device,
            other,
            folder,
            items,
            synced,
        } => {
            let names = [device.as_str(), other.as_str(), folder.as_str()];
            paint_sync(canvas, faces, room, names, items, synced.then_some(elapsed))
        }
        Art::Calculator { title } => paint_calculator(canvas, faces, room, title, elapsed),
    }
}

/// 打った文の下に，同じ読みの語を並べる．光が端から通り，文に合う 1 つが残る
fn paint_mode(
    canvas: &mut dyn Canvas,
    faces: &Faces,
    room: Rect,
    (line, reading): (&str, &str),
    words: &[String],
    (chosen, step): (usize, usize),
    elapsed: f32,
) {
    let unit = heavy(faces, 1.0);
    let size = ((room.width - 16.0) / unit.width(reading).max(0.1)).min(60.0);
    let text = heavy(faces, size);
    let middle = room.y + 156.0;
    let lift = if step == 2 {
        (1.0 - eased(elapsed / 320.0)) * size * 0.16
    } else {
        0.0
    };
    text.paint(canvas, line, room.x + 8.0, middle + lift, WHITE);
    let label = heavy(faces, 30.0);
    let (width, height, gap) = (112.0, 62.0, 12.0);
    let whole = width * words.len() as f32 + gap * words.len().saturating_sub(1) as f32;
    let left = room.x + (room.width - whole) / 2.0;
    for (index, word) in words.iter().enumerate() {
        // 調べているあいだは，明るい所が左から右へくり返し通る
        let sweep = if step == 1 {
            let at = (elapsed / 520.0).fract() * (words.len() as f32 + 1.0) - 0.5;
            (-((index as f32 - at) / 0.55).powi(2)).exp() * 0.6
        } else {
            0.0
        };
        let settled = if step == 2 {
            eased(elapsed / 360.0)
        } else {
            0.0
        };
        let (on, alpha) = if index == chosen {
            (sweep.max(settled), 1.0)
        } else {
            (sweep, 1.0 - 0.55 * settled)
        };
        let grown = if index == chosen && step == 2 {
            1.0 + 0.1 * springy(elapsed / 620.0)
        } else {
            1.0
        };
        let x = left + index as f32 * (width + gap) + width / 2.0;
        let rect = around((x, room.y + 262.0), width * grown, height * grown);
        pill(canvas, &label, word, rect, on, alpha);
    }
}

/// 「田」の筆跡(欄の幅を 1 とした位置と，太さの倍率)
const STROKES: [&[(f32, f32, f32)]; 5] = [
    &[
        (0.262, 0.262, 0.75),
        (0.256, 0.36, 1.05),
        (0.268, 0.50, 1.0),
        (0.279, 0.64, 0.95),
        (0.292, 0.762, 1.12),
    ],
    &[
        (0.258, 0.272, 0.8),
        (0.38, 0.252, 0.92),
        (0.53, 0.236, 0.9),
        (0.668, 0.226, 1.0),
        (0.727, 0.232, 1.22),
        (0.738, 0.262, 1.15),
        (0.732, 0.38, 1.0),
        (0.722, 0.53, 0.95),
        (0.712, 0.66, 0.95),
        (0.702, 0.772, 1.1),
    ],
    &[
        (0.492, 0.248, 0.8),
        (0.497, 0.36, 1.0),
        (0.494, 0.52, 0.95),
        (0.497, 0.64, 0.9),
        (0.495, 0.735, 0.72),
    ],
    &[
        (0.284, 0.508, 0.8),
        (0.40, 0.494, 0.95),
        (0.54, 0.486, 0.92),
        (0.64, 0.484, 0.85),
        (0.700, 0.488, 0.7),
    ],
    &[
        (0.290, 0.742, 0.85),
        (0.41, 0.735, 1.0),
        (0.55, 0.728, 0.95),
        (0.65, 0.727, 1.0),
        (0.716, 0.733, 1.12),
    ],
];
/// 1 画ずつの，書く時間(ミリ秒)．残りの時間は，ペンを上げて次へ移る
const STROKE_TIMES: [f32; 5] = [300.0, 520.0, 280.0, 260.0, 300.0];
/// 太さの基準(欄の幅に対する割合)
const STROKE_WIDTH: f32 = 0.034;
/// 書き終えてから，候補を出すまで(ミリ秒)
const RECOGNIZED: f32 = 560.0;

/// 筆跡を，なめらかな曲線の上の細かい点にする
fn trace(stroke: &[(f32, f32, f32)]) -> Vec<(f32, f32, f32)> {
    const PARTS: usize = 14;
    let point = |index: isize| stroke[index.clamp(0, stroke.len() as isize - 1) as usize];
    let mut points = Vec::with_capacity(stroke.len() * PARTS);
    for index in 0..stroke.len() as isize - 1 {
        let [a, b, c, d] = [index - 1, index, index + 1, index + 2].map(point);
        for step in 0..PARTS {
            let t = step as f32 / PARTS as f32;
            let curve = |a: f32, b: f32, c: f32, d: f32| {
                0.5 * (2.0 * b
                    + (c - a) * t
                    + (2.0 * a - 5.0 * b + 4.0 * c - d) * t * t
                    + (3.0 * b - a - 3.0 * c + d) * t * t * t)
            };
            points.push((
                curve(a.0, b.0, c.0, d.0),
                curve(a.1, b.1, c.1, d.1),
                b.2 + (c.2 - b.2) * t,
            ));
        }
    }
    points.push(point(stroke.len() as isize - 1));
    points
}

/// 手書きの欄に，人の筆の運びで「田」を書く．書き終えて一拍おいてから候補が出る
fn paint_handwriting(
    canvas: &mut dyn Canvas,
    faces: &Faces,
    room: Rect,
    drawn: usize,
    candidate: &str,
    elapsed: f32,
) {
    let side = room.height.min(340.0);
    let shown = if drawn >= STROKES.len() {
        springy((elapsed - RECOGNIZED) / 520.0)
    } else {
        0.0
    };
    // 候補が出ると，欄が左へ寄って場所を空ける
    let moved = if drawn >= STROKES.len() {
        eased((elapsed - RECOGNIZED + 80.0) / 420.0)
    } else {
        0.0
    };
    let middle = center(room);
    let field = around((middle.0 - 110.0 * moved, middle.1), side, side);
    glass(canvas, field, 30.0, 0.13);
    let guide = WHITE.with_alpha(0.2);
    for step in 0..14 {
        let at = 22.0 + step as f32 * (side - 44.0) / 14.0;
        let length = (side - 44.0) / 28.0;
        let (x, y) = center(field);
        canvas.fill_rect(Rect::new(field.x + at, y - 0.6, length, 1.2), guide);
        canvas.fill_rect(Rect::new(x - 0.6, field.y + at, 1.2, length), guide);
    }
    for (index, stroke) in STROKES.iter().take(drawn).enumerate() {
        let points = trace(stroke);
        // 出だしと終わりをゆっくりにする
        let share = if index + 1 == drawn {
            let t = (elapsed / STROKE_TIMES[index]).clamp(0.0, 1.0);
            0.75 * t * t * (3.0 - 2.0 * t) + 0.25 * t
        } else {
            1.0
        };
        let count = ((points.len() - 1) as f32 * share).round() as usize + 1;
        for (x, y, width) in points.iter().take(count) {
            let radius = side * STROKE_WIDTH * width / 2.0;
            let spot = around(
                (field.x + side * x, field.y + side * y),
                radius * 2.0,
                radius * 2.0,
            );
            canvas.fill_round(spot, radius, WHITE);
        }
    }
    if shown > 0.0 {
        let place = around((middle.0 + 190.0, middle.1), 132.0 * shown, 132.0 * shown);
        soft_shadow(canvas, place, 30.0 * shown, 24.0, 10.0, 0.26);
        canvas.fill_round(place, 30.0 * shown, PAPER);
        let (x, y) = center(place);
        heavy(faces, 84.0 * shown).centered(canvas, candidate, x, y, INK);
    }
}

/// 押すキーと入力モードを主役にする．W で動かし，チャットは日本語で打ち，送ると英数に戻る
fn paint_game(
    canvas: &mut dyn Canvas,
    faces: &Faces,
    room: Rect,
    (pressed, japanese): (bool, bool),
    chat: &str,
    sent: &str,
    elapsed: f32,
) {
    // 入力モード．切り替わったコマでは，縦の軸で半回転する
    let turns = !chat.is_empty() || !sent.is_empty();
    let turn = if turns {
        (elapsed / 300.0).clamp(0.0, 1.0)
    } else {
        1.0
    };
    let before = turn < 0.5;
    let wide = (1.0 - 2.0 * turn).abs().max(0.06);
    let shows_japanese = japanese != before;
    let badge = around((room.x + 66.0, room.y + 116.0), 116.0 * wide, 116.0);
    let lit = if shows_japanese { 1.0 } else { 0.0 };
    soft_shadow(canvas, badge, 28.0 * wide, 22.0, 8.0, 0.2);
    let corner = 28.0_f32.min(badge.width / 2.0);
    canvas.fill_round(badge, corner, WHITE.with_alpha(0.2 + 0.8 * lit));
    let (x, y) = center(badge);
    if wide > 0.3 {
        let mark = if shows_japanese { "あ" } else { "A" };
        heavy(faces, 64.0 * wide).centered(canvas, mark, x, y, WHITE.mix(INK, lit));
    }
    // 移動のキー．日本語を打っているあいだは控えめにする
    let playing = chat.is_empty();
    let (cell, gap) = (68.0, 8.0);
    let origin = (room.max_x() - cell * 3.0 - gap * 2.0 - 20.0, room.y + 46.0);
    for (key, column, row) in [
        ("W", 1.0, 0.0),
        ("A", 0.0, 1.0),
        ("S", 1.0, 1.0),
        ("D", 2.0, 1.0),
    ] {
        let down = if key == "W" && pressed {
            1.0 - eased((elapsed - 180.0) / 220.0)
        } else {
            0.0
        };
        let place = Rect::new(
            origin.0 + column * (cell + gap),
            origin.1 + row * (cell + gap) + 4.0 * down,
            cell,
            cell,
        );
        let alpha = if playing { 0.2 } else { 0.08 };
        canvas.fill_round(place, 18.0, WHITE.with_alpha(alpha + (1.0 - alpha) * down));
        let (x, y) = center(place);
        let ink = WHITE.mix(INK, down);
        let ink = ink.with_alpha(if playing { 1.0 } else { 0.45 });
        heavy(faces, 30.0).centered(canvas, key, x, y, ink);
    }
    // 走っている速さを，下を流れる線で見せる
    for index in 0..7 {
        let step = index as f32;
        let speed = if pressed {
            1.0 - eased((elapsed - 200.0) / 500.0)
        } else {
            0.0
        };
        let period = room.width + 80.0;
        let x = (step * 137.0 - elapsed * (0.5 + step * 0.04)).rem_euclid(period) - 80.0;
        let clipped = Rect::new(
            room.x + x.max(0.0),
            room.y + 246.0 + (step * 5.0) % 21.0 * 1.6,
            (64.0 + step * 6.0 + x.min(0.0)).clamp(0.0, (room.width - x.max(0.0)).max(0.0)),
            3.0,
        );
        if speed > 0.0 && clipped.width > 1.0 {
            canvas.fill_round(clipped, 1.5, WHITE.with_alpha(0.5 * speed));
        }
    }
    let line = heavy(faces, 46.0);
    let middle = room.y + 330.0;
    if !chat.is_empty() {
        // 1 字ずつ打つ
        let count = chat.chars().count();
        let typed = (((elapsed - 300.0) / 130.0).max(0.0) as usize).min(count);
        let part: String = chat.chars().take(typed).collect();
        line.paint(canvas, &part, room.x + 8.0, middle, WHITE);
        let end = if part.is_empty() {
            room.x + 8.0
        } else {
            room.x + 12.0 + line.width(&part)
        };
        let caret = Color::token(sky::CARET, 1.0);
        canvas.fill_round(Rect::new(end, middle - 25.0, 4.0, 50.0), 2.0, caret);
    }
    if !sent.is_empty() {
        // 吹き出しになって，上へ飛ぶ
        let t = springy(elapsed / 640.0);
        let width = line.width(sent) + 52.0;
        let rise = 26.0 * (1.0 - t);
        let place = Rect::new(room.x, middle - 41.0 + rise, width, 82.0);
        soft_shadow(canvas, place, 30.0, 20.0, 8.0, 0.24 * t.min(1.0));
        canvas.fill_round(place, 30.0, PAPER.with_alpha(t.clamp(0.0, 1.0)));
        let tail = around((place.x + 26.0, place.max_y() + 1.0), 20.0, 20.0);
        canvas.fill_round(tail, 10.0, PAPER.with_alpha(t.clamp(0.0, 1.0)));
        line.paint(canvas, sent, place.x + 26.0, middle + rise, INK);
    }
}

/// 端に触れた所がふくらむ，丸い角の輪郭
fn bulged(rect: Rect, corner: f32, touches: &[(f32, f32, f32)]) -> Vec<(f32, f32)> {
    let middle = center(rect);
    let mut points = Vec::new();
    let mut side = |from: (f32, f32), to: (f32, f32), count: usize| {
        for step in 0..count {
            let t = step as f32 / count as f32;
            points.push((from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t));
        }
    };
    let (left, top, right, bottom) = (rect.x, rect.y, rect.max_x(), rect.max_y());
    side((left + corner, top), (right - corner, top), 40);
    side((right, top + corner), (right, bottom - corner), 26);
    side((right - corner, bottom), (left + corner, bottom), 40);
    side((left, bottom - corner), (left, top + corner), 26);
    // 角は，隣り合う辺の端をなめらかにつなぐ
    let mut smooth = Vec::with_capacity(points.len() + 40);
    for (index, point) in points.iter().enumerate() {
        smooth.push(*point);
        let next = points[(index + 1) % points.len()];
        if (next.0 - point.0).abs() > 1.0 && (next.1 - point.1).abs() > 1.0 {
            let vertical = (point.0 - left).abs() < 0.5 || (point.0 - right).abs() < 0.5;
            let bend = if vertical {
                (point.0, next.1)
            } else {
                (next.0, point.1)
            };
            for step in 1..9 {
                let t = step as f32 / 9.0;
                let u = 1.0 - t;
                smooth.push((
                    u * u * point.0 + 2.0 * u * t * bend.0 + t * t * next.0,
                    u * u * point.1 + 2.0 * u * t * bend.1 + t * t * next.1,
                ));
            }
        }
    }
    for point in &mut smooth {
        let (dx, dy) = (point.0 - middle.0, point.1 - middle.1);
        let length = dx.hypot(dy).max(1.0);
        let push: f32 = touches
            .iter()
            .map(|(x, y, strength)| {
                let near = (point.0 - x).hypot(point.1 - y) / 74.0;
                strength * (-near * near).exp()
            })
            .sum();
        point.0 += dx / length * push * 18.0;
        point.1 += dy / length * push * 18.0;
    }
    smooth
}

/// パソコンの輪の中で，入力した文字が動き回る．端に触れると押し返され，外へは出ない
fn paint_privacy(
    canvas: &mut dyn Canvas,
    faces: &Faces,
    room: Rect,
    device: &str,
    kept: &[String],
    now: f32,
) {
    let ring = around((center(room).0, center(room).1 + 6.0), 600.0, 300.0);
    let label = heavy(faces, 30.0);
    let height = 62.0;
    let mut touches = Vec::new();
    let mut places = Vec::new();
    for (index, word) in kept.iter().enumerate() {
        let width = label.width(word) + 48.0;
        // 端まで進み，ゆっくり止まって，押し返される
        let period = 5200.0 + index as f32 * 900.0;
        let phase = ((now + index as f32 * 2100.0) / period).fract() * 2.0;
        let swing = (phase * std::f32::consts::PI).cos();
        let limit = (ring.width - width) / 2.0 - 8.0;
        let lane = (ring.height - height) / 2.0 - 30.0;
        let y = center(ring).1
            + if index % 2 == 0 { -1.0 } else { 1.0 } * lane * 0.62
            + (now / 1300.0 + index as f32 * 2.0).sin() * 7.0;
        let x = center(ring).0 + swing * limit;
        let near = ((swing.abs() - 0.93) / 0.07).clamp(0.0, 1.0);
        let edge = if swing > 0.0 { ring.max_x() } else { ring.x };
        touches.push((edge, y, near));
        places.push((around((x, y), width, height), word));
    }
    let outline = bulged(ring, 64.0, &touches);
    fill_shape(canvas, &outline, WHITE.with_alpha(0.12));
    let mut closed = outline;
    closed.push(closed[0]);
    canvas.stroke_line(&closed, 9.0, WHITE.with_alpha(0.16));
    canvas.stroke_line(&closed, 3.0, WHITE.with_alpha(0.92));
    for (place, word) in places {
        pill(canvas, &label, word, place, 1.0, 1.0);
    }
    let name = bold(faces, 17.0);
    let middle = (center(ring).0, ring.y - 24.0);
    name.centered(canvas, device, middle.0, middle.1, WHITE);
}

/// 左のパソコンの設定が，真ん中の共有フォルダを通って，右のパソコンへ同じ順に届く
fn paint_sync(
    canvas: &mut dyn Canvas,
    faces: &Faces,
    room: Rect,
    [device, other, folder]: [&str; 3],
    items: &[String],
    synced: Option<f32>,
) {
    let (width, height) = (256.0, 270.0);
    let top = room.y + (room.height - height) / 2.0 + 16.0;
    let left = Rect::new(room.x + 6.0, top, width, height);
    let right = Rect::new(room.max_x() - width - 6.0, top, width, height);
    let name = bold(faces, 17.0);
    for (panel, title) in [(left, device), (right, other)] {
        glass(canvas, panel, 28.0, 0.13);
        name.centered(canvas, title, center(panel).0, panel.y - 22.0, WHITE);
    }
    let label = heavy(faces, 22.0);
    let row = |panel: Rect, index: usize| {
        Rect::new(
            panel.x + 22.0,
            panel.y + 27.0 + index as f32 * 76.0,
            panel.width - 44.0,
            60.0,
        )
    };
    let hub = around((center(room).0, center(left).1), 132.0, 88.0);
    // 通るたびに，フォルダが光る
    let travel = |index: usize| {
        synced.map_or(0.0, |elapsed| {
            ((elapsed - 160.0 - index as f32 * 230.0) / 820.0).clamp(0.0, 1.0)
        })
    };
    let pulse = (0..items.len())
        .map(|index| (-((travel(index) - 0.5) / 0.16).powi(2)).exp())
        .fold(0.0, f32::max)
        * if synced.is_some() { 1.0 } else { 0.0 };
    let tab = Rect::new(hub.x + 10.0, hub.y - 12.0, 54.0, 26.0);
    canvas.fill_round(tab, 9.0, WHITE.with_alpha(0.2 + 0.5 * pulse));
    canvas.fill_round(hub, 18.0, WHITE.with_alpha(0.26 + 0.64 * pulse));
    name.centered(
        canvas,
        folder,
        center(hub).0,
        center(hub).1,
        WHITE.mix(INK, pulse),
    );
    for (index, item) in items.iter().enumerate() {
        pill(canvas, &label, item, row(left, index), 1.0, 1.0);
        let goal = row(right, index);
        let t = travel(index);
        canvas.stroke_round(
            goal,
            30.0,
            1.4,
            WHITE.with_alpha(0.34 * (1.0 - eased(t * 1.4))),
        );
        if t <= 0.0 {
            continue;
        }
        // 左から真ん中へ縮みながら入り，右へ出て元の大きさに戻る
        let along = eased(t);
        let (from, middle, to) = (center(row(left, index)), center(hub), center(goal));
        let u = 1.0 - along;
        let at = (
            u * u * from.0 + 2.0 * u * along * middle.0 + along * along * to.0,
            u * u * from.1
                + 2.0 * u * along * (2.0 * middle.1 - (from.1 + to.1) / 2.0)
                + along * along * to.1,
        );
        let size = 1.0 - 0.46 * (along * std::f32::consts::PI).sin();
        let place = around(at, goal.width * size, goal.height * size);
        pill(canvas, &heavy(faces, 22.0 * size), item, place, 1.0, 1.0);
    }
}

/// コマンドで開いた電卓
fn paint_calculator(canvas: &mut dyn Canvas, faces: &Faces, room: Rect, title: &str, elapsed: f32) {
    let shown = springy(elapsed / 560.0);
    let (width, height) = (292.0, 392.0);
    let middle = center(room);
    let window = around(
        (middle.0, middle.1 + 30.0 * (1.0 - shown)),
        width * (0.9 + 0.1 * shown),
        height * (0.9 + 0.1 * shown),
    );
    soft_shadow(canvas, window, 28.0, 30.0, 16.0, 0.34);
    canvas.fill_round(window, 28.0, PAPER);
    let quiet = Color::token(sky::QUIET_INK, 1.0);
    bold(faces, 13.0).centered(canvas, title, middle.0, window.y + 24.0, quiet);
    let number = heavy(faces, 58.0);
    let right = window.max_x() - 26.0;
    number.paint(canvas, "0", right - number.width("0"), window.y + 82.0, INK);
    let key = heavy(faces, 22.0);
    let (cell, gap) = (56.0, 10.0);
    let left = window.x + (window.width - cell * 4.0 - gap * 3.0) / 2.0;
    for (index, label) in "789÷456×123-0.=+".chars().enumerate() {
        let (column, row) = ((index % 4) as f32, (index / 4) as f32);
        let place = Rect::new(
            left + column * (cell + gap),
            window.y + 124.0 + row * (cell + gap),
            cell,
            cell,
        );
        let operator = index % 4 == 3;
        let (fill, ink) = if operator {
            (INK, WHITE)
        } else {
            (INK.with_alpha(0.07), INK)
        };
        canvas.fill_round(place, cell / 2.0, fill);
        let (x, y) = center(place);
        key.centered(canvas, label.encode_utf8(&mut [0; 4]), x, y, ink);
    }
}
