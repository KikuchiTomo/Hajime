#![forbid(unsafe_code)]

//! 左の舞台: アクセントの色と補正の色をにじませた背景に，入力欄の見本と，製品の部品で描いた候補のウィンドウを置く．説明の文は出さず，動きで見せる．
//! 候補のウィンドウとモード表示は candidate-ui が描いた画像を重ね，製品に部品の無い絵は drawing が描く

use super::super::ffi::d2d::{self, Layer, LayerLook, PreviewPixels};
use super::super::paint::{Canvas, Measure, TextLayout, TextStyle};
use super::super::theme::Color;
use super::camera::{self, union, Camera, Shot};
use super::*;
use crate::app::paint::Affine;
use crate::app::paint::Picture;
use crate::onboarding::panel::{Context, Panel};
use crate::onboarding::player::Style;
use candidate_ui::app::preview::{Preview, Shown};
use candidate_ui::theme::{ResolvedTheme, SystemLook};
use tokens::onboarding_parts::part as parts;
use tokens::opacity::onboarding as shade;
use tokens::size::part;
use tokens::Rgb;

/// 大きい字のページの，知らせの倍率
const GRAND_SCALE: f32 = 1.45;
/// 窓いっぱいに見せるページの，実演の倍率
const OPEN_SCALE: f32 = 1.3;

/// 打つ文の下線を，文節の頭から離す幅
const LINE_INSET: f32 = 0.4;
/// 打つ文の字の間
const LINE_SPACING: f32 = -0.03;

/// 覚えておく画像の数(1 つのページのウィンドウが収まる数)
const CACHE: usize = 24;
/// 候補のウィンドウの色を設定の画面の色にする
/// 舞台の右下からにじませる色(標準のテーマの補正の色．macOS の systemPink と同じ)
fn secondary_glow() -> Color {
    tokens::THEMES
        .iter()
        .find(|(name, _)| *name == "standard")
        .map_or(
            Color::from(tokens::THEMES[0].1.correction),
            |(_, palette)| Color::from(palette.correction),
        )
}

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

/// 舞台に重ねる画像
struct Overlay {
    pixels: PreviewPixels,
    /// 舞台の座標(DIP)の左上
    x: f32,
    y: f32,
    /// 光の面に重ねるときの，画像と大きさと，影を付ける四角
    picture: Picture,
    size: (f32, f32),
    windows: Vec<Rect>,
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

impl Wizard {
    fn get_shown<T>(&self, f: impl FnOnce(&Context) -> T) -> T {
        let get = |name: &str| self.shown(name);
        f(&Context {
            guide: &self.guide,
            page: self.current_page(),
            get: &get,
        })
    }

    /// 入力欄の文字の色
    fn ink(&self) -> Color {
        if self.staged() {
            return Color {
                red: 1.0,
                green: 0.992,
                blue: 0.976,
                alpha: 1.0,
            };
        }
        Color::from(self.theme.palette.text)
    }

    /// 実演の倍率．窓いっぱいに見せるページでは大きくする
    pub(super) fn stage_scale(&self) -> f32 {
        if self.is_grand() {
            return GRAND_SCALE;
        }
        if self.layout_kind() == Some(show::Layout::Open) {
            OPEN_SCALE
        } else {
            1.0
        }
    }

    /// 確定した直後の動きと，文字が替わった直後の動きの，進み具合
    pub(super) fn commit_progress(&self, now: f64) -> f32 {
        self.progress(self.commit_changed, pace::COMMIT, now)
    }

    pub(super) fn text_progress(&self, now: f64) -> f32 {
        self.progress(self.text_changed, pace::CONVERT, now)
    }

