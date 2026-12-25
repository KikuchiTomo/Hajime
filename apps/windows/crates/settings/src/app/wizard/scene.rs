#![forbid(unsafe_code)]

//! 基本の設定のページの中身(舞台の窓の上に載せる字・選ぶボタン・実演)．ページごとに配置と動きを変える．
//! 座標は窓の左上を (0, 0) とする 900 × 600．光の面と大きい字は show::Theatre が描く．
//! 選べるものの場所(scene_targets)は，描く所・押す所・読み上げで同じものを使う

use super::show::glyph::{Face, Faces};
use super::show::real::{Look, Pen, ROWS};
use super::show::{self, field, Facts, Phase, Scene, Theatre, THEMES, WINDOW};
use super::*;
use crate::app::paint::{Affine, TextLayout};
use tokens::onboarding_sky as sky;
use tokens::size::{part, space};

/// 白い字と，白い面の上の字
const WHITE: Color = Color::token(sky::WHITE, 1.0);
const INK: Color = Color::token(sky::INK, 1.0);
const QUIET_INK: Color = Color::token(sky::QUIET_INK, 1.0);
const RULE: Color = Color::token(sky::RULE, 1.0);
const CARET: Color = Color::token(sky::CARET, 1.0);
/// 選んでいないボタンの地(明るい面でも暗い面でも，白い字が読める濃さ)
const CHIP: Color = Color::token(sky::CHIP, 0.3);
const NOTICE_INK: Color = Color::token(sky::NOTICE, 1.0);
/// 出てくる動き(行き過ぎてから戻る)
const SPRINGY: Easing = Easing::new(0.16, 1.18, 0.3, 1.0);
const FLIP: Easing = Easing::new(0.2, 1.5, 0.4, 1.0);
const DOOR: Easing = Easing::new(0.2, 1.12, 0.3, 1.0);
const ROLL: Easing = Easing::new(0.45, 0.0, 0.1, 1.06);
/// 足元のボタンの高さと上の端
const PILL_HEIGHT: f32 = 46.0;
const FOOT: f32 = 506.0;
const FOOT_CHOICES: f32 = 508.0;
const LEFT: f32 = 42.0;
/// 押したキーの札の高さ
const KEY_PILL: f32 = 34.0;
/// 動きを減らす設定で見せる絵の時刻(ミリ秒．動き回るものが，左右に釣り合う時)
const STILL_ART: f64 = 42_550.0;
/// 選ぶボタンの左に出す，設定の名前の字の大きさ
const CHOICE_NAME: f32 = 15.0;
/// 開いた帯と閉じた帯の幅
const SLAT_OPEN: f32 = 322.0;
const SLAT: f32 = 48.0;
const SLAT_TOP: f32 = 104.0;
const SLAT_HEIGHT: f32 = 374.0;
const DIGIT: f32 = 236.0;

/// 入力方式ごとの，キーに見せる字(10 個ずつ 3 段)
const LEGENDS: [[&str; 3]; 5] = [
    ["QWERTYUIOP", "ASDFGHJKL;", "ZXCVBNM,./"],
    [
        "たていすかんなにらせ",
        "ちとしはきくまのりれ",
        "つさそひこみもねるめ",
    ],
    ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"],
    ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"],
    [
        "。かたこさらちくつ、",
        "うしてけせはときいん",
        ".ひすふへめそねほ・",
    ],
];

/// 版の数字の，替わる前・替わったあと・回る回数(0 は回らない)と，見本に出す次の版
fn version_digits(version: &str) -> (Vec<(String, String, usize)>, String) {
    const TURNS: [usize; 4] = [1, 2, 3, 2];
    let mut current = [0_u32; 3];
    // リリース候補(0.5.3-rc1)は数字の部分だけを見る
    let number = version.split('-').next().unwrap_or_default();
    for (place, part) in current.iter_mut().zip(number.split('.')) {
        *place = part.parse().unwrap_or(0);
    }
    let next = [current[0], current[1] + 1, 0];
    let mut digits = Vec::new();
    for (part, (before, after)) in current.iter().zip(&next).enumerate() {
        let (before, after) = (before.to_string(), after.to_string());
        if part > 0 {
            digits.push((".".to_owned(), ".".to_owned(), 0));
        }
        for index in 0..before.len().max(after.len()) {
            let digit = |text: &str| text.get(index..=index).unwrap_or("").to_owned();
            digits.push((digit(&before), digit(&after), TURNS[(part + index) % 4]));
        }
    }
    (digits, next.map(|part| part.to_string()).join("."))
}

/// 置いた乱れ(字や部品ごとの遅れ．同じ番号なら同じ値)
fn scatter(index: usize, kind: usize) -> f32 {
    let value = (index as f32 * 12.99 + kind as f32 * 78.2 + 97.0).sin() * 43758.547;
    value - value.floor()
}

pub(super) struct Text<'a> {
    pub face: &'a Face,
    pub size: f32,
    pub spacing: f32,
}

impl Text<'_> {
    pub fn width(&self, text: &str) -> f32 {
        let count = text.chars().count() as f32;
        text.chars()
            .filter_map(|c| self.face.glyph(c))
            .map(|glyph| glyph.advance)
            .sum::<f32>()
            * self.size
            + self.spacing * self.size * (count - 1.0).max(0.0)
    }

    pub fn paint(&self, canvas: &mut dyn Canvas, text: &str, left: f32, middle: f32, color: Color) {
        let mut x = left;
        for character in text.chars() {
            let Some(glyph) = self.face.glyph(character) else {
                continue;
            };
            canvas.fill_outline(
                &glyph.outline,
                Affine::placed(x, middle + self.face.middle() * self.size, self.size),
                color,
            );
            x += (glyph.advance + self.spacing) * self.size;
        }
    }

    pub fn centered(
        &self,
        canvas: &mut dyn Canvas,
        text: &str,
        center: f32,
        middle: f32,
        color: Color,
    ) {
        self.paint(canvas, text, center - self.width(text) / 2.0, middle, color);
    }

    /// 1 字ずつ，ばらばらの所から集まって出る．elapsed は見せ始めてからのミリ秒
    #[allow(clippy::too_many_arguments)]
    fn gather(
        &self,
        canvas: &mut dyn Canvas,
        text: &str,
        left: f32,
        middle: f32,
        color: Color,
        elapsed: f32,
    ) {
        let mut x = left;
        for (index, character) in text.chars().enumerate() {
            let Some(glyph) = self.face.glyph(character) else {
                continue;
            };
            let delay = 110.0 + index as f32 * 32.0 + scatter(index, 1) * 80.0;
            let t = ((elapsed - delay) / (800.0 + scatter(index, 2) * 400.0)).clamp(0.0, 1.0);
            let left_over = 1.0 - SPRINGY.apply(t);
            let turn = (scatter(index, 7) * 16.0 - 8.0).to_radians() * left_over;
            let (dx, dy) = (
                (scatter(index, 3) * 26.0 - 6.0) * left_over,
                (18.0 + scatter(index, 4) * 26.0) * left_over,
            );
            let alpha = (t / 0.45).min(1.0);
            let place = Affine::turned(
                x + dx,
                middle + self.face.middle() * self.size + dy,
                self.size,
                self.size,
                turn,
            );
            canvas.fill_outline(&glyph.outline, place, color.with_alpha(alpha));
            x += (glyph.advance + self.spacing) * self.size;
        }
    }
}

/// 候補ウィンドウの配色(テーマの選択肢の順)
fn look(index: usize) -> Look {
    const NAMES: [&str; 10] = [
        "standard",
        "indigo",
        "indigo-night",
        "platinum",
        "desk",
        "washi",
        "neon",
        "terminal",
        "nordic",
        "contrast",
    ];
    let name = NAMES[index.min(NAMES.len() - 1)];
    let theme = tokens::THEMES
        .iter()
        .find(|(known, _)| *known == name)
        .map_or(&tokens::THEMES[0].1, |(_, palette)| palette);
    // 角の無いテーマは，線を枠と別の色にする(製品の描き方と同じ)
    let square = matches!(index, 3 | 4);
    Look {
        surface: theme.surface.into(),
        frame: theme.frame.into(),
        line: match index {
            3 => theme.bevel_shadow.into(),
            4 => theme.bevel_light.into(),
            _ => theme.frame.into(),
        },
        text: theme.text.into(),
        detail: theme.text_detail.into(),
        selection: theme.selection.into(),
        selection_text: theme.selection_text.into(),
        square,
        serif: index == 5,
    }
}

/// 章の一覧の札の並び
const TILE_COLUMNS: usize = 5;

