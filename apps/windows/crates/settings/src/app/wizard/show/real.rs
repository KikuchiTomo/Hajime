#![forbid(unsafe_code)]

//! 本物の候補ウィンドウ(ツリー表示と一覧)を，枝が伸びていく動きで見せる．
//! 位置と大きさは，製品の候補ウィンドウ(design/tokens の branch-map・candidate)を 1 倍で描いた画像から取った．
//! 製品の描き方(candidate-ui)は止まった 1 枚を作るものなので，伸びる途中はここで描く

use super::motion::Spring;
use crate::app::paint::{Canvas, TextLayout, TextStyle};
use crate::app::theme::Color;
use crate::layout::Rect;

/// 候補ウィンドウの配色
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Look {
    pub surface: Color,
    pub frame: Color,
    pub line: Color,
    pub text: Color,
    pub detail: Color,
    pub selection: Color,
    pub selection_text: Color,
    /// 角の無い形(プラチナ・夜のデスク)
    pub square: bool,
    /// 明朝の書体(和紙)
    pub serif: bool,
}

/// 木の中の，選んでいる所
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Spot {
    Segment,
    Candidate(usize),
    /// 文字種
    Script(usize),
    /// 意味・連想・マクロ
    Station(usize),
}

struct Segment {
    x: f32,
    width: f32,
    stop: f32,
    chosen: usize,
    scripts: [&'static str; 3],
    candidates: &'static [&'static str],
}

const SEGMENTS: [Segment; 2] = [
    Segment {
        x: 16.4,
        width: 45.0,
        stop: 24.0,
        chosen: 0,
        scripts: ["しゃしんを", "シャシンヲ", "ｼｬｼﾝｦ"],
        candidates: &["写真を", "しゃしんを", "シャシンを"],
    },
    Segment {
        x: 86.3,
        width: 30.0,
        stop: 93.0,
        chosen: 1,
        scripts: ["とる", "トル", "ﾄﾙ"],
        candidates: &["取る", "撮る", "とる", "採る"],
    },
];
const STATIONS: [(&str, f32, f32); 3] = [
    ("意味", 180.5, 191.0),
    ("連想", 215.5, 226.5),
    ("マクロ", 250.5, 267.0),
];
const MEANINGS: [(&str, &str, f32); 2] = [
    ("写真や動画を写す", "記念写真を撮った", 200.0),
    ("映画やテレビ番組などを撮影する", "ドラマを撮る", 244.0),
];
/// 一覧の行(文節の一覧と，文全体の一覧)
pub const ROWS: [[&str; 5]; 2] = [
    ["撮る", "取る", "とる", "採る", "捕る"],
    [
        "写真を撮る",
        "写真を取る",
        "写真をとる",
        "写真を採る",
        "しゃしんをとる",
    ],
];

