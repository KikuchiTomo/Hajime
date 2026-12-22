#![forbid(unsafe_code)]

//! 左の舞台: 章の色の背景に，入力欄の見本と，製品の部品で描いた候補のウィンドウを置く．下に押すキー，見出し，見方のボタンを出す．
//! 候補のウィンドウとモード表示は candidate-ui が描いた画像を重ね，製品に部品の無い絵は drawing が描く

use super::super::ffi::d2d::{self, Layer, LayerLook, PreviewPixels};
use super::super::paint::{self, Canvas, Measure, State, TextLayout, TextStyle};
use super::super::theme::Color;
use super::*;
use crate::onboarding::panel::{Context, Panel};
use crate::onboarding::player::Style;
use crate::onboarding::Look;
use candidate_ui::app::preview::{Preview, Shown};
use candidate_ui::theme::{ResolvedTheme, SystemLook};
use tokens::onboarding_parts::part as parts;
use tokens::opacity::onboarding as shade;
use tokens::size::part;
use tokens::Rgb;

/// 覚えておく画像の数(1 つのページのウィンドウが収まる数)
const CACHE: usize = 24;
/// 打った字のキーキャップを並べる数
const TYPED_KEYS: usize = 9;

/// 章の色
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(super) struct Colors {
    pub ground: Rgb,
    pub disc: Rgb,
    pub text: Rgb,
}

/// 章の色の名前(pages.json の color)の色．知らない名前は最初の章の色
pub(super) fn colors(name: &str) -> Colors {
    macro_rules! of {
        ($module:ident) => {
            Colors {
                ground: tokens::onboarding_stage::$module::GROUND,
                disc: tokens::onboarding_stage::$module::DISC,
                text: tokens::onboarding_stage::$module::TEXT,
            }
        };
    }
    match name {
        "blue" => of!(blue),
        "violet" => of!(violet),
        "teal" => of!(teal),
        "orange" => of!(orange),
        "crimson" => of!(crimson),
        "navy" => of!(navy),
        "green" => of!(green),
        _ => of!(indigo),
    }
}

/// 候補のウィンドウの色を設定の画面の色にする
pub(super) fn ui_color(color: candidate_ui::theme::Color) -> Color {
    Color {
        red: color.red,
        green: color.green,
        blue: color.blue,
        alpha: color.alpha,
    }
}

pub(super) fn system_look(theme: &Theme) -> SystemLook {
    SystemLook {
        dark: theme.dark,
        accent: None,
        increase_contrast: theme.high_contrast,
        backdrop: false,
    }
}

/// 場面のキーの名前が，押されたキー(仮想キーの番号)と同じか
pub(super) fn key_matches(name: &str, key: u16) -> bool {
    const NAMED: &[(&str, &[u16])] = &[
        ("Backspace", &[0x08]),
        ("Tab", &[0x09]),
        ("Enter", &[0x0D]),
        ("CapsLock", &[0x14, 0xF0]),
        // 変換・無変換・半角/全角(日本語のキーボード)．1 つのキーで切り替えるときは，どちらも半角/全角．
        // 日本語のキーの無いキーボードでは，Alt か Ctrl+Space
        ("toJa", &[0x1C, 0x19, 0xF3, 0xF4, 0x12, 0x20]),
        ("toEn", &[0x1D, 0x19, 0xF3, 0xF4, 0x12, 0x20]),
        ("HZ", &[0x19, 0xF3, 0xF4]),
        ("変換", &[0x1C]),
        ("Esc", &[0x1B]),
        ("Space", &[0x20]),
        (" ", &[0x20]),
        ("End", &[0x23]),
        ("Home", &[0x24]),
        ("Left", &[0x25]),
        ("Up", &[0x26]),
        ("Right", &[0x27]),
        ("Down", &[0x28]),
        ("Delete", &[0x2E]),
        ("F7", &[0x76]),
        ("F10", &[0x79]),
        ("*", &[0x6A, 0xBA]),
        ("=", &[0xBD, 0xBB]),
        ("-", &[0xBD, 0x6D]),
        (",", &[0xBC]),
        (".", &[0xBE, 0x6E]),
        ("/", &[0xBF, 0x6F]),
        ("@", &[0xC0, 0x32]),
        ("[", &[0xDB]),
        ("]", &[0xDD]),
        ("#", &[0x33]),
        (">", &[0xBE]),
        ("\"", &[0x32, 0xDE]),
    ];
    if let Some((_, keys)) = NAMED.iter().find(|(known, _)| *known == name) {
        return keys.contains(&key);
    }
    let mut letters = name.chars();
    match (letters.next(), letters.next()) {
        (Some(letter), None) if letter.is_ascii_digit() => {
            key == letter as u16 || key == letter as u16 + 0x30
        }
        (Some(letter), None) if letter.is_ascii_alphabetic() => {
            key == letter.to_ascii_uppercase() as u16
        }
        // かなや「•」のような，キーから決められない字は，どのキーでも進める
        (Some(_), None) => true,
        _ => false,
    }
}

/// 舞台に重ねる画像
struct Overlay {
    pixels: PreviewPixels,
    /// 舞台の座標(DIP)の左上
    x: f32,
    y: f32,
}

struct Cached {
    key: String,
    width: u32,
    height: u32,
    pixels: Vec<u8>,
}

#[derive(Default)]
pub(super) struct Stage {
    preview: Option<Preview>,
    overlay: Option<Overlay>,
    /// 画像を作ったコマ
    source: Option<usize>,
    cache: Vec<Cached>,
    generation: u64,
}