fn tile_rect(index: usize) -> Rect {
    const GAP: f32 = 14.0;
    const TOP: f32 = 100.0;
    const HEIGHT: f32 = 186.0;
    let width = (900.0 - LEFT * 2.0 - GAP * (TILE_COLUMNS - 1) as f32) / TILE_COLUMNS as f32;
    Rect::new(
        LEFT + (index % TILE_COLUMNS) as f32 * (width + GAP),
        TOP + (index / TILE_COLUMNS) as f32 * (HEIGHT + GAP),
        width,
        HEIGHT,
    )
}

/// 案内の文を，読点のあとで 2 行に分ける
fn hint_lines(text: &str) -> Vec<&str> {
    match text.split_once('、') {
        Some((head, tail)) => vec![&text[..head.len() + '、'.len_utf8()], tail],
        None => vec![text],
    }
}

/// 終わりの案内の場所(舞台の座標)．「あ」が着いた所の近くに出す
pub(super) fn hint_rect(show: &Theatre, area: Rect) -> Rect {
    let bold = Text {
        face: &show.faces.bold,
        size: 15.0,
        spacing: 0.0,
    };
    let text = show.hint().map_or("", |(text, ..)| text);
    let lines = hint_lines(text);
    let widest = lines
        .iter()
        .map(|line| bold.width(line))
        .fold(0.0, f32::max);
    let (width, height) = (widest + 112.0, 84.0);
    let target = show.target();
    let y = if target.1 < area.y + area.height / 2.0 {
        area.y + 132.0
    } else {
        area.max_y() - 132.0 - height
    };
    let x = (target.0 - width / 2.0).min(area.max_x() - width - 24.0);
    Rect::new(x, y, width, height)
}

impl Wizard {
    pub(super) fn scene_id(&self, index: usize) -> Scene {
        Scene::of(
            &self.guide.pages[index].id,
            self.guide.chapter_of(index),
            index,
            self.page_layout(index),
        )
    }

    /// 機能の紹介のページの組み立て．設定が多くて 1 列に並ばないページだけ，白い面に並べる
    fn page_layout(&self, index: usize) -> show::Layout {
        let page = &self.guide.pages[index];
        let few = page.more.is_empty()
            && page.kind.is_none()
            && page.notice.is_none()
            && page.set.len() <= 1;
        let fits = page
            .set
            .first()
            .and_then(|name| self.guide.settings.get(name))
            .is_none_or(|setting| match setting.kind {
                SettingKind::Num => false,
                SettingKind::Pick => setting.options.len() <= 3,
                _ => true,
            });
        if few && fits {
            show::Layout::Open
        } else if index.is_multiple_of(2) {
            show::Layout::Right
        } else {
            show::Layout::Left
        }
    }

    /// 今のページの組み立て．舞台を使わないときと，基本の設定のページでは None
    pub(super) fn layout_kind(&self) -> Option<show::Layout> {
        match self.scene_id(self.page) {
            Scene::Tour { layout, .. } if self.staged() => Some(layout),
            _ => None,
        }
    }

    /// 光の面の舞台で見せているか
    pub(super) fn staged(&self) -> bool {
        self.faces.is_some()
    }

    fn option_index(&self, name: &str) -> usize {
        let current = self
            .value(name)
            .or_else(|| Values::default_value(self.reader()?, name));
        self.guide
            .settings
            .get(name)
            .and_then(|setting| {
                setting
                    .options
                    .iter()
                    .position(|option| current.as_ref() == Some(&json!(option.value)))
            })
            .unwrap_or(0)
    }

    /// 舞台の動きに渡す，今の値
    pub(super) fn facts(&self) -> Facts {
        Facts {
            style: self.option_index("inputStyle"),
            live: self.value("liveConversion") != Some(json!(false)),
            view: self.option_index("candidatePresentation"),
            theme: self.option_index("theme"),
            updates: self.is_on("checksForUpdates"),
        }
    }

    /// 選ぶボタンの短い名前(読み上げには元の名前を使う)
    fn short_label<'a>(&'a self, name: &str, value: &str, label: &'a str) -> &'a str {
        match (name, value) {
            (values::SWITCH, "separate") => "無変換・変換",
            (values::SWITCH, "single") => "半角/全角",
            (values::SWITCH, "alt") => "左右の Alt",
            (values::SWITCH, "ctrlSpace") => "Ctrl + Space",
            ("liveConversion" | "checksForUpdates", "true") => "オン",
            ("liveConversion" | "checksForUpdates", "false") => "オフ",
            _ => label,
        }
    }

    /// 英数とかなにするキーの名前
    fn switch_names(&self) -> (&'static str, &'static str) {
        match self.switch().as_str() {
            "separate" => ("無変換", "変換"),
            "alt" => ("左 Alt", "右 Alt"),
            "ctrlSpace" => ("Ctrl + Space", "Ctrl + Space"),
            _ => ("半角/全角", "半角/全角"),
        }
    }

    /// 機能の紹介で，選ぶボタンの左に出す設定の名前．題と同じなら出さない
    fn choice_name(&self, scene: Scene) -> Option<&str> {
        let open = matches!(
            scene,
            Scene::Tour {
                layout: show::Layout::Open,
                ..
            }
        );
        let page = self.current_page();
        let name = page.set.first().filter(|_| open && self.ready())?;
        let label = self.guide.settings.get(name)?.label.as_str();
        (label != page.title).then_some(label)
    }

    /// 今のページの，下に並べる選択肢の名前
    fn scene_choices(&self) -> Vec<String> {
        let page = self.current_page();
        let Some(name) = page.set.first().filter(|_| self.ready()) else {
            return Vec::new();
        };
        let Some(setting) = self.guide.settings.get(name) else {
            return Vec::new();
        };
        match setting.kind {
            SettingKind::Toggle if setting.options.is_empty() => {
                return vec!["オン".into(), "オフ".into()]
            }
            SettingKind::List => return vec![self.guide.ui.edit.clone()],
            _ => {}
        }
        setting
            .options
            .iter()
            .map(|option| {
                self.short_label(name, &option.value, option.label.text())
                    .to_string()
            })
            .collect()
    }

    pub(super) fn scene_chosen(&self) -> Option<usize> {
        let name = self.current_page().set.first()?;
        let value = self.value(name)?;
        let setting = self.guide.settings.get(name)?;
        if setting.kind == SettingKind::Toggle {
            return Some(if value == json!(true) { 0 } else { 1 });
        }
        if name == "theme" && self.uses_custom_theme() {
            return None;
        }
        setting
            .options
            .iter()
            .position(|option| value == json!(option.value))
    }

    /// 押せるものと場所(窓の座標)．舞台が開いているときだけ
    pub(super) fn scene_targets(&self) -> Vec<(Target, Rect)> {
        let open = self
            .show
            .as_ref()
            .is_some_and(|show| show.phase == Phase::Open);
        match &self.faces {
            Some(faces) if open => self.scene_places(faces),
            _ => Vec::new(),
        }
    }

