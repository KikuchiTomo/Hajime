#![forbid(unsafe_code)]

//! ぼかした字．字の輪郭を小さい絵にしてぼかし，段ごとに 1 枚の絵に並べておく．
//! ぼけた字は細かい所が見えないので，小さい絵を引き伸ばしても粗く見えない

use super::glyph::{Face, Glyph};
use crate::app::paint::{Affine, Outline, Picture, Segment, Sprite, SpriteSheet};
use crate::app::theme::Color;

/// ぼかす段(字の大きさを 1 とした標準偏差)
const LEVELS: [f32; 5] = [0.03, 0.07, 0.13, 0.22, 0.34];
/// 1 字を入れるます目の 1 辺(ピクセル)と，それに入る広さ(字の大きさの倍率)
const CELL: usize = 64;
const REACH: f32 = 2.4;
/// これより薄いものは，見えないので描かない
pub const FAINTEST: f32 = 0.004;

/// 直線だけにした輪郭(閉じた線の集まり)
type Lines = Vec<Vec<(f32, f32)>>;

/// 輪郭を直線だけにする
fn flatten(outline: &Outline) -> Lines {
    let mut lines: Lines = Vec::new();
    for segment in outline.segments() {
        match *segment {
            Segment::Move(x, y) => lines.push(vec![(x, y)]),
            Segment::Line(x, y) => {
                if let Some(line) = lines.last_mut() {
                    line.push((x, y));
                }
            }
            Segment::Curve(cx, cy, x, y) => {
                if let Some(line) = lines.last_mut() {
                    let from = *line.last().unwrap_or(&(x, y));
                    for step in 1..=6 {
                        let t = step as f32 / 6.0;
                        let v = 1.0 - t;
                        line.push((
                            v * v * from.0 + 2.0 * v * t * cx + t * t * x,
                            v * v * from.1 + 2.0 * v * t * cy + t * t * y,
                        ));
                    }
                }
            }
            Segment::Close => {}
        }
    }
    lines
}

/// 輪郭の辺(終わりの点は，始めの点につなぐ)
fn edges(lines: &Lines) -> impl Iterator<Item = ((f32, f32), (f32, f32))> + '_ {
    lines.iter().flat_map(|line| {
        (0..line.len()).map(move |index| (line[index], line[(index + 1) % line.len()]))
    })
}

/// 横の線 y が輪郭を横切る所と，その向き
fn crossings(lines: &Lines, y: f32) -> impl Iterator<Item = (f32, i32)> + '_ {
    edges(lines)
        .filter(move |(a, b)| (a.1 <= y) != (b.1 <= y))
        .map(move |(a, b)| {
            let at = a.0 + (y - a.1) / (b.1 - a.1) * (b.0 - a.0);
            (at, if b.1 > a.1 { 1 } else { -1 })
        })
}

/// (x, y) が輪郭の内側か
fn inside(lines: &Lines, x: f32, y: f32) -> bool {
    let winding: i32 = crossings(lines, y)
        .filter(|(at, _)| *at > x)
        .map(|(_, turn)| turn)
        .sum();
    winding != 0
}

/// 字の画の中で，縁からいちばん遠い所(字の大きさを 1 とした位置と，縁までの距離)
pub fn heart(glyph: &Glyph, face: &Face) -> (f32, f32, f32) {
    const GRID: usize = 90;
    let lines = flatten(&glyph.outline);
    let place = |column: usize, row: usize| {
        (
            glyph.advance * (column as f32 + 0.5) / GRID as f32,
            -face.middle() - 0.6 + 1.2 * (row as f32 + 0.5) / GRID as f32,
        )
    };
    let mut best = (glyph.advance / 2.0, -face.middle(), 0.0_f32);
    for row in 0..GRID {
        for column in 0..GRID {
            let (x, y) = place(column, row);
            if !inside(&lines, x, y) {
                continue;
            }
            let near = edges(&lines)
                .map(|(a, b)| {
                    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
                    let t = (((x - a.0) * dx + (y - a.1) * dy) / (dx * dx + dy * dy).max(1e-9))
                        .clamp(0.0, 1.0);
                    (a.0 + dx * t - x).hypot(a.1 + dy * t - y)
                })
                .fold(f32::MAX, f32::min);
            if near > best.2 {
                best = (x, y, near);
            }
        }
    }
    best
}

