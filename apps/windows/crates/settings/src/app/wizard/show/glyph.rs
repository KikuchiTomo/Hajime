#![forbid(unsafe_code)]

//! 同梱の書体(LINE Seed JP．使う字だけに絞った TrueType)から，字の輪郭と送り幅を読む．
//! 輪郭のまま塗るので，Windows と Linux で同じ形になり，回す・傾ける・切り分けるといった動きにそのまま使える．
//! 読むのは同梱したファイルだけだが，壊れていても落ちないよう，範囲の外は読まずに空の字にする

use crate::app::paint::{Outline, Segment};
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

/// 字 1 つ．大きさは em を 1 とする
#[derive(Debug, Clone)]
pub struct Glyph {
    pub advance: f32,
    pub outline: Rc<Outline>,
}

/// 書体の太さ 1 つ
pub struct Face {
    data: &'static [u8],
    units: f32,
    ascent: f32,
    descent: f32,
    long_offsets: bool,
    loca: usize,
    glyf: usize,
    glyph_count: usize,
    hmtx: usize,
    metric_count: usize,
    characters: HashMap<u32, u16>,
    glyphs: RefCell<HashMap<char, Option<Glyph>>>,
}

fn u16_at(data: &[u8], at: usize) -> Option<u16> {
    let bytes = data.get(at..at.checked_add(2)?)?;
    Some(u16::from_be_bytes([bytes[0], bytes[1]]))
}

fn i16_at(data: &[u8], at: usize) -> Option<i16> {
    u16_at(data, at).map(|value| value as i16)
}

fn u32_at(data: &[u8], at: usize) -> Option<u32> {
    let bytes = data.get(at..at.checked_add(4)?)?;
    Some(u32::from_be_bytes([bytes[0], bytes[1], bytes[2], bytes[3]]))
}

fn table(data: &[u8], name: &[u8; 4]) -> Option<usize> {
    let count = usize::from(u16_at(data, 4)?);
    (0..count)
        .find_map(|index| {
            let record = 12 + index * 16;
            (data.get(record..record + 4)? == name).then(|| u32_at(data, record + 8))?
        })
        .map(|offset| offset as usize)
}

impl Face {
    pub fn new(data: &'static [u8]) -> Option<Self> {
        let head = table(data, b"head")?;
        let hhea = table(data, b"hhea")?;
        let maxp = table(data, b"maxp")?;
        let units = f32::from(u16_at(data, head + 18)?).max(1.0);
        Some(Self {
            data,
            units,
            ascent: f32::from(i16_at(data, hhea + 4)?) / units,
            descent: -f32::from(i16_at(data, hhea + 6)?) / units,
            long_offsets: u16_at(data, head + 50)? != 0,
            loca: table(data, b"loca")?,
            glyf: table(data, b"glyf")?,
            glyph_count: usize::from(u16_at(data, maxp + 4)?),
            hmtx: table(data, b"hmtx")?,
            metric_count: usize::from(u16_at(data, hhea + 34)?).max(1),
            characters: characters(data, table(data, b"cmap")?)?,
            glyphs: RefCell::new(HashMap::new()),
        })
    }

    /// 上下の真ん中からベースラインまで(em)．画面の字の，中央ぞろえの基準
    pub fn middle(&self) -> f32 {
        (self.ascent - self.descent) / 2.0
    }

    pub fn glyph(&self, character: char) -> Option<Glyph> {
        if let Some(found) = self.glyphs.borrow().get(&character) {
            return found.clone();
        }
        let made = self.read(character);
        self.glyphs.borrow_mut().insert(character, made.clone());
        made
    }

    fn read(&self, character: char) -> Option<Glyph> {
        let index = usize::from(*self.characters.get(&(character as u32))?);
        let metric = self.hmtx + index.min(self.metric_count - 1) * 4;
        let advance = f32::from(u16_at(self.data, metric)?) / self.units;
        let mut segments = Vec::new();
        self.contours(index, [1.0, 0.0, 0.0, 1.0, 0.0, 0.0], 0, &mut segments);
        Some(Glyph {
            advance,
            outline: Rc::new(Outline::new(segments)),
        })
    }

