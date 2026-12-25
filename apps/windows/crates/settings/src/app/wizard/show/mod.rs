#![forbid(unsafe_code)]

//! 初期設定ウィザードの舞台: 光の面でできた液体の窓と，始まり・ページの移り変わり・終わりの動き．
//! 見本は design/onboarding の外にある HTML で，利用者と決めた(2026-12-23)．動きの式と数は，見本と同じにしてある．
//! 座標は，窓が (150, 88) から 900 × 600 に来る 1200 × 760 の舞台で数える．画面がこれより広ければ，まわりも暗い舞台にする

pub mod art;
pub mod field;
pub mod glyph;
pub mod lettering;
pub mod motion;
pub mod real;
pub mod ribbon;
pub mod soft;
pub mod word;

use self::field::{Blob, Flood, Light, Palette, Ripple, Shape, CENTER};
use self::glyph::Faces;
use self::motion::{Agenda, Chance, Spring};
use self::real::{List, Tree};
use self::ribbon::Ribbon;
use self::soft::Sheet;
use self::word::{Place, Word};
use crate::app::paint::{Affine, Canvas, Picture};
use crate::app::theme::Color;
use crate::layout::Rect;
use std::rc::Rc;
use tokens::{onboarding_sky as sky, Rgb};

/// 舞台の大きさ
pub const STAGE: (f32, f32) = (1200.0, 760.0);
/// 窓の左上と大きさ
pub const WINDOW: Rect = Rect {
    x: 150.0,
    y: 88.0,
    width: 900.0,
    height: 600.0,
};
const PAPER: Color = Color::token(sky::PAPER, 1.0);

/// 終わりの場面で「あ」が飛ぶ時間(秒)
mod ending {
    /// 反対へ引く
    pub const BACK: f32 = 0.44;
    /// ためる
    pub const HOLD: f32 = 0.12;
    /// 弧を描いて飛ぶ
    pub const FLIGHT: f32 = 1.2;
    /// 着いてから「A」に切り替わる時と，「あ」に戻る時
    pub const FLIPS: [f32; 2] = [0.66, 1.2];
    /// 着いてから，吸い込まれ始める時と，消えるまで
    pub const SINK: f32 = 1.62;
    pub const LANDING: f32 = 1.92;
    /// 着いた所から，画面の中へ戻って止まる所までの長さ
    pub const REST: f32 = 62.0;
    pub const ARRIVAL: f32 = BACK + HOLD + FLIGHT;
    /// 引き終えてから，暗い舞台が消えるまで
    pub const CLEARING: f32 = 0.9;
    /// 着いたときの「あ」の大きさ
    pub const SMALL: f32 = 0.52;
    /// ぼけながら字が替わる長さ(秒)
    pub const MELT: f32 = 0.34;
}

/// 終わりに出す案内の時刻(秒)
mod hint {
    /// 「あ」が着いてから，出し始める時
    pub const DELAY: f32 = 0.5;
    /// 出てから，消え終わるまで
    pub const LENGTH: f32 = 4.2;
    pub const FADE: f32 = 0.35;
}

/// 終わりに出す案内
#[derive(Debug, Clone)]
struct Hint {
    text: String,
    /// 出てからの秒．まだ出していなければ None
    age: Option<f32>,
}

/// 機能の紹介を終えたときの場面の時刻(秒)
mod farewell {
    /// 窓が画面いっぱいに広がり始める時と，広がり切るまで
    pub const GROW: f32 = 0.16;
    pub const GROWING: f32 = 0.95;
    /// 見てきた章の光の色を，順に通り終える時
    pub const COLORS: f32 = 1.45;
    pub const SAY: f64 = 620.0;
    /// デスクトップへ溶け始める時と，溶け切るまで
    pub const DISSOLVE: f32 = 2.2;
    pub const DISSOLVING: f32 = 0.75;
}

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
    /// 機能の紹介の章の一覧
    Contents,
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
            "contents" => Scene::Contents,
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
            Scene::Contents => 0.24,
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