/// 縦と横に分けてぼかす
fn blurred(source: &[f32], deviation: f32) -> Vec<f32> {
    let reach = (deviation * 3.0).ceil() as isize;
    let weights: Vec<f32> = (-reach..=reach)
        .map(|at| (-(at as f32 / deviation).powi(2) / 2.0).exp())
        .collect();
    let total: f32 = weights.iter().sum();
    let pass = |source: &[f32], across: bool| -> Vec<f32> {
        (0..CELL * CELL)
            .map(|index| {
                let (x, y) = ((index % CELL) as isize, (index / CELL) as isize);
                (-reach..=reach)
                    .zip(&weights)
                    .map(|(step, weight)| {
                        let (x, y) = if across { (x + step, y) } else { (x, y + step) };
                        if (0..CELL as isize).contains(&x) && (0..CELL as isize).contains(&y) {
                            source[y as usize * CELL + x as usize] * weight
                        } else {
                            0.0
                        }
                    })
                    .sum::<f32>()
                    / total
            })
            .collect()
    };
    pass(&pass(source, true), false)
}

/// 1 字の形を CELL × CELL のます目に塗った濃さ(1 ます 4 × 4 の点で数える)．横の 1 列ずつ，輪郭を横切る所から求める
fn coverage(lines: &Lines, to_glyph: impl Fn(f32, f32) -> (f32, f32)) -> Vec<f32> {
    const PARTS: usize = 4;
    let mut sharp = vec![0.0_f32; CELL * CELL];
    let mut found = Vec::new();
    for row in 0..CELL * PARTS {
        let y = (row as f32 + 0.5) / PARTS as f32;
        let (_, glyph_y) = to_glyph(0.0, y);
        found.clear();
        found.extend(crossings(lines, glyph_y));
        found.sort_by(|a, b| a.0.total_cmp(&b.0));
        // 左から順に，横切った向きを足していく．閉じた輪郭なので，左の和が 0 でなければ内側
        let (mut next, mut winding) = (0, 0);
        for column in 0..CELL * PARTS {
            let (glyph_x, _) = to_glyph((column as f32 + 0.5) / PARTS as f32, y);
            while next < found.len() && found[next].0 <= glyph_x {
                winding += found[next].1;
                next += 1;
            }
            if winding != 0 {
                sharp[row / PARTS * CELL + column / PARTS] += 1.0 / (PARTS * PARTS) as f32;
            }
        }
    }
    sharp
}

/// ぼかした字の一覧
pub struct Sheet {
    pub sprites: SpriteSheet,
    characters: Vec<char>,
    /// ます目ごとの，透明でない所(ます目の中の左・上・幅・高さ．まわりに透明な 1 ピクセルを残す)．字の段 × LEVELS + ぼけの段の順
    inked: Vec<Option<[usize; 4]>>,
}

/// picture の (left, top) から CELL × CELL の中で，透明でない所を囲む四角．まわりに 1 ピクセルの透明を残す(引き伸ばしたときの縁を，切り詰める前と同じにする)
fn inked(picture: &Picture, left: usize, top: usize) -> Option<[usize; 4]> {
    let (mut low, mut high) = ((CELL, CELL), (0, 0));
    for y in 0..CELL {
        for x in 0..CELL {
            if picture.pixels[((top + y) * picture.width + left + x) * 4 + 3] > 0 {
                low = (low.0.min(x), low.1.min(y));
                high = (high.0.max(x), high.1.max(y));
            }
        }
    }
    if low.0 > high.0 {
        return None;
    }
    let (x, y) = (low.0.saturating_sub(1), low.1.saturating_sub(1));
    let (right, bottom) = ((high.0 + 2).min(CELL), (high.1 + 2).min(CELL));
    Some([x, y, right - x, bottom - y])
}