impl Stage {
    /// 見た目が変わったので，画像を作り直す
    pub fn reset(&mut self) {
        self.cache.clear();
        self.restarted();
    }

    /// コマを作り直した(同じ中身の画像は使い回す)
    pub fn restarted(&mut self) {
        self.overlay = None;
        self.source = None;
    }

    pub fn pixels(&self) -> Option<&PreviewPixels> {
        self.overlay.as_ref().map(|overlay| &overlay.pixels)
    }
}

/// 舞台の色(高コントラストでは OS の色)
struct Shades {
    ground: Color,
    disc: Option<Color>,
    text: Color,
    footer: Color,
    paper: Color,
    paper_text: Color,
}

/// 舞台の見方のボタンなど
pub(super) struct StageButton {
    pub target: Target,
    pub label: String,
    pub rect: Rect,
    pub selected: Option<bool>,
}

impl Wizard {
    fn shades(&self, frame: Option<&Frame>) -> Shades {
        let palette = &self.theme.palette;
        let is_terminal = self.current_page().look == Look::Term
            || frame.is_some_and(|frame| frame.app.as_deref() == Some("ターミナル"));
        if self.theme.high_contrast {
            return Shades {
                ground: Color::from(palette.background),
                disc: None,
                text: Color::from(palette.text),
                footer: Color::from(palette.background),
                paper: Color::from(palette.control),
                paper_text: Color::from(palette.text),
            };
        }
        let colors = colors(&self.guide.chapters[self.chapter()].color);
        let (paper, paper_text) = if is_terminal {
            (parts::TERMINAL, parts::TERMINAL_TEXT)
        } else if self.theme.dark {
            (palette.card, palette.text)
        } else {
            (palette.control, palette.text)
        };
        Shades {
            ground: Color::from(colors.ground),
            disc: Some(Color::from(colors.disc)),
            text: Color::from(colors.text),
            footer: Color::from(parts::FOOTER).with_alpha(shade::STAGE_FOOTER),
            paper: Color::from(paper),
            paper_text: Color::from(paper_text),
        }
    }

    fn get_shown<T>(&self, f: impl FnOnce(&Context) -> T) -> T {
        let get = |name: &str| self.shown(name);
        f(&Context {
            guide: &self.guide,
            page: self.current_page(),
            get: &get,
        })
    }

    /// 大きなウィンドウを出さないページか(入力欄を下げて真ん中に寄せる)
    fn is_roomy(&self) -> bool {
        self.frames.iter().all(|frame| {
            frame
                .panel_kind()
                .is_none_or(|kind| matches!(kind, "note" | "predict" | "reading"))
        })
    }

    /// 入力欄の上に帯(文書やアプリの名前)を付けるか．付けるなら名前
    fn head(&self, frame: &Frame) -> Option<String> {
        frame.app.clone().or_else(|| {
            (self.current_page().look == Look::Doc).then(|| self.guide.ui.new_document.clone())
        })
    }

    /// 入力欄(帯を含む)
    fn paper(&self, frame: &Frame) -> Rect {
        let head = self.head(frame).map_or(0.0, |_| board::FIELD_HEAD_HEIGHT);
        let top = if self.is_roomy() {
            board::FIELD_ROOMY_TOP
        } else {
            board::FIELD_TOP
        };
        // 発言と帯は，入力欄の上に足す(字の高さはどのページでもそろえる)
        let bubble = self
            .current_page()
            .bubble
            .as_ref()
            .map_or(0.0, |_| space::GROUP);
        Rect::new(
            board::STAGE_PADDING,
            top - head + bubble,
            board::STAGE_WIDTH - board::STAGE_PADDING * 2.0,
            board::FIELD_HEIGHT + head,
        )
    }

    /// 絵だけを見せる場面か(入力欄を出さない)
    fn hides_paper(frame: &Frame) -> bool {
        let Some(kind) = frame.panel_kind() else {
            return false;
        };
        let has_text = !frame.marked.is_empty() || !frame.committed.is_empty();
        match kind {
            "game" | "calcapp" | "toast" | "table" | "file" | "chips" | "sync" => true,
            "form" | "palette" | "privacy" => frame.committed.is_empty(),
            "hand" | "kb" | "thumb" | "ai" | "swkeys" => !has_text,
            _ => false,
        }
    }

    /// 押すキーの行の上の端(ウィンドウと絵は，ここまでに収める)
    fn keys_top() -> f32 {
        board::HEIGHT - board::STAGE_FOOTER_HEIGHT - space::GROUP - board::KEYCAP_HEIGHT
    }

    /// 入力欄の文字の，文節ごとの左端と右端(初めに確定した文字の右端)
    fn text_edges(&self, frame: &Frame) -> Vec<(f32, f32)> {
        let measure: &dyn Measure = &self.graphics;
        let mut x = self.paper(frame).x + board::CARD_PADDING;
        let committed = measure.width(&frame.committed, TextStyle::Demo);
        let mut edges = vec![(x, x + committed)];
        x += committed;
        for segment in frame.segments() {
            let width = measure.width(&segment.text, TextStyle::Demo);
            edges.push((x, x + width));
            x += width + space::FINE;
        }
        edges
    }

    /// 入力位置の x
    fn caret_x(&self, frame: &Frame) -> f32 {
        let edges = self.text_edges(frame);
        let end = edges.last().map_or(0.0, |(_, right)| *right);
        if frame.cursor == 0 {
            return end;
        }
        let text = frame
            .segments()
            .last()
            .map(|segment| segment.text.clone())
            .unwrap_or_default();
        let kept = text.chars().count().saturating_sub(frame.cursor);
        let behind: String = text.chars().skip(kept).collect();
        end - self.graphics.width(&behind, TextStyle::Demo)
    }

