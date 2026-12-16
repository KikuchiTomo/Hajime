#![forbid(unsafe_code)]

//! scene の部品を cairo と pango で描く(Windows の app/render.rs と同じ役)．配置と色は scene が決めるので，ここは部品をなぞるだけにする

use crate::fonts::{InstalledFace, Selection};
use crate::geometry::Frame;
use crate::icon;
use crate::scene::{Draw, Figure, Measure, Scene, Segment};
use crate::theme::{Color, Face, Font, FontSpec, ResolvedTheme, Weight};
use linux_ui::cairo::{Cap, Context, Join};
use linux_ui::pango::{FontDescription, Layout, TextContext};
use std::cell::{Cell, OnceCell, RefCell};
use std::collections::HashMap;
use std::path::Path;
use std::rc::Rc;

pub use linux_ui::cairo::Error;
pub type Result<T> = std::result::Result<T, Error>;

/// 角丸のテーマの影をぼかすときに重ねる層の数(1 ドットに 1 層)
const SHADOW_LAYERS_PER_DOT: f32 = 1.0;
/// 作った書体の組を覚えておく数．候補のウィンドウ・予測のウィンドウ・パレットなどが別の書体の組を使っても作り直さないように
const MEASURE_CACHE: usize = 4;
/// 書体の組ごとに覚えておく文字の幅の数．超えたら忘れて測り直す(打った文字が増え続けても覚える量を抑える)
const WIDTH_CACHE: usize = 4096;
/// 書体の組ごとに覚えておく，描くための文字の配置の数．超えたら忘れて作り直す
const LAYOUT_CACHE: usize = 512;
/// 直角の角を尖らせる(角の長さは太さの √2 倍)
const MITER_LIMIT: f64 = 2.0;
/// 太さと幅の標準の値(書体の指定)
const NORMAL_STRETCH: u32 = 5;

/// 配布物に入れた書体のディレクトリ(実行ファイルと同じディレクトリの中)とファイル．
/// Kiwi Maru(SIL OFL 1.1．LICENSES/OFL-1.1-KiwiMaru.txt)．data/fonts/ を tools/fonts/update.sh で取ってくる
const BUNDLED_FONT_DIRECTORY: &str = "fonts";
const BUNDLED_FONT_FILES: &[&str] = &["KiwiMaru-Regular.ttf", "KiwiMaru-Medium.ttf"];

/// 書体の系統ごとの Linux の書体(docs/dev/DESIGN-SYSTEM.md の「書体」)．前から順に，入っている最初のものを使う
/// (無い字は fontconfig が代わりの書体で描く)．日本語の UI の書体と丸みのある書体は，配布物に入れた Kiwi Maru を先に使う．
/// distro に入っていることの多い Noto と，その別名(Source Han)・IPA・VL ゴシックを並べ，最後は fontconfig の総称に任せる
pub(crate) fn families(face: &Face) -> &'static str {
    match face {
        Face::System | Face::Rounded | Face::SystemReadable => {
            "Kiwi Maru, Noto Sans CJK JP, Source Han Sans JP, IPAexGothic, VL PGothic, sans-serif"
        }
        Face::Named(_) | Face::Readable => {
            "Noto Sans CJK JP, Source Han Sans JP, IPAexGothic, VL PGothic, sans-serif"
        }
        Face::Ui => "Noto Sans, Cantarell, DejaVu Sans, Noto Sans CJK JP, sans-serif",
        Face::Mincho => "Noto Serif CJK JP, Source Han Serif JP, IPAexMincho, serif",
        Face::Monospaced => {
            "Noto Sans Mono CJK JP, Source Han Mono, IPAGothic, VL Gothic, monospace"
        }
        Face::Emoji => "Noto Color Emoji, emoji",
        // Linux にはアイコンの書体が無い．字が無ければ，描く側が代わりの文字にする(Measure::has_glyph)
        Face::Icon => "Segoe Fluent Icons, Segoe MDL2 Assets",
        Face::Code => "Noto Sans Mono, DejaVu Sans Mono, Liberation Mono, monospace",
    }
}

fn weight(weight: Weight) -> u32 {
    match weight {
        Weight::Regular => 400,
        Weight::Medium => 500,
        Weight::Semibold => 600,
    }
}