impl Sheet {
    pub fn new(face: &Face, characters: impl Iterator<Item = char>) -> Self {
        let mut known: Vec<char> = Vec::new();
        for character in characters {
            if !known.contains(&character) {
                known.push(character);
            }
        }
        let mut picture = Picture::default();
        picture.resize(CELL * LEVELS.len(), CELL * known.len().max(1));
        let mut inked_parts = vec![None; LEVELS.len() * known.len()];
        for (row, character) in known.iter().enumerate() {
            let Some(glyph) = face.glyph(*character) else {
                continue;
            };
            let lines = flatten(&glyph.outline);
            let scale = REACH / CELL as f32;
            let sharp = coverage(&lines, |x, y| {
                (
                    x * scale - REACH / 2.0 + glyph.advance / 2.0,
                    y * scale - REACH / 2.0 - face.middle(),
                )
            });
            for (level, deviation) in LEVELS.iter().enumerate() {
                let soft = blurred(&sharp, deviation / scale);
                for (index, value) in soft.iter().enumerate() {
                    let (x, y) = (index % CELL, index / CELL);
                    // ます目の縁で切れないよう，端へ向けて消す
                    let edge = [x, y, CELL - 1 - x, CELL - 1 - y]
                        .into_iter()
                        .min()
                        .unwrap_or(0);
                    let fade = (edge as f32 / 7.0).min(1.0);
                    picture.set(level * CELL + x, row * CELL + y, [1.0; 3], value * fade);
                }
                inked_parts[row * LEVELS.len() + level] = inked(&picture, level * CELL, row * CELL);
            }
        }
        Self {
            sprites: SpriteSheet::new(picture),
            characters: known,
            inked: inked_parts,
        }
    }