    fn glyph_data(&self, index: usize) -> Option<&'static [u8]> {
        if index >= self.glyph_count {
            return None;
        }
        let offset = |at: usize| -> Option<usize> {
            if self.long_offsets {
                u32_at(self.data, self.loca + at * 4).map(|value| value as usize)
            } else {
                u16_at(self.data, self.loca + at * 2).map(|value| usize::from(value) * 2)
            }
        };
        let (start, end) = (offset(index)?, offset(index + 1)?);
        self.data
            .get(self.glyf.checked_add(start)?..self.glyf.checked_add(end)?)
            .filter(|data| !data.is_empty())
    }

    /// index の字の輪郭を，matrix([xx, xy, yx, yy, dx, dy]．単位は書体の座標)で移して加える．部品を組み合わせた字は，部品ごとに読む
    fn contours(
        &self,
        index: usize,
        matrix: [f32; 6],
        depth: usize,
        out: &mut Vec<Segment>,
    ) -> Option<()> {
        const MAXIMUM_DEPTH: usize = 6;
        let data = self.glyph_data(index)?;
        let count = i16_at(data, 0)?;
        if count >= 0 {
            return self.simple(data, count as usize, matrix, out);
        }
        if depth >= MAXIMUM_DEPTH {
            return None;
        }
        let mut at = 10;
        loop {
            let flags = u16_at(data, at)?;
            let part = usize::from(u16_at(data, at + 2)?);
            at += 4;
            let (x, y);
            if flags & 0x0001 != 0 {
                (x, y) = (
                    f32::from(i16_at(data, at)?),
                    f32::from(i16_at(data, at + 2)?),
                );
                at += 4;
            } else {
                (x, y) = (
                    f32::from(*data.get(at)? as i8),
                    f32::from(*data.get(at + 1)? as i8),
                );
                at += 2;
            }
            // 位置を点の番号で決める部品(0x0002 が立っていない)は，ずらさずに置く
            let (x, y) = if flags & 0x0002 != 0 {
                (x, y)
            } else {
                (0.0, 0.0)
            };
            let fixed = |at: usize| i16_at(data, at).map(|value| f32::from(value) / 16384.0);
            let part_matrix = if flags & 0x0008 != 0 {
                let scale = fixed(at)?;
                at += 2;
                [scale, 0.0, 0.0, scale]
            } else if flags & 0x0040 != 0 {
                let scales = [fixed(at)?, 0.0, 0.0, fixed(at + 2)?];
                at += 4;
                scales
            } else if flags & 0x0080 != 0 {
                let all = [fixed(at)?, fixed(at + 2)?, fixed(at + 4)?, fixed(at + 6)?];
                at += 8;
                all
            } else {
                [1.0, 0.0, 0.0, 1.0]
            };
            let [a, b, c, d, dx, dy] = matrix;
            let [pa, pb, pc, pd] = part_matrix;
            let joined = [
                a * pa + c * pb,
                b * pa + d * pb,
                a * pc + c * pd,
                b * pc + d * pd,
                a * x + c * y + dx,
                b * x + d * y + dy,
            ];
            self.contours(part, joined, depth + 1, out);
            if flags & 0x0020 == 0 {
                return Some(());
            }
        }
    }

    fn simple(
        &self,
        data: &[u8],
        count: usize,
        matrix: [f32; 6],
        out: &mut Vec<Segment>,
    ) -> Option<()> {
        if count == 0 {
            return Some(());
        }
        let ends: Vec<usize> = (0..count)
            .map(|index| u16_at(data, 10 + index * 2).map(usize::from))
            .collect::<Option<_>>()?;
        let total = ends.last()? + 1;
        let mut at = 10 + count * 2;
        at += 2 + usize::from(u16_at(data, at)?);
        let mut flags = Vec::with_capacity(total);
        while flags.len() < total {
            let flag = *data.get(at)?;
            at += 1;
            flags.push(flag);
            if flag & 0x08 != 0 {
                let again = *data.get(at)?;
                at += 1;
                for _ in 0..again {
                    flags.push(flag);
                }
            }
        }
        let mut axis = |short: u8, same: u8| -> Option<Vec<f32>> {
            let mut value = 0i32;
            flags
                .iter()
                .take(total)
                .map(|flag| {
                    if flag & short != 0 {
                        let delta = i32::from(*data.get(at)?);
                        at += 1;
                        value += if flag & same != 0 { delta } else { -delta };
                    } else if flag & same == 0 {
                        value += i32::from(i16_at(data, at)?);
                        at += 2;
                    }
                    Some(value as f32)
                })
                .collect()
        };
        let xs = axis(0x02, 0x10)?;
        let ys = axis(0x04, 0x20)?;
        let [a, b, c, d, dx, dy] = matrix;
        // 画面は下が正なので，上下を返す
        let place = |index: usize| {
            let (x, y) = (xs[index], ys[index]);
            (
                (a * x + c * y + dx) / self.units,
                -(b * x + d * y + dy) / self.units,
            )
        };
        let middle = |p: (f32, f32), q: (f32, f32)| ((p.0 + q.0) / 2.0, (p.1 + q.1) / 2.0);
        let mut start = 0;
        for end in ends {
            if end < start || end >= total {
                return None;
            }
            let length = end - start + 1;
            let point = |step: usize| place(start + step % length);
            let on = |step: usize| flags[start + step % length] & 1 != 0;
            // 曲線の上の点から始める．1 つも無ければ，最初の 2 つの制御点の真ん中から始める
            let first = (0..length).find(|step| on(*step));
            let (from, origin) = match first {
                Some(step) => (step, point(step)),
                None => (0, middle(point(0), point(length - 1))),
            };
            out.push(Segment::Move(origin.0, origin.1));
            let steps = if first.is_some() {
                1..=length
            } else {
                0..=length - 1
            };
            let mut control: Option<(f32, f32)> = None;
            for step in steps {
                let next = point(from + step);
                match (control, on(from + step)) {
                    (None, true) => out.push(Segment::Line(next.0, next.1)),
                    (None, false) => control = Some(next),
                    (Some(held), true) => {
                        out.push(Segment::Curve(held.0, held.1, next.0, next.1));
                        control = None;
                    }
                    (Some(held), false) => {
                        let between = middle(held, next);
                        out.push(Segment::Curve(held.0, held.1, between.0, between.1));
                        control = Some(next);
                    }
                }
            }
            if let Some(held) = control {
                out.push(Segment::Curve(held.0, held.1, origin.0, origin.1));
            }
            out.push(Segment::Close);
            start = end + 1;
        }
        Some(())
    }
}

