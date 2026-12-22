#![forbid(unsafe_code)]

//! 画像の書体(Windows の Segoe Fluent Icons)の字に当たる線画．Linux にはこの書体が無く，配布もできないので，
//! 同じ番号の字を，16 × 16 のマスの中の線と円で描く(candidate-ui の icon と同じく，描く層は同じ太さの線でなぞるだけにする)．
//! 番号は app/theme.rs の GLYPHS，pages.rs の Page::glyph，app/wizard.rs の機能の画像と同じ

/// 線画を決めるマスの 1 辺
pub const GRID: f32 = 16.0;

/// 線画の部品(マスの座標)
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Shape {
    /// 折れ線
    Line(&'static [(f32, f32)]),
    /// 閉じた折れ線
    Closed(&'static [(f32, f32)]),
    /// 円(中心と半径)
    Circle(f32, f32, f32),
    /// 塗った点(中心と半径)
    Dot(f32, f32, f32),
    /// 円弧(中心・半径・始まりと終わりの角度．度，右が 0 で時計回り)
    Arc(f32, f32, f32, f32, f32),
}

use Shape::{Arc, Circle, Closed, Dot, Line};

const CHEVRON_DOWN: &[Shape] = &[Line(&[(3.0, 6.0), (8.0, 11.0), (13.0, 6.0)])];
const CHEVRON_UP: &[Shape] = &[Line(&[(3.0, 10.0), (8.0, 5.0), (13.0, 10.0)])];
const CHEVRON_RIGHT: &[Shape] = &[Line(&[(6.0, 3.0), (11.0, 8.0), (6.0, 13.0)])];
const ARROW_RIGHT: &[Shape] = &[
    Line(&[(2.0, 8.0), (14.0, 8.0)]),
    Line(&[(9.5, 3.5), (14.0, 8.0), (9.5, 12.5)]),
];
const INFO: &[Shape] = &[
    Circle(8.0, 8.0, 6.5),
    Line(&[(8.0, 7.2), (8.0, 11.5)]),
    Dot(8.0, 4.9, 0.8),
];
const WARNING: &[Shape] = &[
    Closed(&[(8.0, 2.0), (14.5, 13.5), (1.5, 13.5)]),
    Line(&[(8.0, 6.5), (8.0, 9.8)]),
    Dot(8.0, 11.7, 0.7),
];
const CHECK: &[Shape] = &[Line(&[(2.5, 8.5), (6.2, 12.0), (13.5, 4.5)])];
const UNDO: &[Shape] = &[
    Arc(8.5, 9.5, 5.5, 200.0, 390.0),
    Line(&[(2.6, 3.6), (3.2, 7.7), (7.2, 7.0)]),
];
const SEARCH: &[Shape] = &[Circle(6.8, 6.8, 4.3), Line(&[(10.0, 10.0), (14.0, 14.0)])];
const MINUS: &[Shape] = &[Line(&[(3.0, 8.0), (13.0, 8.0)])];
const PLUS: &[Shape] = &[
    Line(&[(3.0, 8.0), (13.0, 8.0)]),
    Line(&[(8.0, 3.0), (8.0, 13.0)]),
];
const EDIT: &[Shape] = &[
    Closed(&[
        (11.0, 2.5),
        (13.5, 5.0),
        (5.5, 13.0),
        (2.5, 13.5),
        (3.0, 10.5),
    ]),
    Line(&[(9.5, 4.0), (12.0, 6.5)]),
];
const COPY: &[Shape] = &[
    Closed(&[(5.5, 5.0), (13.0, 5.0), (13.0, 13.5), (5.5, 13.5)]),
    Line(&[(3.0, 10.5), (3.0, 2.5), (10.5, 2.5)]),
];
const DELETE: &[Shape] = &[
    Line(&[(2.5, 4.5), (13.5, 4.5)]),
    Line(&[(6.0, 4.5), (6.0, 2.5), (10.0, 2.5), (10.0, 4.5)]),
    Line(&[(4.0, 4.5), (4.8, 13.5), (11.2, 13.5), (12.0, 4.5)]),
    Line(&[(6.7, 7.0), (6.7, 11.0)]),
    Line(&[(9.3, 7.0), (9.3, 11.0)]),
];
const CLOSE: &[Shape] = &[
    Line(&[(3.5, 3.5), (12.5, 12.5)]),
    Line(&[(12.5, 3.5), (3.5, 12.5)]),
];
/// キーボード(入力のページ・位置のずれの補正)
const KEYBOARD: &[Shape] = &[
    Closed(&[(1.5, 4.0), (14.5, 4.0), (14.5, 12.0), (1.5, 12.0)]),
    Dot(4.5, 6.8, 0.6),
    Dot(7.0, 6.8, 0.6),
    Dot(9.5, 6.8, 0.6),
    Dot(12.0, 6.8, 0.6),
    Line(&[(5.0, 9.6), (11.0, 9.6)]),
];
/// 文字(変換のページ)
const CHARACTERS: &[Shape] = &[
    Line(&[(1.8, 13.0), (5.3, 3.5), (8.8, 13.0)]),
    Line(&[(3.2, 9.5), (7.4, 9.5)]),
    Circle(12.0, 10.6, 2.2),
    Line(&[(14.2, 8.2), (14.2, 13.0)]),
];
const GLOBE: &[Shape] = &[
    Circle(8.0, 8.0, 6.5),
    Line(&[(1.5, 8.0), (14.5, 8.0)]),
    Arc(3.5, 8.0, 7.9, -55.0, 55.0),
    Arc(12.5, 8.0, 7.9, 125.0, 235.0),
];
/// 表(ローマ字のページ)
const TABLE: &[Shape] = &[
    Closed(&[(2.0, 3.0), (14.0, 3.0), (14.0, 13.0), (2.0, 13.0)]),
    Line(&[(2.0, 6.3), (14.0, 6.3)]),
    Line(&[(2.0, 9.6), (14.0, 9.6)]),
    Line(&[(6.0, 3.0), (6.0, 13.0)]),
];
/// キーボードの全体(キー設定のページ)
const KEYBOARD_FULL: &[Shape] = &[
    Closed(&[(1.5, 3.5), (14.5, 3.5), (14.5, 12.5), (1.5, 12.5)]),
    Dot(4.0, 6.0, 0.6),
    Dot(6.7, 6.0, 0.6),
    Dot(9.3, 6.0, 0.6),
    Dot(12.0, 6.0, 0.6),
    Dot(4.0, 8.3, 0.6),
    Dot(6.7, 8.3, 0.6),
    Dot(9.3, 8.3, 0.6),
    Dot(12.0, 8.3, 0.6),
    Line(&[(5.0, 10.6), (11.0, 10.6)]),
];
const BLOCKED: &[Shape] = &[Circle(8.0, 8.0, 6.5), Line(&[(3.4, 3.4), (12.6, 12.6)])];
const DICTIONARY: &[Shape] = &[
    Closed(&[(3.5, 2.5), (12.5, 2.5), (12.5, 13.5), (3.5, 13.5)]),
    Line(&[(3.5, 11.0), (12.5, 11.0)]),
    Line(&[(6.0, 5.5), (10.0, 5.5)]),
];
/// 記号(記号のページ)
const SYMBOLS: &[Shape] = &[
    Line(&[(6.0, 2.5), (4.5, 13.5)]),
    Line(&[(11.5, 2.5), (10.0, 13.5)]),
    Line(&[(2.5, 6.0), (13.8, 6.0)]),
    Line(&[(2.2, 10.0), (13.5, 10.0)]),
];
const EMOJI: &[Shape] = &[
    Circle(8.0, 8.0, 6.5),
    Dot(5.7, 6.5, 0.8),
    Dot(10.3, 6.5, 0.8),
    Arc(8.0, 8.0, 3.6, 25.0, 155.0),
];
const LIGHTNING: &[Shape] = &[Closed(&[
    (9.0, 1.5),
    (3.5, 9.0),
    (7.5, 9.0),
    (6.5, 14.5),
    (12.5, 6.5),
    (8.5, 6.5),
])];
/// 箇条書き(候補のページ)
const LIST: &[Shape] = &[
    Dot(3.0, 4.0, 0.9),
    Line(&[(6.0, 4.0), (14.0, 4.0)]),
    Dot(3.0, 8.0, 0.9),
    Line(&[(6.0, 8.0), (14.0, 8.0)]),
    Dot(3.0, 12.0, 0.9),
    Line(&[(6.0, 12.0), (14.0, 12.0)]),
];
/// コマンドの入力(コマンドと変換マクロのページ)
const COMMAND: &[Shape] = &[
    Closed(&[(1.5, 2.5), (14.5, 2.5), (14.5, 13.5), (1.5, 13.5)]),
    Line(&[(4.0, 6.0), (6.2, 8.0), (4.0, 10.0)]),
    Line(&[(8.0, 10.5), (12.0, 10.5)]),
];
/// 色(外観のページ)
const COLOR: &[Shape] = &[
    Circle(8.0, 8.0, 6.5),
    Dot(5.5, 6.0, 1.0),
    Dot(8.5, 4.8, 1.0),
    Dot(11.0, 7.0, 1.0),
    Circle(9.5, 10.8, 1.4),
];
const CHART: &[Shape] = &[
    Line(&[(2.5, 2.5), (2.5, 13.5), (13.5, 13.5)]),
    Line(&[(5.5, 13.5), (5.5, 9.0)]),
    Line(&[(8.5, 13.5), (8.5, 5.5)]),
    Line(&[(11.5, 13.5), (11.5, 7.5)]),
];
const SYNC: &[Shape] = &[
    Arc(8.0, 8.0, 5.5, 200.0, 340.0),
    Line(&[(13.6, 2.8), (13.3, 6.2), (10.0, 5.6)]),
    Arc(8.0, 8.0, 5.5, 20.0, 160.0),
    Line(&[(2.4, 13.2), (2.7, 9.8), (6.0, 10.4)]),
];
const DRIVE: &[Shape] = &[
    Closed(&[(2.0, 8.5), (14.0, 8.5), (14.0, 13.0), (2.0, 13.0)]),
    Line(&[(2.0, 8.5), (4.0, 3.0), (12.0, 3.0), (14.0, 8.5)]),
    Dot(11.5, 10.8, 0.7),
];
/// つながり(連想)
const LINK: &[Shape] = &[
    Circle(5.2, 10.8, 2.8),
    Circle(10.8, 5.2, 2.8),
    Line(&[(7.0, 9.0), (9.0, 7.0)]),
];
const CALCULATOR: &[Shape] = &[
    Closed(&[(3.5, 1.5), (12.5, 1.5), (12.5, 14.5), (3.5, 14.5)]),
    Closed(&[(5.5, 3.5), (10.5, 3.5), (10.5, 6.0), (5.5, 6.0)]),
    Dot(6.0, 8.8, 0.6),
    Dot(8.0, 8.8, 0.6),
    Dot(10.0, 8.8, 0.6),
    Dot(6.0, 11.5, 0.6),
    Dot(8.0, 11.5, 0.6),
    Dot(10.0, 11.5, 0.6),
];
/// 封筒(郵便番号)
const MAIL: &[Shape] = &[
    Closed(&[(1.5, 3.5), (14.5, 3.5), (14.5, 12.5), (1.5, 12.5)]),
    Line(&[(1.5, 4.0), (8.0, 9.0), (14.5, 4.0)]),
];
const CALENDAR: &[Shape] = &[
    Closed(&[(2.0, 3.0), (14.0, 3.0), (14.0, 13.5), (2.0, 13.5)]),
    Line(&[(2.0, 6.2), (14.0, 6.2)]),
    Line(&[(5.0, 1.8), (5.0, 4.0)]),
    Line(&[(11.0, 1.8), (11.0, 4.0)]),
];
/// 問い(読みのゆれ)
const HELP: &[Shape] = &[
    Circle(8.0, 8.0, 6.5),
    Arc(8.0, 6.4, 2.2, 180.0, 450.0),
    Line(&[(8.0, 8.6), (8.0, 9.6)]),
    Dot(8.0, 11.6, 0.7),
];
/// 音(読み上げるときの綴り)
const VOLUME: &[Shape] = &[
    Closed(&[
        (2.0, 6.0),
        (5.0, 6.0),
        (8.5, 3.0),
        (8.5, 13.0),
        (5.0, 10.0),
        (2.0, 10.0),
    ]),
    Arc(8.5, 8.0, 3.0, -45.0, 45.0),
    Arc(8.5, 8.0, 5.5, -45.0, 45.0),
];
/// 実行(コマンド)
const PLAY: &[Shape] = &[Closed(&[(4.5, 2.5), (13.0, 8.0), (4.5, 13.5)])];
/// 時計(その場の値の辞書)
const HISTORY: &[Shape] = &[
    Circle(8.0, 8.0, 6.5),
    Line(&[(8.0, 4.5), (8.0, 8.0), (10.8, 9.6)]),
];
/// 線画を決めていない字に出す印
const UNKNOWN: &[Shape] = &[Circle(8.0, 8.0, 5.0)];

/// 画像の書体の字か(私用領域の字)
pub fn is_glyph(character: char) -> bool {
    ('\u{E000}'..='\u{F8FF}').contains(&character)
}

/// 画像の書体の字 glyph の線画
pub fn shapes(glyph: char) -> &'static [Shape] {
    match glyph {
        '\u{E70D}' => CHEVRON_DOWN,
        '\u{E70E}' => CHEVRON_UP,
        '\u{E76C}' => CHEVRON_RIGHT,
        '\u{E72A}' => ARROW_RIGHT,
        '\u{E946}' => INFO,
        '\u{E814}' | '\u{E7BA}' => WARNING,
        '\u{E73E}' => CHECK,
        '\u{E7A7}' => UNDO,
        '\u{E721}' => SEARCH,
        '\u{E738}' => MINUS,
        '\u{E710}' => PLUS,
        '\u{E70F}' => EDIT,
        '\u{E8C8}' => COPY,
        '\u{E74D}' => DELETE,
        '\u{E711}' => CLOSE,
        '\u{E765}' => KEYBOARD,
        '\u{E8C1}' => CHARACTERS,
        '\u{E774}' => GLOBE,
        '\u{E80A}' => TABLE,
        '\u{E92E}' => KEYBOARD_FULL,
        '\u{ECE4}' => BLOCKED,
        '\u{E82D}' => DICTIONARY,
        '\u{E8D2}' => SYMBOLS,
        '\u{E76E}' => EMOJI,
        '\u{E945}' => LIGHTNING,
        '\u{E8FD}' => LIST,
        '\u{E756}' => COMMAND,
        '\u{E790}' => COLOR,
        '\u{E9D2}' => CHART,
        '\u{E895}' => SYNC,
        '\u{EDA2}' => DRIVE,
        '\u{E71B}' => LINK,
        '\u{E8EF}' => CALCULATOR,
        '\u{E715}' => MAIL,
        '\u{E787}' => CALENDAR,
        '\u{E897}' => HELP,
        '\u{E767}' => VOLUME,
        '\u{E768}' => PLAY,
        '\u{E81C}' => HISTORY,
        _ => UNKNOWN,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::app::theme::GLYPHS;
    use crate::pages::Page;

    fn inside(shape: &Shape) -> bool {
        let within = |value: f32| (0.0..=GRID).contains(&value);
        match *shape {
            Line(points) | Closed(points) => {
                points.len() >= 2 && points.iter().all(|(x, y)| within(*x) && within(*y))
            }
            Circle(x, y, radius) | Dot(x, y, radius) | Arc(x, y, radius, ..) => {
                within(x) && within(y) && radius > 0.0
            }
        }
    }

    #[test]
    fn 設定の画面が使う字には線画がある() {
        let glyphs = [
            GLYPHS.chevron_down,
            GLYPHS.chevron_up,
            GLYPHS.chevron_right,
            GLYPHS.arrow_right,
            GLYPHS.info,
            GLYPHS.warning_outline,
            GLYPHS.check,
            GLYPHS.undo,
            GLYPHS.search,
            GLYPHS.warning,
            GLYPHS.minus,
            GLYPHS.plus,
            GLYPHS.edit,
            GLYPHS.copy,
            GLYPHS.delete,
            GLYPHS.close,
        ];
        let pages: Vec<char> = Page::ALL.into_iter().map(Page::glyph).collect();
        for glyph in glyphs.iter().flat_map(|glyph| glyph.chars()).chain(pages) {
            assert!(is_glyph(glyph));
            assert_ne!(shapes(glyph), UNKNOWN, "{:X}", glyph as u32);
        }
    }

    #[test]
    fn 線画はマスの中に収まる() {
        for code in 0xE000u32..=0xF8FF {
            let Some(glyph) = char::from_u32(code) else {
                continue;
            };
            assert!(shapes(glyph).iter().all(inside), "{code:X}");
        }
    }
}