/// 選ぶ所が木をたどる順(どこ・文節・書いた語・意味を開くか・見せる長さ)
type Step = (Spot, usize, &'static str, bool, f64);
const LONG_TOUR: [Step; 12] = [
    (Spot::Segment, 1, "取る", false, 520.0),
    (Spot::Candidate(0), 1, "取る", false, 620.0),
    (Spot::Candidate(1), 1, "撮る", true, 2100.0),
    (Spot::Station(0), 1, "撮る", true, 1100.0),
    (Spot::Candidate(1), 1, "撮る", true, 520.0),
    (Spot::Segment, 1, "撮る", false, 620.0),
    (Spot::Script(0), 1, "とる", false, 520.0),
    (Spot::Script(1), 1, "トル", false, 1000.0),
    (Spot::Script(0), 1, "とる", false, 260.0),
    (Spot::Segment, 1, "撮る", false, 620.0),
    (Spot::Segment, 0, "撮る", false, 1900.0),
    (Spot::Segment, 1, "撮る", false, 900.0),
];
const SHORT_TOUR: [Step; 6] = [
    (Spot::Segment, 1, "取る", false, 700.0),
    (Spot::Candidate(0), 1, "取る", false, 700.0),
    (Spot::Candidate(1), 1, "撮る", false, 2600.0),
    (Spot::Candidate(2), 1, "とる", false, 700.0),
    (Spot::Candidate(1), 1, "撮る", false, 2600.0),
    (Spot::Segment, 1, "撮る", false, 1200.0),
];

/// 枝の伸び(0〜1)
#[derive(Debug, Clone, Copy, Default)]
struct Grown {
    trunk: f32,
    scripts: f32,
    candidates: f32,
    meaning: f32,
}

pub struct Tree {
    segment: usize,
    candidate: usize,
    spot: Spot,
    pub word: &'static str,
    grown: Grown,
    wanted: Grown,
    cursor: [Spring; 4],
    shown: f32,
    path: f32,
    goal: (Spot, usize),
    pub width: Spring,
    pub height: Spring,
    /// 別の文節へ移る途中(古い枝が縮み切る時)
    replant: Option<(f64, usize)>,
    pub text_shown: f32,
}

fn spot(place: Spot, segment: usize) -> [f32; 4] {
    let part = &SEGMENTS[segment];
    match place {
        Spot::Segment => [part.stop - 11.6, 66.0, part.width + 9.0, 24.0],
        Spot::Candidate(index) => [part.stop + 9.6, 122.3 + index as f32 * 28.0, 158.0, 24.0],
        Spot::Script(index) => [part.stop + 10.0 + index as f32 * 43.0, 9.0, 34.0, 21.0],
        Spot::Station(index) => [part.stop + 176.0 + index as f32 * 35.5, 136.0, 32.0, 19.0],
    }
}

fn row_y(index: usize) -> f32 {
    134.3 + index as f32 * 28.0
}

impl Tree {
    pub fn new() -> Self {
        Self {
            segment: 1,
            candidate: 1,
            spot: Spot::Segment,
            word: "取る",
            grown: Grown::default(),
            wanted: Grown {
                trunk: 1.0,
                ..Grown::default()
            },
            cursor: spot(Spot::Segment, 1).map(|value| Spring::new(value, 420.0, 33.0)),
            shown: 0.0,
            path: 162.0,
            goal: (Spot::Segment, 1),
            width: Spring::new(150.0, 260.0, 30.0),
            height: Spring::new(116.0, 260.0, 30.0),
            replant: None,
            text_shown: 0.0,
        }
    }

    /// 動かさずに見せる形
    pub fn still(meaning: bool) -> Self {
        let mut tree = Self::new();
        let full = Grown {
            trunk: 1.0,
            scripts: 1.0,
            candidates: 1.0,
            meaning: if meaning { 1.0 } else { 0.0 },
        };
        tree.grown = full;
        tree.wanted = full;
        tree.word = "撮る";
        tree.spot = Spot::Candidate(1);
        tree.goal = (tree.spot, 1);
        for (spring, value) in tree.cursor.iter_mut().zip(spot(tree.spot, 1)) {
            spring.set(value);
        }
        tree.shown = 1.0;
        tree.path = row_y(1);
        tree.text_shown = 1.0;
        let (width, height) = tree.wanted_size();
        tree.width.set(width);
        tree.height.set(height);
        tree
    }

    pub fn grow_candidates(&mut self) {
        self.wanted.candidates = 1.0;
    }

    pub fn grow_scripts(&mut self) {
        self.wanted.scripts = 1.0;
    }

    /// 順の index 番目へ移り，見せておく長さ(ミリ秒)を返す
    pub fn tour(&mut self, index: usize, long: bool, now: f64) -> f64 {
        let steps: &[Step] = if long { &LONG_TOUR } else { &SHORT_TOUR };
        let (place, segment, word, meaning, length) = steps[index % steps.len()];
        if segment != self.segment {
            self.wanted.candidates = 0.0;
            self.wanted.scripts = 0.0;
            self.grown.candidates = self.grown.candidates.min(0.6);
            self.grown.scripts = self.grown.scripts.min(0.6);
            self.replant = Some((now + 190.0, segment));
        }
        self.spot = place;
        if let Spot::Candidate(index) = place {
            self.candidate = index;
        }
        self.word = word;
        self.wanted.meaning = if meaning { 1.0 } else { 0.0 };
        self.goal = (place, segment);
        length
    }

    fn wanted_size(&self) -> (f32, f32) {
        let part = &SEGMENTS[self.segment];
        let open = self.grown.candidates > 0.01 || self.wanted.candidates > 0.0;
        if self.wanted.meaning > 0.0 && self.grown.meaning > 0.01 {
            (500.0, 283.0)
        } else if open {
            (
                part.stop + 183.0,
                262.0 - (4 - part.candidates.len()) as f32 * 28.0,
            )
        } else {
            (150.0, 116.0)
        }
    }

    /// 選んでいるのが後ろの文節か(文の下線に使う)
    pub fn on_second(&self) -> bool {
        self.segment == 1
    }

    pub fn step(&mut self, seconds: f32, now: f64) {
        if let Some((at, segment)) = self.replant {
            if now >= at {
                self.replant = None;
                self.segment = segment;
                self.candidate = SEGMENTS[segment].chosen;
                self.grown.candidates = 0.0;
                self.grown.scripts = 0.0;
                self.wanted.candidates = 1.0;
                self.wanted.scripts = 1.0;
            }
        }
        let grow = |value: &mut f32, goal: f32, rate: f32| {
            let pace = if goal > *value {
                0.35 + 1.3 * (std::f32::consts::PI * value.clamp(0.06, 0.97)).sin()
            } else {
                2.6
            };
            let change = seconds * rate * pace;
            *value = if (goal - *value).abs() <= change {
                goal
            } else {
                *value + change * (goal - *value).signum()
            };
        };
        grow(&mut self.grown.trunk, self.wanted.trunk, 3.4);
        grow(&mut self.grown.candidates, self.wanted.candidates, 2.5);
        grow(&mut self.grown.scripts, self.wanted.scripts, 2.6);
        grow(&mut self.grown.meaning, self.wanted.meaning, 1.9);
        let follow = |value: &mut f32, goal: f32, rate: f32| {
            *value += (goal - *value) * (seconds * rate).min(1.0)
        };
        follow(
            &mut self.shown,
            if self.grown.trunk > 0.9 { 1.0 } else { 0.0 },
            12.0,
        );
        follow(&mut self.path, row_y(self.candidate), 16.0);
        self.text_shown = (self.text_shown + seconds * 4.0).min(1.0);
        for (spring, goal) in self.cursor.iter_mut().zip(spot(self.goal.0, self.goal.1)) {
            spring.goal = goal;
        }
        (self.width.goal, self.height.goal) = self.wanted_size();
        for _ in 0..2 {
            for spring in self
                .cursor
                .iter_mut()
                .chain([&mut self.width, &mut self.height])
            {
                spring.step(seconds / 2.0);
            }
        }
    }

    pub fn paint(&self, pen: &mut Pen, look: &Look) {
        let part = &SEGMENTS[self.segment];
        let (stop, count) = (part.stop, part.candidates.len());
        let last = row_y(count - 1);
        let cursor: [f32; 4] = std::array::from_fn(|index| self.cursor[index].value);
        // 選ぶ所の四角が重なっている割合(字の色を替える)
        let over = |place: [f32; 4]| {
            1.0 - ((cursor[0] - place[0]).abs() + (cursor[1] - place[1]).abs()) / 16.0 > 0.5
        };
        let corner = if look.square { 0.0 } else { 7.0 };
        let soft = if look.square { 0.85 } else { 0.26 };
        pen.trace(
            &[(SEGMENTS[0].stop, 100.0), (SEGMENTS[1].stop, 100.0)],
            self.grown.trunk,
            look.line,
            1.5,
        );
        pen.trace(
            &[
                (stop, 66.0),
                (stop, 44.0),
                (stop + 1.0, 40.0),
                (stop + 4.0, 37.0),
                (stop + 8.0, 36.0),
                (stop + 115.0, 36.0),
            ],
            self.grown.scripts,
            look.line,
            1.5,
        );
        pen.trace(
            &[(stop, 100.0), (stop, last)],
            self.grown.candidates,
            look.line,
            1.5,
        );
        let reach = (last - 100.0) * self.grown.candidates;
        pen.trace(
            &[
                (stop, 100.0),
                (stop, 100.0 + (self.path - 100.0).min(reach).max(0.01)),
            ],
            1.0,
            look.selection,
            2.0,
        );
        let row = row_y(self.candidate);
        let meaning = if self.segment == 1 {
            self.grown.meaning
        } else {
            0.0
        };
        if meaning > 0.01 {
            pen.trace(
                &[(stop + 167.0, row), (stop + 267.0, row)],
                meaning * 2.0,
                look.line,
                1.5,
            );
            pen.trace(
                &[(stop + 191.0, row), (stop + 191.0, 244.0)],
                meaning * 2.0 - 1.0,
                look.line,
                1.5,
            );
        }
        let segment_place = spot(Spot::Segment, self.segment);
        if self.spot != Spot::Segment {
            pen.block(
                segment_place,
                corner,
                look.selection.with_alpha(soft * self.grown.trunk),
            );
        }
        if !matches!(self.spot, Spot::Candidate(_)) && self.grown.candidates > 0.9 {
            pen.block(
                spot(Spot::Candidate(self.candidate), self.segment),
                corner,
                look.selection
                    .with_alpha(soft * (self.grown.candidates - 0.9) * 10.0),
            );
        }
        pen.block(cursor, corner, look.selection.with_alpha(self.shown));
        let ink = |on: bool| if on { look.selection_text } else { look.text };
        for (index, other) in SEGMENTS.iter().enumerate() {
            let on = index == self.segment;
            let shown = (self.grown.trunk * 2.0 - index as f32).clamp(0.0, 1.0);
            let text = if index == 1 {
                self.word
            } else {
                other.candidates[other.chosen]
            };
            pen.label(
                text,
                other.x,
                78.7,
                15.0,
                500,
                ink(on && (over(segment_place) || look.square)),
                shown,
                look.serif,
            );
            pen.stop(other.stop, 100.0, look, on, on, shown);
        }
        for (index, text) in part.scripts.iter().enumerate() {
            let shown = (self.grown.scripts * 4.0 - 1.0 - index as f32).clamp(0.0, 1.0);
            let x = stop + index as f32 * 43.0;
            let (here, passed) = match self.spot {
                Spot::Script(at) => (at == index, at >= index),
                _ => (false, false),
            };
            pen.label(
                text,
                x + 14.5,
                20.0,
                if self.segment == 1 { 11.0 } else { 9.0 },
                400,
                ink(over(spot(Spot::Script(index), self.segment))),
                shown,
                look.serif,
            );
            pen.stop(x + 17.5, 36.0, look, passed, here, shown);
        }
        for (index, text) in part.candidates.iter().enumerate() {
            let shown =
                (self.grown.candidates * (count + 1) as f32 - index as f32 - 0.6).clamp(0.0, 1.0);
            let on = over(spot(Spot::Candidate(index), self.segment))
                || look.square && index == self.candidate;
            let (y, slide) = (row_y(index), (1.0 - shown) * -10.0);
            if !look.square {
                pen.badge(
                    [stop + 13.5 + slide, y - 7.8, 15.6, 15.6],
                    4.5,
                    look,
                    on,
                    shown,
                );
            }
            pen.label(
                NUMBERS[index],
                stop + 18.3 + slide,
                y,
                10.5,
                600,
                if on { look.selection_text } else { look.detail },
                shown,
                false,
            );
            pen.label(
                text,
                stop + 37.8 + slide,
                y,
                15.0,
                500,
                ink(on),
                shown,
                look.serif,
            );
            pen.stop(
                stop,
                y,
                look,
                index <= self.candidate,
                index == self.candidate,
                shown,
            );
        }
        if self.grown.candidates > 0.95 {
            let up = (4 - count) as f32 * 28.0;
            for (y, color) in [(240.4, look.selection), (248.0, look.line)] {
                pen.block(
                    [stop - 2.0, y - 2.0 - up, 4.0, 4.0],
                    if look.square { 0.0 } else { 2.0 },
                    color,
                );
            }
        }
        if meaning > 0.01 {
            let shown = |order: f32| (meaning * 6.0 - order).clamp(0.0, 1.0);
            for (index, (text, left, at)) in STATIONS.iter().enumerate() {
                let here = self.spot == Spot::Station(index);
                pen.label(
                    text,
                    stop + left,
                    146.0,
                    11.0,
                    400,
                    ink(over(spot(Spot::Station(index), 1))),
                    shown(index as f32 * 0.6),
                    look.serif,
                );
                pen.stop(stop + at, row, look, here, here, shown(index as f32 * 0.6));
            }
            pen.frame(
                [stop + 199.5, 171.0, 28.0, 15.5],
                if look.square { 0.0 } else { 4.0 },
                look.line.with_alpha(shown(3.0)),
            );
            pen.label(
                "動詞",
                stop + 203.5,
                178.7,
                10.0,
                400,
                look.text,
                shown(3.0),
                look.serif,
            );
            for (index, (text, example, y)) in MEANINGS.iter().enumerate() {
                let order = index as f32;
                pen.stop(stop + 191.0, *y, look, false, false, shown(3.6 + order));
                pen.label(
                    text,
                    stop + 199.5,
                    *y,
                    12.8,
                    400,
                    look.text,
                    shown(3.6 + order),
                    look.serif,
                );
                pen.label(
                    example,
                    stop + 199.5,
                    y + 18.0,
                    10.9,
                    400,
                    look.text,
                    shown(4.0 + order),
                    look.serif,
                );
            }
        }
    }
}

const NUMBERS: [&str; 5] = ["1", "2", "3", "4", "5"];

/// 一覧(文節の一覧と，文全体の一覧)
pub struct List {
    grown: f32,
    pub row: usize,
    bar: Spring,
}

impl List {
    pub const SIZE: (f32, f32) = (272.0, 247.0);

    pub fn new() -> Self {
        Self {
            grown: 0.0,
            row: 0,
            bar: Spring::new(70.0, 420.0, 33.0),
        }
    }

    pub fn still() -> Self {
        Self {
            grown: 1.0,
            ..Self::new()
        }
    }

    pub fn step(&mut self, seconds: f32) {
        self.grown = (self.grown + seconds * 1.7).min(1.0);
        self.bar.goal = 70.0 + self.row as f32 * 28.0;
        self.bar.step(seconds / 2.0);
        self.bar.step(seconds / 2.0);
    }

    pub fn paint(&self, pen: &mut Pen, look: &Look, rows: &[&str; 5], variants: &[String]) {
        let line = (self.grown * 2.0).min(1.0) * (Self::SIZE.0 - 26.0);
        let mut left = 17.0;
        for text in variants.iter().take(5) {
            pen.label(
                text,
                left,
                23.0,
                12.0,
                400,
                look.text,
                self.grown * 6.0,
                look.serif,
            );
            left += if text.chars().any(|c| ('\u{FF66}'..='\u{FF9F}').contains(&c)) {
                32.0
            } else {
                54.0
            };
        }
        pen.block([13.0, 45.0, line, 1.0], 0.0, look.line);
        pen.block([13.0, 206.0, line, 1.0], 0.0, look.line);
        pen.block(
            [13.0, self.bar.value - 12.0, Self::SIZE.0 - 26.0, 24.0],
            if look.square { 0.0 } else { 7.0 },
            look.selection.with_alpha((self.grown * 3.0).min(1.0)),
        );
        for (index, text) in rows.iter().enumerate() {
            let shown = (self.grown * 7.0 - index as f32 - 0.5).clamp(0.0, 1.0);
            let y = 70.0 + index as f32 * 28.0;
            let on = (self.bar.value - y).abs() < 13.0;
            let y = y + (1.0 - shown) * 8.0;
            pen.badge([17.0, y - 8.0, 16.0, 16.0], 8.0, look, on, shown);
            pen.label(
                NUMBERS[index],
                21.8,
                y,
                10.5,
                600,
                if on { look.selection_text } else { look.text },
                shown,
                false,
            );
            pen.label(
                text,
                41.0,
                y,
                15.0,
                500,
                if on { look.selection_text } else { look.text },
                shown,
                look.serif,
            );
        }
        let shown = (self.grown * 7.0 - 5.0).clamp(0.0, 1.0);
        for (left, width, key, name) in [
            (17.0, 60.0, "Shift+Space", "文字種"),
            (124.0, 36.0, "Alt+↓", "表形式"),
        ] {
            pen.frame([left, 219.0, width, 16.0], 4.0, look.line.with_alpha(shown));
            pen.label(key, left + 5.0, 227.0, 9.0, 400, look.text, shown, false);
            pen.label(
                name,
                left + width + 5.0,
                227.0,
                11.5,
                400,
                look.text,
                shown,
                look.serif,
            );
        }
        pen.label(
            ["1 / 12", "2 / 12", "3 / 12", "4 / 12", "5 / 12"][self.row.min(4)],
            222.0,
            227.0,
            11.5,
            400,
            look.text,
            shown,
            false,
        );
    }
}

/// 候補ウィンドウの座標(1 倍)で受け取り，画面の位置に置いて描く
pub struct Pen<'a> {
    pub canvas: &'a mut dyn Canvas,
    pub x: f32,
    pub y: f32,
    pub scale: f32,
}