/// 配布物に入れた書体を，このプロセスだけで使えるようにする．書体を使う層を作るときに呼ぶ(手書きのウィンドウの描く層も呼ぶ)
#[cfg_attr(not(feature = "window"), allow(dead_code))]
pub(crate) fn add_bundled_fonts() {
    let Some(directory) = std::env::current_exe().ok().and_then(|path| {
        path.parent()
            .map(|parent| parent.join(BUNDLED_FONT_DIRECTORY))
    }) else {
        return;
    };
    add_fonts_in(&directory);
}

/// directory にある配布物の書体を，このプロセスだけで使えるようにする
fn add_fonts_in(directory: &Path) {
    for file in BUNDLED_FONT_FILES {
        let path = directory.join(file);
        if path.is_file() {
            linux_ui::fontconfig::add_application_font(&path);
        }
    }
}

pub struct Renderer {
    context: Rc<TextContext>,
    /// OS に入っている書体の一覧．カスタムテーマの書体を初めて引くときに読む
    faces: OnceCell<Vec<InstalledFace>>,
    /// 前に作った書体の組と，その元の書体の指定(新しいものが後ろ)．
    /// 打つたびやアニメーションのフレームごとに同じ書体を作り直さないよう，指定が同じなら使い回す
    measures: RefCell<Vec<(Vec<FontSpec>, Rc<TextMeasure>)>>,
}

/// 描くための文字の配置を引く鍵(書体と文字)
type LayoutCache = HashMap<Font, HashMap<String, Rc<Layout>>>;

/// テーマと文字の大きさを決めた書体の組．文字の幅を測り，描くときにも使う
pub struct TextMeasure {
    context: Rc<TextContext>,
    formats: HashMap<Font, FontDescription>,
    /// 並べた文字．同じ書式で同じ文字を並べれば同じ結果になるので，覚えたものを測るのにも描くのにも使う
    layouts: RefCell<LayoutCache>,
    layout_count: Cell<usize>,
    widths: RefCell<HashMap<Font, HashMap<String, f32>>>,
    width_count: Cell<usize>,
    heights: RefCell<HashMap<Font, f32>>,
    glyphs: RefCell<HashMap<(Font, char), bool>>,
}

impl TextMeasure {
    fn layout(&self, text: &str, font: Font) -> Option<Rc<Layout>> {
        if let Some(layout) = self
            .layouts
            .borrow()
            .get(&font)
            .and_then(|layouts| layouts.get(text))
        {
            return Some(layout.clone());
        }
        let layout = Rc::new(self.context.layout(text, self.formats.get(&font)?)?);
        let mut layouts = self.layouts.borrow_mut();
        if self.layout_count.get() >= LAYOUT_CACHE {
            layouts.clear();
            self.layout_count.set(0);
        }
        layouts
            .entry(font)
            .or_default()
            .insert(text.to_string(), layout.clone());
        self.layout_count.set(self.layout_count.get() + 1);
        Some(layout)
    }
}

impl Measure for TextMeasure {
    fn width(&self, text: &str, font: Font) -> f32 {
        if let Some(width) = self
            .widths
            .borrow()
            .get(&font)
            .and_then(|widths| widths.get(text))
        {
            return *width;
        }
        let width = self
            .layout(text, font)
            .map_or(0.0, |layout| layout.size().0);
        let mut widths = self.widths.borrow_mut();
        if self.width_count.get() >= WIDTH_CACHE {
            widths.clear();
            self.width_count.set(0);
        }
        widths
            .entry(font)
            .or_default()
            .insert(text.to_string(), width);
        self.width_count.set(self.width_count.get() + 1);
        width
    }

    fn height(&self, font: Font) -> f32 {
        if let Some(height) = self.heights.borrow().get(&font) {
            return *height;
        }
        let height = self
            .layout("あ", font)
            .map_or(0.0, |layout| layout.size().1);
        self.heights.borrow_mut().insert(font, height);
        height
    }

    fn line(&self, text: &str, font: Font) -> (f32, f32) {
        match self.layout(text, font) {
            Some(layout) => (layout.size().1, layout.baseline()),
            None => {
                let height = self.height(font);
                (height, (height * 0.75).round())
            }
        }
    }