    /// 今のページの，押せるものの並び
    fn scene_places(&self, faces: &Faces) -> Vec<(Target, Rect)> {
        let scene = self.scene_id(self.page);
        let mut targets = Vec::new();
        let pill = |label: &str, size: f32, padding: f32| {
            (Text {
                face: &faces.bold,
                size,
                spacing: 0.0,
            }
            .width(label)
                + padding * 2.0)
                .ceil()
        };
        match scene {
            Scene::Theme => {
                let chosen = self.facts().theme;
                for index in 0..THEMES.len().min(
                    self.guide
                        .settings
                        .get("theme")
                        .map_or(0, |setting| setting.options.len()),
                ) {
                    let after = if index > chosen {
                        SLAT_OPEN - SLAT
                    } else {
                        0.0
                    };
                    let width = if index == chosen { SLAT_OPEN } else { SLAT };
                    targets.push((
                        Target::Theme(0, index),
                        Rect::new(
                            46.0 + index as f32 * (SLAT + 6.0) + after,
                            SLAT_TOP,
                            width,
                            SLAT_HEIGHT,
                        ),
                    ));
                }
            }
            Scene::Style => {
                let (mut x, mut y) = (LEFT, 98.0);
                for (index, label) in self.scene_choices().iter().enumerate() {
                    let width = pill(label, 14.0, part::PILL_PADDING_X_SMALL);
                    if x + width > LEFT + 480.0 {
                        (x, y) = (LEFT, y + 52.0);
                    }
                    targets.push((Target::Choice(0, index), Rect::new(x, y, width, 44.0)));
                    x += width + space::GROUP;
                }
            }
            Scene::Tour {
                layout: show::Layout::Left | show::Layout::Right,
                ..
            } => targets.extend(self.part_targets()),
            Scene::Contents => {
                for chapter in 1..self.guide.chapters.len() {
                    targets.push((Target::Chapter(chapter), tile_rect(chapter - 1)));
                }
                if self.resume.is_some_and(|page| page != self.page) {
                    let width = pill(&self.guide.ui.resume, 15.0, part::PILL_PADDING_X);
                    targets.push((
                        Target::Resume,
                        Rect::new(LEFT, FOOT_CHOICES, width, PILL_HEIGHT),
                    ));
                }
            }
            Scene::Hero | Scene::Done => {}
            _ => {
                let (size, padding, height) = match scene {
                    Scene::Switch => (14.0, part::PILL_PADDING_X_CHOICE, 44.0),
                    Scene::View => (15.0, part::PILL_PADDING_X_CHOICE, PILL_HEIGHT),
                    _ => (15.0, part::PILL_PADDING_X, PILL_HEIGHT),
                };
                let mut x = LEFT
                    + self.choice_name(scene).map_or(0.0, |name| {
                        pill(name, CHOICE_NAME, 0.0) + space::WINDOW * 2.0
                    });
                let edits = self
                    .current_page()
                    .set
                    .first()
                    .and_then(|name| self.guide.settings.get(name))
                    .is_some_and(|setting| setting.kind == SettingKind::List);
                for (index, label) in self.scene_choices().iter().enumerate() {
                    let width = pill(label, size, padding);
                    targets.push((
                        if edits {
                            Target::Edit(0)
                        } else {
                            Target::Choice(0, index)
                        },
                        Rect::new(x, FOOT_CHOICES, width, height),
                    ));
                    x += width + space::GROUP;
                }
                if self.current_page().link.is_some() && !edits {
                    targets.push((
                        Target::EditPlace,
                        Rect::new(
                            x,
                            FOOT_CHOICES,
                            pill(&self.guide.ui.edit, size, padding),
                            height,
                        ),
                    ));
                }
            }
        }
        if scene == Scene::Done && self.input_state == InputState::Missing {
            targets.push((
                Target::AddInput,
                Rect::new(
                    436.0,
                    446.0,
                    pill(&self.guide.ui.add_input, 14.0, part::PILL_PADDING_X_SMALL),
                    40.0,
                ),
            ));
        }
        let done = scene == Scene::Done;
        let mut right = match scene {
            Scene::Done => 840.0,
            Scene::Tour {
                layout: show::Layout::Right,
                ..
            } => 852.0,
            Scene::Tour {
                layout: show::Layout::Left,
                ..
            } => 424.0,
            _ => 858.0,
        };
        let width = pill(self.next_label(), 15.0, part::PILL_PADDING_X);
        right -= width;
        let next = (Target::Next, Rect::new(right, FOOT, width, PILL_HEIGHT));
        // 基本の設定の終わりでは，機能の紹介へ進むほかに，ここで終えられる
        let start = done.then(|| {
            let width = pill(self.close_label(), 15.0, part::PILL_PADDING_X);
            right -= space::GROUP + space::INLINE + width;
            (Target::Finish, Rect::new(right, FOOT, width, PILL_HEIGHT))
        });
        if self.page > 0 {
            let width = pill(&self.guide.ui.back, 15.0, part::PILL_PADDING_X);
            targets.push((
                Target::Back,
                Rect::new(right - space::INLINE - width, FOOT, width, PILL_HEIGHT),
            ));
        }
        targets.extend(start);
        targets.push(next);
        for (index, rect) in self.scene_dots() {
            targets.push((
                Target::Dot(index),
                Rect::new(
                    rect.x - 3.0,
                    rect.y - 12.0,
                    rect.width + 6.0,
                    rect.height + 24.0,
                ),
            ));
        }
        if !done {
            targets.push((Target::Finish, self.close_rect()));
        }
        if matches!(scene, Scene::Tour { .. }) {
            // 章の一覧へは，どのページからも戻れる(閉じるボタンの左)
            let width = pill(&self.guide.ui.list, 14.0, part::PILL_PADDING_X_SMALL);
            let close = self.close_rect();
            targets.push((
                Target::Contents,
                Rect::new(close.x - space::GROUP - width, close.y, width, close.height),
            ));
        }
        targets
    }

    /// 終わりに「あ」が飛んでいく所．入力モードの表示は，Windows ではタスクバーの右の端，GNOME などでは上のバーの右の端にある
    pub(super) fn mode_place(&self) -> (f32, f32) {
        let area = self.stage_area();
        if cfg!(windows) {
            (area.max_x() - 237.0, area.max_y() + 10.0)
        } else {
            (area.max_x() - 150.0, area.y - 10.0)
        }
    }

    /// 窓の外の右上に置く，閉じるボタン(あとで設定する)
    fn close_rect(&self) -> Rect {
        let area = self.stage_area();
        Rect::new(
            area.max_x() - WINDOW.x - 56.0,
            area.y - WINDOW.y + 12.0,
            44.0,
            44.0,
        )
    }

    fn scene_dots(&self) -> Vec<(usize, Rect)> {
        if self.current_page().kind == Some(PageKind::Contents) {
            return Vec::new();
        }
        let pages = self.guide.chapter_pages(self.chapter());
        let length = pages.len() as f32 * 14.0 + 10.0;
        let (mut x, y) = match self.scene_id(self.page) {
            Scene::Done => (50.0, 546.0),
            Scene::Tour {
                layout: show::Layout::Right,
                ..
            } => (36.0, 554.0),
            Scene::Tour {
                layout: show::Layout::Left,
                ..
            } => (496.0, 554.0),
            _ => (852.0 - length, 50.0),
        };
        pages
            // 章の一覧は，ページの並びに数えない
            .filter(|index| self.guide.pages[*index].kind != Some(PageKind::Contents))
            .map(|index| {
                let width = if index == self.page { 24.0 } else { 7.0 };
                let rect = Rect::new(x, y, width, 7.0);
                x += width + part::PAGE_DOT_GAP;
                (index, rect)
            })
            .collect()
    }

    // MARK: - 描く

    pub(super) fn paint_scene(&self, canvas: &mut dyn Canvas, show: &Theatre) {
        let (alpha, shift) = show.content();
        if show.phase != Phase::Open || alpha <= 0.0 {
            return;
        }
        canvas.set_opacity(alpha);
        canvas.translate(shift, 0.0);
        let elapsed = (show.now() - show.entered).min(1.0e7) as f32;
        let scene = show.scene;
        let heavy = |size: f32, spacing: f32| Text {
            face: &show.faces.heavy,
            size,
            spacing,
        };
        let bold = |size: f32| Text {
            face: &show.faces.bold,
            size,
            spacing: 0.0,
        };
        // 替わり目には，前のページの中身を見せる
        let page = match scene {
            Scene::Tour { page, .. } => &self.guide.pages[page.min(self.guide.pages.len() - 1)],
            _ => self
                .guide
                .pages
                .iter()
                .find(|page| Scene::of(&page.id, 0, 0, show::Layout::Open) == scene)
                .unwrap_or_else(|| self.current_page()),
        };
        // 機能の紹介の中身は今のページのものなので，替わり目には出さない
        let current = scene == self.scene_id(self.page);
        match scene {
            Scene::Tour { layout, .. } => {
                if current {
                    self.paint_tour(canvas, show, layout, elapsed);
                }
                match layout {
                    show::Layout::Open => {
                        heavy(30.0, -0.02).gather(canvas, &page.title, 46.0, 53.5, WHITE, elapsed)
                    }
                    _ => {
                        let left = if layout == show::Layout::Left {
                            48.0
                        } else {
                            476.0
                        };
                        for (index, line) in self
                            .broken(&page.title, TextStyle::Title, 376.0)
                            .lines()
                            .enumerate()
                        {
                            heavy(27.0, -0.02).gather(
                                canvas,
                                line,
                                left,
                                53.0 + index as f32 * 39.0,
                                INK,
                                elapsed,
                            );
                        }
                    }
                }
            }
            Scene::Hero => bold(19.0).paint(
                canvas,
                &page.title,
                58.0,
                67.3,
                WHITE.with_alpha((elapsed / 300.0).min(1.0)),
            ),
            Scene::Done => {
                heavy(34.0, -0.02).gather(canvas, &page.title, 436.0, 85.0, INK, elapsed)
            }
            _ => heavy(30.0, -0.02).gather(canvas, &page.title, 46.0, 53.5, WHITE, elapsed),
        }
        match scene {
            Scene::Switch => self.paint_halves(canvas, show),
            Scene::Style => self.paint_keyboard_scene(canvas, show, elapsed),
            Scene::View => self.paint_window_scene(canvas, show),
            Scene::Theme => self.paint_slats(canvas, show, elapsed),
            Scene::Updates => self.paint_version(canvas, show, elapsed),
            Scene::Done => self.paint_summary(canvas, show, elapsed),
            Scene::Contents => self.paint_contents(canvas, show, elapsed),
            _ => {}
        }
        canvas.translate(-shift, 0.0);
        canvas.set_opacity(1.0);
        // 替わり目には，押すものを出さない
        if show.left.is_none() {
            self.paint_controls(canvas, show, scene);
        }
    }

