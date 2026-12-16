#![forbid(unsafe_code)]

//! 手書きのウィンドウを cairo と pango で描く(Windows の handwriting/ffi/render.rs と同じ役)．配置(layout)と色(chrome・テーマ)は Windows と同じで，
//! 枠(見出しの帯・ボタン・背景)は設定の画面と同じ色，書く欄は候補ウィンドウのテーマの色で描く．
//! Windows では OS(DWM)が描くウィンドウの角丸と枠線も，Linux のウィンドウには無いのでここで描く．
//! アイコンの書体(Segoe Fluent Icons)は Linux に無いので，閉じると 1 画戻すは線画で描く

use crate::app::render::{add_bundled_fonts, families};
use crate::handwriting::chrome::Look;
pub use crate::handwriting::chrome::{Chrome, State};
use crate::handwriting::ink::Ink;
use crate::handwriting::layout::{Control, Layout, TextWidth};
use crate::handwriting::strings;
use crate::scene::Frame;
use crate::theme::{Color, Face, ResolvedTheme};
use linux_ui::cairo::{Cap, Context, ImageSurface, Join};
use linux_ui::gtk::Popup;
use linux_ui::pango::{FontDescription, TextContext};
use std::rc::Rc;
use tokens::size::handwriting as size;

pub use linux_ui::cairo::Error;
pub type Result<T> = std::result::Result<T, Error>;

/// 描き先(ウィンドウに出す画像と，見本の PNG)．Windows では Direct2D の描き先
pub type Target = Context;

/// 字の太さと幅(標準)
const REGULAR_WEIGHT: u32 = 400;
const NORMAL_STRETCH: u32 = 5;
/// 候補の行の案内を折り返す行の数(Windows の候補の行に入る 2 行と同じ)
const NOTE_LINES: u32 = 2;
/// 線の角を丸くするので，尖らせる角の長さの上限は使わない(cairo の既定の値を渡す)
const MITER_LIMIT: f64 = 10.0;

/// 閉じるのアイコン(Segoe Fluent Icons の ChromeClose に当たる ×)．正方形の枠の 0〜1 の座標で書いた線
const CLOSE_ICON: [[(f32, f32); 2]; 2] = [[(0.0, 0.0), (1.0, 1.0)], [(1.0, 0.0), (0.0, 1.0)]];
/// 1 画戻すのアイコン(Segoe Fluent Icons の Undo に当たる，左へ戻る矢印)．矢じりと，矢の軸(右で下へ折り返す弧の手前まで)
const UNDO_HEAD: [(f32, f32); 3] = [(0.36, 0.1), (0.1, 0.36), (0.36, 0.62)];
const UNDO_SHAFT: [(f32, f32); 2] = [(0.1, 0.36), (0.64, 0.36)];
/// 矢の軸の先の弧(中心と半径)と，弧のあとに左へ戻る線の終わり
const UNDO_ARC_CENTER: (f32, f32) = (0.64, 0.61);
const UNDO_ARC_RADIUS: f32 = 0.25;
const UNDO_TAIL: (f32, f32) = (0.34, 0.86);

/// 書体．見出しの題・ボタンの字・候補
pub struct Fonts {
    context: Rc<TextContext>,
    caption: FontDescription,
    label: FontDescription,
    candidate: FontDescription,
}

impl Fonts {
    fn layout(&self, text: &str, font: &FontDescription) -> Option<linux_ui::pango::Layout> {
        self.context.layout(text, font)
    }

    fn width(&self, text: &str, font: &FontDescription) -> f32 {
        self.layout(text, font)
            .map_or(0.0, |layout| layout.size().0)
    }
}

impl TextWidth for Fonts {
    fn candidate_width(&self, text: &str) -> f32 {
        self.width(text, &self.candidate)
    }

    fn label_width(&self, text: &str) -> f32 {
        self.width(text, &self.label)
    }
}

pub struct Renderer {
    context: Rc<TextContext>,
}

impl Renderer {
    pub fn new() -> Result<Self> {
        add_bundled_fonts();
        Ok(Self {
            context: Rc::new(TextContext::new().ok_or(Error)?),
        })
    }