    fn has_glyph(&self, font: Font, glyph: char) -> bool {
        if let Some(has) = self.glyphs.borrow().get(&(font, glyph)) {
            return *has;
        }
        let has = self
            .formats
            .get(&font)
            .is_some_and(|format| self.context.has_glyph(format, glyph));
        self.glyphs.borrow_mut().insert((font, glyph), has);
        has
    }

    fn ink(&self, text: &str, font: Font) -> Option<Frame> {
        let ink = self.layout(text, font)?.ink();
        (ink.width > 0.0 && ink.height > 0.0)
            .then(|| Frame::new(ink.x, ink.y, ink.width, ink.height))
    }
}

impl Renderer {
    #[cfg_attr(not(feature = "window"), allow(dead_code))]
    pub fn new() -> Result<Self> {
        add_bundled_fonts();
        Self::with_installed_fonts()
    }

    /// 配布物の書体を fonts(配布物の fonts のフォルダ)から読む．実行ファイルが候補ウィンドウでないプロセス
    /// (Fcitx 5 のアドオン)では，実行ファイルの隣を探しても配布物の書体は無い
    pub fn with_fonts(fonts: &Path) -> Result<Self> {
        add_fonts_in(fonts);
        Self::with_installed_fonts()
    }

    fn with_installed_fonts() -> Result<Self> {
        Ok(Self {
            context: Rc::new(TextContext::new().ok_or(Error)?),
            faces: OnceCell::new(),
            measures: RefCell::default(),
        })
    }

    /// テーマの書体で，文字を測り描くための書体の組を作る
    pub fn measure(&self, theme: &ResolvedTheme, font_size: f32) -> Result<Rc<TextMeasure>> {
        self.measure_with(theme, font_size, &[])
    }

    /// measure に，大きさを決めて描く文字(パレット)の書体 sized を足す．
    /// 書体の指定がすべて前に作った組と同じなら，その組を返す
    pub fn measure_with(
        &self,
        theme: &ResolvedTheme,
        font_size: f32,
        sized: &[Font],
    ) -> Result<Rc<TextMeasure>> {
        let fonts: Vec<Font> = Font::ALL.iter().chain(sized).copied().collect();
        let specs: Vec<FontSpec> = fonts
            .iter()
            .map(|font| theme.font(*font, font_size))
            .collect();
        let mut measures = self.measures.borrow_mut();
        if let Some(index) = measures.iter().position(|(known, measure)| {
            *known == specs
                && measure.formats.len() == fonts.len()
                && fonts.iter().all(|font| measure.formats.contains_key(font))
        }) {
            let entry = measures.remove(index);
            let measure = entry.1.clone();
            measures.push(entry);
            return Ok(measure);
        }
        let mut formats = HashMap::new();
        for (font, spec) in fonts.iter().zip(&specs) {
            formats.insert(*font, self.format(spec)?);
        }
        let measure = Rc::new(TextMeasure {
            context: self.context.clone(),
            formats,
            layouts: RefCell::default(),
            layout_count: Cell::new(0),
            widths: RefCell::default(),
            width_count: Cell::new(0),
            heights: RefCell::default(),
            glyphs: RefCell::default(),
        });
        if measures.len() >= MEASURE_CACHE {
            measures.remove(0);
        }
        measures.push((specs, measure.clone()));
        Ok(measure)
    }

    fn installed(&self) -> &[InstalledFace] {
        self.faces.get_or_init(super::fonts::installed)
    }

    fn format(&self, spec: &FontSpec) -> Result<FontDescription> {
        let fallback = families(&spec.face);
        // カスタムテーマで選んだ書体は，その書体(PostScript 名かファミリーの名前)の太さ・斜体・幅で作る．入っていなければ日本語の UI の書体にする
        let named = match &spec.face {
            Face::Named(name) => crate::fonts::find(self.installed(), name),
            _ => None,
        };
        let description = match named {
            Some(Selection::Face(face)) => FontDescription::new(
                &format!("{}, {fallback}", face.family),
                spec.size,
                face.weight,
                face.italic,
                face.stretch,
            ),
            Some(Selection::Family(family)) => FontDescription::new(
                &format!("{family}, {fallback}"),
                spec.size,
                weight(spec.weight),
                false,
                NORMAL_STRETCH,
            ),
            None => FontDescription::new(
                fallback,
                spec.size,
                weight(spec.weight),
                false,
                NORMAL_STRETCH,
            ),
        };
        description.ok_or(Error)
    }