    /// 機能の紹介の章の一覧．章の光の色の札を並べる．見たページの割合を，足元の線で示す
    fn paint_contents(&self, canvas: &mut dyn Canvas, show: &Theatre, elapsed: f32) {
        let now = self.now();
        let heavy = Text {
            face: &show.faces.heavy,
            size: 20.0,
            spacing: -0.02,
        };
        for chapter in 1..self.guide.chapters.len() {
            let index = chapter - 1;
            let state = self.state(Target::Chapter(chapter), now);
            let delay =
                60.0 + (index % TILE_COLUMNS) as f32 * 45.0 + (index / TILE_COLUMNS) as f32 * 70.0;
            let t = ((elapsed - delay) / 620.0).clamp(0.0, 1.0);
            let rise = (1.0 - SPRINGY.apply(t)) * 46.0 - state.hover * 5.0
                + if state.pressed { 3.0 } else { 0.0 };
            let place = tile_rect(index);
            let rect = Rect::new(place.x, place.y + rise, place.width, place.height);
            canvas.set_opacity(show.content().0 * (t / 0.35).min(1.0));
            show::soft_shadow(canvas, rect, 18.0, 16.0, 8.0, 0.22 + state.hover * 0.14);
            paint_slat(canvas, rect, &show::CHAPTERS[index % show::CHAPTERS.len()]);
            let name = self.broken(&self.guide.chapters[chapter].name, TextStyle::Title, 128.0);
            let lines: Vec<&str> = name.lines().collect();
            for (at, line) in lines.iter().enumerate() {
                let middle = rect.y + 30.0 + at as f32 * 27.0;
                heavy.paint(canvas, line, rect.x + 16.0, middle, WHITE);
            }
            let pages = self.guide.chapter_pages(chapter);
            let seen = pages
                .clone()
                .filter(|page| self.seen.contains(page))
                .count();
            let bar = Rect::new(rect.x + 16.0, rect.max_y() - 18.0, rect.width - 32.0, 4.0);
            canvas.fill_round(bar, 2.0, WHITE.with_alpha(0.28));
            if seen > 0 {
                let share = seen as f32 / pages.len().max(1) as f32;
                let done = Rect::new(bar.x, bar.y, (bar.width * share).max(4.0), bar.height);
                canvas.fill_round(done, 2.0, WHITE);
            }
        }
        canvas.set_opacity(1.0);
    }

    /// 終わりに，機能の紹介を見られる場所を知らせる．「あ」が着いた所の近くに，届く通知と同じ形で出す
    pub(super) fn paint_hint(&self, canvas: &mut dyn Canvas, show: &Theatre, area: Rect) {
        let Some((text, elapsed, alpha)) = show.hint() else {
            return;
        };
        let bold = Text {
            face: &show.faces.bold,
            size: 15.0,
            spacing: 0.0,
        };
        let lines = hint_lines(text);
        let place = hint_rect(show, area);
        let (width, height) = (place.width, place.height);
        let slide = if show.calm() {
            0.0
        } else {
            (1.0 - SPRINGY.apply((elapsed / 700.0).min(1.0))) * 60.0
        };
        let rect = Rect::new(place.x + slide, place.y, width, height);
        let shown = if show.calm() {
            alpha
        } else {
            alpha * (elapsed / 180.0).min(1.0)
        };
        canvas.set_opacity(shown);
        show::soft_shadow(canvas, rect, 20.0, 25.0, 14.0, 0.34);
        canvas.fill_round(rect, 20.0, WHITE);
        let icon = Rect::new(rect.x + 18.0, rect.y + 18.0, 48.0, 48.0);
        paint_slat(canvas, icon, &THEMES[self.facts().theme]);
        Text {
            face: &show.faces.heavy,
            size: 26.0,
            spacing: 0.0,
        }
        .centered(canvas, "あ", icon.x + 24.0, icon.y + 25.0, WHITE);
        let first = rect.y + height / 2.0 - (lines.len() - 1) as f32 * 12.0;
        for (at, line) in lines.iter().enumerate() {
            bold.paint(canvas, line, rect.x + 84.0, first + at as f32 * 24.0, INK);
        }
        canvas.set_opacity(1.0);
    }

    /// 機能の紹介の実演と，白い面の設定．実演は，ページごとに違う向きから入ってくる
    fn paint_tour(
        &self,
        canvas: &mut dyn Canvas,
        show: &Theatre,
        layout: show::Layout,
        elapsed: f32,
    ) {
        let now = self.now();
        let t = ((elapsed - 60.0) / 900.0).clamp(0.0, 1.0);
        let left_over = 1.0 - SPRINGY.apply(t);
        let from = [
            (0.0, 46.0, 1.0),
            (60.0, 0.0, 1.0),
            (0.0, 0.0, 0.82),
            (0.0, -40.0, 1.0),
            (-60.0, 10.0, 1.0),
            (0.0, 30.0, 1.16),
        ][self.page % 6];
        canvas.set_opacity(show.content().0 * (t / 0.4).min(1.0));
        canvas.translate(from.0 * left_over, from.1 * left_over);
        if self.is_grand() {
            self.paint_grand(canvas, show, layout, now);
        } else if let Some(art) = self
            .frames
            .get(self.frame)
            .and_then(|frame| self.art(frame))
        {
            let (elapsed, open) = if self.is_still() {
                (1.0e6, STILL_ART)
            } else {
                (now - self.frame_started, now)
            };
            let room = camera::room(layout);
            show::art::paint(canvas, &show.faces, &art, room, elapsed as f32, open as f32);
            // パソコンの中に残るものの絵は，入力先のアプリの話ではない
            if !matches!(art, show::art::Art::Privacy { .. }) {
                self.paint_demo_keys(canvas, show, layout);
            }
        } else {
            let camera = self.camera(now);
            canvas.translate(camera.x, camera.y);
            canvas.push_scale(0.0, 0.0, camera.scale);
            // 真ん中を動かさずに広げる
            let grown = 1.0 + (from.2 - 1.0) * left_over;
            canvas.push_scale(board::STAGE_WIDTH / 2.0, 260.0, grown);
            self.paint_stage(canvas, now);
            canvas.pop_scale();
            canvas.pop_scale();
            canvas.translate(-camera.x, -camera.y);
            self.paint_demo_keys(canvas, show, layout);
        }
        canvas.translate(-from.0 * left_over, -from.1 * left_over);
        self.paint_pretense(canvas, show, layout);
        canvas.set_opacity(1.0);
        if layout != show::Layout::Open {
            let mut lettering = show::lettering::Lettering {
                inner: canvas,
                faces: std::rc::Rc::clone(&show.faces),
            };
            self.paint_side(&mut lettering, now);
        }
    }

    /// 実演の上に，入力先のアプリの名前と押したキーを並べる
    fn paint_demo_keys(&self, canvas: &mut dyn Canvas, show: &Theatre, layout: show::Layout) {
        let Some(frame) = self.frames.get(self.frame) else {
            return;
        };
        let (left, top) = match layout {
            show::Layout::Open => (50.0, 88.0),
            show::Layout::Left => (500.0, 40.0),
            show::Layout::Right => (40.0, 40.0),
        };
        self.paint_grand_keys(canvas, show, frame, left, top);
    }

    /// 今の設定ではなく，ほかの値にしたときの動きを見せているとき(既定がオフの機能のページ)に，添える文
    fn pretense(&self) -> Option<String> {
        let page = self.current_page();
        let name = page.set.iter().chain(&page.more).find(|name| {
            page.show.contains_key(name.as_str())
                && self.ready()
                && self.value(name) != self.shown(name)
        })?;
        // 選択肢が「オン・オフ」でない設定では，選択肢の名前を書く
        let shown = self.shown(name);
        let option = self.guide.settings.get(name).and_then(|setting| {
            setting
                .options
                .iter()
                .find(|option| shown.as_ref().and_then(Value::as_str) == Some(&option.value))
        });
        Some(option.map_or_else(
            || self.guide.ui.as_on.clone(),
            |option| self.guide.ui.as_chosen.replace("%@", option.label.text()),
        ))
    }