    /// 日本語の UI の書体(候補ウィンドウ・設定の画面と同じ並び)で，題・ボタンの字・候補の書体を作る
    pub fn fonts(&self) -> Result<Fonts> {
        let font = |size: f32| {
            FontDescription::new(
                families(&Face::System),
                size,
                REGULAR_WEIGHT,
                false,
                NORMAL_STRETCH,
            )
            .ok_or(Error)
        };
        Ok(Fonts {
            context: self.context.clone(),
            caption: font(size::CAPTION_FONT_SIZE)?,
            label: font(size::LABEL_FONT_SIZE)?,
            candidate: font(size::CANDIDATE_FONT_SIZE)?,
        })
    }

    /// ウィンドウの中身を描いてウィンドウに出す．scale は論理ピクセルあたりのデバイスのピクセル
    #[allow(clippy::too_many_arguments)]
    pub fn draw(
        &self,
        popup: &Popup,
        scale: f32,
        layout: &Layout,
        ink: &Ink,
        state: State<'_>,
        theme: &ResolvedTheme,
        chrome: &Chrome,
        fonts: &Fonts,
    ) -> Result<()> {
        let picture = ImageSurface::new(
            ((layout.width * scale).round() as u32).max(1),
            ((layout.height * scale).round() as u32).max(1),
        )?;
        self.paint(
            &picture.context()?,
            scale,
            layout,
            ink,
            state,
            theme,
            chrome,
            fonts,
        )?;
        popup.present(picture);
        Ok(())
    }

    /// target に描く(ウィンドウと，見本の PNG の両方で使う)
    #[allow(clippy::too_many_arguments)]
    pub fn paint(
        &self,
        target: &Target,
        scale: f32,
        layout: &Layout,
        ink: &Ink,
        state: State<'_>,
        theme: &ResolvedTheme,
        chrome: &Chrome,
        fonts: &Fonts,
    ) -> Result<()> {
        let painter = Painter {
            context: target,
            scale,
            chrome,
            theme,
            fonts,
        };
        target.clear();
        target.save();
        target.scale(f64::from(scale), f64::from(scale));
        painter.paint(layout, ink, state);
        target.restore();
        Ok(())
    }
}

struct Painter<'a> {
    context: &'a Context,
    scale: f32,
    chrome: &'a Chrome,
    theme: &'a ResolvedTheme,
    fonts: &'a Fonts,
}

/// 字を枠の中で寄せる向き
#[derive(Clone, Copy, PartialEq, Eq)]
enum Align {
    Leading,
    Center,
}