    /// context に scene を描く．scale は 1 ドットのデバイスピクセル数，opacity は全体の濃さ(モード表示のフェード)．
    /// 前に描いたものは消してから描く
    pub fn paint(
        &self,
        context: &Context,
        scene: &Scene,
        measure: &TextMeasure,
        scale: f32,
        opacity: f32,
    ) -> Result<()> {
        context.clear();
        self.paint_over(context, scene, measure, scale, opacity)
    }

    /// 前に描いたものを消さずに，その上に scene を opacity の濃さで描く(重ね変わり)
    pub fn paint_over(
        &self,
        context: &Context,
        scene: &Scene,
        measure: &TextMeasure,
        scale: f32,
        opacity: f32,
    ) -> Result<()> {
        context.save();
        context.scale(f64::from(scale), f64::from(scale));
        let painter = Painter {
            context,
            measure,
            scale,
            opacity,
        };
        for draw in &scene.draws {
            painter.draw(draw);
        }
        context.restore();
        Ok(())
    }
}

struct Painter<'a> {
    context: &'a Context,
    measure: &'a TextMeasure,
    scale: f32,
    opacity: f32,
}

impl Painter<'_> {
    fn color(&self, color: Color) {
        self.context.set_color(
            f64::from(color.red),
            f64::from(color.green),
            f64::from(color.blue),
            f64::from(color.alpha * self.opacity),
        );
    }

    fn round_line(&self, width: f32, dot_pitch: Option<f32>) {
        // 長さ 0 の線と丸い端で丸い点にする
        let dash = dot_pitch.map(|pitch| [0.0, f64::from(pitch)]);
        self.context.set_line(
            f64::from(width),
            Cap::Round,
            Join::Round,
            1.0,
            dash.as_ref().map_or(&[], |dash| dash.as_slice()),
        );
    }

    fn flat_line(&self, width: f32) {
        self.context
            .set_line(f64::from(width), Cap::Flat, Join::Miter, MITER_LIMIT, &[]);
    }

    /// figure の線を形に足す．closed なら終わりから始まりへ閉じる
    fn trace(&self, figure: &Figure, closed: bool) {
        let context = self.context;
        context.new_sub_path();
        context.move_to(f64::from(figure.start.x), f64::from(figure.start.y));
        let mut from = figure.start;
        for segment in &figure.segments {
            match *segment {
                Segment::Line(to) => {
                    context.line_to(f64::from(to.x), f64::from(to.y));
                    from = to;
                }
                Segment::Arc {
                    to,
                    radius,
                    clockwise,
                } => {
                    match arc_center(
                        (f64::from(from.x), f64::from(from.y)),
                        (f64::from(to.x), f64::from(to.y)),
                        f64::from(radius),
                        clockwise,
                    ) {
                        Some((x, y, radius, start, end)) => {
                            context.arc(x, y, radius, start, end, clockwise);
                        }
                        None => context.line_to(f64::from(to.x), f64::from(to.y)),
                    }
                    from = to;
                }
            }
        }
        if closed {
            context.close_path();
        }
    }

    fn draw(&self, draw: &Draw) {
        let context = self.context;
        match draw {
            Draw::Rect { frame, color } => {
                // 1 ドットの線をぼかさないよう，長方形の辺をデバイスのピクセルにそろえる
                let snap = |value: f32| f64::from((value * self.scale).round() / self.scale);
                let (left, top) = (snap(frame.x), snap(frame.y));
                self.color(*color);
                context.new_path();
                context.rectangle(
                    left,
                    top,
                    snap(frame.max_x()) - left,
                    snap(frame.max_y()) - top,
                );
                context.fill();
            }
            Draw::RoundRect {
                frame,
                radius,
                fill,
                stroke,
            } => {
                let shape = || {
                    context.new_path();
                    context.round_rectangle(
                        f64::from(frame.x),
                        f64::from(frame.y),
                        f64::from(frame.width),
                        f64::from(frame.height),
                        f64::from(*radius),
                    );
                };
                if let Some(color) = fill {
                    self.color(*color);
                    shape();
                    context.fill();
                }
                if let Some((color, width)) = stroke {
                    self.color(*color);
                    self.round_line(*width, None);
                    shape();
                    context.stroke();
                }
            }
            Draw::Ellipse { frame, color } => {
                self.color(*color);
                context.save();
                context.translate(f64::from(frame.mid_x()), f64::from(frame.mid_y()));
                context.scale(f64::from(frame.width / 2.0), f64::from(frame.height / 2.0));
                context.new_path();
                context.arc(0.0, 0.0, 1.0, 0.0, std::f64::consts::TAU, true);
                context.restore();
                context.fill();
            }
            Draw::Polygon { points, color } => {
                let Some((first, rest)) = points.split_first() else {
                    return;
                };
                self.color(*color);
                context.new_path();
                context.move_to(f64::from(first.x), f64::from(first.y));
                for point in rest {
                    context.line_to(f64::from(point.x), f64::from(point.y));
                }
                context.close_path();
                context.fill();
            }
            Draw::Curve {
                from,
                control1,
                control2,
                to,
                color,
                width,
            } => {
                self.color(*color);
                self.round_line(*width, None);
                context.new_path();
                context.move_to(f64::from(from.x), f64::from(from.y));
                context.curve_to(
                    (f64::from(control1.x), f64::from(control1.y)),
                    (f64::from(control2.x), f64::from(control2.y)),
                    (f64::from(to.x), f64::from(to.y)),
                );
                context.stroke();
            }
            Draw::Path {
                figures,
                color,
                width,
            } => {
                // すべての図形を 1 つの形にまとめて 1 回でなぞり，重なったところを濃くしない
                self.color(*color);
                self.flat_line(*width);
                context.new_path();
                for figure in figures {
                    self.trace(figure, false);
                }
                context.stroke();
            }
            Draw::Shape {
                figure,
                fill,
                stroke,
            } => {
                // 閉じた図形を塗ってから枠線を引く(吹き出しの形)
                if let Some(color) = fill {
                    self.color(*color);
                    context.new_path();
                    self.trace(figure, true);
                    context.fill();
                }
                if let Some((color, width)) = stroke {
                    self.color(*color);
                    self.flat_line(*width);
                    context.new_path();
                    self.trace(figure, true);
                    context.stroke();
                }
            }
            Draw::Line {
                from,
                to,
                color,
                width,
                dot_pitch,
            } => {
                self.color(*color);
                self.round_line(*width, *dot_pitch);
                context.new_path();
                context.move_to(f64::from(from.x), f64::from(from.y));
                context.line_to(f64::from(to.x), f64::from(to.y));
                context.stroke();
            }
            Draw::Icon {
                icon,
                frame,
                color,
                width,
            } => {
                self.color(*color);
                self.round_line(*width, None);
                context.new_path();
                for figure in &icon::figures(*icon, *frame) {
                    let Some((first, rest)) = figure.points.split_first() else {
                        continue;
                    };
                    context.new_sub_path();
                    context.move_to(f64::from(first.x), f64::from(first.y));
                    for point in rest {
                        context.line_to(f64::from(point.x), f64::from(point.y));
                    }
                    if figure.closed {
                        context.close_path();
                    }
                }
                context.stroke();
            }
            Draw::Text {
                frame,
                text,
                font,
                color,
            } => {
                let Some(layout) = self.measure.layout(text, *font) else {
                    return;
                };
                // 枠の左端から書き，縦は枠の中央にそろえる
                let height = layout.size().1;
                self.color(*color);
                layout.draw(
                    context,
                    f64::from(frame.x),
                    f64::from(frame.y + (frame.height - height) / 2.0),
                );
            }
            Draw::Group {
                clip,
                opacity,
                scale,
                draws,
            } => self.group(clip, *opacity, *scale, draws),
            Draw::Shadow {
                frame,
                radius,
                blur,
                color,
            } => {
                // 角丸の形を少しずつ広げて薄く重ね，ぼかした影に見せる
                let layers = (blur * SHADOW_LAYERS_PER_DOT).ceil().max(1.0);
                self.color(color.with_alpha(color.alpha / layers));
                let mut layer = 0.0;
                while layer < layers {
                    let spread = blur * (1.0 - layer / layers);
                    let frame = frame.inset(-spread, -spread);
                    context.new_path();
                    context.round_rectangle(
                        f64::from(frame.x),
                        f64::from(frame.y),
                        f64::from(frame.width),
                        f64::from(frame.height),
                        f64::from(radius + spread),
                    );
                    context.fill();
                    layer += 1.0;
                }
            }
        }
    }

    /// draws を clip の中だけに描く．薄く描くときは濃さを決めた層に描いてから重ねる(色の絵文字も同じ濃さにするため)．
    /// 大きさを変えるときは clip の真ん中を中心に変える
    fn group(&self, clip: &Frame, opacity: f32, scale: f32, draws: &[Draw]) {
        if opacity <= 0.0 {
            return;
        }
        let context = self.context;
        context.save();
        context.new_path();
        context.rectangle(
            f64::from(clip.x),
            f64::from(clip.y),
            f64::from(clip.width),
            f64::from(clip.height),
        );
        context.clip();
        let layered = opacity < 1.0;
        if layered {
            context.push_group();
        }
        if scale != 1.0 {
            let (x, y) = (f64::from(clip.mid_x()), f64::from(clip.mid_y()));
            context.translate(x, y);
            context.scale(f64::from(scale), f64::from(scale));
            context.translate(-x, -y);
        }
        for draw in draws {
            self.draw(draw);
        }
        if layered {
            context.pop_group(f64::from(opacity));
        }
        context.restore();
    }
}