    /// 見本が，今の設定の動きではないことを知らせる
    fn paint_pretense(&self, canvas: &mut dyn Canvas, show: &Theatre, layout: show::Layout) {
        let Some(text) = self.pretense() else {
            return;
        };
        let label = Text {
            face: &show.faces.bold,
            size: 13.5,
            spacing: 0.0,
        };
        let (right, top) = match layout {
            show::Layout::Open => (852.0, 88.0),
            show::Layout::Left => (880.0, 40.0),
            show::Layout::Right => (416.0, 40.0),
        };
        let middle = top + KEY_PILL / 2.0;
        label.paint(
            canvas,
            &text,
            right - label.width(&text),
            middle,
            WHITE.with_alpha(0.86),
        );
    }

    /// 舞台の上で描く絵(製品に部品の無いこと)．無ければ None
    pub(super) fn art(&self, frame: &Frame) -> Option<show::art::Art> {
        use show::art::Art;
        let panel = frame.panel.as_ref()?;
        let label = |name: &str| {
            self.guide
                .panel
                .labels
                .get(name)
                .cloned()
                .unwrap_or_default()
        };
        let words = |name: &str| -> Vec<String> {
            let list = panel.get(name).and_then(Value::as_array);
            list.into_iter()
                .flatten()
                .filter_map(|word| word.as_str().map(String::from))
                .collect()
        };
        let text = |name: &str| {
            panel
                .get(name)
                .and_then(Value::as_str)
                .unwrap_or_default()
                .to_string()
        };
        let count = |name: &str| panel.get(name).and_then(Value::as_u64).unwrap_or(0) as usize;
        Some(match frame.panel_kind()? {
            "ai" => {
                let segments = frame.segments();
                let marked = segments.iter().map(|segment| segment.text.as_str());
                let choices = words("c");
                let chosen = words("b").first().cloned().unwrap_or_default();
                Art::Mode {
                    line: std::iter::once(frame.committed.as_str())
                        .chain(marked)
                        .collect(),
                    reading: words("a").concat(),
                    chosen: choices.iter().position(|word| *word == chosen)?,
                    words: choices,
                    step: count("on"),
                }
            }
            "hand" => Art::Handwriting {
                drawn: count("n"),
                candidate: text("w"),
            },
            "game" => Art::Game {
                pressed: frame.keys.iter().any(|key| key == "W"),
                japanese: frame.mode.as_deref() == Some("あ"),
                chat: text("chat"),
                sent: text("sent"),
            },
            "privacy" => Art::Privacy {
                device: label("device"),
                kept: vec![label("typed"), label("learned")],
            },
            "sync" => Art::Sync {
                device: label("device"),
                other: label("other"),
                folder: label("sharedFolder"),
                items: words("a"),
                synced: count("on") > 0,
            },
            "calcapp" => Art::Calculator {
                title: label("calculator"),
            },
            _ => return None,
        })
    }

    /// 打つ文だけを見せるページか(候補のウィンドウや絵を出さない)．文を大きく見せる
    pub(super) fn is_grand(&self) -> bool {
        self.layout_kind().is_some()
            && self.frames.iter().all(|frame| {
                matches!(
                    frame.panel_kind(),
                    None | Some("note" | "reading" | "prediction")
                )
            })
            && self
                .frames
                .iter()
                .any(|frame| !frame.marked.is_empty() || !frame.committed.is_empty())
    }

    /// 打つ文を，窓いっぱいの大きい字で見せる．訂正や予測の知らせは，字の下に添える
    fn paint_grand(&self, canvas: &mut dyn Canvas, show: &Theatre, layout: show::Layout, now: f64) {
        let Some(frame) = self.frames.get(self.frame) else {
            return;
        };
        let (left, room, largest) = match layout {
            show::Layout::Open => (50.0, 790.0, 120.0),
            show::Layout::Left => (500.0, 352.0, 72.0),
            show::Layout::Right => (40.0, 352.0, 72.0),
        };
        let whole = |frame: &Frame| -> String {
            let segments: String = frame
                .segments()
                .iter()
                .map(|segment| segment.text.as_str())
                .collect();
            format!("{}{segments}{}", frame.committed, frame.after)
        };
        // 途中で字の大きさが変わらないよう，いちばん長い文が収まる大きさにそろえる
        let face = &show.faces.heavy;
        let unit = Text {
            face,
            size: 1.0,
            spacing: -0.04,
        };
        let longest = self
            .frames
            .iter()
            .map(|frame| unit.width(&whole(frame)))
            .fold(0.1, f32::max);
        let size = (room / longest).min(largest);
        let text = Text {
            face,
            size,
            spacing: -0.04,
        };
        let middle = 282.0;
        let rule = middle + size * 0.62;
        let advance = |part: &str| {
            if part.is_empty() {
                0.0
            } else {
                text.width(part) - 0.04 * size
            }
        };
        let mut x = left;
        let commit = 1.0 - self.commit_progress(now);
        text.paint(canvas, &frame.committed, x, middle, WHITE);
        let committed = advance(&frame.committed);
        if commit > 0.0 {
            canvas.fill_round(
                Rect::new(x, rule, committed, 5.0),
                2.5,
                WHITE.with_alpha(commit),
            );
        }
        x += committed;
        let mut caret = x;
        let segments = frame.segments();
        for (index, segment) in segments.iter().enumerate() {
            let width = advance(&segment.text);
            let shown = if matches!(segment.style, player::Style::Reading) {
                1.0
            } else {
                self.text_progress(now)
            };
            text.paint(
                canvas,
                &segment.text,
                x,
                middle + (1.0 - shown) * size * 0.16,
                WHITE.with_alpha(shown),
            );
            let thick = if matches!(segment.style, player::Style::Focused) {
                5.0
            } else {
                2.0
            };
            canvas.fill_round(
                Rect::new(x + 2.0, rule, (width - 6.0).max(1.0), thick),
                thick / 2.0,
                WHITE,
            );
            x += width;
            if index + 1 == segments.len() {
                let kept = segment.text.chars().count().saturating_sub(frame.cursor);
                let behind: String = segment.text.chars().skip(kept).collect();
                caret = x - advance(&behind);
            }
        }
        if segments.is_empty() {
            caret = x;
        }
        text.paint(canvas, &frame.after, x, middle, WHITE);
        if segments
            .iter()
            .all(|segment| !matches!(segment.style, player::Style::Focused))
        {
            canvas.fill_round(
                Rect::new(caret + 1.0, middle - size * 0.52, 4.0, size * 1.04),
                2.0,
                CARET,
            );
        }
        self.paint_grand_keys(canvas, show, frame, left, 128.0);
        let above = frame.panel_kind() == Some("reading");
        self.paint_grand_window(
            canvas,
            left,
            if above {
                middle - size * 0.72 - 58.0
            } else {
                rule + 26.0
            },
            now,
        );
    }

    /// 入力先のアプリの名前と，押したキーを，(left, top) から並べる
    fn paint_grand_keys(
        &self,
        canvas: &mut dyn Canvas,
        show: &Theatre,
        frame: &Frame,
        left: f32,
        top: f32,
    ) {
        let label = Text {
            face: &show.faces.bold,
            size: 15.0,
            spacing: 0.0,
        };
        let switch = self.switch();
        let mut x = left;
        if let Some(app) = &frame.app {
            let rect = Rect::new(x, top, label.width(app) + 30.0, 34.0);
            canvas.stroke_round(rect, 17.0, 1.5, WHITE.with_alpha(0.5));
            let center = rect.x + rect.width / 2.0;
            label.centered(canvas, app, center, top + 17.0, WHITE);
            x = rect.max_x() + 14.0;
        }
        for key in &frame.keys {
            let name = self.guide.key_label(key, &switch);
            // 矢印などの，書体に無い字を含む名前は，OS の書体で描く
            let plain = name
                .chars()
                .all(|character| show.faces.bold.glyph(character).is_some());
            let wide = if plain {
                label.width(name)
            } else {
                canvas.width(name, TextStyle::Section)
            };
            let rect = Rect::new(x, top, wide + 26.0, 34.0);
            let (fill, ink) = if frame.down {
                (WHITE, INK)
            } else {
                (WHITE.with_alpha(0.2), WHITE)
            };
            canvas.fill_round(rect, 17.0, fill);
            if plain {
                label.centered(canvas, name, rect.x + rect.width / 2.0, top + 17.0, ink);
            } else {
                canvas.text(rect, name, TextStyle::Section, ink, TextLayout::CENTER);
            }
            x = rect.max_x() + 6.0;
        }
    }

