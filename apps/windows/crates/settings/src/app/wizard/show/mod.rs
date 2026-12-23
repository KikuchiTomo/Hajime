#![forbid(unsafe_code)]

//! 初期設定ウィザードの舞台: 光の面でできた液体の窓と，始まり・ページの移り変わり・終わりの動き．
//! 見本は design/onboarding の外にある HTML で，利用者と決めた(2026-12-23)．動きの式と数は，見本と同じにしてある．
//! 座標は，窓が (150, 88) から 900 × 600 に来る 1200 × 760 の舞台で数える．画面がこれより広ければ，まわりも暗い舞台にする

pub mod field;
pub mod glyph;
pub mod lettering;
pub mod motion;
pub mod real;
pub mod ribbon;
pub mod word;

use self::field::{Blob, Flood, Light, Palette, Ripple, Shape, CENTER};
use self::glyph::Faces;
use self::motion::{Agenda, Chance, Spring};
use self::real::{List, Tree};
use self::ribbon::Ribbon;
use self::word::{Place, Word};
use crate::app::paint::{Affine, Canvas, Picture};
use crate::app::theme::Color;
use crate::layout::Rect;
use std::rc::Rc;

/// 舞台の大きさ
pub const STAGE: (f32, f32) = (1200.0, 760.0);
/// 窓の左上と大きさ
pub const WINDOW: Rect = Rect {
    x: 150.0,
    y: 88.0,
    width: 900.0,
    height: 600.0,
};
/// 暗い舞台の色
pub const BACKDROP: Color = Color {
    red: 0.0235,
    green: 0.0275,
    blue: 0.102,
    alpha: 1.0,
};
const PAPER: Color = Color {
    red: 0.996,
    green: 0.992,
    blue: 0.982,
    alpha: 1.0,
};

/// 絵文字・矢印・キーの記号のように，OS の書体で描く字か(書体に無い字を調べるテストで使う)
#[cfg(test)]
pub fn is_pictograph(character: char) -> bool {
    matches!(character, '\u{2190}'..='\u{21FF}' | '\u{2300}'..='\u{23FF}' | '\u{2460}'..='\u{27BF}' | '\u{27F0}'..='\u{27FF}' | '\u{2B00}'..='\u{2BFF}' | '\u{200D}' | '\u{FE00}'..='\u{FE0F}' | '\u{1F000}'..)
        || "鯘鯝鯥鯧鯪鯫".contains(character)
}

/// 窓に載せるページの種類
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Scene {
    Hero,
    Switch,
    Style,
    Live,
    View,
    Theme,
    Updates,
    Done,
    /// 機能の紹介(章とページの番号と，組み立て)
    Tour {
        chapter: usize,
        page: usize,
        layout: Layout,
    },
}

/// 機能の紹介のページの組み立て
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Layout {
    /// 実演を窓いっぱいに見せ，設定は下のボタンで選ぶ
    Open,
    /// 実演の右か左に，設定を並べる白い面を置く
    Right,
    Left,
}

impl Scene {
    pub fn of(page: &str, chapter: usize, index: usize, layout: Layout) -> Self {
        match page {
            "welcome" => Scene::Hero,
            "switch" => Scene::Switch,
            "style" => Scene::Style,
            "live" => Scene::Live,
            "view" => Scene::View,
            "theme" => Scene::Theme,
            "updates" => Scene::Updates,
            "ready" => Scene::Done,
            _ => Scene::Tour {
                chapter,
                page: index,
                layout,
            },
        }
    }

    /// 日の高さ(光の面の色の置き方)
    fn day(self) -> f32 {
        match self {
            Scene::Hero => 0.3,
            Scene::Switch => 0.38,
            Scene::Style => 0.5,
            Scene::Live => 0.26,
            Scene::View => 0.62,
            Scene::Theme => 0.44,
            Scene::Updates => 0.16,
            Scene::Done => 0.9,
            // 同じ章でも，ページごとに日の高さを変える
            Scene::Tour { page, .. } => [0.3, 0.52, 0.2, 0.66, 0.4, 0.12, 0.58, 0.34][page % 8],
        }
    }

    /// 白い面の中心と半分の大きさ．無いページでは None
    fn card(self, japanese: bool) -> Option<[f32; 4]> {
        match self {
            Scene::Switch => Some([if japanese { 822.0 } else { 378.0 }, 369.0, 216.0, 189.0]),
            Scene::Done => Some([788.0, 388.0, 250.0, 288.0]),
            Scene::Tour {
                layout: Layout::Right,
                ..
            } => Some([814.0, 388.0, 224.0, 288.0]),
            Scene::Tour {
                layout: Layout::Left,
                ..
            } => Some([386.0, 388.0, 224.0, 288.0]),
            _ => None,
        }
    }
}

const fn rgb(value: u32) -> field::Rgb3 {
    [
        ((value >> 16) & 255) as f32 / 255.0,
        ((value >> 8) & 255) as f32 / 255.0,
        (value & 255) as f32 / 255.0,
    ]
}

const fn palette(colors: [u32; 4]) -> Palette {
    [
        rgb(colors[0]),
        rgb(colors[1]),
        rgb(colors[2]),
        rgb(colors[3]),
    ]
}

/// テーマごとの光の面の色(テーマの選択肢の順)
pub const THEMES: [Palette; 10] = [
    palette([0x2B1FC4, 0x7A63FF, 0xFF6B7E, 0xFFC7A0]),
    palette([0x1E33D6, 0x5F86FF, 0xA6D0FF, 0xF0DBFF]),
    palette([0x141A4A, 0x3E49B0, 0x98A2FF, 0xFF9E85]),
    palette([0x5B6B86, 0x93A3B8, 0xCDD3DB, 0xF2E6D8]),
    palette([0x2A0A5E, 0x7A2A9E, 0xFF3F9B, 0xFFC766]),
    palette([0xA8323C, 0xE8705A, 0xF6B07C, 0xFCE6BC]),
    palette([0x45109A, 0xC527B0, 0xFF5A9D, 0x74E8EE]),
    palette([0x0A5A45, 0x2FA06C, 0xA9DD86, 0xF8EA94]),
    palette([0x2F5880, 0x78A9C8, 0xCFE0E0, 0xFAD5B8]),
    palette([0x101014, 0x4A4A55, 0x00A5B8, 0xFFE600]),
];
const RAIN: Palette = palette([0x173A9E, 0x4A7FE0, 0x8FB9EC, 0xC9DDF2]);
const SUN: Palette = palette([0xE8472B, 0xFF8A3A, 0xFFBE55, 0xFFE9AE]);
const NIGHT: Palette = palette([0x080C38, 0x242A85, 0x5B4FC0, 0xB7A2F0]);
const STILL: Palette = palette([0x3C3C49, 0x63636F, 0x8B8B97, 0xB4B4BE]);

/// ライブ変換のページで打つ文．かなのままの並びと，変換した並び・その意味の色・日の高さ
struct Sentence {
    world: Palette,
    day: f32,
    plain: &'static [&'static str],
    live: &'static [&'static str],
}