    /// ウィンドウを出す位置の x(選んでいる文節の頭)
    fn anchor_x(&self, frame: &Frame) -> f32 {
        let edges = self.text_edges(frame);
        let segments = frame.segments();
        let wanted = frame
            .panel
            .as_ref()
            .and_then(|panel| panel.get("at"))
            .and_then(Value::as_u64)
            .map(|index| index as usize)
            .or_else(|| {
                segments
                    .iter()
                    .position(|segment| matches!(segment.style, Style::Focused | Style::Uncertain))
            })
            .unwrap_or(0);
        edges
            .get(wanted + 1)
            .or(edges.last())
            .map_or(0.0, |(left, _)| *left)
    }

    /// 入力モードを見せるコマか(切り替わったコマと，その次)
    fn mode_label(&self, index: usize) -> Option<&str> {
        let mode = self.frames[index].mode.as_deref()?;
        if self.shown("showsModeIndicator").and_then(|on| on.as_bool()) != Some(true)
            || Self::hides_paper(&self.frames[index])
        {
            return None;
        }
        let changed = (0..=index)
            .rev()
            .take_while(|at| self.frames[*at].mode.as_deref() == Some(mode))
            .last()?;
        (index <= changed + 1).then_some(mode)
    }

    pub(super) fn candidate_theme(&self, frame: &Frame) -> ResolvedTheme {
        let name = self
            .shown("theme")
            .and_then(|value| value.as_str().map(String::from))
            .unwrap_or_default();
        let mut theme = ResolvedTheme::resolve(&name, None, &system_look(&self.theme));
        // カスタムテーマのページは，選択の色と角の丸みを変えて見せる
        if let Some(panel) = &frame.panel {
            if let Some(tint) = panel.get("tint").and_then(Value::as_str).and_then(rgb) {
                theme.selection = candidate_ui::theme::Color::rgb(tint);
                theme.selection_text = candidate_ui::theme::Color::rgb(parts::KEYCAP);
            }
            if let Some(radius) = panel.get("radius").and_then(Value::as_f64) {
                theme.corner_radius = radius as f32;
            }
        }
        theme
    }

    /// 今のコマの，舞台に重ねる画像を作る
    pub(super) fn update_overlay(&mut self) {
        if self.stage.source == Some(self.frame) || self.frames.is_empty() {
            return;
        }
        self.stage.source = Some(self.frame);
        self.stage.overlay = self.make_overlay(self.frame);
    }