    fn paint_controls(&self, canvas: &mut dyn Canvas, show: &Theatre, scene: Scene) {
        let now = self.now();
        let done = scene == Scene::Done;
        let carded = matches!(
            scene,
            Scene::Done
                | Scene::Tour {
                    layout: show::Layout::Left | show::Layout::Right,
                    ..
                }
        );
        let bold = |size: f32| Text {
            face: &show.faces.bold,
            size,
            spacing: 0.0,
        };
        for (index, rect) in self.scene_dots() {
            canvas.fill_round(
                rect,
                3.5,
                if index == self.page {
                    WHITE
                } else {
                    WHITE.with_alpha(0.42)
                },
            );
        }
        self.paint_menu(canvas, now);
        let choices = self.scene_choices();
        let chosen = self.scene_chosen();
        if let Some(name) = self.choice_name(scene) {
            // 名前とボタンを 1 つの枠にまとめる(明るい面の上でも，白い字が読める濃さ)
            let end = self
                .scene_places(&show.faces)
                .iter()
                .filter(|(target, _)| {
                    matches!(
                        target,
                        Target::Choice(..) | Target::Edit(_) | Target::EditPlace
                    )
                })
                .map(|(_, rect)| rect.max_x())
                .fold(LEFT, f32::max);
            let group = Rect::new(LEFT, FOOT_CHOICES, end - LEFT, PILL_HEIGHT);
            canvas.fill_round(group, PILL_HEIGHT / 2.0, CHIP);
            let middle = FOOT_CHOICES + PILL_HEIGHT / 2.0;
            bold(CHOICE_NAME).paint(canvas, name, LEFT + space::WINDOW, middle, WHITE);
        }
        for (target, rect) in self.scene_places(&show.faces) {
            let state = self.state(target, now);
            let middle = rect.y + rect.height / 2.0;
            let center = rect.x + rect.width / 2.0;
            let mut ring = WHITE;
            match target {
                Target::Next => {
                    let (fill, ink) = if carded { (INK, WHITE) } else { (WHITE, INK) };
                    if carded {
                        ring = INK;
                    }
                    let fill = if state.enabled {
                        fill.mix(
                            if carded { WHITE } else { INK },
                            state.hover * 0.08 + if state.pressed { 0.1 } else { 0.0 },
                        )
                    } else {
                        fill.with_alpha(0.4)
                    };
                    canvas.fill_round(rect, rect.height / 2.0, fill);
                    bold(15.0).centered(canvas, self.next_label(), center, middle, ink);
                }
                Target::Finish if done => {
                    ring = INK;
                    let shade = 0.08 + state.hover * 0.06 + if state.pressed { 0.06 } else { 0.0 };
                    canvas.fill_round(rect, rect.height / 2.0, INK.with_alpha(shade));
                    bold(15.0).centered(canvas, self.close_label(), center, middle, INK);
                }
                Target::Back => {
                    let ink = if carded { INK } else { WHITE };
                    ring = ink;
                    canvas.fill_round(rect, rect.height / 2.0, ink.with_alpha(state.hover * 0.1));
                    bold(15.0).centered(canvas, &self.guide.ui.back, center, middle, ink);
                }
                Target::Finish => {
                    // 明るいデスクトップが透けても見える濃さ
                    let ink = WHITE.with_alpha(0.75 + state.hover * 0.25);
                    canvas.fill_round(
                        rect,
                        rect.height / 2.0,
                        WHITE.with_alpha(state.hover * 0.12),
                    );
                    for (dx, dy) in [(6.0, 6.0), (6.0, -6.0)] {
                        canvas.stroke_line(
                            &[(center - dx, middle - dy), (center + dx, middle + dy)],
                            1.8,
                            ink,
                        );
                    }
                }
                Target::Contents => {
                    let ink = WHITE.with_alpha(0.75 + state.hover * 0.25);
                    let shade = WHITE.with_alpha(state.hover * 0.12);
                    canvas.fill_round(rect, rect.height / 2.0, shade);
                    bold(14.0).centered(canvas, &self.guide.ui.list, center, middle, ink);
                }
                Target::Resume => {
                    let fill = CHIP.mix(WHITE, state.hover * 0.2);
                    canvas.fill_round(rect, rect.height / 2.0, fill);
                    bold(15.0).centered(canvas, &self.guide.ui.resume, center, middle, WHITE);
                }
                Target::AddInput => {
                    ring = INK;
                    canvas.fill_round(
                        rect,
                        rect.height / 2.0,
                        INK.with_alpha(0.08 + state.hover * 0.06),
                    );
                    bold(14.0).centered(canvas, &self.guide.ui.add_input, center, middle, INK);
                }
                Target::Choice(..) | Target::Switch(_) | Target::Edit(_) | Target::EditPlace
                    if carded =>
                {
                    continue
                }
                Target::Edit(_) | Target::EditPlace => {
                    canvas.fill_round(rect, rect.height / 2.0, CHIP.mix(WHITE, state.hover * 0.2));
                    bold(15.0).centered(canvas, &self.guide.ui.edit, center, middle, WHITE);
                }
                Target::Choice(_, index) => {
                    let on = chosen == Some(index);
                    let fill = if on {
                        WHITE
                    } else {
                        CHIP.mix(WHITE, state.hover * 0.2)
                    };
                    canvas.fill_round(rect, rect.height / 2.0, fill);
                    let size = if matches!(scene, Scene::Switch | Scene::Style) {
                        14.0
                    } else {
                        15.0
                    };
                    if let Some(label) = choices.get(index) {
                        bold(size).centered(
                            canvas,
                            label,
                            center,
                            middle,
                            if on { INK } else { WHITE },
                        );
                    }
                }
                _ => {}
            }
            if state.focus_visible
                && !matches!(target, Target::Dot(_))
                && !(carded && side::scrolls(target))
            {
                let out = Rect::new(
                    rect.x - 4.0,
                    rect.y - 4.0,
                    rect.width + 8.0,
                    rect.height + 8.0,
                );
                let corner = if matches!(target, Target::Theme(..) | Target::Chapter(_)) {
                    22.0
                } else {
                    out.height / 2.0
                };
                canvas.stroke_round(out, corner, 2.0, ring);
            }
        }
        if self.failed {
            bold(13.0).paint(
                canvas,
                &self.guide.ui.save_failed,
                LEFT,
                580.0,
                if done { NOTICE_INK } else { WHITE },
            );
        }
    }

    /// 入力モードの切り替え: 左右に大きい A とあ．白い面が，今のモードの側へ移る
    fn paint_halves(&self, canvas: &mut dyn Canvas, show: &Theatre) {
        let names = self.switch_names();
        let glyphs = Text {
            face: &show.faces.heavy,
            size: 250.0,
            spacing: 0.0,
        };
        let t = ((show.now() - show.flipped) / 700.0).clamp(0.0, 1.0) as f32;
        let turned = Easing::new(0.16, 1.5, 0.35, 1.0).apply(t);
        for (index, (glyph, name)) in [("A", names.0), ("あ", names.1)].into_iter().enumerate() {
            let on = show.japanese == (index == 1);
            let center = 12.0 + index as f32 * 444.0 + 216.0;
            let share = if on { turned } else { 1.0 - turned };
            let scale = 0.74 + 0.26 * share;
            let ink = WHITE.with_alpha(0.62).mix(INK, share.clamp(0.0, 1.0));
            // 縦の軸で回って起き上がる
            let wide = if on {
                ((1.0 - turned.min(1.0)) * 70.0f32.to_radians()).cos()
            } else {
                1.0
            };
            if let Some(shape) = glyphs.face.glyph(glyph.chars().next().unwrap_or('A')) {
                let size = glyphs.size * scale;
                let place = Affine::stretched(
                    center - shape.advance / 2.0 * size * wide,
                    253.75 + glyphs.face.middle() * size,
                    size * wide,
                    size,
                );
                canvas.fill_outline(&shape.outline, place, ink);
            }
            Text {
                face: &show.faces.bold,
                size: 16.0,
                spacing: 0.0,
            }
            .paint(canvas, name, 36.0 + index as f32 * 444.0, 438.0, ink);
        }
    }