    /// character を (x, y) を中心に，大きさ (wide, tall)・傾き turn・ぼけ blur で置く．段のあいだは 2 枚を重ねて，なめらかにつなぐ．
    /// 濃さは color の濃さの 2 乗(薄い字ほど，ぼけるとさらに薄く見せる．了承を得た見本の見た目)に，段の割合を掛けたもの(with_alpha は濃さを掛ける)
    #[allow(clippy::too_many_arguments)]
    pub fn put(
        &self,
        out: &mut Vec<Sprite>,
        character: char,
        x: f32,
        y: f32,
        (wide, tall): (f32, f32),
        turn: f32,
        blur: f32,
        color: Color,
    ) {
        let Some(row) = self.characters.iter().position(|known| *known == character) else {
            return;
        };
        let above = LEVELS
            .iter()
            .position(|level| *level > blur)
            .unwrap_or(LEVELS.len());
        let parts = match above {
            0 => [(0, 1.0), (0, 0.0)],
            above if above == LEVELS.len() => [(above - 1, 1.0), (0, 0.0)],
            above => {
                let share = (blur - LEVELS[above - 1]) / (LEVELS[above] - LEVELS[above - 1]);
                [(above - 1, 1.0 - share), (above, share)]
            }
        };
        let centered = Affine::turned(x, y, wide * REACH, tall * REACH, turn);
        for (level, share) in parts {
            // 透明な所は塗らない(ます目の中の，字の見える所だけを置く)
            let Some([left, top, width, height]) = self.inked[row * LEVELS.len() + level] else {
                continue;
            };
            if share * color.alpha > FAINTEST {
                let cell = CELL as f32;
                let corner = centered.apply(left as f32 / cell - 0.5, top as f32 / cell - 0.5);
                let (across, down) = (width as f32 / cell, height as f32 / cell);
                out.push(Sprite {
                    from: [
                        (level * CELL + left) as f32,
                        (row * CELL + top) as f32,
                        width as f32,
                        height as f32,
                    ],
                    softness: LEVELS[level] * cell / REACH,
                    place: Affine {
                        a: centered.a * across,
                        b: centered.b * across,
                        c: centered.c * down,
                        d: centered.d * down,
                        dx: corner.0,
                        dy: corner.1,
                    },
                    color: color.with_alpha(color.alpha * share),
                });
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::glyph::Faces;
    use super::*;

    const WHITE: Color = Color::token(tokens::onboarding_sky::WHITE, 1.0);

    fn put(sheet: &Sheet, character: char, blur: f32, alpha: f32) -> Vec<Sprite> {
        let mut out = Vec::new();
        let color = WHITE.with_alpha(alpha);
        sheet.put(
            &mut out,
            character,
            40.0,
            30.0,
            (20.0, 20.0),
            0.0,
            blur,
            color,
        );
        out
    }

    #[test]
    fn 字の中のいちばん太い所は画の内側にある() {
        let faces = Faces::load().unwrap();
        for character in "はじめる始あA".chars() {
            let glyph = faces.heavy.glyph(character).unwrap();
            let (x, y, distance) = heart(&glyph, &faces.heavy);
            assert!(distance > 0.02, "{character}");
            // 縁までの距離より近い所は，どの向きも画の内側
            let lines = flatten(&glyph.outline);
            for step in 0..16 {
                let (sin, cos) = (step as f32 * std::f32::consts::TAU / 16.0).sin_cos();
                let near = distance * 0.95;
                assert!(
                    inside(&lines, x + cos * near, y + sin * near),
                    "{character}"
                );
            }
        }
    }

    #[test]
    fn ぼけの段のあいだは二枚を重ねて段の外は一枚で描く() {
        let faces = Faces::load().unwrap();
        let sheet = Sheet::new(&faces.heavy, "ああA".chars());
        let level = |sprite: &Sprite| sprite.from[0] as usize / CELL;
        let levels = |blur| {
            put(&sheet, 'A', blur, 1.0)
                .iter()
                .map(level)
                .collect::<Vec<_>>()
        };
        assert_eq!(levels(0.0), [0]);
        assert_eq!(levels(0.1), [1, 2]);
        assert_eq!(levels(1.0), [LEVELS.len() - 1]);
        let shares: f32 = put(&sheet, 'A', 0.1, 1.0)
            .iter()
            .map(|sprite| sprite.color.alpha)
            .sum();
        assert!((shares - 1.0).abs() < 1e-4);
        // 同じ字は 1 行にまとめるので，2 つめの字は 2 行め
        assert_eq!(put(&sheet, 'A', 0.0, 1.0)[0].from[1] as usize / CELL, 1);
    }

    #[test]
    fn 一覧に無い字と見えない濃さは描かない() {
        let faces = Faces::load().unwrap();
        let sheet = Sheet::new(&faces.heavy, "あ".chars());
        assert!(put(&sheet, 'い', 0.1, 1.0).is_empty());
        assert!(put(&sheet, 'あ', 0.1, FAINTEST / 2.0).is_empty());
    }

    #[test]
    fn 塗る所はますの中の見える所をすべて含む() {
        let faces = Faces::load().unwrap();
        let sheet = Sheet::new(&faces.heavy, "始".chars());
        let picture = sheet.sprites.picture();
        for (level, part) in sheet.inked.iter().enumerate() {
            let [left, top, width, height] = part.unwrap();
            for y in 0..CELL {
                for x in 0..CELL {
                    let alpha = picture.pixels[(y * picture.width + level * CELL + x) * 4 + 3];
                    let covered =
                        (left..left + width).contains(&x) && (top..top + height).contains(&y);
                    assert!(alpha == 0 || covered, "{level} {x} {y}");
                }
            }
        }
    }
}