    fn make_overlay(&mut self, index: usize) -> Option<Overlay> {
        if self.stage.preview.is_none() {
            self.stage.preview = Preview::new().ok();
        }
        let frame = self.frames[index].clone();
        let theme = self.candidate_theme(&frame);
        let font_size = self
            .shown("candidateFontSize")
            .and_then(|value| value.as_f64())
            .map_or(tokens::size::candidate::FONT_SIZE, |size| size as f32);
        let content = frame
            .panel
            .as_ref()
            .map(|panel| self.get_shown(|context| context.panel(panel)));
        let shown = content.as_ref().and_then(|content| match content {
            Panel::Tree(map) => Some(Shown::Branch(map)),
            Panel::List(list) => Some(Shown::List(list)),
            Panel::Palette(panel) => Some(Shown::Palette(panel)),
            Panel::Note(note) => Some(Shown::Note(note)),
            Panel::Prediction(prediction) => Some(Shown::Prediction(prediction)),
            Panel::Reading(text) => Some(Shown::Reading(text)),
            Panel::Drawing(_) => None,
        });
        let paper = self.paper(&frame);
        let padding = board::STAGE_PADDING;
        let right = board::STAGE_WIDTH - padding;
        let mut layers: Vec<(Shown, Rect)> = Vec::new();
        let preview = self.stage.preview.as_ref()?;
        if let Some(shown) = shown {
            let (width, height) = preview.size(&theme, font_size, shown).ok()?;
            if width <= 0.0 || height <= 0.0 {
                return None;
            }
            let hidden = Self::hides_paper(&frame);
            let top = if hidden {
                board::FIELD_TOP
            } else {
                paper.max_y() + board::DEMO_GAP
            };
            let room = Self::keys_top() - space::GROUP - top;
            let fit = ((right - padding) / width).min(room / height).min(1.0);
            let (width, height) = ((width * fit).round(), (height * fit).round());
            let anchor = self.anchor_x(&frame) - board::CARD_PADDING;
            let (x, y) = match shown {
                Shown::Palette(_) => (
                    (board::STAGE_WIDTH - width) / 2.0,
                    if hidden {
                        top + (room - height) / 2.0
                    } else {
                        top
                    },
                ),
                // 予測は入力位置の右に，読みは行の上に添える(製品と同じ)
                Shown::Prediction(_) => (
                    self.caret_x(&frame) + space::GROUP,
                    paper.max_y() - (board::FIELD_HEIGHT + height) / 2.0,
                ),
                Shown::Reading(_) => (anchor, paper.y - space::STACK - height),
                _ => (anchor, top),
            };
            let x = x.min(right - width).max(padding);
            layers.push((shown, Rect::new(x.round(), y.round(), width, height)));
        }
        if let Some(label) = self.mode_label(index) {
            let shown = Shown::Mode(label);
            let (width, height) = preview.size(&theme, font_size, shown).ok()?;
            let x = (self.caret_x(&frame) + space::GROUP).min(right - width);
            layers.push((
                shown,
                Rect::new(
                    x.round(),
                    paper.max_y() + board::DEMO_GAP,
                    width.ceil(),
                    height.ceil(),
                ),
            ));
        }
        if layers.is_empty() {
            return None;
        }
        let scale = self.theme.dpi as f32 / ffi::BASE_DPI as f32;
        let left = layers
            .iter()
            .map(|(_, rect)| rect.x)
            .fold(f32::MAX, f32::min);
        let top = layers
            .iter()
            .map(|(_, rect)| rect.y)
            .fold(f32::MAX, f32::min);
        let origin = ((left * scale).floor(), (top * scale).floor());
        let rects: Vec<(i32, i32, i32, i32)> = layers
            .iter()
            .map(|(_, rect)| {
                (
                    ((rect.x * scale).round() - origin.0) as i32,
                    ((rect.y * scale).round() - origin.1) as i32,
                    (rect.width * scale).ceil() as i32,
                    (rect.height * scale).ceil() as i32,
                )
            })
            .collect();
        let extent = |end: fn(&(i32, i32, i32, i32)) -> i32| {
            u32::try_from(rects.iter().map(end).max().unwrap_or(0)).ok()
        };
        let width = extent(|(x, _, width, _)| x + width)?;
        let height = extent(|(_, y, _, height)| y + height)?;
        // 中身そのものを鍵にする(見本を始め直しても，同じウィンドウなら描き直さない)
        let key = format!(
            "{:?}|{:?}|{}|{}|{font_size}|{rects:?}|{:?}",
            frame.panel,
            self.mode_label(index),
            self.theme.dark,
            self.theme.dpi,
            self.shown("theme"),
        );
        let generation = self.stage.generation + 1;
        let pixels =
            match self.stage.cache.iter().find(|cached| {
                cached.key == key && cached.width == width && cached.height == height
            }) {
                Some(cached) => cached.pixels.clone(),
                None => {
                    let painted: Vec<Layer> = layers
                        .iter()
                        .zip(&rects)
                        .map(|((shown, _), rect)| Layer {
                            shown: *shown,
                            rect: *rect,
                        })
                        .collect();
                    let look = LayerLook {
                        theme: &theme,
                        font_size,
                        dark: self.theme.dark,
                        scale,
                    };
                    let pixels = d2d::render_layers(preview, width, height, &look, &painted)?;
                    if self.stage.cache.len() >= CACHE {
                        self.stage.cache.remove(0);
                    }
                    self.stage.cache.push(Cached {
                        key,
                        width,
                        height,
                        pixels: pixels.clone(),
                    });
                    pixels
                }
            };
        self.stage.generation = generation;
        Some(Overlay {
            pixels: PreviewPixels {
                generation,
                width,
                height,
                pixels,
            },
            x: origin.0 / scale,
            y: origin.1 / scale,
        })
    }

    // MARK: - 動き

    /// 始めてから長さ milliseconds の動きの，今の位置(0〜1)．動きを減らす設定なら 1
    fn progress(&self, started: f64, milliseconds: f32, now: f64) -> f32 {
        if !self.animations || milliseconds <= 0.0 {
            return 1.0;
        }
        SOFT.apply((((now - started) / f64::from(milliseconds)) as f32).clamp(0.0, 1.0))
    }

    pub(super) fn stage_moves(&self, now: f64) -> bool {
        if !self.animations || !self.plays() {
            return false;
        }
        let since = |started: f64, milliseconds: f32| now - started < f64::from(milliseconds);
        since(self.text_changed, pace::CORRECT)
            || since(self.commit_changed, pace::COMMIT)
            || since(self.panel_changed, pace::SCREEN_OPEN)
            || (self.frames[self.frame].meter && !self.frame_ended(now))
    }

    // MARK: - ボタン

    pub(super) fn stage_buttons(&self) -> Vec<StageButton> {
        let ui = &self.guide.ui;
        let bottom = board::HEIGHT - space::WINDOW;
        let y = bottom - board::MODE_HEIGHT;
        let mut buttons = Vec::new();
        if self.frames.is_empty() {
            return buttons;
        }
        let width_of = |label: &str| {
            self.graphics.width(label, TextStyle::Caption).ceil() + board::CARD_PADDING * 2.0
        };
        let mut x = board::STAGE_PADDING;
        let mut modes = vec![(Play::Watch, &ui.play)];
        if self.frames.iter().any(Frame::waits) {
            modes.push((Play::Keys, &ui.keys));
        }
        if self.current_page().try_input.is_some() {
            modes.push((Play::Try, &ui.try_input));
        }
        for (play, label) in modes {
            let width = width_of(label);
            buttons.push(StageButton {
                target: Target::Play(play),
                label: label.clone(),
                rect: Rect::new(x, y, width, board::MODE_HEIGHT),
                selected: Some(self.play == play),
            });
            x += width + space::GROUP;
        }
        let right = board::STAGE_WIDTH - board::STAGE_PADDING;
        if self.play == Play::Try {
            return buttons;
        }
        if self.is_still() {
            let step = board::STILL_SIZE + space::INLINE;
            let left = right - step * self.stills.len() as f32 + space::INLINE;
            for (index, frame) in self.stills.iter().enumerate() {
                buttons.push(StageButton {
                    target: Target::Still(index),
                    label: (index + 1).to_string(),
                    rect: Rect::new(
                        left + step * index as f32,
                        y + (board::MODE_HEIGHT - board::STILL_SIZE) / 2.0,
                        board::STILL_SIZE,
                        board::STILL_SIZE,
                    ),
                    selected: Some(self.frame == *frame),
                });
            }
        } else {
            let width = width_of(&ui.again);
            buttons.push(StageButton {
                target: Target::Again,
                label: ui.again.clone(),
                rect: Rect::new(right - width, y, width, board::MODE_HEIGHT),
                selected: None,
            });
        }
        buttons
    }