    /// 入力方式: キーが中央から起き上がり，打つキーが光って，右上に文字が出る
    fn paint_keyboard_scene(&self, canvas: &mut dyn Canvas, show: &Theatre, elapsed: f32) {
        let typed = Text {
            face: &show.faces.heavy,
            size: 92.0,
            spacing: -0.05,
        };
        typed.paint(
            canvas,
            show.typed,
            854.0 - typed.width(show.typed),
            138.6,
            WHITE,
        );
        let changed = ((show.now() - show.flipped) as f32).min(elapsed);
        let legend = Text {
            face: &show.faces.bold,
            size: 25.0,
            spacing: 0.0,
        };
        for (row, keys) in LEGENDS[self.facts().style.min(4)].iter().enumerate() {
            for (column, key) in keys.chars().enumerate() {
                let index = row * 10 + column;
                let far = (column as f32 - 4.5).hypot((row as f32 - 1.0) * 1.6);
                let t = ((changed - 140.0 - far * 62.0 - scatter(index, 11) * 70.0) / 620.0)
                    .clamp(0.0, 1.0);
                let angle = (1.0 - FLIP.apply(t)) * -100.0f32.to_radians();
                let tall = angle.cos().max(0.0);
                if t <= 0.0 || tall <= 0.01 {
                    continue;
                }
                let lit = show.lit == Some(index);
                let (x, y) = (
                    50.0 + column as f32 * 76.0 + row as f32 * 20.0,
                    236.0 + row as f32 * 76.0 + 34.0,
                );
                canvas.fill_round(
                    Rect::new(x, y - 34.0 * tall, 68.0, 68.0 * tall),
                    15.0 * tall.min(1.0),
                    if lit {
                        WHITE
                    } else {
                        WHITE.with_alpha(0.17 * t.min(1.0))
                    },
                );
                if let Some(glyph) = legend.face.glyph(key) {
                    let size = legend.size;
                    let place = Affine::stretched(
                        x + 34.0 - glyph.advance / 2.0 * size,
                        y + legend.face.middle() * size * tall,
                        size,
                        size * tall,
                    );
                    canvas.fill_outline(
                        &glyph.outline,
                        place,
                        if lit { INK } else { WHITE.with_alpha(t) },
                    );
                }
            }
        }
    }

    /// 候補の表示: 打っている文の下に，本物の候補ウィンドウを開く
    fn paint_window_scene(&self, canvas: &mut dyn Canvas, show: &Theatre) {
        const SCALE: f32 = 1.2;
        const X: f32 = 142.0;
        let facts = self.facts();
        let look = look(facts.theme);
        let (width, height) = (show.tree.width.value, show.tree.height.value);
        let whole = facts.view == 2;
        let word = if facts.view > 0 {
            ROWS[facts.view.min(2) - 1][show.list.row]
        } else {
            show.tree.word
        };
        let parts: Vec<&str> = if whole {
            vec![word]
        } else {
            vec!["写真を", word]
        };
        let style = TextStyle::Window {
            size: 360,
            weight: 500,
            serif: look.serif,
        };
        let ink = WHITE.with_alpha(show.tree.text_shown);
        let mut left = X;
        for (index, text) in parts.iter().enumerate() {
            let wide = canvas.width(text, style);
            let on = whole || index == usize::from(facts.view > 0 || show.tree.on_second());
            canvas.text(
                Rect::new(left, 82.0, WINDOW.width, 60.0),
                text,
                style,
                ink,
                TextLayout::LINE,
            );
            canvas.fill_rect(
                Rect::new(left + 2.0, 136.0, wide - 4.0, if on { 4.0 } else { 1.5 }),
                ink,
            );
            left += wide;
        }
        let mut pen = Pen {
            canvas,
            x: X,
            y: 152.0,
            scale: SCALE,
        };
        pen.window(width, height, &look);
        // 伸びている途中の字が，ウィンドウからはみ出さないようにする
        pen.canvas.push_clip(Rect::new(
            X + 1.0,
            153.0,
            width * SCALE - 2.0,
            height * SCALE - 2.0,
        ));
        if facts.view > 0 {
            show.list.paint(
                &mut pen,
                &look,
                &ROWS[facts.view.min(2) - 1],
                &self.guide.panel.variants,
            );
        } else {
            show.tree.paint(&mut pen, &look);
        }
        canvas.pop_clip();
    }

    /// テーマ: 縦の帯が扉のように開き，開いた所に，そのテーマの本物のツリー表示が出る
    fn paint_slats(&self, canvas: &mut dyn Canvas, show: &Theatre, elapsed: f32) {
        let chosen = self.facts().theme;
        let opened = DOOR.apply(((show.now() - show.flipped) / 750.0).clamp(0.0, 1.0) as f32);
        let names = self.guide.settings.get("theme");
        // 下からせり上がるあいだ，足元のボタンと重ならないように，ボタンの上までで切る
        canvas.push_clip(Rect::new(0.0, 0.0, WINDOW.width, FOOT - 12.0));
        for (target, rect) in self.scene_places(&show.faces) {
            let Target::Theme(_, index) = target else {
                continue;
            };
            if index == chosen {
                continue;
            }
            let t = ((elapsed - 60.0 - index as f32 * 45.0) / 900.0).clamp(0.0, 1.0);
            let rise = (1.0 - Easing::new(0.16, 1.15, 0.3, 1.0).apply(t)) * 420.0
                - self.hover_value(target, self.now()) * 8.0;
            // 帯は，前に開いていた所から寄ってくる
            let slide = (1.0 - opened) * if index > chosen { 24.0 } else { -24.0 };
            let place = Rect::new(rect.x + slide, rect.y + rise, rect.width, rect.height);
            paint_slat(canvas, place, &THEMES[index]);
            let last = THEMES[index][3];
            let ink = if last[0] * 0.3 + last[1] * 0.59 + last[2] * 0.11 > 0.62 {
                INK
            } else {
                WHITE
            };
            let label = names
                .and_then(|setting| setting.options.get(index))
                .map_or("", |option| option.label.text());
            paint_vertical(
                canvas,
                &show.faces.bold,
                label,
                place.x + place.width / 2.0,
                place.max_y() - 16.0,
                15.0,
                ink,
            );
        }
        canvas.pop_clip();
        let mut pen = Pen {
            canvas,
            x: show.slot + 12.0,
            y: 118.0,
            scale: 1.08,
        };
        let look = look(chosen);
        let (width, height) = (show.tree.width.value, show.tree.height.value);
        pen.window(width, height, &look);
        pen.canvas.push_clip(Rect::new(
            show.slot + 13.0,
            119.0,
            width * 1.08 - 2.0,
            height * 1.08 - 2.0,
        ));
        show.tree.paint(&mut pen, &look);
        canvas.pop_clip();
        let name = names
            .and_then(|setting| setting.options.get(chosen))
            .map_or("", |option| option.label.text());
        let since = ((show.now() - show.flipped) as f32).min(elapsed);
        Text {
            face: &show.faces.heavy,
            size: 34.0,
            spacing: -0.03,
        }
        .gather(canvas, name, show.slot + 14.0, 444.4, WHITE, since);
    }

    /// 更新を自動で確認: 大きな版の数字が回って，新しい版になる
    fn paint_version(&self, canvas: &mut dyn Canvas, show: &Theatre, elapsed: f32) {
        let (digits, _) = version_digits(env!("CARGO_PKG_VERSION"));
        let natural: f32 = digits
            .iter()
            .map(|digit| if digit.2 == 0 { 62.0 } else { 166.0 })
            .sum();
        // 桁の多い版では，窓に収まるまで縮める
        let fit = (830.0 / natural).min(1.0);
        let height = 262.0 * fit;
        let top = 281.0 - height / 2.0;
        let face = Text {
            face: &show.faces.heavy,
            size: DIGIT * fit,
            spacing: 0.0,
        };
        let shown = (elapsed / 400.0).min(1.0) * if self.facts().updates { 1.0 } else { 0.38 };
        let since = show.renewed.map(|at| (show.now() - at).min(1.0e7) as f32);
        let mut x = 36.0;
        // 選ぶ前に知らせること(接続する先と回数)
        if let Some(notice) = &self.current_page().notice {
            Text {
                face: &show.faces.bold,
                size: 14.0,
                spacing: 0.0,
            }
            .paint(
                canvas,
                notice,
                46.0,
                470.0,
                WHITE.with_alpha(0.9 * (elapsed / 400.0).min(1.0)),
            );
        }
        for (index, (before, after, turns)) in digits.into_iter().enumerate() {
            let gone = after.is_empty();
            // 無くなる桁は，回りながら幅が縮む
            let shrink = since.filter(|_| gone).map_or(0.0, |since| {
                Easing::new(0.2, 1.0, 0.3, 1.0).apply((since - 500.0) / 800.0)
            });
            let width = fit
                * if turns == 0 {
                    62.0
                } else {
                    166.0 * (1.0 - shrink)
                };
            let alpha = shown
                * (1.0
                    - since
                        .filter(|_| gone)
                        .map_or(0.0, |since| ((since - 400.0) / 500.0).clamp(0.0, 1.0)));
            if width > 1.0 && alpha > 0.0 {
                canvas.push_clip(Rect::new(x - 8.0, top, width + 16.0, height));
                if turns == 0 {
                    face.centered(
                        canvas,
                        &before,
                        x + width / 2.0,
                        top + height / 2.0,
                        WHITE.with_alpha(alpha),
                    );
                } else {
                    let from = before.parse::<f32>().unwrap_or(0.0);
                    let to = after.parse::<f32>().unwrap_or(0.0) + (turns * 10) as f32;
                    let at = since.map_or(from, |since| {
                        from + (to - from)
                            * ROLL.apply(
                                (since - index as f32 * 50.0) / (1250.0 + index as f32 * 90.0),
                            )
                    });
                    let base = at.floor();
                    for step in 0..=1 {
                        let digit = (base as i32 + step).rem_euclid(10);
                        let y = top + height / 2.0 + (base + step as f32 - at) * height;
                        // 上と下の端で薄くする
                        let edge = 1.0
                            - ((y - top - height / 2.0).abs() / (height * 0.9))
                                .min(1.0)
                                .powi(2);
                        face.centered(
                            canvas,
                            DIGITS[digit as usize],
                            x + width / 2.0,
                            y,
                            WHITE.with_alpha(alpha * edge),
                        );
                    }
                }
                canvas.pop_clip();
            }
            x += width;
        }
    }