    /// 大きい字のページの知らせ(もしかして・予測・読み)を，(x, y) を左上にして重ねる
    pub(super) fn paint_grand_window(&self, canvas: &mut dyn Canvas, x: f32, y: f32, now: f64) {
        let Some(overlay) = &self.stage.overlay else {
            return;
        };
        // 窓の右からはみ出すときは縮める
        let room = match self.layout_kind() {
            Some(show::Layout::Open) => 860.0,
            Some(show::Layout::Left) => 880.0,
            _ => 428.0,
        };
        let scale = GRAND_SCALE.min((room - x) / overlay.size.0.max(1.0));
        let shown = self.progress(self.panel_changed, pace::PANEL_OPEN, now);
        let y = y + (1.0 - shown) * space::GROUP;
        for window in &overlay.windows {
            let area = Rect::new(
                x + (window.x - overlay.x) * scale,
                y + (window.y - overlay.y) * scale,
                window.width * scale,
                window.height * scale,
            );
            show::soft_shadow(canvas, area, board::FIELD_RADIUS, 20.0, 12.0, 0.34 * shown);
        }
        if shown > 0.0 {
            let area = Rect::new(x, y, overlay.size.0 * scale, overlay.size.1 * scale);
            canvas.fill_picture(&overlay.picture, area, None);
        }
    }

    /// 実演の左上(窓の座標)
    pub(super) fn stage_origin(&self) -> (f32, f32) {
        match self.layout_kind() {
            Some(show::Layout::Open) => (
                (board::WIDTH - board::STAGE_WIDTH * OPEN_SCALE) / 2.0,
                -14.0,
            ),
            Some(show::Layout::Left) => (board::WIDTH - board::STAGE_WIDTH, 0.0),
            _ => (0.0, 0.0),
        }
    }

    /// 入力欄(舞台の上 1/4 ほど．下に候補のウィンドウを広げる場所を空ける)
    fn paper(&self) -> Rect {
        Rect::new(
            board::STAGE_PADDING,
            board::FIELD_TOP,
            board::STAGE_WIDTH - board::STAGE_PADDING * 2.0,
            board::FIELD_HEIGHT,
        )
    }

    /// ウィンドウと絵を収める範囲の下の端
    fn stage_bottom(&self) -> f32 {
        match self.layout_kind() {
            // 下のボタンの上まで
            Some(show::Layout::Open) => (490.0 - self.stage_origin().1) / OPEN_SCALE,
            Some(_) => 528.0,
            None => board::HEIGHT - board::STAGE_PADDING,
        }
    }

    /// 絵だけを見せる場面か(入力欄を出さない)
    fn hides_paper(frame: &Frame) -> bool {
        let Some(kind) = frame.panel_kind() else {
            return false;
        };
        let has_text = !frame.marked.is_empty() || !frame.committed.is_empty();
        match kind {
            "rule" | "settings" | "game" | "calcapp" | "toast" | "table" | "file" | "chips"
            | "sync" => true,
            "form" | "palette" | "privacy" => frame.committed.is_empty(),
            "hand" | "kb" | "thumb" | "ai" | "swkeys" => !has_text,
            _ => false,
        }
    }

    /// 打つ文の幅．舞台では大きい書体の幅，ほかでは OS の書体の幅
    fn line_width(&self, text: &str) -> f32 {
        let Some(faces) = &self.faces else {
            return self.graphics.width(text, TextStyle::Demo);
        };
        text.chars()
            .map(|character| match faces.heavy.glyph(character) {
                Some(glyph) => (glyph.advance + LINE_SPACING) * board::FIELD_FONT_SIZE,
                None => self
                    .graphics
                    .width(character.encode_utf8(&mut [0; 4]), TextStyle::Demo),
            })
            .sum()
    }

    /// 打つ文を，大きい書体で (x, middle) から描く．書体に無い字(絵文字など)は OS の書体で描く
    fn draw_line(
        &self,
        canvas: &mut dyn Canvas,
        text: &str,
        mut x: f32,
        middle: f32,
        color: Color,
    ) {
        let Some(faces) = &self.faces else {
            return;
        };
        let size = board::FIELD_FONT_SIZE;
        for character in text.chars() {
            if let Some(glyph) = faces.heavy.glyph(character) {
                let place = Affine::placed(x, middle + faces.heavy.middle() * size, size);
                canvas.fill_outline(&glyph.outline, place, color);
                x += (glyph.advance + LINE_SPACING) * size;
                continue;
            }
            let mut buffer = [0; 4];
            let single = character.encode_utf8(&mut buffer);
            let width = self.graphics.width(single, TextStyle::Demo);
            let line = canvas.wrapped_height(single, TextStyle::Demo, size * 4.0);
            let place = Rect::new(x, middle - line / 2.0, width + space::GROUP, line);
            canvas.text(place, single, TextStyle::Demo, color, TextLayout::LINE);
            x += width;
        }
    }