    /// 押すキー(または打った字)のキーキャップ．名前・場所・小さいか・濃さ
    fn keycaps(&self) -> Vec<(String, Rect, bool, f32)> {
        if self.play == Play::Try {
            return vec![];
        }
        let Some(frame) = self.awaited().or_else(|| self.frames.get(self.frame)) else {
            return vec![];
        };
        let switch = self.switch();
        let (labels, small): (Vec<String>, bool) = if !frame.keys.is_empty() {
            let label = |key: &String| self.guide.key_label(key, &switch).to_string();
            (frame.keys.iter().map(label).collect(), false)
        } else if let Some(typed) = &frame.typed {
            let label = |key: &str| {
                if key == " " {
                    "Space".to_string()
                } else {
                    key.to_uppercase()
                }
            };
            if self.awaited().is_some() {
                (vec![label(typed)], false)
            } else {
                // 続けて打った字を，新しいものが右に来るように並べる
                let mut typed: Vec<String> = self.frames[..=self.frame]
                    .iter()
                    .rev()
                    .map_while(|frame| frame.typed.as_deref().map(label))
                    .take(TYPED_KEYS)
                    .collect();
                typed.reverse();
                (typed, true)
            }
        } else {
            return vec![];
        };
        let (height, style, padding) = if small {
            (
                board::KEYCAP_SMALL_HEIGHT,
                TextStyle::NavHeader,
                space::INSET,
            )
        } else {
            (board::KEYCAP_HEIGHT, TextStyle::Section, space::WINDOW)
        };
        let widths: Vec<f32> = labels
            .iter()
            .map(|label| (self.graphics.width(label, style).ceil() + padding * 2.0).max(height))
            .collect();
        let total: f32 =
            widths.iter().sum::<f32>() + space::GROUP * widths.len().saturating_sub(1) as f32;
        let mut x = (board::STAGE_WIDTH - total) / 2.0;
        let y = Self::keys_top() + (board::KEYCAP_HEIGHT - height) / 2.0;
        let last = labels.len().saturating_sub(1);
        labels
            .into_iter()
            .zip(widths)
            .enumerate()
            .map(|(index, (label, width))| {
                let rect = Rect::new(x, y, width, height);
                x += width + space::GROUP;
                let alpha = if small && index != last {
                    shade::KEYCAP_OLD
                } else {
                    1.0
                };
                (label, rect, small, alpha)
            })
            .collect()
    }

    /// 「キー操作」で押すキーの場所(押せば，キーを押したのと同じ)
    pub(super) fn key_target(&self) -> Option<(String, Rect)> {
        self.awaited()?;
        let caps = self.keycaps();
        let first = caps.first()?.1;
        let last = caps.last()?.1;
        let label: Vec<&str> = caps.iter().map(|(label, ..)| label.as_str()).collect();
        Some((
            label.join("+"),
            Rect::new(first.x, first.y, last.max_x() - first.x, first.height),
        ))
    }

    /// 舞台の下に出す見出し
    pub(super) fn caption(&self) -> String {
        if let (Play::Try, Some(trial)) = (self.play, &self.current_page().try_input) {
            return self.guide.plain(&trial.text);
        }
        match self.awaited() {
            Some(frame) if frame.typed.is_some() => self.guide.ui.type_keys.clone(),
            Some(_) => self.guide.ui.press_key.clone(),
            None => self
                .frames
                .get(self.frame)
                .map(|frame| self.guide.plain(&frame.caption))
                .unwrap_or_default(),
        }
    }

    // MARK: - 描く

    pub(super) fn paint_stage(&self, canvas: &mut dyn Canvas, now: f64) {
        let frame = self.frames.get(self.frame);
        let shades = self.shades(frame);
        let stage = Rect::new(0.0, 0.0, board::STAGE_WIDTH, board::HEIGHT);
        canvas.set_opacity(1.0);
        canvas.push_clip(stage);
        canvas.fill_rect(stage, shades.ground);
        if let Some(disc) = shades.disc {
            // 円の場所は，ページごとに少しずつ変える
            let (x, y) = [(0.75, 0.85), (0.1, 0.8), (0.5, 0.95)][self.page % 3];
            let radius = board::DISC_SIZE / 2.0;
            canvas.fill_round(
                Rect::new(
                    stage.width * x - radius,
                    stage.height * y - radius,
                    board::DISC_SIZE,
                    board::DISC_SIZE,
                ),
                radius,
                disc,
            );
        }
        if self.play == Play::Try {
            self.paint_trial(canvas, &shades);
        } else if let Some(frame) = frame {
            let fade = self.fade.value(now);
            canvas.set_opacity(fade);
            if !Self::hides_paper(frame) {
                self.paint_bubble(canvas, frame);
                self.paint_paper(canvas, frame, &shades, now);
            }
            self.paint_panel(canvas, frame, now, fade);
            canvas.set_opacity(1.0);
            self.paint_keycaps(canvas, frame);
        }
        self.paint_stage_footer(canvas, &shades, now);
        if self.theme.high_contrast {
            canvas.fill_rect(
                Rect::new(
                    stage.max_x() - part::STROKE,
                    0.0,
                    part::STROKE,
                    stage.height,
                ),
                Color::from(self.theme.palette.card_stroke),
            );
        }
        canvas.pop_clip();
    }