    /// 基本の設定の完了: 選んだ値を白い面に並べる
    fn paint_summary(&self, canvas: &mut dyn Canvas, show: &Theatre, elapsed: f32) {
        let names = Text {
            face: &show.faces.bold,
            size: 14.0,
            spacing: 0.0,
        };
        let chosen = Text {
            face: &show.faces.bold,
            size: 17.0,
            spacing: 0.0,
        };
        for (index, overview) in self.guide.overview.iter().enumerate() {
            let t = ((elapsed - 200.0 - index as f32 * 65.0) / 850.0).clamp(0.0, 1.0);
            let left_over = 1.0 - Easing::new(0.16, 1.12, 0.3, 1.0).apply(t);
            let alpha = (t * 2.0).min(1.0);
            let (dx, y) = (
                34.0 * left_over,
                152.7 + index as f32 * 48.4 + 22.0 * left_over,
            );
            names.paint(
                canvas,
                &overview.label,
                438.0 + dx,
                y,
                QUIET_INK.with_alpha(alpha),
            );
            let value = self.summary_value(&overview.page);
            chosen.paint(
                canvas,
                &value,
                838.0 - chosen.width(&value) + dx,
                y,
                INK.with_alpha(alpha),
            );
            canvas.fill_rect(
                Rect::new(436.0 + dx, y + 23.2, 404.0, 1.0),
                RULE.with_alpha(alpha),
            );
        }
        let note = match self.input_state {
            InputState::NeedsLogin => Some(&self.guide.ui.input_needs_login),
            _ if self.input_failed => Some(&self.guide.ui.add_input_failed),
            _ => None,
        };
        if let Some(note) = note {
            let small = Text {
                face: &show.faces.bold,
                size: 12.0,
                spacing: 0.0,
            };
            for (index, line) in
                crate::onboarding::lines::lines(note, 400.0, &|line| small.width(line))
                    .iter()
                    .enumerate()
            {
                small.paint(canvas, line, 438.0, 452.0 + index as f32 * 18.0, QUIET_INK);
            }
        }
    }

    fn summary_value(&self, page: &str) -> String {
        let name = match page {
            "switch" => values::SWITCH,
            "style" => "inputStyle",
            "live" => "liveConversion",
            "view" => "candidatePresentation",
            "theme" => "theme",
            _ => "checksForUpdates",
        };
        let on = |on: bool| if on { "オン" } else { "オフ" }.to_string();
        match self.value(name) {
            Some(Value::Bool(value)) => on(value),
            Some(Value::String(value)) => self
                .guide
                .settings
                .get(name)
                .and_then(|setting| setting.options.iter().find(|option| option.value == value))
                .map(|option| {
                    self.short_label(name, &option.value, option.label.text())
                        .to_string()
                })
                .unwrap_or_default(),
            _ => String::new(),
        }
    }

    /// 更新のページの，届く通知(画面の端から出る)
    pub(super) fn paint_notice(&self, canvas: &mut dyn Canvas, show: &Theatre, area: Rect) {
        let Some(at) = show
            .notified
            .filter(|_| show.scene == Scene::Updates && show.left.is_none())
        else {
            return;
        };
        let slide = (1.0
            - Easing::new(0.16, 1.2, 0.3, 1.0).apply(((show.now() - at) / 800.0) as f32))
            * 380.0;
        // Windows では右下，ほかでは右上に出る
        let y = if cfg!(windows) {
            area.max_y() - 92.0
        } else {
            area.y + 60.0
        };
        let rect = Rect::new(area.max_x() - 352.0 + slide, y, 336.0, 76.0);
        show::soft_shadow(canvas, rect, 18.0, 25.0, 14.0, 0.4);
        canvas.fill_round(rect, 18.0, WHITE);
        let icon = Rect::new(rect.x + 18.0, rect.y + 16.0, 44.0, 44.0);
        paint_slat(canvas, icon, &THEMES[self.facts().theme]);
        Text {
            face: &show.faces.heavy,
            size: 24.0,
            spacing: 0.0,
        }
        .centered(canvas, "あ", icon.x + 22.0, icon.y + 23.0, WHITE);
        Text {
            face: &show.faces.bold,
            size: 13.5,
            spacing: -0.02,
        }
        .paint(
            canvas,
            "新しいバージョンがあります",
            rect.x + 76.0,
            rect.y + 28.0,
            INK,
        );
        Text {
            face: &show.faces.bold,
            size: 12.5,
            spacing: 0.0,
        }
        .paint(
            canvas,
            &format!(
                "Hajime IME v{}",
                version_digits(env!("CARGO_PKG_VERSION")).1
            ),
            rect.x + 76.0,
            rect.y + 50.0,
            QUIET_INK,
        );
    }
}

const DIGITS: [&str; 10] = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"];

/// 4 色が上から下へ移る帯
fn paint_slat(canvas: &mut dyn Canvas, rect: Rect, colors: &field::Palette) {
    let mut picture = crate::app::paint::Picture::default();
    picture.resize(1, 32);
    for row in 0..32 {
        let at = row as f32 / 31.0 * 3.0;
        let index = (at as usize).min(2);
        let t = at - index as f32;
        picture.set(
            0,
            row,
            std::array::from_fn(|part| {
                colors[index][part] + (colors[index + 1][part] - colors[index][part]) * t
            }),
            1.0,
        );
    }
    canvas.fill_picture(
        &picture,
        rect,
        Some(&round_outline(rect, 14.0f32.min(rect.width / 3.6))),
    );
}

fn round_outline(rect: Rect, corner: f32) -> Vec<(f32, f32)> {
    let centers = [
        (rect.max_x() - corner, rect.y + corner, -90.0f32),
        (rect.max_x() - corner, rect.max_y() - corner, 0.0),
        (rect.x + corner, rect.max_y() - corner, 90.0),
        (rect.x + corner, rect.y + corner, 180.0),
    ];
    centers
        .iter()
        .flat_map(|(x, y, start)| {
            (0..=8).map(move |step| {
                let angle = (start + 90.0 * step as f32 / 8.0).to_radians();
                (x + corner * angle.cos(), y + corner * angle.sin())
            })
        })
        .collect()
}

/// 縦書き(下の端をそろえる)．のばす棒は縦にする
fn paint_vertical(
    canvas: &mut dyn Canvas,
    face: &Face,
    text: &str,
    center: f32,
    bottom: f32,
    size: f32,
    ink: Color,
) {
    let pitch = size * 1.06;
    let count = text.chars().count() as f32;
    for (index, character) in text.chars().enumerate() {
        let Some(glyph) = face.glyph(character) else {
            continue;
        };
        let middle = bottom - (count - index as f32 - 0.5) * pitch;
        let place = if character == 'ー' {
            Affine {
                a: 0.0,
                b: size,
                c: size,
                d: 0.0,
                dx: center + face.middle() * size,
                dy: middle - glyph.advance / 2.0 * size,
            }
        } else {
            Affine::placed(
                center - glyph.advance / 2.0 * size,
                middle + face.middle() * size,
                size,
            )
        };
        canvas.fill_outline(&glyph.outline, place, ink);
    }
}