/// 文字の番号から字の番号を引く表(形式 4 と 12)
fn characters(data: &[u8], cmap: usize) -> Option<HashMap<u32, u16>> {
    let count = usize::from(u16_at(data, cmap + 2)?);
    let mut found = HashMap::new();
    for index in 0..count {
        let at = cmap + u32_at(data, cmap + 4 + index * 8 + 4)? as usize;
        match u16_at(data, at)? {
            4 => {
                let segments = usize::from(u16_at(data, at + 6)?) / 2;
                let (ends, starts) = (at + 14, at + 16 + segments * 2);
                let (deltas, ranges) = (starts + segments * 2, starts + segments * 4);
                for segment in 0..segments {
                    let end = u16_at(data, ends + segment * 2)?;
                    let start = u16_at(data, starts + segment * 2)?;
                    let delta = u16_at(data, deltas + segment * 2)?;
                    let range = usize::from(u16_at(data, ranges + segment * 2)?);
                    for code in start..=end {
                        if code == u16::MAX {
                            break;
                        }
                        let glyph = if range == 0 {
                            code.wrapping_add(delta)
                        } else {
                            let position =
                                ranges + segment * 2 + range + usize::from(code - start) * 2;
                            match u16_at(data, position) {
                                Some(0) | None => 0,
                                Some(glyph) => glyph.wrapping_add(delta),
                            }
                        };
                        if glyph != 0 {
                            found.insert(u32::from(code), glyph);
                        }
                    }
                }
            }
            12 => {
                for group in 0..u32_at(data, at + 12)? as usize {
                    let record = at + 16 + group * 12;
                    let (start, end) = (u32_at(data, record)?, u32_at(data, record + 4)?);
                    let glyph = u32_at(data, record + 8)?;
                    for code in start..=end.min(start.saturating_add(0xFFFF)) {
                        if let Ok(glyph) = u16::try_from(glyph + (code - start)) {
                            found.insert(code, glyph);
                        }
                    }
                }
            }
            _ => {}
        }
    }
    (!found.is_empty()).then_some(found)
}

/// 画面で使う 3 つの太さ
pub struct Faces {
    pub heavy: Face,
    pub bold: Face,
}

impl Faces {
    pub fn load() -> Option<Self> {
        Some(Self {
            heavy: Face::new(include_bytes!(
                "../../../../../../../../design/onboarding/fonts/LINESeedJP-ExtraBold.subset.ttf"
            ))?,
            bold: Face::new(include_bytes!(
                "../../../../../../../../design/onboarding/fonts/LINESeedJP-Bold.subset.ttf"
            ))?,
        })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 同梱の書体から輪郭と幅を読む() {
        let faces = Faces::load().unwrap();
        for face in [&faces.heavy, &faces.bold] {
            for character in "はじめる始あA0。".chars() {
                let glyph = face.glyph(character).unwrap();
                assert!(glyph.advance > 0.2 && glyph.advance < 1.3, "{character}");
                assert!(glyph.outline.segments().len() > 4, "{character}");
            }
            assert!(face.glyph('\u{10FFFF}').is_none());
        }
    }

    #[test]
    fn 初期設定で見せる字がすべて入っている() {
        let faces = Faces::load().unwrap();
        let source = include_str!("../../../../../../../../design/onboarding/pages.json");
        let missing: std::collections::BTreeSet<char> = source
            .chars()
            .filter(|character| {
                !character.is_control() && !crate::app::wizard::show::is_pictograph(*character)
            })
            .filter(|character| faces.bold.glyph(*character).is_none())
            .collect();
        assert!(missing.is_empty(), "書体に無い字: {missing:?}");
    }

    #[test]
    fn 壊れたデータでは作らない() {
        assert!(Face::new(b"").is_none());
        assert!(Face::new(&[0; 64]).is_none());
    }
}