impl Painter<'_> {
    fn paint(&self, layout: &Layout, ink: &Ink, state: State<'_>) {
        let palette = &self.chrome.palette;
        let look = |control: Control, enabled: bool| state.look(control, enabled);
        // ウィンドウの形(角丸)．中身はこの形の中だけに描く(閉じるボタンの赤い背景も角で切る)
        let window = Frame::new(0.0, 0.0, layout.width, layout.height);
        let radius = tokens::size::settings_windows::FLYOUT_RADIUS;
        self.context.save();
        self.rounded_path(&window, radius);
        self.context.clip();
        self.fill(&window, Chrome::color(palette.background));
        // 見出しの帯: 題と閉じるボタン
        let title = Frame::new(
            size::CANVAS_PADDING,
            0.0,
            layout.close.x - size::CANVAS_PADDING,
            layout.title.height,
        );
        self.text(
            strings::TITLE,
            &title,
            &self.fonts.caption,
            Chrome::color(palette.text),
            Align::Leading,
        );
        self.close_button(&layout.close, look(Control::Close, true));
        // 書く欄
        self.canvas(layout, ink);
        // 候補の行
        self.candidates(layout, ink, &state, &look);
        let has_ink = !ink.is_empty();
        self.button(&layout.undo, look(Control::Undo, has_ink));
        self.undo_icon(&layout.undo, self.button_text(look(Control::Undo, has_ink)));
        self.button(&layout.clear, look(Control::Clear, has_ink));
        self.text(
            strings::CLEAR,
            &layout.clear,
            &self.fonts.label,
            self.button_text(look(Control::Clear, has_ink)),
            Align::Center,
        );
        self.context.restore();
        // ウィンドウの枠線(Windows では DWM が描く)
        self.outline_rounded(&window, radius, Chrome::color(palette.flyout_stroke));
    }

    fn canvas(&self, layout: &Layout, ink: &Ink) {
        let canvas = self.snap(&layout.canvas);
        let ground = self.chrome.canvas_ground(self.theme);
        let radius = size::CONTROL_RADIUS;
        self.fill_rounded(&canvas, radius, ground);
        self.context.save();
        self.clip(&canvas);
        for dash in layout.guide() {
            self.fill(&self.snap_line(&dash), self.theme.line);
        }
        if ink.is_empty() {
            self.prompt(&canvas, ground);
        }
        self.strokes(&canvas, ink);
        self.context.restore();
        self.outline_rounded(&canvas, radius, self.theme.line);
    }

    /// 書いていないときの案内．十字の線の上に背景を敷いて読めるようにする(macOS と同じ)
    fn prompt(&self, canvas: &Frame, ground: Color) {
        let (width, height) = self
            .fonts
            .layout(strings::PROMPT, &self.fonts.label)
            .map_or((0.0, size::LABEL_FONT_SIZE), |layout| layout.size());
        let (width, height) = (width.ceil(), height.ceil());
        let backing = Frame::new(
            canvas.mid_x() - width / 2.0 - size::CANVAS_PADDING,
            canvas.mid_y() - height / 2.0 - size::PROMPT_PADDING_Y,
            width + size::CANVAS_PADDING * 2.0,
            height + size::PROMPT_PADDING_Y * 2.0,
        );
        self.fill(&self.snap(&backing), ground);
        self.text(
            strings::PROMPT,
            &backing,
            &self.fonts.label,
            self.theme.text_muted,
            Align::Center,
        );
    }

    /// 線をまとめて 1 つの形にして 1 回で描く(1 画ずつ描くと，半透明の文字色で線の重なりが濃くなる．macOS と同じ)
    fn strokes(&self, canvas: &Frame, ink: &Ink) {
        if ink.is_empty() {
            return;
        }
        let context = self.context;
        let point = |x: f32, y: f32| (f64::from(canvas.x + x), f64::from(canvas.y + y));
        context.new_path();
        for stroke in ink.strokes() {
            let Some((first, rest)) = stroke.split_first() else {
                continue;
            };
            let (x, y) = point(first.x, first.y);
            context.new_sub_path();
            context.move_to(x, y);
            if rest.is_empty() {
                // 点を打っただけの線も丸い点として描く
                context.line_to(x, y);
            }
            for next in rest {
                let (x, y) = point(next.x, next.y);
                context.line_to(x, y);
            }
        }
        self.color(self.theme.text);
        self.round_line(size::STROKE_WIDTH);
        context.stroke();
    }

    fn candidates(
        &self,
        layout: &Layout,
        ink: &Ink,
        state: &State<'_>,
        look: &dyn Fn(Control, bool) -> Look,
    ) {
        let strip = self.snap(&layout.strip);
        if let Some(note) = state.note {
            self.note(
                note,
                &strip,
                Chrome::color(self.chrome.palette.text_secondary),
            );
            return;
        }
        self.context.save();
        self.clip(&strip);
        for (index, (chip, text)) in layout.chips.iter().zip(ink.candidates()).enumerate() {
            if chip.max_x() < strip.x || chip.x > strip.max_x() {
                continue;
            }
            let chip_look = look(Control::Candidate(index), true);
            let chip = self.snap(chip);
            self.button(&chip, chip_look);
            self.text(
                text,
                &chip,
                &self.fonts.candidate,
                self.button_text(chip_look),
                Align::Center,
            );
        }
        // まだ送れる側の端を背景の色へ薄れさせ，続きがあることを示す
        let (left, right) = layout.overflows();
        let fade = size::SCROLL_FADE;
        if left {
            self.fade(&Frame::new(strip.x, strip.y, fade, strip.height), true);
        }
        if right {
            self.fade(
                &Frame::new(strip.max_x() - fade, strip.y, fade, strip.height),
                false,
            );
        }
        self.context.restore();
    }

    /// 標準のボタン(背景・1 ドットの枠線・角丸)．Windows と同じ形
    fn button(&self, frame: &Frame, look: Look) {
        let palette = &self.chrome.palette;
        let ground = match look {
            Look::Rest | Look::Disabled => palette.control,
            Look::Hover => palette.control_hover,
            Look::Pressed => palette.control_pressed,
        };
        let frame = self.snap(frame);
        self.fill_rounded(&frame, size::CONTROL_RADIUS, Chrome::color(ground));
        self.outline_rounded(
            &frame,
            size::CONTROL_RADIUS,
            Chrome::color(palette.control_stroke),
        );
    }

    fn button_text(&self, look: Look) -> Color {
        let palette = &self.chrome.palette;
        Chrome::color(match look {
            Look::Disabled => palette.text_disabled,
            Look::Pressed => palette.text_secondary,
            Look::Rest | Look::Hover => palette.text,
        })
    }

    /// 閉じるボタン．ポインタを置くと赤い背景に白いアイコン(Windows と同じ)
    fn close_button(&self, frame: &Frame, look: Look) {
        let frame = self.snap(frame);
        let glyph = match look {
            Look::Hover => {
                self.fill(&frame, self.chrome.close_hover);
                self.chrome.close_text
            }
            Look::Pressed => {
                self.fill(&frame, self.chrome.close_pressed);
                self.chrome.close_text
            }
            Look::Rest | Look::Disabled => Chrome::color(self.chrome.palette.text),
        };
        let icon = self.icon_frame(&frame, size::CAPTION_ICON_SIZE);
        let context = self.context;
        context.new_path();
        for line in CLOSE_ICON {
            self.polyline(&icon, &line);
        }
        self.color(glyph);
        self.round_line(self.hairline());
        context.stroke();
    }

    /// 1 画戻すのアイコン．左を向いた矢じりと，右で下へ折り返して戻る軸
    fn undo_icon(&self, frame: &Frame, color: Color) {
        let icon = self.icon_frame(&self.snap(frame), size::ICON_SIZE);
        let at = |(x, y): (f32, f32)| {
            (
                f64::from(icon.x + icon.width * x),
                f64::from(icon.y + icon.height * y),
            )
        };
        let context = self.context;
        context.new_path();
        self.polyline(&icon, &UNDO_HEAD);
        self.polyline(&icon, &UNDO_SHAFT);
        // 軸の右の端から，時計回りの半円で下へ折り返す
        let (x, y) = at(UNDO_ARC_CENTER);
        context.arc(
            x,
            y,
            f64::from(icon.width * UNDO_ARC_RADIUS),
            -std::f64::consts::FRAC_PI_2,
            std::f64::consts::FRAC_PI_2,
            true,
        );
        let (x, y) = at(UNDO_TAIL);
        context.line_to(x, y);
        self.color(color);
        self.round_line(self.hairline());
        context.stroke();
    }

    /// frame の真ん中に置いた，1 辺 side の正方形(アイコンを描く枠)．線がぼけないよう，デバイスのピクセルの真ん中を通す
    fn icon_frame(&self, frame: &Frame, side: f32) -> Frame {
        let half = self.hairline() / 2.0;
        let snap = |value: f32| (value * self.scale).round() / self.scale + half;
        Frame::new(
            snap(frame.mid_x() - side / 2.0),
            snap(frame.mid_y() - side / 2.0),
            side,
            side,
        )
    }

    /// 枠の 0〜1 の座標で書いた折れ線を，今の形に足す
    fn polyline(&self, frame: &Frame, points: &[(f32, f32)]) {
        let Some((first, rest)) = points.split_first() else {
            return;
        };
        let at = |(x, y): (f32, f32)| {
            (
                f64::from(frame.x + frame.width * x),
                f64::from(frame.y + frame.height * y),
            )
        };
        let (x, y) = at(*first);
        self.context.new_sub_path();
        self.context.move_to(x, y);
        for point in rest {
            let (x, y) = at(*point);
            self.context.line_to(x, y);
        }
    }

    /// frame の中を背景の色へ薄れさせる．leading なら左端が濃い
    fn fade(&self, frame: &Frame, leading: bool) {
        let ground = Chrome::color(self.chrome.palette.background);
        self.rectangle(frame);
        self.context.fill_linear(
            (f64::from(frame.x), f64::from(frame.y)),
            (f64::from(frame.max_x()), f64::from(frame.y)),
            (
                f64::from(ground.red),
                f64::from(ground.green),
                f64::from(ground.blue),
            ),
            if leading { 1.0 } else { 0.0 },
            if leading { 0.0 } else { 1.0 },
        );
    }

    /// 1 ドットの線の太さ(デバイスのピクセルの整数倍)
    fn hairline(&self) -> f32 {
        self.scale.round().max(1.0) / self.scale
    }

    /// 枠線をデバイスのピクセルにそろえた四角
    fn snap(&self, frame: &Frame) -> Frame {
        let snap = |value: f32| (value * self.scale).round() / self.scale;
        let x = snap(frame.x);
        let y = snap(frame.y);
        Frame::new(x, y, snap(frame.max_x()) - x, snap(frame.max_y()) - y)
    }

    /// 細い線の四角(十字の破線の 1 区切り)を，太さを 1 ドットにしてピクセルにそろえる
    fn snap_line(&self, frame: &Frame) -> Frame {
        let line = self.hairline();
        let snapped = self.snap(frame);
        if frame.width <= frame.height {
            Frame::new(snapped.x, snapped.y, line, snapped.height)
        } else {
            Frame::new(snapped.x, snapped.y, snapped.width, line)
        }
    }

    fn color(&self, color: Color) {
        self.context.set_color(
            f64::from(color.red),
            f64::from(color.green),
            f64::from(color.blue),
            f64::from(color.alpha),
        );
    }

    /// 端と角の丸い線
    fn round_line(&self, width: f32) {
        self.context
            .set_line(f64::from(width), Cap::Round, Join::Round, MITER_LIMIT, &[]);
    }

    fn rectangle(&self, frame: &Frame) {
        self.context.new_path();
        self.context.rectangle(
            f64::from(frame.x),
            f64::from(frame.y),
            f64::from(frame.width),
            f64::from(frame.height),
        );
    }

    fn rounded_path(&self, frame: &Frame, radius: f32) {
        self.context.new_path();
        self.context.round_rectangle(
            f64::from(frame.x),
            f64::from(frame.y),
            f64::from(frame.width),
            f64::from(frame.height),
            f64::from(radius),
        );
    }

    /// これから描くものを frame の中だけにする(呼ぶ側が save と restore で囲む)
    fn clip(&self, frame: &Frame) {
        self.rectangle(frame);
        self.context.clip();
    }

    fn fill(&self, frame: &Frame, color: Color) {
        self.color(color);
        self.rectangle(frame);
        self.context.fill();
    }

    fn fill_rounded(&self, frame: &Frame, radius: f32, color: Color) {
        self.color(color);
        self.rounded_path(frame, radius);
        self.context.fill();
    }

    /// 内側に 1 ドットの枠線を描く(線の真ん中を半ドット内側に置き，ピクセルにそろえる)
    fn outline_rounded(&self, frame: &Frame, radius: f32, color: Color) {
        let line = self.hairline();
        let inset = frame.inset(line / 2.0, line / 2.0);
        self.color(color);
        self.round_line(line);
        self.rounded_path(&inset, (radius - line / 2.0).max(0.0));
        self.context.stroke();
    }

    /// 字を frame の中に 1 行で描く．縦は真ん中にそろえ，はみ出した分は描かない
    fn text(&self, text: &str, frame: &Frame, font: &FontDescription, color: Color, align: Align) {
        let Some(layout) = self.fonts.layout(text, font) else {
            return;
        };
        let (width, height) = layout.size();
        let x = match align {
            Align::Leading => frame.x,
            Align::Center => frame.x + (frame.width - width) / 2.0,
        };
        self.context.save();
        self.clip(frame);
        self.color(color);
        layout.draw(
            self.context,
            f64::from(x),
            f64::from(frame.y + (frame.height - height) / 2.0),
        );
        self.context.restore();
    }

    /// 候補の行の案内．frame の幅で折り返し，NOTE_LINES 行まで出す
    fn note(&self, text: &str, frame: &Frame, color: Color) {
        let Some(layout) = self.fonts.layout(text, &self.fonts.caption) else {
            return;
        };
        layout.wrap(frame.width, NOTE_LINES);
        let height = layout.size().1;
        self.context.save();
        self.clip(frame);
        self.color(color);
        layout.draw(
            self.context,
            f64::from(frame.x),
            f64::from(frame.y + (frame.height - height) / 2.0),
        );
        self.context.restore();
    }
}