/// トークンの 4 色を，光の面の計算に使う形にする
const fn palette(colors: [Rgb; 4]) -> Palette {
    const fn part(value: Rgb) -> field::Rgb3 {
        [
            value.red as f32 / 255.0,
            value.green as f32 / 255.0,
            value.blue as f32 / 255.0,
        ]
    }
    [
        part(colors[0]),
        part(colors[1]),
        part(colors[2]),
        part(colors[3]),
    ]
}

const fn palettes<const N: usize>(colors: [[Rgb; 4]; N]) -> [Palette; N] {
    let mut made = [[[0.0; 3]; 4]; N];
    let mut index = 0;
    while index < N {
        made[index] = palette(colors[index]);
        index += 1;
    }
    made
}

/// テーマごとの光の面の色(テーマの選択肢の順)
pub const THEMES: [Palette; sky::THEMES.len()] = palettes(sky::THEMES);
/// 機能の紹介の章ごとの光の面の色(2 番目の章から)
pub const CHAPTERS: [Palette; sky::CHAPTERS.len()] = palettes(sky::CHAPTERS);
const RAIN: Palette = palette(sky::RAIN);
const SUN: Palette = palette(sky::SUN);
const NIGHT: Palette = palette(sky::NIGHT);
const STILL: Palette = palette(sky::STILL);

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
    Arrive,
    Dive,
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