    /// 舞台で打つ文．確定した直後は下線を薄くしていき，変換された字は浮かび上がらせる
    fn paint_staged_line(&self, canvas: &mut dyn Canvas, frame: &Frame, now: f64) {
        let size = board::FIELD_FONT_SIZE;
        let paper = self.paper();
        let middle = paper.y + paper.height / 2.0;
        let rule = middle + size * 0.62;
        let (ink, caret) = (self.ink(), Color::token(tokens::onboarding_sky::CARET, 1.0));
        let edges = self.text_edges(frame);
        let (start, end) = edges[0];
        if let Some((from, to)) = frame.selection {
            let prefix = |count: usize| -> String { frame.committed.chars().take(count).collect() };
            let left = start + self.line_width(&prefix(from));
            let right = start + self.line_width(&prefix(to));
            canvas.fill_round(
                Rect::new(
                    left - 1.0,
                    middle - size * 0.62,
                    right - left + space::FINE,
                    size * 1.24,
                ),
                3.0,
                ink.with_alpha(0.3),
            );
        }
        let commit = 1.0 - self.progress(self.commit_changed, pace::COMMIT, now);
        if commit > 0.0 && end > start {
            let line = Rect::new(start, rule, end - start, 1.6);
            canvas.fill_round(line, 0.8, ink.with_alpha(commit));
        }
        self.draw_line(canvas, &frame.committed, start, middle, ink);
        let correction = ui_color(self.candidate_theme(frame).correction);
        let mut right = end;
        for (segment, (left, edge)) in frame.segments().iter().zip(&edges[1..]) {
            right = *edge;
            let (shown, color) = match segment.style {
                Style::Reading => (1.0, ink),
                Style::Corrected => {
                    let shown = self.progress(self.text_changed, pace::CORRECT, now);
                    (1.0, correction.mix(ink, shown))
                }
                _ => (self.progress(self.text_changed, pace::CONVERT, now), ink),
            };
            let lift = (1.0 - shown) * size * 0.16;
            let faded = color.with_alpha(color.alpha * shown);
            self.draw_line(canvas, &segment.text, *left, middle + lift, faded);
            let (thick, color) = match segment.style {
                Style::Focused => (1.7, ink),
                Style::Uncertain => (1.7, caret),
                _ => (0.7, ink),
            };
            let line = Rect::new(
                left + LINE_INSET,
                rule,
                (edge - left - space::FINE).max(1.0),
                thick,
            );
            canvas.fill_round(line, thick / 2.0, color);
        }
        self.draw_line(canvas, &frame.after, right, middle, ink);
        let segments = frame.segments();
        if segments
            .iter()
            .all(|segment| segment.style != Style::Focused)
        {
            let place = Rect::new(
                self.caret_x(frame) + 0.3,
                middle - size * 0.55,
                1.3,
                size * 1.1,
            );
            canvas.fill_round(place, 0.65, caret);
        }
    }