    /// 試し入力の欄の枠(中の文字は OS の部品が描く)と，入力例
    fn paint_trial(&self, canvas: &mut dyn Canvas, shades: &Shades) {
        let rect = self.trial_rect();
        paint::field_frame(
            canvas,
            &self.theme,
            rect,
            self.trial.is_open(),
            State::enabled(),
        );
        let Some(trial) = &self.current_page().try_input else {
            return;
        };
        canvas.text(
            Rect::new(
                rect.x,
                rect.y - space::GROUP - board::BUBBLE_HEIGHT,
                rect.width,
                board::BUBBLE_HEIGHT,
            ),
            &format!("{}  {}", self.guide.ui.example, trial.input),
            TextStyle::Section,
            shades.text,
            TextLayout::LINE,
        );
    }

    fn paint_bubble(&self, canvas: &mut dyn Canvas, frame: &Frame) {
        let Some(bubble) = &self.current_page().bubble else {
            return;
        };
        let paper = self.paper(frame);
        let width = canvas.width(bubble, TextStyle::Caption).ceil() + board::CARD_PADDING * 2.0;
        let rect = Rect::new(
            paper.x,
            paper.y - space::GROUP - board::BUBBLE_HEIGHT,
            width,
            board::BUBBLE_HEIGHT,
        );
        canvas.fill_round(rect, rect.height / 2.0, Color::from(parts::KEYCAP));
        canvas.text(
            rect,
            bubble,
            TextStyle::Caption,
            Color::from(parts::KEYCAP_TEXT),
            TextLayout::CENTER,
        );
    }

    fn paint_paper(&self, canvas: &mut dyn Canvas, frame: &Frame, shades: &Shades, now: f64) {
        let paper = self.paper(frame);
        let radius = if self.current_page().look == Look::Chat {
            board::FIELD_HEIGHT / 2.0
        } else {
            board::FIELD_RADIUS
        };
        let shadow = Rect::new(paper.x, paper.y + space::FINE, paper.width, paper.height);
        if !self.theme.high_contrast {
            canvas.fill_round(
                shadow,
                radius,
                Color::from(parts::SHADOW).with_alpha(shade::KEYCAP_SHADOW),
            );
        }
        canvas.fill_round(paper, radius, shades.paper);
        if self.theme.high_contrast {
            canvas.stroke_round(paper, radius, part::STROKE, shades.paper_text);
        }
        if let Some(head) = self.head(frame) {
            let row = Rect::new(
                paper.x + board::CARD_PADDING,
                paper.y,
                paper.width - board::CARD_PADDING * 2.0,
                board::FIELD_HEAD_HEIGHT,
            );
            canvas.text(
                row,
                &head,
                TextStyle::Caption,
                shades.paper_text.with_alpha(shade::SWATCH_TEXT),
                TextLayout::LINE,
            );
            canvas.fill_rect(
                Rect::new(paper.x, row.max_y(), paper.width, part::STROKE),
                shades.paper_text.with_alpha(shade::FIELD_STROKE),
            );
        }
        let field = Rect::new(
            paper.x,
            paper.max_y() - board::FIELD_HEIGHT,
            paper.width,
            board::FIELD_HEIGHT,
        );
        canvas.push_clip(field);
        self.paint_text(canvas, frame, field, shades, now);
        canvas.pop_clip();
    }

    fn paint_text(
        &self,
        canvas: &mut dyn Canvas,
        frame: &Frame,
        field: Rect,
        shades: &Shades,
        now: f64,
    ) {
        let palette = &self.theme.palette;
        let accent = Color::from(palette.accent);
        let line = canvas.wrapped_height("あ", TextStyle::Demo, field.width);
        let top = (field.y + (field.height - line) / 2.0).round();
        let underline = top + line;
        let edges = self.text_edges(frame);
        let (start, end) = edges[0];
        // 確定した直後は，文字の背景を付けて薄くしていく
        let commit = 1.0 - self.progress(self.commit_changed, pace::COMMIT, now);
        if commit > 0.0 {
            canvas.fill_round(
                Rect::new(start, top, end - start, line),
                part::TAG_RADIUS,
                accent.with_alpha(shade::SELECTION * commit),
            );
        }
        if let Some((from, to)) = frame.selection {
            let prefix = |count: usize| -> String { frame.committed.chars().take(count).collect() };
            let left = start + canvas.width(&prefix(from), TextStyle::Demo);
            let right = start + canvas.width(&prefix(to), TextStyle::Demo);
            canvas.fill_rect(
                Rect::new(left, top, right - left, line),
                accent.with_alpha(shade::SELECTION),
            );
        }
        let draw = |canvas: &mut dyn Canvas, x: f32, y: f32, text: &str, color: Color| {
            let width = canvas.width(text, TextStyle::Demo);
            canvas.text(
                // 最後の字が切れないように group だけ広く測る
                Rect::new(x, y, width + space::GROUP, line),
                text,
                TextStyle::Demo,
                color,
                TextLayout::LINE,
            );
        };
        draw(canvas, start, top, &frame.committed, shades.paper_text);
        let correction = ui_color(self.candidate_theme(frame).correction);
        let mut right = end;
        for (segment, (left, edge)) in frame.segments().iter().zip(&edges[1..]) {
            let width = edge - left;
            right = *edge;
            // 変換された文字は下から浮かび上がらせ，修正した文字は修正の色から戻す
            let (shown, color) = match segment.style {
                Style::Reading => (1.0, shades.paper_text),
                Style::Corrected => {
                    let shown = self.progress(self.text_changed, pace::CORRECT, now);
                    (1.0, correction.mix(shades.paper_text, shown))
                }
                _ => (
                    self.progress(self.text_changed, pace::CONVERT, now),
                    shades.paper_text,
                ),
            };
            draw(
                canvas,
                *left,
                top + (1.0 - shown) * space::INSET,
                &segment.text,
                color.with_alpha(color.alpha * shown),
            );
            let rule = |canvas: &mut dyn Canvas, height: f32, color: Color| {
                canvas.fill_rect(Rect::new(*left, underline, width, height), color);
            };
            let dashes = |canvas: &mut dyn Canvas, length: f32, color: Color| {
                let mut x = *left;
                while x < *edge {
                    let dash = length.min(edge - x);
                    canvas.fill_round(
                        Rect::new(x, underline, dash, space::FINE),
                        space::FINE / 2.0,
                        color,
                    );
                    x += length + space::FINE;
                }
            };
            match segment.style {
                Style::Reading | Style::Converted => rule(
                    canvas,
                    part::STROKE,
                    shades.paper_text.with_alpha(shade::SWATCH_TEXT),
                ),
                Style::Focused => rule(canvas, space::FINE, shades.paper_text),
                Style::Corrected => dashes(canvas, space::FINE, correction),
                Style::Uncertain => dashes(canvas, space::GROUP, Color::from(palette.caution)),
            }
        }
        draw(
            canvas,
            right + space::FINE,
            top,
            &frame.after,
            shades.paper_text,
        );
        // 選んでいる文節があるあいだは，入力位置を出さない
        if frame
            .segments()
            .iter()
            .all(|segment| segment.style != Style::Focused)
        {
            canvas.fill_rect(
                Rect::new(self.caret_x(frame).round(), top, space::FINE, line),
                accent,
            );
        }
    }