const SENTENCES: [Sentence; 3] = [
    Sentence {
        world: RAIN,
        day: 0.42,
        plain: &[
            "あ",
            "あs",
            "あさ",
            "あさh",
            "あさは",
            "あさはあ",
            "あさはあm",
            "あさはあめ",
        ],
        live: &[
            "あ",
            "あs",
            "あさ",
            "あさh",
            "朝は",
            "朝はあ",
            "朝はあm",
            "朝はあめ",
            "朝は雨",
        ],
    },
    Sentence {
        world: SUN,
        day: 0.8,
        plain: &[
            "ひ",
            "ひr",
            "ひる",
            "ひるh",
            "ひるは",
            "ひるはh",
            "ひるはは",
            "ひるははr",
            "ひるははれ",
        ],
        live: &[
            "ひ",
            "ひr",
            "ひる",
            "ひるh",
            "昼は",
            "昼はh",
            "昼はは",
            "昼ははr",
            "昼ははれ",
            "昼は晴れ",
        ],
    },
    Sentence {
        world: NIGHT,
        day: 0.2,
        plain: &[
            "よ",
            "よr",
            "よる",
            "よるh",
            "よるは",
            "よるはh",
            "よるはほ",
            "よるはほs",
            "よるはほし",
        ],
        live: &[
            "よ",
            "よr",
            "よる",
            "よるh",
            "夜は",
            "夜はh",
            "夜はほ",
            "夜はほs",
            "夜はほし",
            "夜は星",
        ],
    },
];

/// 入力方式のページで打つキー(番号)と，出る文字
pub const TYPING: [&[(usize, &str)]; 5] = [
    &[(4, "t"), (8, "と"), (17, "とk"), (7, "とき")],
    &[(11, "と"), (14, "とき")],
    &[(4, "t"), (7, "ti"), (26, "tim"), (2, "time")],
    &[(4, "t"), (7, "ti"), (26, "tim"), (2, "time")],
    &[(16, "と"), (17, "とき")],
];