    /// 入力欄の文字の，文節ごとの左端と右端(初めに確定した文字の右端)
    fn text_edges(&self, frame: &Frame) -> Vec<(f32, f32)> {
        let mut x = self.paper().x + board::CARD_PADDING;
        let committed = self.line_width(&frame.committed);
        let mut edges = vec![(x, x + committed)];
        x += committed;
        for segment in frame.segments() {
            let width = self.line_width(&segment.text);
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
        end - self.line_width(&behind)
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
        // 表示を選ぶページのほかでは，切り替わったことが分かるように，設定によらず出す
        let hidden = self
            .current_page()
            .set
            .iter()
            .any(|name| name == "showsModeIndicator")
            && self.shown("showsModeIndicator").and_then(|on| on.as_bool()) != Some(true);
        if hidden || Self::hides_paper(&self.frames[index]) {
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

    /// 候補のウィンドウとモード表示の，並びと場所(実演の座標)
    fn arrange<'a>(
        &'a self,
        preview: &Preview,
        frame: &Frame,
        index: usize,
        theme: &ResolvedTheme,
        font_size: f32,
        shown: Option<Shown<'a>>,
    ) -> Option<Vec<(Shown<'a>, Rect)>> {
        let paper = self.paper();
        let padding = board::STAGE_PADDING;
        let right = board::STAGE_WIDTH - padding;
        let mut layers: Vec<(Shown, Rect)> = Vec::new();
        if let Some(shown) = shown {
            let (width, height) = preview.size(theme, font_size, shown).ok()?;
            if width <= 0.0 || height <= 0.0 {
                return None;
            }
            let hidden = Self::hides_paper(frame);
            let top = if hidden {
                board::FIELD_TOP
            } else {
                paper.max_y() + board::DEMO_GAP
            };
            let room = self.stage_bottom() - top;
            let fit = ((right - padding) / width).min(room / height).min(1.0);
            let (width, height) = ((width * fit).round(), (height * fit).round());
            let anchor = self.anchor_x(frame) - board::CARD_PADDING;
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
                    self.caret_x(frame) + space::GROUP,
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
            let (width, height) = preview.size(theme, font_size, shown).ok()?;
            let x = (self.caret_x(frame) + space::GROUP).min(right - width);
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
        Some(layers)
    }

    /// コマごとの構図を決め直す(ページか設定が変わったとき)
    pub(super) fn plan_cameras(&mut self) {
        self.cameras.clear();
        let Some(layout) = self.layout_kind().filter(|_| !self.is_grand()) else {
            return;
        };
        if self.stage.preview.is_none() {
            self.stage.preview = Preview::new().ok();
        }
        let shots: Vec<(Shot, f64)> = (0..self.frames.len())
            .map(|index| (self.shot(index), self.frames[index].duration))
            .collect();
        let (x, y) = self.stage_origin();
        let drawing = Camera {
            scale: self.stage_scale(),
            x,
            y,
        };
        self.cameras = camera::plan(&shots, layout, drawing);
    }

    /// index のコマに写っているもの
    fn shot(&self, index: usize) -> Shot {
        let frame = &self.frames[index];
        let edges = self.text_edges(frame);
        let left = edges[0].0;
        let right = edges.last().map_or(left, |(_, right)| *right) + self.line_width(&frame.after);
        let paper = self.paper();
        let line = (right > left && !Self::hides_paper(frame)).then(|| {
            Rect::new(
                left,
                paper.y + space::GROUP,
                right - left + space::GROUP,
                paper.height - space::GROUP * 2.0,
            )
        });
        let content = frame
            .panel
            .as_ref()
            .map(|panel| self.get_shown(|context| context.panel(panel)));
        if let Some(Panel::Drawing(source)) = &content {
            // キーの絵は，打つ文と合わせて真ん中に収める
            let Some(height) = self.keys_height(source) else {
                return Shot::Drawing;
            };
            let top = paper.max_y() + board::CARD_GAP * 2.0;
            // 親指キーの絵は，欄より狭い
            let width = if frame.panel_kind() == Some("thumb") {
                board::SLIDER_WIDTH * 2.0 + board::CARD_GAP * 2.0
            } else {
                paper.width
            };
            let left = paper.x + (paper.width - width) / 2.0;
            let keys = Rect::new(left, top, width, height);
            return Shot::Window(line.map_or(keys, |line| union(line, keys)));
        }
        let shown = content.as_ref().and_then(shown);
        let windows = self.stage.preview.as_ref().and_then(|preview| {
            let theme = self.candidate_theme(frame);
            let layers =
                self.arrange(preview, frame, index, &theme, self.demo_font_size(), shown)?;
            layers.into_iter().map(|(_, rect)| rect).reduce(union)
        });
        match (windows, line) {
            (Some(windows), Some(line)) => Shot::Window(union(windows, line)),
            (Some(windows), None) => Shot::Window(windows),
            (None, line) => Shot::Line(line),
        }
    }

    /// キーの絵の高さ．ほかの絵では None
    fn keys_height(&self, source: &Value) -> Option<f32> {
        let row = board::CELL_SIZE + board::CELL_GAP;
        let thumbs = source.get("nicola").and_then(Value::as_bool) == Some(true);
        match source.get("k").and_then(Value::as_str)? {
            "kb" => Some(row * if thumbs { 4.0 } else { 3.0 }),
            "thumb" => Some(board::ROW_HEIGHT * 2.0 + board::CELL_SIZE + board::CARD_GAP * 2.0),
            _ => None,
        }
    }

    /// 候補のウィンドウの字の大きさ
    fn demo_font_size(&self) -> f32 {
        self.shown("candidateFontSize")
            .and_then(|value| value.as_f64())
            .map_or(tokens::size::candidate::FONT_SIZE, |size| size as f32)
    }

    /// 今の構図．コマが替わって構図が変わったら，なめらかに移る
    pub(super) fn camera(&self, now: f64) -> Camera {
        let to = self.camera_at(self.frame);
        self.camera_from
            .mix(to, self.progress(self.camera_changed, camera::LENGTH, now))
    }

    fn camera_at(&self, index: usize) -> Camera {
        self.cameras.get(index).copied().unwrap_or(Camera {
            scale: 1.0,
            x: 0.0,
            y: 0.0,
        })
    }

    /// next のコマへ移る前に，今の構図を覚える
    pub(super) fn move_camera(&mut self, next: usize, started: f64) {
        if self.camera_at(next) != self.camera_at(self.frame) {
            self.camera_from = self.camera(started);
            self.camera_changed = started;
        }
    }

    fn make_overlay(&mut self, index: usize) -> Option<Overlay> {
        if self.stage.preview.is_none() {
            self.stage.preview = Preview::new().ok();
        }
        let frame = self.frames[index].clone();
        let theme = self.candidate_theme(&frame);
        let font_size = self.demo_font_size();
        let content = frame
            .panel
            .as_ref()
            .map(|panel| self.get_shown(|context| context.panel(panel)));
        let shown = content.as_ref().and_then(shown);
        let preview = self.stage.preview.as_ref()?;
        let layers = self.arrange(preview, &frame, index, &theme, font_size, shown)?;
        if layers.is_empty() {
            return None;
        }
        // 写す倍率で描く(引き伸ばして，ぼやけないように)
        let enlarged = self
            .cameras
            .get(index)
            .map_or_else(|| self.stage_scale(), |camera| camera.scale);
        let scale = self.theme.dpi as f32 / ffi::BASE_DPI as f32 * enlarged;
        let left = layers
            .iter()
            .map(|(_, rect)| rect.x)
            .fold(f32::MAX, f32::min);
        let top = layers
            .iter()
            .map(|(_, rect)| rect.y)
            .fold(f32::MAX, f32::min);
        let origin = ((left * scale).floor(), (top * scale).floor());
        let windows: Vec<Rect> = layers.iter().map(|(_, rect)| *rect).collect();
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
            "{:?}|{:?}|{}|{}|{font_size}|{rects:?}|{scale}|{:?}",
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
        let staged = self.staged();
        Some(Overlay {
            picture: if staged {
                Picture {
                    width: width as usize,
                    height: height as usize,
                    pixels: pixels.clone(),
                }
            } else {
                Picture::default()
            },
            size: (width as f32 / scale, height as f32 / scale),
            windows,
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
        let frame = &self.frames[self.frame];
        since(self.text_changed, text_motion(frame))
            || since(self.commit_changed, pace::COMMIT)
            || since(self.camera_changed, camera::LENGTH)
            || frame.panel.is_some() && since(self.panel_changed, pace::SCREEN_OPEN)
            // 舞台の絵は，コマを見せているあいだ動く
            || self.staged() && self.art(frame).is_some()
    }

    // MARK: - 描く

    pub(super) fn paint_stage(&self, canvas: &mut dyn Canvas, now: f64) {
        let theme = &self.theme;
        let palette = &theme.palette;
        if self.staged() {
            if let Some(frame) = self.frames.get(self.frame) {
                if !Self::hides_paper(frame) {
                    self.paint_staged_line(canvas, frame, now);
                }
                self.paint_panel(canvas, frame, now, 1.0);
            }
            canvas.set_opacity(1.0);
            return;
        }
        let stage = Rect::new(0.0, 0.0, board::STAGE_WIDTH, board::HEIGHT);
        canvas.set_opacity(1.0);
        canvas.push_clip(stage);
        let background = Color::from(palette.background);
        let ground = if theme.high_contrast {
            background
        } else if theme.dark {
            background.mix(Color::from(parts::SHADOW), 0.25)
        } else {
            background.mix(self.ink(), 0.04)
        };
        canvas.fill_rect(stage, ground);
        if theme.high_contrast {
            canvas.fill_rect(
                Rect::new(
                    stage.max_x() - part::STROKE,
                    0.0,
                    part::STROKE,
                    stage.height,
                ),
                Color::from(palette.card_stroke),
            );
        } else {
            // アクセントの色と補正の色を，左上と右下からにじませる(macOS と同じ)
            canvas.radial_glow(
                stage,
                0.0,
                0.0,
                board::HEIGHT * 0.8,
                Color::from(palette.accent).with_alpha(shade::STAGE_GLOW),
            );
            canvas.radial_glow(
                stage,
                stage.max_x(),
                stage.max_y(),
                board::HEIGHT * 0.7,
                secondary_glow().with_alpha(shade::STAGE_GLOW_SECONDARY),
            );
        }
        if let Some(frame) = self.frames.get(self.frame) {
            let fade = self.fade.value(now);
            canvas.set_opacity(fade);
            if !Self::hides_paper(frame) {
                self.paint_paper(canvas, frame, now);
            }
            self.paint_keys(canvas, frame);
            self.paint_panel(canvas, frame, now, fade);
            canvas.set_opacity(1.0);
        }
        canvas.pop_clip();
    }

    /// 入力欄の上に添えるタグの置き場所．左(アプリの名前)か右(キー)の端の x から
    fn tag_rect(&self, x: f32, width: f32) -> Rect {
        let height = size::NOTE_LINE_HEIGHT + part::TAG_PADDING_Y * 2.0;
        Rect::new(x, self.paper().y - space::STACK - height, width, height)
    }

    /// 押したキーを，入力欄の右上にキーキャップで出す．押している瞬間はアクセントの色の枠線にする
    fn paint_keys(&self, canvas: &mut dyn Canvas, frame: &Frame) {
        let palette = &self.theme.palette;
        let switch = self.switch();
        let mut right = self.paper().max_x();
        for key in frame.keys.iter().rev() {
            let label = self.guide.key_label(key, &switch);
            let width =
                canvas.width(label, TextStyle::NavHeader).ceil() + part::FIELD_PADDING_X * 2.0;
            let cap = self.tag_rect(right - width, width);
            canvas.fill_round(cap, part::TAG_RADIUS, Color::from(palette.control));
            canvas.stroke_round(
                cap,
                part::TAG_RADIUS,
                part::STROKE,
                Color::from(if frame.down {
                    palette.accent
                } else {
                    palette.control_stroke
                }),
            );
            canvas.text(
                cap,
                label,
                TextStyle::NavHeader,
                self.ink(),
                TextLayout::CENTER,
            );
            right -= width + space::INLINE;
        }
    }

    fn paint_paper(&self, canvas: &mut dyn Canvas, frame: &Frame, now: f64) {
        let theme = &self.theme;
        let palette = &theme.palette;
        let field = self.paper();
        if let Some(app) = &frame.app {
            // 入力先のアプリの名前を，ウィンドウの見出しのように出す
            let width =
                canvas.width(app, TextStyle::NavHeader).ceil() + part::FIELD_PADDING_X * 2.0;
            let tab = self.tag_rect(field.x, width);
            let ground = Color::from(palette.accent).with_alpha(shade::CARD_SELECTED);
            let ink = Color::from(palette.text_secondary);
            canvas.fill_round(tab, tab.height / 2.0, ground);
            canvas.text(tab, app, TextStyle::NavHeader, ink, TextLayout::CENTER);
        }
        let (fill, stroke) = if theme.high_contrast {
            (
                Color::from(palette.control),
                Color::from(palette.control_stroke),
            )
        } else {
            let base = if theme.dark {
                palette.card
            } else {
                palette.control
            };
            (
                Color::from(base).with_alpha(shade::FIELD),
                self.ink().with_alpha(shade::FIELD_STROKE),
            )
        };
        canvas.fill_round(field, board::FIELD_RADIUS, fill);
        canvas.stroke_round(field, board::FIELD_RADIUS, part::STROKE, stroke);
        canvas.push_clip(field);
        self.paint_text(canvas, frame, field, now);
        canvas.pop_clip();
    }

    fn paint_text(&self, canvas: &mut dyn Canvas, frame: &Frame, field: Rect, now: f64) {
        let palette = &self.theme.palette;
        let accent = Color::from(palette.accent);
        let ink = self.ink();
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
        draw(canvas, start, top, &frame.committed, ink);
        let correction = ui_color(self.candidate_theme(frame).correction);
        let mut right = end;
        for (segment, (left, edge)) in frame.segments().iter().zip(&edges[1..]) {
            let width = edge - left;
            right = *edge;
            // 変換された文字は下から浮かび上がらせ，修正した文字は修正の色から戻す
            let (shown, color) = match segment.style {
                Style::Reading => (1.0, ink),
                Style::Corrected => {
                    let shown = self.progress(self.text_changed, pace::CORRECT, now);
                    (1.0, correction.mix(ink, shown))
                }
                _ => (self.progress(self.text_changed, pace::CONVERT, now), ink),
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
                Style::Reading | Style::Converted => {
                    rule(canvas, part::STROKE, ink.with_alpha(shade::SWATCH_TEXT))
                }
                Style::Focused => rule(canvas, space::FINE, ink),
                Style::Corrected => dashes(canvas, space::FINE, correction),
                Style::Uncertain => dashes(canvas, space::GROUP, Color::from(palette.caution)),
            }
        }
        draw(canvas, right + space::FINE, top, &frame.after, ink);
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
            let lift = (1.0 - shown) * space::GROUP;
            if self.staged() {
                for window in &overlay.windows {
                    let area = Rect::new(window.x, window.y + lift, window.width, window.height);
                    show::soft_shadow(canvas, area, board::FIELD_RADIUS, 20.0, 12.0, 0.34);
                }
                let area = Rect::new(overlay.x, overlay.y + lift, overlay.size.0, overlay.size.1);
                canvas.fill_picture(&overlay.picture, area, None);
            } else {
                canvas.preview_at(0, overlay.x, overlay.y + lift);
            }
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
                self.paper().max_y() + mode
            };
            let area = Rect::new(
                board::STAGE_PADDING,
                top + lift,
                board::STAGE_WIDTH - board::STAGE_PADDING * 2.0,
                self.stage_bottom() - top,
            );
            self.paint_drawing(canvas, source, frame, area);
        }
        canvas.set_opacity(fade);
    }
}

/// 候補のウィンドウなどの，製品の部品で描くもの．絵なら None
fn shown(content: &Panel) -> Option<Shown<'_>> {
    match content {
        Panel::Tree(map) => Some(Shown::Branch(map)),
        Panel::List(list) => Some(Shown::List(list)),
        Panel::Palette(panel) => Some(Shown::Palette(panel)),
        Panel::Note(note) => Some(Shown::Note(note)),
        Panel::Prediction(prediction) => Some(Shown::Prediction(prediction)),
        Panel::Reading(text) => Some(Shown::Reading(text)),
        Panel::Drawing(_) => None,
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

/// 入力中の文字が替わったときの動きの長さ．かなを打っているあいだは動かないので 0(1 字ごとに描き続けない)
fn text_motion(frame: &Frame) -> f32 {
    frame
        .segments()
        .iter()
        .map(|segment| match segment.style {
            Style::Reading => 0.0,
            Style::Corrected => pace::CORRECT,
            _ => pace::CONVERT,
        })
        .fold(0.0, f32::max)
}

#[cfg(test)]
mod tests {
    use super::*;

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

    #[test]
    fn かなを打っているあいだは文字を動かさない() {
        let frame = |marked: &str| Frame {
            marked: marked.into(),
            ..Frame::default()
        };
        assert_eq!(text_motion(&frame("")), 0.0);
        assert_eq!(text_motion(&frame("_きょうは")), 0.0);
        assert_eq!(text_motion(&frame("今日は|_いい")), pace::CONVERT);
        assert_eq!(text_motion(&frame("~今日は")), pace::CORRECT);
    }
}