/// 0 から 1 までを，出だしと終わりをゆるめて進める
fn eased(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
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
    /// 「A」に替わっている割合と，ぼけ
    latin: f32,
    blur: f32,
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
    /// 「あ」の通った所(新しい順)
    trail: Vec<(f32, f32)>,
    target: (f32, f32),
    /// 機能の紹介を終えてからの秒
    farewell: Option<f32>,
    hint: Option<Hint>,
    /// 後ろのデスクトップが透けるか
    sheer: bool,
    visible: bool,
    sky: Picture,
    /// 始まりの字の中に見える光の面と，帯の引く光
    world: Picture,
    glow: Picture,
    /// ぼかした字の一覧
    sheet: Rc<Sheet>,
    halo: Picture,
    landing: Picture,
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
        let faces = Rc::new(Faces::load()?);
        Some(Self {
            sheet: Rc::new(ribbon::sheet(&faces)),
            faces,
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
            trail: Vec::new(),
            target: (1048.0, 17.0),
            farewell: None,
            hint: None,
            sheer: false,
            visible: true,
            sky: Picture::default(),
            world: Picture::default(),
            glow: Picture::default(),
            halo: Picture::default(),
            landing: Picture::default(),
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

    /// 後ろのデスクトップが透けるウィンドウに置いたか
    pub fn set_sheer(&mut self, sheer: bool) {
        self.sheer = sheer;
    }

    /// 窓のまわりの暗い舞台の色．透けるウィンドウでは，終わりの「あ」が飛ぶあいだに消えて，デスクトップへ戻る
    pub fn backdrop(&self) -> Color {
        // 閉じる前の 1 枚と，案内だけを出しているあいだは，デスクトップをそのまま見せる
        let bare = self.phase == Phase::Closed || self.shows_hint_only();
        let opacity = if self.sheer && (bare || self.night.value > 0.5) {
            // 始まりは，光の面が自分で透ける
            0.0
        } else if self.sheer {
            let cleared = self
                .letter
                .and_then(|letter| letter.flight)
                .map_or(0.0, |time| eased((time - ending::BACK) / ending::CLEARING));
            sky::BACKDROP_OPACITY * (1.0 - cleared.max(self.grown()))
        } else {
            1.0
        };
        Color::token(sky::BACKDROP, opacity)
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
        self.ribbon = Some(Ribbon::new(
            &self.faces,
            Rc::clone(&self.sheet),
            &mut self.chance,
        ));
        self.after(3500.0, Cue::CaretOn);
        self.after(4150.0, Cue::CaretSweep);
        self.after(5950.0, Cue::Dive);
        self.after(5950.0 + f64::from(ribbon::DIVING) * 1000.0, Cue::Arrive);
    }

    /// 始まりか終わりの場面を飛ばす(押したとき)
    pub fn hurry(&mut self, now: f64) {
        self.now = now;
        match self.phase {
            Phase::Intro => self.arrive(),
            Phase::Ending => match &mut self.hint {
                // 案内は，動きを飛ばした人にも見せる
                Some(hint) if self.letter.is_some() || hint.age.is_none() => {
                    hint.age.get_or_insert(0.0);
                    self.agenda.clear();
                    self.letter = None;
                    self.visible = false;
                    self.energy = 0.0;
                    self.word.set(&self.faces, "", Place::Hero);
                    self.card[2].set(0.0);
                    self.card[3].set(0.0);
                }
                _ => self.phase = Phase::Closed,
            },
            Phase::Open | Phase::Closed => {}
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
            Scene::Contents => palette(sky::NIGHT),
            Scene::Tour { chapter, .. } => CHAPTERS[chapter.saturating_sub(1) % CHAPTERS.len()],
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

    /// 終わりの場面(finish)のあとに，text を案内として出す．動きを減らす設定でも，案内だけは見せる
    pub fn announce(&mut self, text: &str) {
        self.hint = Some(Hint {
            text: text.to_owned(),
            age: None,
        });
        if self.phase == Phase::Closed {
            self.phase = Phase::Ending;
            self.hurry(self.now);
        }
    }

    /// 案内の文と，出てからのミリ秒・濃さ．出していなければ None
    pub fn hint(&self) -> Option<(&str, f32, f32)> {
        let hint = self.hint.as_ref()?;
        let age = hint.age?;
        let alpha = ((hint::LENGTH - age) / hint::FADE).clamp(0.0, 1.0);
        Some((&hint.text, age * 1000.0, alpha))
    }

    /// 終わりの動きが済み，案内だけを出しているか
    pub fn shows_hint_only(&self) -> bool {
        self.phase == Phase::Ending && self.letter.is_none() && !self.visible
    }

    /// 案内の時計を進める．「あ」が着いて少ししてから出し，読める長さのあとで閉じる
    fn step_hint(&mut self, seconds: f32) {
        let landed = self
            .letter
            .and_then(|letter| letter.flight)
            .is_some_and(|time| time > ending::ARRIVAL + hint::DELAY);
        let Some(hint) = &mut self.hint else {
            return;
        };
        match &mut hint.age {
            Some(age) => {
                *age += seconds;
                if *age >= hint::LENGTH {
                    self.phase = Phase::Closed;
                }
            }
            None if landed => hint.age = Some(0.0),
            None => {}
        }
    }

    /// 終わりの場面の着く所(案内を，その近くに出す)
    pub fn target(&self) -> (f32, f32) {
        self.target
    }

    /// 機能の紹介の終わりの場面．窓の光が，見てきた章の色を通りながら画面いっぱいに広がり，デスクトップへ溶ける
    pub fn farewell(&mut self, now: f64) {
        self.now = now;
        self.agenda.clear();
        if self.calm {
            self.phase = Phase::Closed;
            return;
        }
        self.phase = Phase::Ending;
        self.left = Some(now);
        self.farewell = Some(0.0);
        self.flood = None;
        self.colors = CHAPTERS[0];
        self.word.set(&self.faces, "", Place::Hero);
        self.card[2].goal = 0.0;
        self.card[3].goal = 0.0;
        self.light_x.goal = CENTER.0;
        self.light_width.goal = 450.0;
        self.day.tune(0.42, 9.0, 4.6);
        self.energy = 0.9;
        self.flash = 0.3;
        self.after(farewell::SAY, Cue::Say("ようこそ", Place::Hero));
        for (wait, x, y) in [(60.0, 330.0, 520.0), (420.0, 880.0, 260.0)] {
            self.after(wait, Cue::Pop(x, y));
        }
    }

    /// 終わりの場面で，窓が画面いっぱいに広がった割合
    fn grown(&self) -> f32 {
        self.farewell
            .map_or(0.0, |age| eased((age - farewell::GROW) / farewell::GROWING))
    }

    /// 終わりの場面で，光がまだ残っている割合
    fn presence(&self) -> f32 {
        self.farewell.map_or(1.0, |age| {
            1.0 - eased((age - farewell::DISSOLVE) / farewell::DISSOLVING)
        })
    }

    fn part(&mut self, seconds: f32) {
        let Some(age) = &mut self.farewell else {
            return;
        };
        *age += seconds;
        let at = (*age / farewell::COLORS).clamp(0.0, 1.0) * (CHAPTERS.len() - 1) as f32;
        let (from, share) = ((at as usize).min(CHAPTERS.len() - 2), at.fract());
        let share = if at as usize == CHAPTERS.len() - 1 {
            1.0
        } else {
            share
        };
        self.colors = std::array::from_fn(|index| {
            std::array::from_fn(|part| {
                let (a, b) = (CHAPTERS[from][index][part], CHAPTERS[from + 1][index][part]);
                a + (b - a) * share
            })
        });
        if *age >= farewell::DISSOLVE + farewell::DISSOLVING {
            self.visible = false;
            self.phase = Phase::Closed;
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
        self.after(1650.0, Cue::Launch);
    }

    /// 空がちぎれ，ひと呼吸だけゆっくりになってから，窓に集まる
    fn arrive(&mut self) {
        self.agenda.clear();
        // 字の中に見えていた光の面が，画面いっぱいになったところから続ける
        self.day.set(0.3);
        self.day.tune(0.3, 9.0, 5.4);
        self.ribbon = None;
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
                self.day.goal = -0.12;
            }
            Cue::Dive => {
                if let Some(ribbon) = &mut self.ribbon {
                    ribbon.dive();
                }
            }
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
                    latin: 0.0,
                    blur: 0.0,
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
        if self.phase == Phase::Ending {
            self.step_hint(real);
        }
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
        self.part(real);
    }

    /// 反対へ引いて，ためて，弧を描いて飛び込む．速さは，遅い → 止まる → 一気，と変える
    fn fly(&mut self, seconds: f32) {
        use ending::{BACK, FLIGHT, HOLD, LANDING};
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
        if time >= ending::ARRIVAL {
            self.land(time - ending::ARRIVAL, up);
            if time >= ending::ARRIVAL + LANDING {
                self.letter = None;
                self.visible = false;
                if self.hint.is_none() {
                    self.phase = Phase::Closed;
                }
            }
            return;
        }
        let t = ((time - BACK - HOLD) / FLIGHT).min(1.0);
        let along = t.powf(1.55);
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
            ((letter.x - before.0).hypot(letter.y - before.1) / seconds.max(0.001) / 1900.0)
                .min(1.0);
        letter
            .scale
            .set(1.33 - (1.33 - ending::SMALL) * along.powf(2.6));
        (letter.wide, letter.tall) = (1.0 - 0.2 * speed, 1.0 + 0.3 * speed);
        for (index, blob) in self.blobs.iter_mut().enumerate() {
            let order = index as f32 / 9.0;
            let at = curve((along - order * 0.24 * (1.0 - along * 0.45)).max(0.0));
            // 着く前に，しずくは光に溶ける
            let left = 1.0 - eased((along - 0.42) / 0.5);
            let radius = (44.0 * (1.0 - order).powf(1.35) + 3.0)
                * (0.42 + 0.58 * (1.0 - along).powf(0.6))
                * left;
            *blob = Blob {
                x: at.0,
                y: at.1,
                radius,
                target_radius: radius,
                goal: at,
                ..Blob::default()
            };
        }
        letter.blur = 0.05 * eased((along - 0.5) / 0.5);
        self.sway = 8.0 * (1.0 - along) + 1.0;
        self.trail.insert(0, (letter.x, letter.y));
        self.trail.truncate(26);
    }

    /// 着いた「あ」が，入力モードの表示の所で「A」に切り替わり，「あ」に戻ってから，吸い込まれる．age は着いてからの秒
    fn land(&mut self, age: f32, up: bool) {
        let Some(letter) = &mut self.letter else {
            return;
        };
        let inside = if up { 1.0 } else { -1.0 };
        // 画面の中へ少し戻り，やわらかく止まる
        let risen = 1.0 - (-age * 8.0).exp() * (age * 6.5).cos();
        let sunk = eased((age - ending::SINK) / (ending::LANDING - ending::SINK));
        letter.x = self.target.0;
        letter.y = self.target.1 + inside * ending::REST * risen * (1.0 - sunk);
        letter
            .scale
            .set((ending::SMALL + 0.42 * eased(age / 0.4)) * (1.0 - 0.55 * sunk));
        (letter.wide, letter.tall) = (1.0, 1.0);
        // 字は，ぼけながら溶けて替わる
        let [first, second] =
            ending::FLIPS.map(|at| eased((age - at + ending::MELT / 2.0) / ending::MELT));
        letter.latin = first - second;
        let melting = 4.0 * (first * (1.0 - first) + second * (1.0 - second));
        letter.blur = 0.05 * (-age * 6.0).exp() + 0.17 * melting + 0.34 * sunk;
        letter.alpha = 1.0 - sunk * sunk;
        self.trail.pop();
        self.visible = false;
    }

    /// 着いた所の光．閃光・広がる波・画面の端に沿って走る光・「あ」のまわりの明かりを，小さい画像で重ね，引き伸ばしてぼかす
    fn paint_landing(&mut self, canvas: &mut dyn Canvas, area: Rect) {
        const CELL: f32 = 7.0;
        const REACH: f32 = 470.0;
        let Some((letter, age)) = self
            .letter
            .and_then(|letter| Some((letter, letter.flight? - ending::ARRIVAL)))
            .filter(|(_, age)| *age >= 0.0)
        else {
            return;
        };
        let target = self.target;
        let left = (target.0 - REACH).max(area.x);
        let top = (target.1 - REACH).max(area.y);
        let (columns, rows) = (
            (((target.0 + REACH).min(area.max_x()) - left) / CELL).ceil() as usize + 1,
            (((target.1 + REACH).min(area.max_y()) - top) / CELL).ceil() as usize + 1,
        );
        let sunk = eased((age - ending::SINK) / (ending::LANDING - ending::SINK));
        let flash = (-age * 5.0).exp();
        let bloom = 70.0 + 210.0 * (1.0 - (-age * 4.0).exp());
        let streak = 0.9 * (-age * 2.8).exp();
        let run = 90.0 + 420.0 * (1.0 - (-age * 3.4).exp());
        let pulse = ending::FLIPS
            .iter()
            .map(|at| (-((age - at) / 0.24).powi(2)).exp())
            .sum::<f32>();
        let risen = eased(age / 0.35);
        let colors = self.colors;
        self.landing.resize(columns, rows);
        for row in 0..rows {
            for column in 0..columns {
                let at = (
                    left + (column as f32 + 0.5) * CELL,
                    top + (row as f32 + 0.5) * CELL,
                );
                let (dx, dy) = (at.0 - target.0, at.1 - target.1);
                // 縁が水面のようにゆらぐ
                let sway = field::noise(
                    at.0 * 0.011 + self.time * 0.9,
                    at.1 * 0.011 - self.time * 0.7,
                ) - 0.5;
                let distance = dx.hypot(dy) * (1.0 + sway * 0.1);
                let mut dark = 1.0;
                let mut sum = [0.0_f32; 3];
                let mut weight = 0.0;
                let mut add = |strength: f32, color: field::Rgb3| {
                    dark *= 1.0 - strength.clamp(0.0, 1.0);
                    weight += strength;
                    for part in 0..3 {
                        sum[part] += color[part] * strength;
                    }
                };
                let mixed = |from: usize, to: usize, share: f32| -> field::Rgb3 {
                    std::array::from_fn(|part| {
                        colors[from][part]
                            + (colors[to][part] - colors[from][part]) * share.clamp(0.0, 1.0)
                    })
                };
                let near = (letter.x - at.0).hypot(letter.y - at.1);
                add(
                    0.9 * flash * (-(distance / bloom).powi(2)).exp(),
                    mixed(3, 2, distance / bloom),
                );
                add(
                    streak * (-(dx / run).powi(2) - (dy / 15.0).powi(2)).exp(),
                    mixed(3, 2, dx.abs() / run),
                );
                add(
                    (0.82 + 0.12 * pulse) * risen * (1.0 - sunk) * (-(near / 74.0).powi(2)).exp(),
                    mixed(1, 0, near / 110.0),
                );
                add(
                    (0.3 + 0.16 * pulse) * risen * (1.0 - sunk) * (-(near / 190.0).powi(2)).exp(),
                    mixed(2, 1, near / 190.0),
                );
                let weight = weight.max(1e-4);
                self.landing
                    .set(column, row, sum.map(|part| part / weight), 1.0 - dark);
            }
        }
        canvas.fill_picture(
            &self.landing,
            Rect::new(left, top, columns as f32 * CELL, rows as f32 * CELL),
            None,
        );
    }

    /// 時間で動くものがあるか(光の面は，止まっているときもゆっくり流れる)
    pub fn lively(&self) -> bool {
        self.phase == Phase::Ending
            || !self.calm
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
        let (grown, presence) = (self.grown(), self.presence());
        // 始まりと終わりの場面では，画面の広さに合わせて色を置く．窓に集まるときに，窓の広さへ戻る
        let open = night.max(grown);
        let spread = |length: f32, natural: f32| 1.0 + ((length / natural).max(1.0) - 1.0) * open;
        let (wide, tall) = (spread(area.width, STAGE.0), spread(area.height, STAGE.1));
        let light = Light {
            time: self.time,
            seed: self.seed,
            day: self.day.value,
            center_x: self.light_x.value,
            width: self.light_width.value * wide,
            height: 330.0 * tall,
            flash: self.flash,
            veil: if self.sheer && self.phase == Phase::Intro {
                sky::BACKDROP_OPACITY
            } else {
                1.0
            },
        };
        let flood = self.flood.map(|(x, y, age, to)| Flood {
            x,
            y,
            radius: -320.0 + 1900.0 * (1.0 - (1.0 - (age / 1.35).min(1.0)).powf(2.4)),
            to,
        });
        self.paint_landing(canvas, area);
        if self.visible && (night > 0.5 || grown >= 1.0) {
            // 始まりと終わり: 舞台の全体が空
            let covered = field::paint_sky(
                &mut self.sky,
                area,
                24.0,
                &light,
                &self.ripples,
                &self.colors,
                flood.as_ref(),
            );
            let dusk = self.ribbon.as_ref().map_or(1.0, |ribbon| {
                if self.sheer {
                    eased(ribbon.time / 0.7)
                } else {
                    1.0
                }
            });
            canvas.set_opacity(presence * dusk);
            canvas.fill_picture(&self.sky, covered, None);
            canvas.set_opacity(1.0);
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
            let settled = self.united.value >= 0.999 && self.farewell.is_none();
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
            let mut lines = shape.outline(region, 11.0);
            if grown > 0.0 {
                // 窓の縁を，画面の端の外まで広げる
                let reach = |low: f32, high: f32, center: f32, half: f32| {
                    1.0 + (((center - low).max(high - center) + 40.0) / half - 1.0).max(0.0) * grown
                };
                let wide = reach(area.x, area.max_x(), CENTER.0, WINDOW.width / 2.0);
                let tall = reach(area.y, area.max_y(), CENTER.1, WINDOW.height / 2.0);
                for point in lines.iter_mut().flatten() {
                    point.0 = CENTER.0 + (point.0 - CENTER.0) * wide;
                    point.1 = CENTER.1 + (point.1 - CENTER.1) * tall;
                }
            }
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
            canvas.set_opacity(presence);
            self.word.paint(canvas, &self.faces, self.time);
            canvas.set_opacity(1.0);
        }
        if let Some(ribbon) = &self.ribbon {
            paint_glows(&mut self.glow, canvas, area, &ribbon.glows(), &self.colors);
            let world = (ribbon.lit() > 0.0).then(|| {
                field::paint_sky(
                    &mut self.world,
                    area,
                    24.0,
                    &Light {
                        day: 0.3,
                        flash: 0.0,
                        veil: 1.0,
                        ..light
                    },
                    &[],
                    &self.colors,
                    None,
                )
            });
            let reach = [
                (area.x, area.y),
                (area.max_x(), area.y),
                (area.x, area.max_y()),
                (area.max_x(), area.max_y()),
            ]
            .iter()
            .map(|corner| (corner.0 - 600.0).hypot(corner.1 - 430.0))
            .fold(0.0, f32::max);
            ribbon.paint(
                canvas,
                &self.colors,
                world.map(|covered| (&self.world, covered)),
                reach,
            );
        }
        if let Some(mut letter) = self.letter {
            // 弧を描いて飛び始めるまでは，しずくの真ん中に載せる
            if letter
                .flight
                .is_none_or(|time| time < ending::BACK + ending::HOLD)
            {
                let count = self.blobs.len() as f32;
                letter.x = self.blobs.iter().map(|blob| blob.x).sum::<f32>() / count;
                letter.y = self.blobs.iter().map(|blob| blob.y).sum::<f32>() / count;
            }
            let glows: Vec<_> = self
                .trail
                .iter()
                .enumerate()
                .step_by(2)
                .map(|(index, at)| {
                    let order = index as f32 / 26.0;
                    ribbon::Glow {
                        x: at.0,
                        y: at.1,
                        wide: 58.0 * (1.0 - 0.5 * order),
                        tall: 58.0 * (1.0 - 0.5 * order),
                        strength: 0.4 * (1.0 - order).powi(2),
                        hue: order * 2.0,
                    }
                })
                .collect();
            paint_glows(&mut self.glow, canvas, area, &glows, &self.colors);
            let size = 66.0 * letter.scale.value;
            let white = |alpha: f32| Color {
                red: 1.0,
                green: 1.0,
                blue: 1.0,
                alpha: letter.alpha * alpha,
            };
            let mut soft = Vec::new();
            for (character, share) in [('あ', 1.0 - letter.latin), ('A', letter.latin)] {
                if share <= 0.004 {
                    continue;
                }
                let (wide, tall) = (size * letter.wide, size * letter.tall);
                if letter.blur > 0.012 {
                    self.sheet.put(
                        &mut soft,
                        character,
                        letter.x,
                        letter.y + 0.03 * tall,
                        (wide, tall),
                        0.0,
                        letter.blur,
                        white(share),
                    );
                } else if let Some(glyph) = self.faces.heavy.glyph(character) {
                    canvas.fill_outline(
                        &glyph.outline,
                        Affine::stretched(
                            letter.x - glyph.advance / 2.0 * wide,
                            letter.y + (self.faces.heavy.middle() + 0.03) * tall,
                            wide,
                            tall,
                        ),
                        white(share),
                    );
                }
            }
            canvas.draw_sprites(&self.sheet.sprites, &soft);
        }
    }
}

/// 帯や字から出る光を，小さい画像で重ね，引き伸ばしてぼかす
fn paint_glows(
    picture: &mut Picture,
    canvas: &mut dyn Canvas,
    area: Rect,
    glows: &[ribbon::Glow],
    colors: &Palette,
) {
    const CELL: f32 = 24.0;
    let glows: Vec<_> = glows
        .iter()
        .filter(|glow| glow.strength > 0.004)
        .map(|glow| (glow, ribbon::tint(colors, glow.hue, 0.08)))
        .collect();
    if glows.is_empty() {
        return;
    }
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
            let (mut dark, mut weight, mut sum) = (1.0, 1e-4, [0.0_f32; 3]);
            for (glow, color) in &glows {
                let far =
                    ((at.0 - glow.x) / glow.wide).powi(2) + ((at.1 - glow.y) / glow.tall).powi(2);
                let light = glow.strength * (-far).exp();
                dark *= 1.0 - light.min(1.0);
                weight += light;
                for (total, part) in sum.iter_mut().zip(color) {
                    *total += part * light;
                }
            }
            picture.set(column, row, sum.map(|part| part / weight), 1.0 - dark);
        }
    }
    canvas.fill_picture(
        picture,
        Rect::new(area.x, area.y, columns as f32 * CELL, rows as f32 * CELL),
        None,
    );
}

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
        run(&mut theatre, now, 6000.0);
        assert_eq!(theatre.phase, Phase::Closed);
    }

    #[test]
    fn 終わりの案内は動きを飛ばしても減らしても見せる() {
        for calm in [false, true] {
            let mut theatre = Theatre::new(7, calm).unwrap();
            theatre.set_sheer(true);
            theatre.settle(Scene::Done);
            theatre.finish((1100.0, 8.0), 0.0);
            theatre.announce("案内");
            assert_eq!(theatre.phase, Phase::Ending);
            assert_eq!(theatre.hint().is_some(), calm);
            let now = run(&mut theatre, 0.0, 300.0);
            // 1 回目は動きを飛ばして案内だけにし，2 回目で閉じる
            theatre.hurry(now);
            if calm {
                assert_eq!(theatre.phase, Phase::Closed);
                continue;
            }
            assert_eq!(theatre.phase, Phase::Ending);
            assert_eq!(theatre.hint().map(|(text, ..)| text), Some("案内"));
            assert_eq!(theatre.backdrop().alpha, 0.0);
            theatre.hurry(now);
            assert_eq!(theatre.phase, Phase::Closed);
        }
        // 押さなければ，読める長さのあとで閉じる
        let mut theatre = Theatre::new(7, true).unwrap();
        theatre.finish((1100.0, 8.0), 0.0);
        theatre.announce("案内");
        let now = run(&mut theatre, 0.0, 3000.0);
        assert_eq!(theatre.phase, Phase::Ending);
        run(&mut theatre, now, 1500.0);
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
    fn 終わりの場面は最後まで動いて閉じ押すとすぐ閉じる() {
        for tour in [false, true] {
            let close = |theatre: &mut Theatre, now: f64| {
                if tour {
                    theatre.farewell(now);
                } else {
                    theatre.finish((1100.0, 8.0), now);
                }
            };
            let mut theatre = Theatre::new(5, false).unwrap();
            theatre.set_sheer(true);
            theatre.settle(Scene::Done);
            assert_eq!(theatre.backdrop().alpha, sky::BACKDROP_OPACITY);
            close(&mut theatre, 0.0);
            // 途中では閉じず，終わりには暗い舞台が消えている
            let now = run(&mut theatre, 0.0, 2600.0);
            assert_eq!(theatre.phase, Phase::Ending);
            assert!(theatre.backdrop().alpha < 0.01 || !tour);
            run(&mut theatre, now, 3000.0);
            assert_eq!(theatre.phase, Phase::Closed);
            let mut theatre = Theatre::new(5, false).unwrap();
            theatre.settle(Scene::Done);
            close(&mut theatre, 0.0);
            let now = run(&mut theatre, 0.0, 300.0);
            theatre.hurry(now);
            assert_eq!(theatre.phase, Phase::Closed);
        }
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