/// from から to への，半径 radius の円弧(半円より小さい方)の中心と半径と，始まりと終わりの角度．
/// clockwise は y が下へ増える画面で見た向き．2 点が同じなら None．半径が 2 点の隔たりの半分に足りなければ，半分まで広げる
fn arc_center(
    from: (f64, f64),
    to: (f64, f64),
    radius: f64,
    clockwise: bool,
) -> Option<(f64, f64, f64, f64, f64)> {
    let (dx, dy) = (to.0 - from.0, to.1 - from.1);
    let chord = dx.hypot(dy);
    if chord <= f64::EPSILON {
        return None;
    }
    let radius = radius.max(chord / 2.0);
    let height = (radius * radius - chord * chord / 4.0).max(0.0).sqrt();
    // 時計回りに進むとき，中心は進む向きの右手(y が下へ増える画面では (-dy, dx) の向き)にある
    let sign = if clockwise { 1.0 } else { -1.0 };
    let x = (from.0 + to.0) / 2.0 + sign * height * -dy / chord;
    let y = (from.1 + to.1) / 2.0 + sign * height * dx / chord;
    Some((
        x,
        y,
        radius,
        (from.1 - y).atan2(from.0 - x),
        (to.1 - y).atan2(to.0 - x),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn 円弧の中心は_時計回りなら進む向きの右手にある() {
        // (0, 0) から (10, 10) へ，右上の角を時計回りに曲がる(右へ進んでから下へ)．中心は (0, 10)
        let (x, y, radius, start, end) = arc_center((0.0, 0.0), (10.0, 10.0), 10.0, true).unwrap();
        assert!((x - 0.0).abs() < 1e-9 && (y - 10.0).abs() < 1e-9);
        assert!((radius - 10.0).abs() < 1e-9);
        assert!((start + std::f64::consts::FRAC_PI_2).abs() < 1e-9);
        assert!(end.abs() < 1e-9);
        // 反時計回りなら反対の側
        let (x, y, ..) = arc_center((0.0, 0.0), (10.0, 10.0), 10.0, false).unwrap();
        assert!((x - 10.0).abs() < 1e-9 && y.abs() < 1e-9);
    }

    #[test]
    fn 半径が足りない円弧は半円にし_同じ点なら描かない() {
        let (x, y, radius, ..) = arc_center((0.0, 0.0), (10.0, 0.0), 1.0, true).unwrap();
        assert!((x - 5.0).abs() < 1e-9 && y.abs() < 1e-9 && (radius - 5.0).abs() < 1e-9);
        assert!(arc_center((3.0, 3.0), (3.0, 3.0), 4.0, true).is_none());
    }
}