impl Pen<'_> {
    fn place(&self, area: [f32; 4]) -> Rect {
        Rect::new(
            self.x + area[0] * self.scale,
            self.y + area[1] * self.scale,
            area[2] * self.scale,
            area[3] * self.scale,
        )
    }

    fn block(&mut self, area: [f32; 4], corner: f32, color: Color) {
        self.canvas
            .fill_round(self.place(area), corner * self.scale, color);
    }

    fn frame(&mut self, area: [f32; 4], corner: f32, color: Color) {
        self.canvas
            .stroke_round(self.place(area), corner * self.scale, self.scale, color);
    }

    fn badge(&mut self, area: [f32; 4], corner: f32, look: &Look, on: bool, shown: f32) {
        const LIT: Color = Color {
            red: 1.0,
            green: 1.0,
            blue: 1.0,
            alpha: 0.26,
        };
        const QUIET: Color = Color {
            red: 0.5,
            green: 0.5,
            blue: 0.59,
            alpha: 0.22,
        };
        self.block(area, corner, if on { LIT } else { QUIET }.with_alpha(shown));
        if !on && corner < 8.0 {
            self.frame(area, corner, look.line.with_alpha(shown));
        }
    }

    #[allow(clippy::too_many_arguments)]
    fn label(
        &mut self,
        text: &str,
        left: f32,
        middle: f32,
        size: f32,
        weight: u16,
        color: Color,
        shown: f32,
        serif: bool,
    ) {
        if shown <= 0.01 {
            return;
        }
        let size = size * self.scale;
        let style = TextStyle::Window {
            size: (size * 10.0).round() as u16,
            weight,
            serif,
        };
        let height = size * 2.0;
        let area = Rect::new(
            self.x + left * self.scale,
            self.y + middle * self.scale - height / 2.0,
            super::WINDOW.width,
            height,
        );
        self.canvas
            .text(area, text, style, color.with_alpha(shown), TextLayout::LINE);
    }

    fn stop(&mut self, x: f32, y: f32, look: &Look, passed: bool, here: bool, shown: f32) {
        if shown <= 0.02 {
            return;
        }
        let radius = if here { 5.0 } else { 4.2 } * shown.min(1.0);
        let corner = if look.square { 0.0 } else { radius };
        let ring = if passed { look.selection } else { look.line };
        self.block(
            [x - radius, y - radius, radius * 2.0, radius * 2.0],
            corner,
            ring,
        );
        if !here {
            let inner = (radius - 1.5).max(0.0);
            self.block(
                [x - inner, y - inner, inner * 2.0, inner * 2.0],
                if look.square { 0.0 } else { inner },
                look.surface,
            );
        }
    }

    /// 折れ線を，長さの割合 share まで引く
    fn trace(&mut self, points: &[(f32, f32)], share: f32, color: Color, width: f32) {
        if share <= 0.0 {
            return;
        }
        let length = |a: (f32, f32), b: (f32, f32)| (b.0 - a.0).hypot(b.1 - a.1);
        let mut left = points
            .windows(2)
            .map(|pair| length(pair[0], pair[1]))
            .sum::<f32>()
            * share.min(1.0);
        let mut line = vec![points[0]];
        for pair in points.windows(2) {
            if left <= 0.0 {
                break;
            }
            let step = length(pair[0], pair[1]).max(1e-3);
            let t = (left / step).min(1.0);
            line.push((
                pair[0].0 + (pair[1].0 - pair[0].0) * t,
                pair[0].1 + (pair[1].1 - pair[0].1) * t,
            ));
            left -= step;
        }
        let line: Vec<(f32, f32)> = line
            .iter()
            .map(|point| (self.x + point.0 * self.scale, self.y + point.1 * self.scale))
            .collect();
        self.canvas.stroke_line(&line, width * self.scale, color);
    }

    /// ウィンドウの地と枠と，にじむ影
    pub fn window(&mut self, width: f32, height: f32, look: &Look) {
        let corner = if look.square { 0.0 } else { 12.0 };
        let area = self.place([0.0, 0.0, width, height]);
        super::soft_shadow(self.canvas, area, corner * self.scale, 30.0, 24.0, 0.42);
        self.block([0.0, 0.0, width, height], corner, look.surface);
        self.frame([0.0, 0.0, width, height], corner, look.frame);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 木は決めた順にたどり大きさが中身に合う() {
        let mut tree = Tree::new();
        tree.grow_candidates();
        tree.grow_scripts();
        let mut now = 0.0;
        for index in 0..LONG_TOUR.len() * 2 {
            let length = tree.tour(index, true, now);
            for _ in 0..(length / 16.0) as usize {
                now += 16.0;
                tree.step(0.016, now);
            }
            let (width, height) = tree.wanted_size();
            assert!(
                (tree.width.value - width).abs() < 60.0
                    && (tree.height.value - height).abs() < 60.0,
                "{index}"
            );
        }
        assert!(tree.on_second());
    }

    #[test]
    fn 止まった形は初めから広がっている() {
        let tree = Tree::still(true);
        assert_eq!((tree.width.value, tree.height.value), (500.0, 283.0));
        assert_eq!(tree.word, "撮る");
    }
}