    /// 候補のウィンドウか，絵．出たときは下から浮かび上がらせる
    fn paint_panel(&self, canvas: &mut dyn Canvas, frame: &Frame, now: f64, fade: f32) {
        let content = frame
            .panel
            .as_ref()
            .map(|panel| self.get_shown(|context| context.panel(panel)));
        let is_drawing = matches!(content, Some(Panel::Drawing(_)));
        let length = if is_drawing {
            pace::SCREEN_OPEN
        } else {
            pace::PANEL_OPEN
        };
        let shown = self.progress(self.panel_changed, length, now);
        canvas.set_opacity(shown * fade);
        if let Some(overlay) = &self.stage.overlay {
            canvas.preview_at(0, overlay.x, overlay.y + (1.0 - shown) * space::GROUP);
        }
        if let Some(Panel::Drawing(source)) = &content {
            let lift = (1.0 - shown) * board::ENTER_LIFT;
            let top = if Self::hides_paper(frame) {
                board::FIELD_TOP
            } else {
                // 切り替えキーの絵は，入力欄の下に出るモード表示の分だけ下げる
                let mode = if frame.panel_kind() == Some("swkeys") {
                    board::ROW_HEIGHT
                } else {
                    board::CARD_GAP * 2.0
                };
                self.paper(frame).max_y() + mode
            };
            let area = Rect::new(
                board::STAGE_PADDING,
                top + lift,
                board::STAGE_WIDTH - board::STAGE_PADDING * 2.0,
                Self::keys_top() - space::GROUP - top,
            );
            self.paint_drawing(canvas, source, frame, area);
        }
        canvas.set_opacity(fade);
    }

    fn paint_keycaps(&self, canvas: &mut dyn Canvas, frame: &Frame) {
        let awaited = self.awaited().is_some();
        for (label, rect, small, alpha) in self.keycaps() {
            let depth = if small {
                space::FINE
            } else {
                board::KEYCAP_DEPTH
            };
            let pushed = if frame.down && !awaited { depth } else { 0.0 };
            let radius = if small {
                part::ROW_RADIUS
            } else {
                board::KEYCAP_RADIUS
            };
            canvas.set_opacity(alpha);
            canvas.fill_round(
                Rect::new(rect.x, rect.y + depth, rect.width, rect.height),
                radius,
                Color::from(parts::SHADOW).with_alpha(shade::KEYCAP_SHADOW),
            );
            let cap = Rect::new(rect.x, rect.y + pushed, rect.width, rect.height);
            canvas.fill_round(cap, radius, Color::from(parts::KEYCAP));
            if awaited {
                canvas.stroke_round(
                    cap,
                    radius,
                    board::METER_HEIGHT,
                    Color::from(parts::HIGHLIGHT),
                );
            } else if self.theme.high_contrast {
                canvas.stroke_round(cap, radius, part::STROKE, Color::from(parts::KEYCAP_TEXT));
            }
            canvas.text(
                cap,
                &label,
                if small {
                    TextStyle::NavHeader
                } else {
                    TextStyle::Section
                },
                Color::from(parts::KEYCAP_TEXT),
                TextLayout::CENTER,
            );
        }
        canvas.set_opacity(1.0);
        if let Some((_, rect)) = self.key_target() {
            if self.focus_visible && self.focus == Target::Key {
                paint::focus_ring(canvas, &self.theme, rect, board::KEYCAP_RADIUS);
            }
        }
    }