/// ページが今の設定から受け取る値
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct Facts {
    pub style: usize,
    pub live: bool,
    pub view: usize,
    pub theme: usize,
    pub updates: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Phase {
    Intro,
    Open,
    Ending,
    Closed,
}

/// 時が来たら起こすこと
#[derive(Debug, Clone, PartialEq)]
enum Cue {
    CaretOn,
    CaretSweep,
    CaretOff,
    Swell,
    Arrive,
    Slow,
    Quick,
    Scatter,
    Gather(usize, (f32, f32)),
    Form,
    Land,
    Enter,
    Say(&'static str, Place),
    Pop(f32, f32),
    Flip,
    Press(usize, &'static str),
    Release,
    Retype,
    Utter(&'static str, bool, bool),
    Become(usize),
    Calm,
    Hush,
    Tell(usize),
    Candidates,
    Scripts,
    Tour(usize),
    Roll(usize),
    Fresh,
    Arrived,
    Notify,
    Melt,
    Swirl,
    Letter,
    Launch,
}

/// 終わりに飛ぶ「あ」
#[derive(Debug, Clone, Copy)]
struct Letter {
    x: f32,
    y: f32,
    scale: Spring,
    wide: f32,
    tall: f32,
    alpha: f32,
    flight: Option<f32>,
}

pub struct Theatre {
    pub faces: Rc<Faces>,
    pub phase: Phase,
    pub scene: Scene,
    next_scene: Scene,
    calm: bool,
    facts: Facts,
    chance: Chance,
    agenda: Agenda<Cue>,
    now: f64,
    /// 舞台の中の秒(ゆっくりになる所がある)と，その速さ
    time: f32,
    pace: f32,
    pace_goal: f32,
    united: Spring,
    card: [Spring; 4],
    light_x: Spring,
    light_width: Spring,
    day: Spring,
    night: Spring,
    shift: [Spring; 2],
    zoom: Spring,
    energy: f32,
    flash: f32,
    sway: f32,
    seed: f32,
    blobs: [Blob; 10],
    ripples: Vec<Ripple>,
    colors: Palette,
    flood: Option<(f32, f32, f32, Palette)>,
    word: Word,
    ribbon: Option<Ribbon>,
    letter: Option<Letter>,
    target: (f32, f32),
    visible: bool,
    sky: Picture,
    halo: Picture,
    /// ページを見せ始めた時と，隠し始めた時
    pub entered: f64,
    pub left: Option<f64>,
    // ---- ページごとの様子
    pub japanese: bool,
    pub flipped: f64,
    pub typed: &'static str,
    pub lit: Option<usize>,
    pub tree: Tree,
    pub list: List,
    /// 開いているテーマの帯の左の端
    pub slot: f32,
    /// 新しい版の数字に替え始めた時
    pub renewed: Option<f64>,
    pub notified: Option<f64>,
}

impl Theatre {
    pub fn new(seed: u64, calm: bool) -> Option<Self> {
        let mut chance = Chance::new(seed);
        Some(Self {
            faces: Rc::new(Faces::load()?),
            phase: Phase::Open,
            scene: Scene::Hero,
            next_scene: Scene::Hero,
            calm,
            facts: Facts::default(),
            agenda: Agenda::default(),
            now: 0.0,
            time: 0.0,
            pace: 1.0,
            pace_goal: 1.0,
            united: Spring::new(1.0, 60.0, 9.0),
            card: [
                Spring::new(980.0, 78.0, 11.5),
                Spring::new(630.0, 78.0, 12.0),
                Spring::new(0.0, 78.0, 11.5),
                Spring::new(0.0, 78.0, 12.0),
            ],
            light_x: Spring::new(600.0, 60.0, 13.0),
            light_width: Spring::new(450.0, 60.0, 13.0),
            day: Spring::new(0.3, 9.0, 5.4),
            night: Spring::new(0.0, 90.0, 19.0),
            shift: [Spring::new(0.0, 170.0, 11.0), Spring::new(0.0, 170.0, 11.0)],
            zoom: Spring::new(1.0, 120.0, 11.0),
            energy: 0.0,
            flash: 0.0,
            sway: 60.0,
            seed: chance.between(0.0, 40.0),
            blobs: [Blob {
                x: CENTER.0,
                y: CENTER.1,
                goal: CENTER,
                drag: 6.0,
                growth: 9.0,
                ..Blob::default()
            }; 10],
            ripples: Vec::new(),
            colors: THEMES[0],
            flood: None,
            word: Word::new(),
            ribbon: None,
            letter: None,
            target: (1048.0, 17.0),
            visible: true,
            sky: Picture::default(),
            halo: Picture::default(),
            entered: 0.0,
            left: None,
            japanese: false,
            flipped: f64::NEG_INFINITY,
            typed: "",
            lit: None,
            tree: Tree::new(),
            list: List::new(),
            slot: 0.0,
            renewed: None,
            notified: None,
            chance,
        })
    }

    pub fn calm(&self) -> bool {
        self.calm
    }

    /// 動きを減らす設定が変わった
    pub fn set_calm(&mut self, calm: bool) {
        if self.calm != calm {
            self.calm = calm;
            if calm {
                self.settle(self.next_scene);
            }
        }
    }

    fn after(&mut self, milliseconds: f64, cue: Cue) {
        self.agenda.add(self.now + milliseconds, cue);
    }

    /// 始まりの場面から見せる
    pub fn start(&mut self, now: f64) {
        self.now = now;
        if self.calm {
            self.settle(Scene::Hero);
            return;
        }
        self.agenda.clear();
        self.phase = Phase::Intro;
        self.scene = Scene::Hero;
        self.next_scene = Scene::Hero;
        self.united = Spring::new(0.0, 60.0, 9.0);
        self.night.set(1.0);
        self.day.set(-0.32);
        self.day.tune(-0.2, 5.0, 4.4);
        self.sway = 26.0;
        self.word.set(&self.faces, "", Place::Hero);
        self.ribbon = Some(Ribbon::new(&self.faces, &mut self.chance));
        self.after(3150.0, Cue::CaretOn);
        self.after(4000.0, Cue::CaretSweep);
        self.after(5000.0, Cue::CaretOff);
        self.after(6000.0, Cue::Swell);
        self.after(6300.0, Cue::Arrive);
    }

    /// 始まりの場面を飛ばす(押したとき)
    pub fn hurry(&mut self, now: f64) {
        self.now = now;
        if self.phase == Phase::Intro {
            self.arrive();
        }
    }

    /// 動かさずに，scene の落ち着いた形にする
    pub fn settle(&mut self, scene: Scene) {
        self.agenda.clear();
        self.phase = Phase::Open;
        self.scene = scene;
        self.next_scene = scene;
        self.united = Spring::new(1.0, 60.0, 9.0);
        self.night.set(0.0);
        self.day.set(scene.day());
        self.zoom.set(1.0);
        self.shift.iter_mut().for_each(|spring| spring.set(0.0));
        self.ribbon = None;
        self.letter = None;
        self.flood = None;
        self.ripples.clear();
        (self.energy, self.flash) = (0.0, 0.0);
        self.left = None;
        self.entered = f64::NEG_INFINITY;
        self.place_card(true);
        self.colors = self.scene_colors(scene);
        let (text, place) = Self::title(scene);
        self.word.set(&self.faces, text, place);
        self.typed = TYPING[self.facts.style.min(4)]
            .last()
            .map_or("", |last| last.1);
        self.tree = Tree::still(scene == Scene::View);
        self.list = List::still();
        self.slot = self.slot_x();
        self.renewed = self.facts.updates.then_some(f64::NEG_INFINITY);
        self.notified = None;
        if scene == Scene::Live {
            self.show_sentence_still();
        }
    }

    fn show_sentence_still(&mut self) {
        let sentence = &SENTENCES[0];
        let texts = if self.facts.live {
            sentence.live
        } else {
            sentence.plain
        };
        self.colors = if self.facts.live {
            sentence.world
        } else {
            STILL
        };
        self.word
            .set(&self.faces, texts[texts.len() - 1], Place::Live);
    }

    fn title(scene: Scene) -> (&'static str, Place) {
        match scene {
            Scene::Hero => ("始める", Place::Hero),
            Scene::Done => ("完了", Place::Done),
            _ => ("", Place::Done),
        }
    }

    fn scene_colors(&self, scene: Scene) -> Palette {
        match scene {
            Scene::Tour { chapter, .. } => CHAPTERS[chapter % CHAPTERS.len()],
            _ => THEMES[self.facts.theme.min(THEMES.len() - 1)],
        }
    }

    fn slot_x(&self) -> f32 {
        46.0 + self.facts.theme as f32 * 54.0
    }

    /// 白い面を，今のページの形へ動かす
    fn place_card(&mut self, at_once: bool) {
        let goal = self.scene.card(self.japanese).unwrap_or([
            self.card[0].value,
            self.card[1].value,
            0.0,
            0.0,
        ]);
        let light = match self.scene {
            Scene::Done
            | Scene::Tour {
                layout: Layout::Right,
                ..
            } => (344.0, 230.0),
            Scene::Tour {
                layout: Layout::Left,
                ..
            } => (856.0, 230.0),
            _ => (600.0, 450.0),
        };
        for (spring, value) in self.card.iter_mut().zip(goal) {
            spring.goal = value;
            if at_once {
                spring.set(value);
            }
        }
        self.light_x.goal = light.0;
        self.light_width.goal = light.1;
        if at_once {
            self.light_x.set(light.0);
            self.light_width.set(light.1);
        }
    }

    fn ripple(&mut self, x: f32, y: f32, strength: f32) {
        if !self.calm {
            self.ripples.push(Ripple {
                x,
                y,
                age: 0.0,
                strength,
            });
            if self.ripples.len() > 6 {
                self.ripples.remove(0);
            }
        }
    }

    fn kick(&mut self, x: f32, y: f32) {
        self.ripple(x, y, 1.0);
        self.energy = self.energy.max(0.6);
    }

    fn shove(&mut self, x: f32, y: f32, zoom: f32) {
        if !self.calm {
            self.shift[0].speed += x;
            self.shift[1].speed += y;
            self.zoom.speed += zoom;
        }
    }

    /// 光の面の色を，(x, y) から広げて替える
    fn wash(&mut self, to: Palette, x: f32, y: f32) {
        if let Some((.., held)) = self.flood.take() {
            self.colors = held;
        }
        if to == self.colors {
            return;
        }
        if self.calm {
            self.colors = to;
        } else {
            self.flood = Some((x, y, 0.0, to));
        }
    }

    /// ページを替える
    pub fn go(&mut self, scene: Scene, now: f64) {
        self.now = now;
        self.next_scene = scene;
        if self.calm {
            self.settle(scene);
            return;
        }
        if self.phase == Phase::Intro {
            self.agenda.clear();
            self.ribbon = None;
            self.settle(scene);
            return;
        }
        self.agenda.clear();
        self.day.tune(scene.day(), 9.0, 4.6);
        if scene != Scene::Live {
            let colors = self.scene_colors(scene);
            self.wash(colors, CENTER.0, CENTER.1);
        }
        if !self.word.is_empty() {
            let place = self.word.place();
            self.word.say(&self.faces, "", place, true);
        }
        self.left = Some(now);
        self.notified = None;
        // 白い面は先に動き始める
        let shown = self.scene;
        self.scene = scene;
        self.place_card(false);
        self.scene = shown;
        self.after(210.0, Cue::Enter);
    }

    fn enter(&mut self) {
        self.scene = self.next_scene;
        self.phase = Phase::Open;
        self.left = None;
        self.entered = self.now;
        self.japanese = false;
        self.flipped = f64::NEG_INFINITY;
        self.typed = "";
        self.lit = None;
        self.renewed = None;
        self.place_card(false);
        let at = (
            self.chance.between(260.0, 940.0),
            self.chance.between(200.0, 600.0),
        );
        self.kick(at.0, at.1);
        let push = (self.chance.around(0.0, 30.0), self.chance.around(0.0, 20.0));
        self.shove(push.0, push.1, -0.35);
        let (text, place) = Self::title(self.scene);
        if !text.is_empty() {
            self.after(180.0, Cue::Say(text, place));
            if self.scene == Scene::Done {
                self.after(180.0, Cue::Pop(290.0, 180.0));
            }
        }
        match self.scene {
            Scene::Switch => self.after(1300.0, Cue::Flip),
            Scene::Style => self.type_keys(900.0),
            Scene::Live => {
                self.wash(STILL, 330.0, 380.0);
                self.after(700.0, Cue::Tell(0));
            }
            Scene::View | Scene::Theme => self.sow(),
            Scene::Updates if self.facts.updates => self.renew(750.0),
            _ => {}
        }
    }

    fn sow(&mut self) {
        self.tree = Tree::new();
        self.list = List::new();
        self.slot = self.slot_x();
        if self.scene == Scene::View && self.facts.view > 0 {
            self.after(900.0, Cue::Roll(1));
            return;
        }
        self.after(330.0, Cue::Candidates);
        self.after(620.0, Cue::Scripts);
        self.after(1250.0, Cue::Tour(1));
    }

    fn renew(&mut self, wait: f64) {
        self.after(wait, Cue::Fresh);
        self.after(wait + 1500.0, Cue::Arrived);
        self.after(wait + 1750.0, Cue::Notify);
    }

    fn type_keys(&mut self, wait: f64) {
        let mut at = wait;
        for (key, text) in TYPING[self.facts.style.min(4)] {
            at += f64::from(self.chance.between(190.0, 330.0));
            self.after(at, Cue::Press(*key, text));
            self.after(at + 160.0, Cue::Release);
        }
        self.after(at + 2600.0, Cue::Retype);
    }

    /// 設定の値が変わった．今のページの動きを，新しい値で始め直す
    pub fn set_facts(&mut self, facts: Facts, now: f64, at: Option<(f32, f32)>) {
        self.now = now;
        let before = std::mem::replace(&mut self.facts, facts);
        if before == facts || self.phase != Phase::Open {
            if before.theme != facts.theme && self.phase == Phase::Open
                || self.phase == Phase::Intro
            {
                self.colors = self.scene_colors(self.scene);
            }
            return;
        }
        let (x, y) = at.unwrap_or(CENTER);
        if self.calm {
            self.settle(self.scene);
            return;
        }
        match self.scene {
            Scene::Style if before.style != facts.style => {
                self.agenda.clear();
                self.typed = "";
                self.lit = None;
                self.flipped = now;
                self.kick(x, y);
                self.type_keys(900.0);
            }
            Scene::Live if before.live != facts.live => {
                self.agenda.clear();
                let place = self.word.place();
                self.word.say(&self.faces, "", place, true);
                self.wash(STILL, x, y);
                self.day.goal = 0.26;
                self.after(600.0, Cue::Tell(0));
            }
            Scene::View if before.view != facts.view => {
                self.agenda.clear();
                self.kick(600.0, 400.0);
                let held = (self.tree.width, self.tree.height);
                self.sow();
                (self.tree.width, self.tree.height) = held;
                self.tree.text_shown = 1.0;
            }
            Scene::Theme if before.theme != facts.theme => {
                self.agenda.clear();
                let colors = self.scene_colors(self.scene);
                self.wash(colors, x, y);
                self.kick(x, y);
                self.flipped = now;
                let from = 46.0 + before.theme as f32 * 54.0;
                self.sow();
                self.slot = from;
            }
            Scene::Updates if before.updates != facts.updates => {
                self.agenda.clear();
                self.renewed = None;
                self.notified = None;
                self.kick(x, y);
                if facts.updates {
                    self.renew(420.0);
                }
            }
            _ => {
                if before.theme != facts.theme {
                    self.colors = self.scene_colors(self.scene);
                }
            }
        }
    }

    /// 終わりの場面．窓がしずくになり，「あ」が target(入力モードの表示の所)へ飛び込む
    pub fn finish(&mut self, target: (f32, f32), now: f64) {
        self.now = now;
        self.agenda.clear();
        self.target = target;
        if self.calm {
            self.phase = Phase::Closed;
            return;
        }
        self.phase = Phase::Ending;
        self.left = Some(now);
        let place = self.word.place();
        self.word.say(&self.faces, "", place, true);
        self.card[2].goal = 0.0;
        self.card[3].goal = 0.0;
        self.light_x.goal = CENTER.0;
        self.light_width.goal = 450.0;
        // 息を吸うように少しふくらみ，縁から崩れて，ひとしずくになる
        self.united.speed = 5.0;
        self.energy = 0.8;
        self.sway = 60.0;
        self.day.goal = 0.36;
        for index in 0..self.blobs.len() {
            let (angle, distance) = (
                self.chance.between(0.0, std::f32::consts::TAU),
                self.chance.between(60.0, 330.0),
            );
            self.blobs[index] = Blob {
                x: CENTER.0 + angle.cos() * distance * 1.2,
                y: CENTER.1 + angle.sin() * distance * 0.75,
                radius: self.chance.between(110.0, 190.0),
                target_radius: self.chance.between(100.0, 170.0),
                goal: CENTER,
                drag: 4.0,
                growth: 5.0,
                ..Blob::default()
            };
        }
        self.after(330.0, Cue::Melt);
        self.after(430.0, Cue::Swirl);
        self.after(1120.0, Cue::Letter);
        self.after(2050.0, Cue::Launch);
    }

    /// 空がちぎれ，ひと呼吸だけゆっくりになってから，窓に集まる
    fn arrive(&mut self) {
        self.agenda.clear();
        self.day.tune(0.3, 14.0, 6.4);
        if let Some(ribbon) = &mut self.ribbon {
            ribbon.finish();
        }
        self.sway = 96.0;
        self.energy = 1.1;
        self.flash = 0.75;
        self.night.goal = 0.0;
        self.zoom.goal = 1.0;
        let push = (
            self.chance.around(0.0, 150.0),
            self.chance.around(0.0, 150.0),
        );
        self.shove(push.0, push.1, -2.2);
        self.ripple(480.0, 440.0, 1.6);
        let mut angle = self.chance.between(0.0, std::f32::consts::TAU);
        for index in 0..self.blobs.len() {
            angle += 2.399 + self.chance.around(0.0, 0.55);
            let (distance, push) = (
                self.chance.between(60.0, 330.0),
                self.chance.between(200.0, 1100.0),
            );
            self.blobs[index] = Blob {
                x: CENTER.0 + angle.cos() * distance * 1.3,
                y: CENTER.1 + angle.sin() * distance * 0.8,
                vx: angle.cos() * push * 1.25,
                vy: angle.sin() * push * 0.8,
                radius: self.chance.between(190.0, 300.0),
                target_radius: self.chance.between(24.0, 84.0),
                goal: CENTER,
                pull: self.chance.between(1.0, 7.0),
                drag: self.chance.between(3.2, 5.0),
                wander: self.chance.between(1100.0, 3000.0),
                growth: self.chance.between(4.5, 9.0),
            };
        }
        self.after(230.0, Cue::Slow);
        self.after(760.0, Cue::Quick);
        self.after(800.0, Cue::Scatter);
        self.after(1030.0, Cue::Form);
        self.after(1230.0, Cue::Land);
    }

    fn perform(&mut self, cue: Cue) {
        match cue {
            Cue::CaretOn => {
                if let Some(ribbon) = &mut self.ribbon {
                    ribbon.caret_shown = true;
                }
            }
            Cue::CaretSweep => {
                if let Some(ribbon) = &mut self.ribbon {
                    ribbon.sweep();
                }
                self.day.goal = 0.02;
            }
            Cue::CaretOff => {
                if let Some(ribbon) = &mut self.ribbon {
                    ribbon.caret_shown = false;
                }
                self.day.tune(0.3, 7.0, 4.2);
            }
            Cue::Swell => self.zoom.goal = 1.07,
            Cue::Arrive => self.arrive(),
            Cue::Slow => self.pace_goal = 0.17,
            Cue::Quick => self.pace_goal = 1.15,
            Cue::Scatter => {
                let mut spots = [
                    (250.0, 190.0),
                    (520.0, 160.0),
                    (800.0, 180.0),
                    (960.0, 300.0),
                    (940.0, 560.0),
                    (700.0, 610.0),
                    (450.0, 600.0),
                    (230.0, 520.0),
                    (420.0, 380.0),
                    (740.0, 400.0),
                ];
                for index in (1..spots.len()).rev() {
                    let other = (self.chance.unit() * (index + 1) as f32) as usize;
                    spots.swap(index, other.min(index));
                }
                for (index, spot) in spots.into_iter().enumerate() {
                    let wait = f64::from(self.chance.between(0.0, 230.0));
                    self.after(wait, Cue::Gather(index, spot));
                }
            }
            Cue::Gather(index, goal) => {
                let blob = &mut self.blobs[index];
                blob.goal = goal;
                blob.pull = self.chance.between(34.0, 105.0);
                blob.drag = self.chance.between(6.0, 10.0);
                blob.wander = 700.0;
                blob.target_radius = self.chance.between(100.0, 190.0);
                blob.growth = self.chance.between(3.0, 8.0);
            }
            Cue::Form => self.united.tune(1.0, 92.0, 9.0),
            Cue::Land => {
                self.pace_goal = 1.0;
                let at = (
                    self.chance.between(250.0, 950.0),
                    self.chance.between(300.0, 620.0),
                );
                self.kick(at.0, at.1);
                self.shove(0.0, 0.0, 0.4);
                self.word.set(&self.faces, "始める", Place::Hero);
                self.ribbon = None;
                self.phase = Phase::Open;
                self.entered = self.now;
            }
            Cue::Enter => self.enter(),
            Cue::Say(text, place) => self.word.say(&self.faces, text, place, true),
            Cue::Pop(x, y) => {
                self.flash = 0.4;
                self.ripple(x, y, 0.8);
                self.energy = self.energy.max(0.45);
            }
            Cue::Flip => {
                self.flip(!self.japanese);
                self.after(1900.0, Cue::Flip);
            }
            Cue::Press(key, text) => {
                self.lit = Some(key);
                self.typed = text;
                self.flash = 0.2;
            }
            Cue::Release => self.lit = None,
            Cue::Retype => {
                self.typed = "";
                self.type_keys(300.0);
            }
            Cue::Tell(index) => self.tell(index),
            Cue::Utter(text, slow, _) => self.word.say(&self.faces, text, Place::Live, slow),
            Cue::Become(index) => {
                let sentence = &SENTENCES[index % SENTENCES.len()];
                self.wash(sentence.world, 380.0, 380.0);
                self.day.tune(sentence.day, 7.0, 4.0);
                self.energy = 0.55;
                self.ripple(380.0, 380.0, 1.0);
                if sentence.world == SUN {
                    self.flash = 0.9;
                    self.shove(0.0, 0.0, 0.55);
                } else if sentence.world == NIGHT {
                    self.shove(0.0, 0.0, -0.3);
                }
            }
            Cue::Calm => self.wash(STILL, 330.0, 380.0),
            Cue::Hush => self.word.say(&self.faces, "", Place::Live, true),
            Cue::Candidates => self.tree.grow_candidates(),
            Cue::Scripts => self.tree.grow_scripts(),
            Cue::Tour(index) => {
                let length = self.tree.tour(index, self.scene == Scene::View, self.now);
                self.after(length, Cue::Tour(index + 1));
            }
            Cue::Roll(index) => {
                self.list.row = [0, 1, 2, 1][index % 4];
                self.after(
                    if self.list.row == 0 { 900.0 } else { 1300.0 },
                    Cue::Roll(index + 1),
                );
            }
            Cue::Fresh => self.renewed = Some(self.now),
            Cue::Arrived => {
                self.kick(420.0, 380.0);
                self.flash = 0.8;
                self.shove(0.0, 0.0, 0.35);
            }
            Cue::Notify => self.notified = Some(self.now),
            Cue::Melt => {
                self.united.tune(0.0, 150.0, 24.0);
                self.sway = 80.0;
            }
            Cue::Swirl => {
                for index in 0..self.blobs.len() {
                    let turn = self.chance.between(3.2, 7.5);
                    let (pull, drag) = (
                        self.chance.between(38.0, 90.0),
                        self.chance.between(7.0, 12.0),
                    );
                    let (radius, growth) = (
                        self.chance.between(16.0, 34.0),
                        self.chance.between(3.0, 6.5),
                    );
                    let blob = &mut self.blobs[index];
                    let (dx, dy) = (blob.x - CENTER.0, blob.y - CENTER.1);
                    (blob.vx, blob.vy) = (-dy * turn, dx * turn);
                    blob.goal = CENTER;
                    (blob.pull, blob.drag, blob.target_radius, blob.growth) =
                        (pull, drag, radius, growth);
                }
            }
            Cue::Letter => {
                self.sway = 9.0;
                for index in 0..self.blobs.len() {
                    let goal = (
                        CENTER.0 + self.chance.around(0.0, 20.0),
                        CENTER.1 + self.chance.around(0.0, 20.0),
                    );
                    let radius = self.chance.between(52.0, 84.0);
                    let blob = &mut self.blobs[index];
                    blob.goal = goal;
                    (
                        blob.pull,
                        blob.drag,
                        blob.wander,
                        blob.target_radius,
                        blob.growth,
                    ) = (110.0, 11.0, 260.0, radius, 7.0);
                }
                let mut scale = Spring::new(0.6, 150.0, 13.0);
                scale.goal = 1.75;
                self.letter = Some(Letter {
                    x: CENTER.0,
                    y: CENTER.1,
                    scale,
                    wide: 1.0,
                    tall: 1.0,
                    alpha: 0.0,
                    flight: None,
                });
            }
            Cue::Launch => {
                self.energy = 0.7;
                if let Some(letter) = &mut self.letter {
                    letter.flight = Some(0.0);
                }
            }
        }
    }

    /// 入力モードの見本を切り替える
    pub fn flip(&mut self, japanese: bool) {
        self.japanese = japanese;
        self.flipped = self.now;
        self.place_card(false);
        self.card[0].stiffness = 120.0;
        self.card[0].drag = 13.0;
    }

    /// 打つと，かなが溶けて漢字になり，世界がその意味の色になる．オフなら，かなのまま，灰色のまま
    fn tell(&mut self, index: usize) {
        let sentence = &SENTENCES[index % SENTENCES.len()];
        let live = self.facts.live;
        let texts = if live { sentence.live } else { sentence.plain };
        let has_kanji = |text: &str| text.chars().any(|c| ('\u{4E00}'..='\u{9FFF}').contains(&c));
        let mut at = 0.0;
        for (step, text) in texts.iter().enumerate() {
            let converts = live && step + 1 == texts.len();
            at += if converts {
                430.0
            } else {
                f64::from(self.chance.between(75.0, 170.0))
                    + if step > 1 && text.ends_with(['は', 'ほ']) {
                        90.0
                    } else {
                        0.0
                    }
            };
            let big =
                converts || live && has_kanji(text) && step > 0 && !has_kanji(texts[step - 1]);
            self.after(at, Cue::Utter(text, big, converts));
            if converts {
                self.after(at, Cue::Become(index));
            }
        }
        at += if live { 2600.0 } else { 1700.0 };
        self.after(at, Cue::Hush);
        if !live {
            self.after(at, Cue::Calm);
        }
        self.after(at + 550.0, Cue::Tell(index + 1));
    }

    /// now まで進める．終わりまで来たら phase が Closed になる
    pub fn step(&mut self, now: f64) {
        let mut left = (now - self.now).clamp(0.0, 1000.0);
        // 長く止まっていたとき(ウィンドウを隠していたなど)は，今から続ける
        if left >= 400.0 {
            left = 16.0;
            self.now = now - left;
        }
        while left > 0.0 {
            let part = left.min(20.0);
            left -= part;
            self.advance(self.now + part, (part / 1000.0) as f32);
        }
        self.now = now;
    }

    fn advance(&mut self, now: f64, real: f32) {
        self.now = now;
        while let Some((at, cue)) = self.agenda.due(now) {
            self.now = at;
            self.perform(cue);
        }
        self.now = now;
        if self.calm {
            return;
        }
        self.pace += (self.pace_goal - self.pace)
            * (real
                * if self.pace_goal < self.pace {
                    26.0
                } else {
                    7.0
                })
            .min(1.0);
        let seconds = real * self.pace;
        self.time += seconds;
        for _ in 0..2 {
            let part = seconds / 2.0;
            for spring in self.card.iter_mut().chain(self.shift.iter_mut()).chain([
                &mut self.united,
                &mut self.light_x,
                &mut self.light_width,
                &mut self.day,
                &mut self.night,
                &mut self.zoom,
            ]) {
                spring.step(part);
            }
            for blob in &mut self.blobs {
                let angle = (blob.x * 0.011 + self.time * 2.3 + self.seed).sin()
                    * (blob.y * 0.013 - self.time * 1.7).cos()
                    * std::f32::consts::TAU;
                blob.vx += ((blob.goal.0 - blob.x) * blob.pull - blob.vx * blob.drag
                    + angle.cos() * blob.wander)
                    * part;
                blob.vy += ((blob.goal.1 - blob.y) * blob.pull - blob.vy * blob.drag
                    + angle.sin() * blob.wander)
                    * part;
                blob.x += blob.vx * part;
                blob.y += blob.vy * part;
                blob.radius += (blob.target_radius - blob.radius) * (part * blob.growth).min(1.0);
            }
        }
        self.energy *= (-seconds * 1.5).exp();
        self.flash *= (-seconds * 3.6).exp();
        for ripple in &mut self.ripples {
            ripple.age += seconds;
        }
        self.ripples.retain(|ripple| ripple.age < 1.8);
        if let Some((_, _, age, to)) = &mut self.flood {
            *age += seconds;
            if *age > 1.35 {
                self.colors = *to;
                self.flood = None;
            }
        }
        self.word.step(seconds);
        if let Some(ribbon) = &mut self.ribbon {
            ribbon.step(real);
        }
        match self.scene {
            Scene::View if self.facts.view > 0 => {
                self.list.step(real);
                let springs = [
                    (&mut self.tree.width, List::SIZE.0),
                    (&mut self.tree.height, List::SIZE.1),
                ];
                for (spring, goal) in springs {
                    spring.goal = goal;
                    spring.step(real / 2.0);
                    spring.step(real / 2.0);
                }
                self.tree.text_shown = (self.tree.text_shown + real * 4.0).min(1.0);
            }
            Scene::View | Scene::Theme => self.tree.step(real, now),
            _ => {}
        }
        let slot = self.slot_x();
        self.slot += (slot - self.slot) * (real * 9.0).min(1.0);
        self.fly(real);
    }

    /// 反対へ引いて，ためて，弧を描いて飛び込む．速さは，遅い → 止まる → 一気，と変える
    fn fly(&mut self, seconds: f32) {
        const BACK: f32 = 0.46;
        const HOLD: f32 = 0.16;
        const FLIGHT: f32 = 0.74;
        let Some(letter) = &mut self.letter else {
            return;
        };
        letter.alpha = (letter.alpha + seconds * 5.0).min(1.0);
        let Some(time) = &mut letter.flight else {
            letter.scale.step(seconds / 2.0);
            letter.scale.step(seconds / 2.0);
            return;
        };
        *time += seconds;
        let time = *time;
        let up = self.target.1 < CENTER.1;
        let start = if up { (556.0, 446.0) } else { (548.0, 338.0) };
        let first = if up { (520.0, 690.0) } else { (500.0, 120.0) };
        let second = if up {
            (self.target.0 + 34.0, 470.0)
        } else {
            (self.target.0 + 26.0, 330.0)
        };
        if time < BACK {
            let eased = 1.0 - (1.0 - time / BACK).powi(3);
            letter.x = CENTER.0 + (start.0 - CENTER.0) * eased;
            letter.y = CENTER.1 + (start.1 - CENTER.1) * eased;
            letter.scale.set(1.75 - 0.42 * eased);
            (letter.wide, letter.tall) = (1.0 + 0.16 * eased, 1.0 - 0.14 * eased);
            for (index, blob) in self.blobs.iter_mut().enumerate() {
                let angle = index as f32 * 2.4;
                blob.goal = (letter.x + angle.cos() * 17.0, letter.y + angle.sin() * 13.0);
                (
                    blob.pull,
                    blob.drag,
                    blob.wander,
                    blob.target_radius,
                    blob.growth,
                ) = (210.0, 21.0, 120.0, 46.0 - 8.0 * eased, 9.0);
            }
            return;
        }
        if time < BACK + HOLD {
            let t = (time - BACK) / HOLD;
            (letter.wide, letter.tall) = (1.16 - 0.06 * t, 0.86 - 0.04 * t);
            return;
        }
        let t = ((time - BACK - HOLD) / FLIGHT).min(1.0);
        let along = t.powf(2.35);
        let target = self.target;
        let curve = |u: f32| {
            let v = 1.0 - u;
            let mix = |a: f32, b: f32, c: f32, d: f32| {
                v * v * v * a + 3.0 * v * v * u * b + 3.0 * v * u * u * c + u * u * u * d
            };
            (
                mix(start.0, first.0, second.0, target.0),
                mix(start.1, first.1, second.1, target.1),
            )
        };
        let before = (letter.x, letter.y);
        (letter.x, letter.y) = curve(along);
        let speed =
            ((letter.x - before.0).hypot(letter.y - before.1) / seconds.max(0.001) / 2600.0)
                .min(1.0);
        letter.scale.set(0.25 + 1.08 * (1.0 - along).powf(0.8));
        (letter.wide, letter.tall) = (1.0 - 0.2 * speed, 1.0 + 0.3 * speed);
        for (index, blob) in self.blobs.iter_mut().enumerate() {
            let order = index as f32 / 9.0;
            let at = curve((along - order * 0.17 * (1.0 - along * 0.35)).max(0.0));
            let radius = ((44.0 * (1.0 - order).powf(1.35) + 3.0)
                * (0.2 + 0.8 * (1.0 - along).powf(0.7)))
            .max(2.0);
            *blob = Blob {
                x: at.0,
                y: at.1,
                radius,
                target_radius: radius,
                goal: at,
                ..Blob::default()
            };
        }
        self.sway = 8.0 * (1.0 - along) + 1.0;
        if t >= 1.0 {
            self.letter = None;
            self.visible = false;
            self.phase = Phase::Closed;
        }
    }

    /// 時間で動くものがあるか(光の面は，止まっているときもゆっくり流れる)
    pub fn lively(&self) -> bool {
        !self.calm
            && (self.phase != Phase::Open
                || self.left.is_some()
                || self.now - self.entered < 1600.0
                || self.now - self.flipped < 1200.0
                || self.renewed.is_some_and(|at| self.now - at < 2200.0)
                || self.notified.is_some_and(|at| self.now - at < 1000.0)
                || self.energy > 0.02
                || self.flash > 0.02
                || !self.ripples.is_empty()
                || self.flood.is_some()
                || self.word.moving()
                || matches!(self.scene, Scene::View | Scene::Theme)
                || self
                    .card
                    .iter()
                    .chain([&self.day, &self.zoom, &self.united])
                    .any(Spring::moving))
    }

    /// 次に起こすことまでの時間(ミリ秒)
    pub fn rest(&self) -> Option<f64> {
        self.agenda.next().map(|at| (at - self.now).max(0.0))
    }

    /// 開いているページの中身の濃さとずれ(替わり目に，左へ流れて消える)
    pub fn content(&self) -> (f32, f32) {
        match self.left {
            Some(left) => {
                let t = ((self.now - left) / 200.0).clamp(0.0, 1.0) as f32;
                (1.0 - t * t, -26.0 * t * t)
            }
            None => (1.0, 0.0),
        }
    }

    pub fn now(&self) -> f64 {
        self.now
    }

    /// 奥から，暗い舞台・光の面・白い面・大きい字・始まりの帯・「あ」．area は描く所の全体
    pub fn paint(&mut self, canvas: &mut dyn Canvas, area: Rect) {
        let night = self.night.value.clamp(0.0, 1.0);
        // 始まりの場面では，画面の広さに合わせて色を置く．窓に集まるときに，窓の広さへ戻る
        let spread = |length: f32, natural: f32| 1.0 + ((length / natural).max(1.0) - 1.0) * night;
        let (wide, tall) = (spread(area.width, STAGE.0), spread(area.height, STAGE.1));
        let light = Light {
            time: self.time,
            seed: self.seed,
            day: self.day.value,
            center_x: self.light_x.value,
            width: self.light_width.value * wide,
            height: 330.0 * tall,
            flash: self.flash,
        };
        let flood = self.flood.map(|(x, y, age, to)| Flood {
            x,
            y,
            radius: -320.0 + 1900.0 * (1.0 - (1.0 - (age / 1.35).min(1.0)).powf(2.4)),
            to,
        });
        if self.visible && night > 0.5 {
            // 始まり: 舞台の全体が空
            let covered = field::paint_sky(
                &mut self.sky,
                area,
                24.0,
                &light,
                &self.ripples,
                &self.colors,
                flood.as_ref(),
            );
            canvas.fill_picture(&self.sky, covered, None);
        } else if self.visible {
            let shape = Shape {
                blobs: &self.blobs,
                united: self.united.value,
                sway: self.sway,
                time: self.time,
                seed: self.seed,
                ripples: &self.ripples,
                shift: (self.shift[0].value, self.shift[1].value),
                zoom: self.zoom.value,
            };
            let glow = self.energy * 0.26 + (1.0 - self.united.value) * 0.12;
            if glow > 0.008 {
                paint_halo(
                    &mut self.halo,
                    canvas,
                    area,
                    &shape,
                    &self.colors,
                    glow,
                    self.time,
                );
            }
            let settled = self.united.value >= 0.999;
            let (region, cell) = if settled {
                (Rect::new(130.0, 68.0, 940.0, 640.0), 12.0)
            } else {
                (
                    Rect::new(
                        area.x - 20.0,
                        area.y - 20.0,
                        area.width + 40.0,
                        area.height + 40.0,
                    ),
                    14.0,
                )
            };
            let lines = shape.outline(region, 11.0);
            let covered = field::paint_sky(
                &mut self.sky,
                region,
                cell,
                &light,
                &self.ripples,
                &self.colors,
                flood.as_ref(),
            );
            for line in &lines {
                canvas.fill_picture(&self.sky, covered, Some(line));
            }
            let live = (self.energy * 0.8 + (1.0 - self.united.value) * 0.75).clamp(0.0, 1.0);
            if live > 0.05 {
                for line in &lines {
                    paint_rim(canvas, line, live, self.colors[3]);
                }
            }
        }
        let [x, y, half_width, half_height] = std::array::from_fn(|index| self.card[index].value);
        if self.united.value > 0.6 && half_width > 14.0 && half_height > 14.0 {
            let card = Rect::new(
                x - half_width,
                y - half_height,
                half_width * 2.0,
                half_height * 2.0,
            );
            soft_shadow(canvas, card, 18.0, 18.0, 4.0, 0.3);
            canvas.fill_round(card, 18.0, PAPER);
        }
        if self.phase != Phase::Closed {
            self.word.paint(canvas, &self.faces, self.time);
        }
        if let Some(ribbon) = &self.ribbon {
            ribbon.paint(canvas);
        }
        if let Some(mut letter) = self.letter {
            // 弧を描いて飛び始めるまでは，しずくの真ん中に載せる
            if letter.flight.is_none_or(|time| time < 0.62) {
                let count = self.blobs.len() as f32;
                letter.x = self.blobs.iter().map(|blob| blob.x).sum::<f32>() / count;
                letter.y = self.blobs.iter().map(|blob| blob.y).sum::<f32>() / count;
            }
            if let Some(glyph) = self.faces.heavy.glyph('あ') {
                let size = 66.0 * letter.scale.value;
                let (wide, tall) = (size * letter.wide, size * letter.tall);
                let white = Color {
                    red: 1.0,
                    green: 1.0,
                    blue: 1.0,
                    alpha: letter.alpha,
                };
                canvas.fill_outline(
                    &glyph.outline,
                    Affine::stretched(
                        letter.x - glyph.advance / 2.0 * wide,
                        letter.y + (self.faces.heavy.middle() + 0.03) * tall,
                        wide,
                        tall,
                    ),
                    white,
                );
            }
        }
    }
}

/// 章ごとの光の面の色(機能の紹介)
const CHAPTERS: [Palette; 11] = [
    THEMES[0],
    palette([0x0F2F9E, 0x2F7BFF, 0x6FD0F5, 0xD9F4E6]),
    palette([0x4A1D9E, 0x9A5BEE, 0xF58BC2, 0xFFDDB8]),
    palette([0x06505A, 0x159C94, 0x8FDDB0, 0xF6EFAE]),
    palette([0xB2331B, 0xF2753A, 0xFFB55E, 0xFFE7B0]),
    palette([0x7E1140, 0xE0426A, 0xFF9486, 0xFFDDB4]),
    palette([0x0C1B4D, 0x2C4FA8, 0x7C9BE8, 0xF2C7D8]),
    palette([0x0C5136, 0x3C9A5E, 0xB3DB82, 0xFAEFA6]),
    palette([0x2A2393, 0x6A6BF0, 0xB9A6FF, 0xFFD2CC]),
    palette([0x82205E, 0xE2568F, 0xFFA17E, 0xFFE3A6]),
    palette([0x14324F, 0x3B78A2, 0x9FCFD2, 0xF7E0BE]),
];

/// 窓のまわりににじむ光
fn paint_halo(
    picture: &mut Picture,
    canvas: &mut dyn Canvas,
    area: Rect,
    shape: &Shape,
    colors: &Palette,
    glow: f32,
    time: f32,
) {
    const CELL: f32 = 26.0;
    let (columns, rows) = (
        (area.width / CELL).ceil() as usize + 1,
        (area.height / CELL).ceil() as usize + 1,
    );
    picture.resize(columns, rows);
    for row in 0..rows {
        for column in 0..columns {
            let at = (
                area.x + (column as f32 + 0.5) * CELL,
                area.y + (row as f32 + 0.5) * CELL,
            );
            let strength = (-shape.distance(at).max(0.0) * 0.012).exp() * glow;
            let share = 0.5 + 0.5 * (at.0 * 0.004 + time).sin();
            let color = std::array::from_fn(|index| {
                colors[1][index] + (colors[2][index] - colors[1][index]) * share
            });
            picture.set(column, row, color, strength);
        }
    }
    canvas.fill_picture(
        picture,
        Rect::new(area.x, area.y, columns as f32 * CELL, rows as f32 * CELL),
        None,
    );
}

/// 縁の，光の当たる側を細く明るくする
fn paint_rim(canvas: &mut dyn Canvas, line: &[(f32, f32)], live: f32, tint: field::Rgb3) {
    let count = line.len();
    // 折れ線の回る向き(囲む面積の符号)から，外向きを決める
    let area: f32 = (0..count)
        .map(|index| {
            let (a, b) = (line[index], line[(index + 1) % count]);
            a.0 * b.1 - b.0 * a.1
        })
        .sum();
    let side = if area > 0.0 { 1.0 } else { -1.0 };
    for index in 0..count {
        let (from, to) = (line[index], line[(index + 1) % count]);
        let length = (to.0 - from.0).hypot(to.1 - from.1);
        if !(0.5..=60.0).contains(&length) {
            continue;
        }
        let outward = (
            (to.1 - from.1) / length * side,
            -(to.0 - from.0) / length * side,
        );
        let facing = (outward.0 * -0.45 + outward.1 * -0.89).max(0.0);
        let alpha = facing * facing * 0.3 * live;
        if alpha > 0.015 {
            let color = Color {
                red: (1.0 + tint[0]) / 2.0,
                green: (1.0 + tint[1]) / 2.0,
                blue: (1.0 + tint[2]) / 2.0,
                alpha,
            };
            let inset = |point: (f32, f32)| (point.0 - outward.0 * 1.5, point.1 - outward.1 * 1.5);
            canvas.stroke_line(&[inset(from), inset(to)], 3.0, color);
        }
    }
}

/// にじむ影．blur はにじみの幅，drop は下へのずれ
pub fn soft_shadow(
    canvas: &mut dyn Canvas,
    rect: Rect,
    corner: f32,
    blur: f32,
    drop: f32,
    strength: f32,
) {
    const CELL: f32 = 8.0;
    let reach = blur * 2.4;
    let area = Rect::new(
        rect.x - reach,
        rect.y - reach + drop,
        rect.width + reach * 2.0,
        rect.height + reach * 2.0,
    );
    let (columns, rows) = (
        (area.width / CELL).ceil() as usize + 1,
        (area.height / CELL).ceil() as usize + 1,
    );
    let (center, half) = (
        (area.x + area.width / 2.0, area.y + area.height / 2.0),
        (rect.width / 2.0, rect.height / 2.0),
    );
    let mut picture = Picture::default();
    picture.resize(columns, rows);
    for row in 0..rows {
        for column in 0..columns {
            let at = (
                area.x + (column as f32 + 0.5) * CELL,
                area.y + (row as f32 + 0.5) * CELL,
            );
            let edge = field::rounded(at, center, half, corner);
            // ぼかした縁の濃さ(縁で半分)．端では必ず消えるようにする
            let share = 1.0 / (1.0 + (edge / (blur * 0.55)).exp()) - 0.012;
            picture.set(
                column,
                row,
                [0.047, 0.031, 0.196],
                share.max(0.0) * strength,
            );
        }
    }
    canvas.fill_picture(
        &picture,
        Rect::new(area.x, area.y, columns as f32 * CELL, rows as f32 * CELL),
        None,
    );
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run(theatre: &mut Theatre, from: f64, milliseconds: f64) -> f64 {
        let mut now = from;
        while now < from + milliseconds {
            now += 16.0;
            theatre.step(now);
        }
        now
    }

    #[test]
    fn 始まりから終わりまで進む() {
        let mut theatre = Theatre::new(3, false).unwrap();
        theatre.start(0.0);
        assert_eq!(theatre.phase, Phase::Intro);
        let mut now = run(&mut theatre, 0.0, 9000.0);
        assert_eq!((theatre.phase, theatre.scene), (Phase::Open, Scene::Hero));
        assert!((theatre.united.value - 1.0).abs() < 0.02);
        for scene in [
            Scene::Switch,
            Scene::Style,
            Scene::Live,
            Scene::View,
            Scene::Theme,
            Scene::Updates,
            Scene::Done,
            Scene::Tour {
                chapter: 4,
                page: 40,
                layout: Layout::Left,
            },
        ] {
            theatre.go(scene, now);
            now = run(&mut theatre, now, 3000.0);
            assert_eq!(theatre.scene, scene);
            assert_eq!(theatre.content(), (1.0, 0.0));
        }
        theatre.finish((1100.0, 8.0), now);
        run(&mut theatre, now, 5000.0);
        assert_eq!(theatre.phase, Phase::Closed);
    }

    #[test]
    fn 動きを減らす設定ではすぐに落ち着いた形になる() {
        let mut theatre = Theatre::new(3, true).unwrap();
        theatre.start(0.0);
        assert_eq!((theatre.phase, theatre.lively()), (Phase::Open, false));
        theatre.go(Scene::Done, 10.0);
        assert_eq!(theatre.scene, Scene::Done);
        assert_eq!(theatre.card[2].value, 250.0);
        theatre.finish((0.0, 0.0), 20.0);
        assert_eq!(theatre.phase, Phase::Closed);
    }

    #[test]
    fn 始まりは押すと飛ばせる() {
        let mut theatre = Theatre::new(9, false).unwrap();
        theatre.start(0.0);
        let now = run(&mut theatre, 0.0, 500.0);
        theatre.hurry(now);
        run(&mut theatre, now, 1600.0);
        assert_eq!(theatre.phase, Phase::Open);
    }

    #[test]
    fn 値を替えるとそのページの動きが始め直される() {
        let mut theatre = Theatre::new(5, false).unwrap();
        theatre.settle(Scene::Hero);
        theatre.go(Scene::Updates, 0.0);
        let now = run(&mut theatre, 0.0, 4000.0);
        assert!(theatre.renewed.is_none());
        theatre.set_facts(
            Facts {
                updates: true,
                ..Facts::default()
            },
            now,
            None,
        );
        let now = run(&mut theatre, now, 4000.0);
        assert!(theatre.renewed.is_some() && theatre.notified.is_some());
        theatre.set_facts(Facts::default(), now, None);
        assert!(theatre.renewed.is_none() && theatre.notified.is_none());
    }
}