    fn paint_stage_footer(&self, canvas: &mut dyn Canvas, shades: &Shades, now: f64) {
        let top = board::HEIGHT - board::STAGE_FOOTER_HEIGHT;
        canvas.fill_rect(
            Rect::new(0.0, top, board::STAGE_WIDTH, board::STAGE_FOOTER_HEIGHT),
            shades.footer,
        );
        let width = board::STAGE_WIDTH - board::STAGE_PADDING * 2.0;
        let line = Rect::new(
            board::STAGE_PADDING,
            top + space::WINDOW,
            width,
            size::BODY_LINE_HEIGHT + space::INSET,
        );
        canvas.text(
            line,
            &self.caption(),
            TextStyle::Section,
            shades.text,
            TextLayout::LINE,
        );
        for button in self.stage_buttons() {
            self.paint_stage_button(canvas, shades, &button, self.state(button.target, now));
        }
        let assumed = self
            .model
            .as_ref()
            .is_some_and(|model| self.values.is_assumed(model, self.current_page()));
        if assumed {
            let label = &self.guide.ui.as_on;
            let width = canvas.width(label, TextStyle::Caption).ceil() + space::GROUP * 2.0;
            let rect = Rect::new(
                board::STAGE_WIDTH - space::WINDOW - width,
                space::WINDOW,
                width,
                board::STILL_SIZE,
            );
            canvas.fill_round(rect, rect.height / 2.0, shades.footer);
            canvas.text(
                rect,
                label,
                TextStyle::Caption,
                shades.text,
                TextLayout::CENTER,
            );
        }
        // 設定の秒数を待っているあいだ，下の端の線を伸ばす
        if let Some(frame) = self
            .frames
            .get(self.frame)
            .filter(|frame| frame.meter && self.play != Play::Try)
        {
            let ratio = if self.animations {
                ((now - self.frame_started) / frame.duration).clamp(0.0, 1.0) as f32
            } else {
                1.0
            };
            canvas.fill_rect(
                Rect::new(
                    0.0,
                    board::HEIGHT - board::METER_HEIGHT,
                    board::STAGE_WIDTH * ratio,
                    board::METER_HEIGHT,
                ),
                Color::from(parts::HIGHLIGHT),
            );
        }
    }

    fn paint_stage_button(
        &self,
        canvas: &mut dyn Canvas,
        shades: &Shades,
        button: &StageButton,
        state: State,
    ) {
        let radius = button.rect.height / 2.0;
        let selected = button.selected == Some(true);
        let (fill, text) = if selected {
            if self.theme.high_contrast {
                let palette = &self.theme.palette;
                (
                    Color::from(palette.accent),
                    Color::from(palette.accent_text),
                )
            } else {
                (Color::from(parts::KEYCAP), Color::from(parts::KEYCAP_TEXT))
            }
        } else {
            let alpha = shade::STAGE_BUTTON * (1.0 + state.hover);
            (shades.text.with_alpha(alpha), shades.text)
        };
        canvas.fill_round(button.rect, radius, fill);
        canvas.text(
            button.rect,
            &button.label,
            TextStyle::Caption,
            text,
            TextLayout::CENTER,
        );
        if state.focus_visible {
            paint::focus_ring(canvas, &self.theme, button.rect, radius);
        }
    }
}

/// 「#0E7C86」の色
fn rgb(text: &str) -> Option<Rgb> {
    let hex = text.strip_prefix('#').filter(|hex| hex.len() == 6)?;
    let channel = |at: usize| u8::from_str_radix(hex.get(at..at + 2)?, 16).ok();
    Some(Rgb {
        red: channel(0)?,
        green: channel(2)?,
        blue: channel(4)?,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 場面のキーを仮想キーと比べる() {
        assert!(key_matches("Enter", VK_RETURN.0));
        assert!(key_matches("Down", VK_DOWN.0));
        assert!(!key_matches("Down", VK_UP.0));
        assert!(key_matches("k", 0x4B) && key_matches("K", 0x4B));
        assert!(!key_matches("k", 0x4A));
        // 数字はテンキーでもよい
        assert!(key_matches("3", 0x33) && key_matches("3", 0x63));
        assert!(!key_matches("F7", 0x46));
    }

    #[test]
    fn 章の色はすべてトークンにある() {
        let guide = Guide::load().unwrap();
        let first = colors("indigo");
        for chapter in &guide.chapters {
            assert_eq!(
                colors(&chapter.color) == first,
                chapter.color == "indigo",
                "{}",
                chapter.color
            );
        }
    }

    #[test]
    fn 場面のキーは_すべて仮想キーか_1_文字で比べられる() {
        let guide = Guide::load().unwrap();
        for page in &guide.pages {
            for step in page.scenes.iter().flat_map(|scene| &scene.steps) {
                let keys: Vec<String> = match step.get("key") {
                    Some(Value::Array(list)) => list
                        .iter()
                        .filter_map(|key| key.as_str().map(String::from))
                        .collect(),
                    // OS で違うキーは vars にある
                    Some(Value::String(key)) if key.starts_with("{{") => vec!["変換".into()],
                    Some(Value::String(key)) => vec![key.clone()],
                    _ => continue,
                };
                let last = keys.last().unwrap();
                assert!(
                    (0..=u16::from(u8::MAX)).any(|key| key_matches(last, key)),
                    "{}: {last}",
                    page.id
                );
            }
        }
    }

    #[test]
    fn 色の書き方を読む() {
        assert_eq!(
            rgb("#0E7C86"),
            Some(Rgb {
                red: 0x0E,
                green: 0x7C,
                blue: 0x86
            })
        );
        assert_eq!(rgb("0E7C86"), None);
    }
}
