#![forbid(unsafe_code)]

//! cairo と pango で描く(Windows は ffi/d2d.rs の Direct2D と DirectWrite)．座標は 96dpi の 1 ピクセルを 1 とし，
//! 描き先にはウィンドウの DPI の倍率を掛ける．ウィンドウには，描き終えた画像を渡す(GTK が描き直しを求めたら，ウィンドウがその画像を出す)．
//! 書体は英数字に Noto Sans，日本語に Noto Sans CJK JP を使う(無ければ fontconfig が代わりの書体を選ぶ)．
//! 画像の書体(Segoe Fluent Icons)は Linux に無いので，同じ番号の字を線画で描く(icons.rs)

use super::icons::{self, Shape};
use super::os::HWND;
use super::win32;
use crate::app::paint::{
    Affine, Align, Arc, Canvas, Measure, Outline, Picture, Segment, Sprite, SpriteSheet,
    TextLayout, TextStyle,
};
use crate::app::theme::Color;
use crate::layout::Rect;
use linux_ui::cairo::{Cap, Context, ImageSurface, Join, Part};
use linux_ui::pango::{Alignment, FontDescription, Layout, TextContext};
use std::cell::RefCell;
use std::collections::HashMap;
use std::ops::Range;
use std::rc::Rc;
use tokens::size::part;
use tokens::size::settings_windows as size;

/// 4 分の 1 回りの角度(度)．上が 0 の角度を，右が 0 の cairo の角度に直すのに使う
const QUARTER_TURN: f32 = 90.0;

pub use linux_ui::cairo::Error;
pub type Result<T> = std::result::Result<T, Error>;

/// 画面の文字の書体．前から順に，入っている最初のものを使う(無い字は fontconfig が代わりの書体で描く)．
/// 英数字は Noto Sans か Cantarell(GNOME の既定)，日本語は Noto Sans CJK JP と，その別名・IPA・VL ゴシック
pub(super) const UI_FAMILY: &str =
    "Noto Sans, Cantarell, Noto Sans CJK JP, Source Han Sans JP, IPAexGothic, VL PGothic, sans-serif";
/// 明朝の書体(和紙のテーマの候補ウィンドウ)
const SERIF_FAMILY: &str = "Noto Serif CJK JP, Source Han Serif JP, IPAexMincho, VL PGothic, serif";
/// 等幅の書体(日本語は等幅の日本語の書体で出る)
const MONO_FAMILY: &str =
    "Noto Sans Mono, DejaVu Sans Mono, Liberation Mono, Noto Sans Mono CJK JP, IPAGothic, monospace";
const BASE_DPI: f32 = 96.0;
/// 組んだ文字を覚える数の上限
const LAYOUT_CACHE_LIMIT: usize = 4096;
/// これより広い幅は「幅を決めない」とみなす(測るときに渡される f32::MAX)
const UNBOUNDED: f32 = 1.0e6;
const WEIGHT_NORMAL: u32 = 400;
const WEIGHT_SEMI_BOLD: u32 = 600;
/// 幅の標準の値(書体の指定)
const NORMAL_STRETCH: u32 = 5;
/// アプリのアイコン(Windows の実行ファイルのリソースと同じ ICO．中の画像は PNG)
const APP_ICON: &[u8] = include_bytes!("../../../../../resources/hajime.ico");
const ICO_HEADER: usize = 6;
const ICO_ENTRY: usize = 16;
/// ICO の 1 辺が 0 と書いてあるときの大きさ
const ICO_LARGE: u32 = 256;

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct LayoutKey {
    text: String,
    style: TextStyle,
    layout: TextLayout,
    width: u32,
    height: u32,
}

/// 文字の種類ごとの書体の並び・大きさ・太さ(ffi/d2d.rs の create_format と同じ割り当て)
fn font(style: TextStyle) -> (&'static str, f32, u32) {
    match style {
        TextStyle::Title => (UI_FAMILY, size::TITLE_FONT_SIZE, WEIGHT_SEMI_BOLD),
        TextStyle::Heading => (UI_FAMILY, size::HEADING_FONT_SIZE, WEIGHT_SEMI_BOLD),
        TextStyle::Section => (UI_FAMILY, size::SECTION_FONT_SIZE, WEIGHT_SEMI_BOLD),
        TextStyle::Body => (UI_FAMILY, size::BODY_FONT_SIZE, WEIGHT_NORMAL),
        TextStyle::Caption => (UI_FAMILY, size::CAPTION_FONT_SIZE, WEIGHT_NORMAL),
        TextStyle::NavHeader => (UI_FAMILY, size::NAV_HEADER_FONT_SIZE, WEIGHT_SEMI_BOLD),
        TextStyle::Icon => (UI_FAMILY, size::ICON_FONT_SIZE, WEIGHT_NORMAL),
        TextStyle::IconSmall => (UI_FAMILY, size::CHEVRON_SIZE, WEIGHT_NORMAL),
        TextStyle::Demo => (
            UI_FAMILY,
            tokens::size::onboarding::FIELD_FONT_SIZE,
            WEIGHT_NORMAL,
        ),
        TextStyle::Mono => (MONO_FAMILY, size::CAPTION_FONT_SIZE, WEIGHT_NORMAL),
        TextStyle::Code => (MONO_FAMILY, size::BODY_FONT_SIZE, WEIGHT_NORMAL),
        TextStyle::Subtitle => (UI_FAMILY, size::ABOUT_TITLE_FONT_SIZE, WEIGHT_SEMI_BOLD),
        TextStyle::Window {
            size,
            weight,
            serif,
        } => (
            if serif { SERIF_FAMILY } else { UI_FAMILY },
            f32::from(size) / 10.0,
            u32::from(weight),
        ),
        TextStyle::Swatch => (UI_FAMILY, size::THEME_SWATCH_FONT_SIZE, WEIGHT_SEMI_BOLD),
    }
}

/// 画像の書体の字だけでできた文字か(線画で描く)
fn is_icon(text: &str) -> bool {
    !text.is_empty() && text.chars().all(icons::is_glyph)
}

/// 描く道具と書体．ウィンドウと開いた一覧で共有する
pub struct Graphics {
    context: TextContext,
    formats: RefCell<HashMap<TextStyle, Rc<FontDescription>>>,
    /// 組んだ文字(同じ文字を同じ大きさで描くあいだは組み直さない)
    layouts: RefCell<HashMap<LayoutKey, Rc<Layout>>>,
    /// 何度も描く絵(SpriteSheet の id と)．Cairo の画像は描き先によらないので，ここで覚える
    sheets: SheetCache,
}

impl Graphics {
    pub fn new() -> Result<Self> {
        Ok(Self {
            context: TextContext::new().ok_or(Error)?,
            formats: RefCell::new(HashMap::new()),
            layouts: RefCell::new(HashMap::new()),
            sheets: RefCell::new(Vec::new()),
        })
    }

    fn format(&self, style: TextStyle) -> Option<Rc<FontDescription>> {
        if let Some(format) = self.formats.borrow().get(&style) {
            return Some(Rc::clone(format));
        }
        let (family, size, weight) = font(style);
        let format = Rc::new(FontDescription::new(
            family,
            size,
            weight,
            false,
            NORMAL_STRETCH,
        )?);
        self.formats.borrow_mut().insert(style, Rc::clone(&format));
        Some(format)
    }

    /// 組んだ文字．覚えておき，次に同じ文字を同じ大きさで描くときに使う
    fn layout(
        &self,
        text: &str,
        style: TextStyle,
        layout: TextLayout,
        width: f32,
        height: f32,
    ) -> Option<Rc<Layout>> {
        let key = LayoutKey {
            text: text.to_string(),
            style,
            layout,
            width: width.to_bits(),
            height: height.to_bits(),
        };
        if let Some(found) = self.layouts.borrow().get(&key) {
            return Some(Rc::clone(found));
        }
        let format = self.format(style)?;
        let created = self.context.layout(text, &format)?;
        let bounded = width < UNBOUNDED;
        if layout.wrap {
            if bounded {
                created.wrap(width.max(0.0), 0);
            } else {
                created.break_paragraphs();
            }
        } else {
            created.break_paragraphs();
            if bounded {
                // はみ出したら「…」にする
                created.truncate(width.max(0.0));
            }
        }
        if bounded {
            created.align(
                width.max(0.0),
                match layout.align {
                    Align::Leading => Alignment::Leading,
                    Align::Center => Alignment::Center,
                    Align::Trailing => Alignment::Trailing,
                },
            );
        }
        let created = Rc::new(created);
        let mut layouts = self.layouts.borrow_mut();
        // 覚える数に上限を設ける(大きさを変え続けても増え続けない)
        if layouts.len() >= LAYOUT_CACHE_LIMIT {
            layouts.clear();
        }
        layouts.insert(key, Rc::clone(&created));
        Some(created)
    }
}

impl Measure for Graphics {
    fn width(&self, text: &str, style: TextStyle) -> f32 {
        if is_icon(text) {
            return font(style).1 * text.chars().count() as f32;
        }
        self.layout(text, style, TextLayout::LINE, f32::MAX, f32::MAX)
            .map_or(0.0, |layout| layout.size().0)
    }

    fn wrapped_height(&self, text: &str, style: TextStyle, width: f32) -> f32 {
        self.layout(text, style, TextLayout::WRAP, width.max(1.0), f32::MAX)
            .map_or(0.0, |layout| layout.size().1)
    }

    fn baseline(&self, text: &str, style: TextStyle) -> f32 {
        self.layout(text, style, TextLayout::WRAP, f32::MAX, f32::MAX)
            .map_or(0.0, |layout| layout.baseline())
    }
}

/// 1 つのウィンドウの描き先．描くたびにウィンドウの大きさの画像を作り，描き終えたらウィンドウに渡す
pub struct Surface {
    window: HWND,
    /// 見本の画像(generation と)．画像の置き場所(Canvas::preview_at の slot)ごと
    preview: Vec<Option<(u64, Rc<ImageSurface>)>>,
}

/// 何度も描く絵を，描き先の画像にして覚えておく(多くても SHEET_LIMIT 枚)
type SheetCache = RefCell<Vec<Sheet>>;
const SHEET_LIMIT: usize = 4;

/// ぼかした字を粗く描く層(描き先のピクセルの何倍の大きさか，と，粗く描いてよいぼけの大きさ(描き先のピクセル))．
/// ぼけ(標準偏差)が層の 1 ピクセルの 3 倍以上なら，引き伸ばしたずれは目に見えない(画素の平均で 1/255 未満)
const SOFT_LAYERS: [(f64, f64); 2] = [(2.0, 6.0), (4.0, 12.0)];

/// sheets の中の，sheet の描き先の画像．初めての絵なら作って覚える
fn known_sheet<'a>(sheets: &'a mut Vec<Sheet>, sheet: &SpriteSheet) -> Option<&'a mut Sheet> {
    let index = match sheets.iter().position(|known| known.id == sheet.id()) {
        Some(index) => index,
        None => {
            let picture = sheet.picture();
            // 使うのは濃さだけなので，1 画素 1 バイトの画像にする(塗るときに読む量が 4 分の 1 になる)
            let surface = ImageSurface::alpha_from_pixels(
                picture.width as u32,
                picture.height as u32,
                &picture.pixels,
            )
            .ok()?;
            if sheets.len() >= SHEET_LIMIT {
                sheets.remove(0);
            }
            sheets.push(Sheet {
                id: sheet.id(),
                surface,
                parts: HashMap::new(),
            });
            sheets.len() - 1
        }
    };
    sheets.get_mut(index)
}

/// sprites を，描く層(SOFT_LAYERS の倍率．1 ならそのまま描く)ごとに，描く順に分ける．device は描き先のピクセルへの移し方．
/// 後ろ(手前に来る字)ほど大きくぼける．後ろから続けて十分にぼけている所だけを粗い層に分けるので，重ねる順は変わらない
fn soft_layers(device: [f64; 6], sprites: &[Sprite]) -> Vec<(f64, Range<usize>)> {
    let soft = |sprite: &Sprite| {
        let place = sprite.place;
        let length = |x: f32, y: f32| {
            let (x, y) = (f64::from(x), f64::from(y));
            (device[0] * x + device[2] * y).hypot(device[1] * x + device[3] * y)
        };
        f64::from(sprite.softness)
            * (length(place.a, place.b) / f64::from(sprite.from[2]))
                .min(length(place.c, place.d) / f64::from(sprite.from[3]))
    };
    let mut layers = Vec::new();
    let mut end = sprites.len();
    for (scale, least) in SOFT_LAYERS.iter().rev() {
        let blurred = sprites[..end]
            .iter()
            .rev()
            .take_while(|sprite| soft(sprite) >= *least)
            .count();
        layers.push((*scale, end - blurred..end));
        end -= blurred;
    }
    layers.push((1.0, 0..end));
    layers.retain(|(_, range)| !range.is_empty());
    layers.reverse();
    layers
}

/// sprites を context に順に塗る．塗りは parts に覚える
fn paint_sprites(
    context: &Context,
    surface: &ImageSurface,
    parts: &mut HashMap<[u32; 4], Part>,
    sprites: &[Sprite],
    (dx, dy): (f32, f32),
    opacity: f32,
) {
    for sprite in sprites {
        let key = sprite.from.map(f32::to_bits);
        let part = match parts.entry(key) {
            std::collections::hash_map::Entry::Occupied(found) => found.into_mut(),
            std::collections::hash_map::Entry::Vacant(slot) => {
                let Ok(part) = surface.part(sprite.from.map(f64::from)) else {
                    continue;
                };
                slot.insert(part)
            }
        };
        let color = sprite.color;
        context.set_color(
            f64::from(color.red),
            f64::from(color.green),
            f64::from(color.blue),
            f64::from(color.alpha * opacity),
        );
        let place = sprite.place;
        context.mask_part(
            part,
            [
                place.a,
                place.b,
                place.c,
                place.d,
                place.dx + dx,
                place.dy + dy,
            ]
            .map(f64::from),
        );
    }
}

/// sprites を描く所を，描き先のピクセルで囲む四角(左・上・右・下)．clip(描ける所)の外は除く．何も見えなければ None
fn sprite_box(
    device: [f64; 6],
    sprites: &[Sprite],
    (dx, dy): (f32, f32),
    clip: [f64; 4],
) -> Option<[f64; 4]> {
    let mut area = [f64::MAX, f64::MAX, f64::MIN, f64::MIN];
    for sprite in sprites {
        for (u, v) in [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)] {
            let (x, y) = sprite.place.apply(u, v);
            let (x, y) = (f64::from(x + dx), f64::from(y + dy));
            let (x, y) = (
                device[0] * x + device[2] * y + device[4],
                device[1] * x + device[3] * y + device[5],
            );
            area = [
                area[0].min(x),
                area[1].min(y),
                area[2].max(x),
                area[3].max(y),
            ];
        }
    }
    let area = [
        area[0].max(clip[0]).floor(),
        area[1].max(clip[1]).floor(),
        area[2].min(clip[2]).ceil(),
        area[3].min(clip[3]).ceil(),
    ];
    (area[0] < area[2] && area[1] < area[3]).then_some(area)
}

/// 何度も描く絵と，そこから切り出した塗り(切り出す所の左・上・幅・高さごと)
struct Sheet {
    id: u64,
    surface: ImageSurface,
    parts: HashMap<[u32; 4], Part>,
}

/// 外観の見本の画像(ウィンドウの DPI のピクセル．アルファを掛けた BGRA．不透明な画像はアルファを 255 にする)．
/// generation が変わったら描き先の画像を作り直す
pub struct PreviewPixels {
    pub generation: u64,
    pub width: u32,
    pub height: u32,
    pub pixels: Vec<u8>,
}

fn image(pixels: &PreviewPixels) -> Option<Rc<ImageSurface>> {
    ImageSurface::from_pixels(pixels.width, pixels.height, &pixels.pixels)
        .ok()
        .map(Rc::new)
}

impl Surface {
    pub fn new(window: HWND) -> Self {
        Self {
            window,
            preview: Vec::new(),
        }
    }

    /// 描く．draw に Canvas を渡し，描き終えたらウィンドウに出す
    pub fn draw(
        &mut self,
        graphics: &Graphics,
        size: (i32, i32),
        dpi: u32,
        clear: Color,
        preview: Option<&PreviewPixels>,
        draw: impl FnOnce(&mut dyn Canvas),
    ) -> Result<()> {
        self.draw_layers(graphics, size, dpi, clear, &[preview], draw)
    }

    /// 描く．画像を置き場所(slot)ごとに渡す(初期設定の実演は，ページを替えるあいだ前のページの画像も重ねる)
    pub fn draw_layers(
        &mut self,
        graphics: &Graphics,
        size: (i32, i32),
        dpi: u32,
        clear: Color,
        previews: &[Option<&PreviewPixels>],
        draw: impl FnOnce(&mut dyn Canvas),
    ) -> Result<()> {
        let width = u32::try_from(size.0).unwrap_or(0).max(1);
        let height = u32::try_from(size.1).unwrap_or(0).max(1);
        let previews: Vec<Option<Rc<ImageSurface>>> = previews
            .iter()
            .enumerate()
            .map(|(slot, pixels)| self.preview_image(slot, *pixels))
            .collect();
        let picture = ImageSurface::new(width, height)?;
        {
            let context = picture.context()?;
            let scale = dpi as f32 / BASE_DPI;
            paint(graphics, &context, scale, clear, previews, draw);
        }
        win32::present(self.window, picture);
        Ok(())
    }

    fn preview_image(
        &mut self,
        slot: usize,
        pixels: Option<&PreviewPixels>,
    ) -> Option<Rc<ImageSurface>> {
        if self.preview.len() <= slot {
            self.preview.resize(slot + 1, None);
        }
        let pixels = pixels?;
        if let Some((generation, image)) = &self.preview[slot] {
            if *generation == pixels.generation {
                return Some(Rc::clone(image));
            }
        }
        let image = image(pixels)?;
        self.preview[slot] = Some((pixels.generation, Rc::clone(&image)));
        Some(image)
    }
}

/// context を clear で塗り，scale 倍にして draw に描かせる
fn paint(
    graphics: &Graphics,
    context: &Context,
    scale: f32,
    clear: Color,
    previews: Vec<Option<Rc<ImageSurface>>>,
    draw: impl FnOnce(&mut dyn Canvas),
) {
    context.clear();
    context.save();
    context.scale(f64::from(scale), f64::from(scale));
    let mut canvas = CairoCanvas {
        graphics,
        context,
        dx: 0.0,
        dy: 0.0,
        opacity: 1.0,
        pixel: 1.0 / scale,
        clips: 0,
        scales: Vec::new(),
        previews,
    };
    // 描き先の端まで塗る(描き先の大きさはピクセルに切り上げてある)
    canvas.source(clear);
    context.new_path();
    context.rectangle(0.0, 0.0, f64::from(UNBOUNDED), f64::from(UNBOUNDED));
    context.fill();
    draw(&mut canvas);
    // 対にし忘れた切り抜きを戻す
    for _ in 0..canvas.clips {
        context.restore();
    }
    context.restore();
}

struct CairoCanvas<'a> {
    graphics: &'a Graphics,
    context: &'a Context,
    dx: f32,
    dy: f32,
    opacity: f32,
    /// デバイスの 1 ピクセルの大きさ(96dpi のピクセルで)
    pixel: f32,
    /// 重ねている切り抜きの数
    clips: usize,
    /// 重ねている拡大の，掛ける前の pixel
    scales: Vec<f32>,
    previews: Vec<Option<Rc<ImageSurface>>>,
}

impl CairoCanvas<'_> {
    fn source(&self, color: Color) {
        self.context.set_color(
            f64::from(color.red),
            f64::from(color.green),
            f64::from(color.blue),
            f64::from(color.alpha * self.opacity),
        );
    }

    fn snap(&self, value: f32) -> f32 {
        (value / self.pixel).round() * self.pixel
    }

    fn round_path(&self, left: f32, top: f32, right: f32, bottom: f32, radius: f32) {
        self.context.new_path();
        self.context.round_rectangle(
            f64::from(left),
            f64::from(top),
            f64::from((right - left).max(0.0)),
            f64::from((bottom - top).max(0.0)),
            f64::from(radius.max(0.0)),
        );
    }

    /// 画像の書体の字を，rect の中の layout の位置に線画で描く
    fn icons(&self, rect: Rect, text: &str, style: TextStyle, color: Color, layout: TextLayout) {
        let side = font(style).1;
        let count = text.chars().count() as f32;
        let left = rect.x
            + match layout.align {
                Align::Leading => 0.0,
                Align::Center => (rect.width - side * count) / 2.0,
                Align::Trailing => rect.width - side * count,
            };
        let top = if layout.center {
            rect.y + (rect.height - side) / 2.0
        } else {
            rect.y
        };
        self.source(color);
        // 線の太さは 16 ドットの画像で 1 ドット(Segoe Fluent Icons の線と同じ)．小さい画像でも 1 ドットより細くしない
        let unit = side / icons::GRID;
        let width = (part::STROKE * side / size::ICON_FONT_SIZE).max(part::STROKE);
        self.context
            .set_line(f64::from(width), Cap::Round, Join::Round, 1.0, &[]);
        for (index, glyph) in text.chars().enumerate() {
            let x = left + self.dx + side * index as f32;
            let y = top + self.dy;
            let point = |(px, py): (f32, f32)| (f64::from(x + px * unit), f64::from(y + py * unit));
            for shape in icons::shapes(glyph) {
                self.context.new_path();
                match *shape {
                    Shape::Line(points) | Shape::Closed(points) => {
                        let Some((first, rest)) = points.split_first() else {
                            continue;
                        };
                        let (start_x, start_y) = point(*first);
                        self.context.move_to(start_x, start_y);
                        for next in rest {
                            let (next_x, next_y) = point(*next);
                            self.context.line_to(next_x, next_y);
                        }
                        if matches!(shape, Shape::Closed(_)) {
                            self.context.close_path();
                        }
                        self.context.stroke();
                    }
                    Shape::Circle(cx, cy, radius) => {
                        let (center_x, center_y) = point((cx, cy));
                        self.context.arc(
                            center_x,
                            center_y,
                            f64::from(radius * unit),
                            0.0,
                            std::f64::consts::TAU,
                            true,
                        );
                        self.context.stroke();
                    }
                    Shape::Dot(cx, cy, radius) => {
                        let (center_x, center_y) = point((cx, cy));
                        self.context.arc(
                            center_x,
                            center_y,
                            f64::from(radius * unit),
                            0.0,
                            std::f64::consts::TAU,
                            true,
                        );
                        self.context.fill();
                    }
                    Shape::Arc(cx, cy, radius, from, to) => {
                        let (center_x, center_y) = point((cx, cy));
                        self.context.arc(
                            center_x,
                            center_y,
                            f64::from(radius * unit),
                            f64::from(from.to_radians()),
                            f64::from(to.to_radians()),
                            true,
                        );
                        self.context.stroke();
                    }
                }
            }
        }
    }

    /// image を (x, y) を左上にして等倍(デバイスのピクセルどおり)で描く
    fn image_at(&self, image: &ImageSurface, x: f32, y: f32) {
        self.context.save();
        self.context.translate(
            f64::from(self.snap(x) + self.dx),
            f64::from(self.snap(y) + self.dy),
        );
        self.context
            .scale(f64::from(self.pixel), f64::from(self.pixel));
        self.context
            .draw_surface(image, 0.0, 0.0, f64::from(self.opacity));
        self.context.restore();
    }
}

impl Measure for CairoCanvas<'_> {
    fn width(&self, text: &str, style: TextStyle) -> f32 {
        self.graphics.width(text, style)
    }

    fn wrapped_height(&self, text: &str, style: TextStyle, width: f32) -> f32 {
        self.graphics.wrapped_height(text, style, width)
    }

    fn baseline(&self, text: &str, style: TextStyle) -> f32 {
        self.graphics.baseline(text, style)
    }
}

impl CairoCanvas<'_> {
    fn polyline(&self, points: &[(f32, f32)], closed: bool) -> bool {
        let Some((first, rest)) = points.split_first() else {
            return false;
        };
        let place =
            |point: &(f32, f32)| (f64::from(point.0 + self.dx), f64::from(point.1 + self.dy));
        self.context.new_path();
        let (x, y) = place(first);
        self.context.move_to(x, y);
        for point in rest {
            let (x, y) = place(point);
            self.context.line_to(x, y);
        }
        if closed {
            self.context.close_path();
        }
        !rest.is_empty()
    }

    /// 輪郭を place で移して，今の形にする
    fn trace(&self, outline: &Outline, place: Affine) {
        self.context.new_path();
        let point = |x: f32, y: f32| {
            let (x, y) = place.apply(x, y);
            (f64::from(x + self.dx), f64::from(y + self.dy))
        };
        let mut from = (0.0, 0.0);
        for segment in outline.segments() {
            match *segment {
                Segment::Move(x, y) => {
                    from = point(x, y);
                    self.context.move_to(from.0, from.1);
                }
                Segment::Line(x, y) => {
                    from = point(x, y);
                    self.context.line_to(from.0, from.1);
                }
                Segment::Curve(cx, cy, x, y) => {
                    // cairo は 3 次の曲線だけなので，2 次の曲線を同じ形の 3 次の曲線にする
                    let (control, to) = (point(cx, cy), point(x, y));
                    let toward = |end: (f64, f64)| {
                        (
                            end.0 + (control.0 - end.0) * 2.0 / 3.0,
                            end.1 + (control.1 - end.1) * 2.0 / 3.0,
                        )
                    };
                    self.context.curve_to(toward(from), toward(to), to);
                    from = to;
                }
                Segment::Close => self.context.close_path(),
            }
        }
    }
}

impl Canvas for CairoCanvas<'_> {
    fn draw_sprites(&mut self, sheet: &SpriteSheet, sprites: &[Sprite]) {
        if sprites.is_empty() {
            return;
        }
        let mut sheets = self.graphics.sheets.borrow_mut();
        let Some(Sheet { surface, parts, .. }) = known_sheet(&mut sheets, sheet) else {
            return;
        };
        let (device, offset) = (self.context.matrix(), (self.dx, self.dy));
        for (scale, range) in soft_layers(device, sprites) {
            let group = &sprites[range];
            if scale <= 1.0 {
                paint_sprites(self.context, surface, parts, group, offset, self.opacity);
                continue;
            }
            // 粗い層に描いてから，引き伸ばす
            let Some([left, top, right, bottom]) =
                sprite_box(device, group, offset, self.context.clip_box())
            else {
                continue;
            };
            let (width, height) = (
                ((right - left) / scale).ceil() as u32 + 1,
                ((bottom - top) / scale).ceil() as u32 + 1,
            );
            let Ok(layer) = ImageSurface::new(width, height) else {
                continue;
            };
            let Ok(context) = layer.context() else {
                continue;
            };
            context.set_matrix([
                device[0] / scale,
                device[1] / scale,
                device[2] / scale,
                device[3] / scale,
                (device[4] - left) / scale,
                (device[5] - top) / scale,
            ]);
            paint_sprites(&context, surface, parts, group, offset, self.opacity);
            drop(context);
            self.context.paint_enlarged(&layer, left, top, scale);
        }
    }

    fn fill_outline_picture(
        &mut self,
        outline: &Outline,
        place: Affine,
        picture: &Picture,
        area: Rect,
    ) {
        let Ok(surface) =
            ImageSurface::from_pixels(picture.width as u32, picture.height as u32, &picture.pixels)
        else {
            return;
        };
        self.trace(outline, place);
        self.context.fill_surface(
            &surface,
            f64::from(area.x + self.dx),
            f64::from(area.y + self.dy),
            f64::from(area.width),
            f64::from(area.height),
            f64::from(self.opacity),
        );
    }

    fn fill_outline(&mut self, outline: &Outline, place: Affine, color: Color) {
        if color.alpha * self.opacity <= 0.0 || outline.segments().is_empty() {
            return;
        }
        self.source(color);
        self.trace(outline, place);
        self.context.fill();
    }

    fn stroke_line(&mut self, points: &[(f32, f32)], width: f32, color: Color) {
        if color.alpha * self.opacity > 0.0 && self.polyline(points, false) {
            self.source(color);
            self.context
                .set_line(f64::from(width), Cap::Flat, Join::Miter, 4.0, &[]);
            self.context.stroke();
        }
    }

    fn fill_picture(&mut self, picture: &Picture, area: Rect, shape: Option<&[(f32, f32)]>) {
        let Ok(surface) =
            ImageSurface::from_pixels(picture.width as u32, picture.height as u32, &picture.pixels)
        else {
            return;
        };
        let (x, y) = (f64::from(area.x + self.dx), f64::from(area.y + self.dy));
        let (width, height) = (f64::from(area.width), f64::from(area.height));
        match shape {
            Some(points) => {
                if self.polyline(points, true) {
                    let alpha = f64::from(self.opacity);
                    self.context
                        .fill_surface(&surface, x, y, width, height, alpha);
                }
            }
            None => {
                self.context
                    .draw_stretched(&surface, x, y, width, height, f64::from(self.opacity))
            }
        }
    }

    fn fill_rect(&mut self, rect: Rect, color: Color) {
        if color.alpha <= 0.0 {
            return;
        }
        self.source(color);
        self.context.new_path();
        self.context.rectangle(
            f64::from(rect.x + self.dx),
            f64::from(rect.y + self.dy),
            f64::from(rect.width),
            f64::from(rect.height),
        );
        self.context.fill();
    }

    fn fill_round(&mut self, rect: Rect, radius: f32, color: Color) {
        if color.alpha <= 0.0 || rect.width <= 0.0 || rect.height <= 0.0 {
            return;
        }
        self.source(color);
        self.round_path(
            rect.x + self.dx,
            rect.y + self.dy,
            rect.max_x() + self.dx,
            rect.max_y() + self.dy,
            radius,
        );
        self.context.fill();
    }

    fn stroke_round(&mut self, rect: Rect, radius: f32, width: f32, color: Color) {
        if color.alpha <= 0.0 || rect.width <= 0.0 || rect.height <= 0.0 {
            return;
        }
        self.source(color);
        // 線の幅の半分だけ内側に寄せ，デバイスのピクセルにそろえる(1 ピクセルの線をぼかさない)
        let inset = width / 2.0;
        self.round_path(
            self.snap(rect.x + self.dx) + inset,
            self.snap(rect.y + self.dy) + inset,
            self.snap(rect.max_x() + self.dx) - inset,
            self.snap(rect.max_y() + self.dy) - inset,
            radius - inset,
        );
        self.context
            .set_line(f64::from(width), Cap::Flat, Join::Round, 1.0, &[]);
        self.context.stroke();
    }

    fn text(&mut self, rect: Rect, text: &str, style: TextStyle, color: Color, layout: TextLayout) {
        if text.is_empty() || color.alpha <= 0.0 {
            return;
        }
        if is_icon(text) {
            self.icons(rect, text, style, color, layout);
            return;
        }
        let Some(text_layout) = self
            .graphics
            .layout(text, style, layout, rect.width, rect.height)
        else {
            return;
        };
        let (_, height) = text_layout.size();
        let top = if layout.center {
            rect.y + (rect.height - height) / 2.0
        } else {
            rect.y
        };
        self.context.save();
        // 枠の左右の外には描かない．上下は，行の高さが枠より少し高い書体でも字の上下が欠けないよう，行の高さの分だけ広げる
        self.context.new_path();
        self.context.rectangle(
            f64::from(rect.x + self.dx),
            f64::from(rect.y.min(top) + self.dy),
            f64::from(rect.width.max(0.0)),
            f64::from(rect.height.max(height)),
        );
        self.context.clip();
        self.source(color);
        text_layout.draw(
            self.context,
            f64::from(rect.x + self.dx),
            f64::from(top + self.dy),
        );
        self.context.restore();
    }

    fn arc(&mut self, arc: Arc, color: Color) {
        let Arc {
            x,
            y,
            radius,
            start,
            sweep,
            width,
        } = arc;
        // 角度は上が 0 の時計回り．cairo は右が 0 の時計回りなので，4 分の 1 回り戻す
        let from = (start - QUARTER_TURN).to_radians();
        let to = (start + sweep.clamp(1.0, 359.0) - QUARTER_TURN).to_radians();
        self.source(color);
        self.context
            .set_line(f64::from(width), Cap::Round, Join::Round, 1.0, &[]);
        self.context.new_path();
        self.context.arc(
            f64::from(x + self.dx),
            f64::from(y + self.dy),
            f64::from(radius),
            f64::from(from),
            f64::from(to),
            true,
        );
        self.context.stroke();
    }

    fn preview(&mut self, rect: Rect) {
        let Some(Some(image)) = self.previews.first() else {
            return;
        };
        // 画像は等倍で真ん中に置く(作るときに rect に収めている)
        let width = image.width() as f32 * self.pixel;
        let height = image.height() as f32 * self.pixel;
        self.image_at(
            image,
            rect.x + (rect.width - width) / 2.0,
            rect.y + (rect.height - height) / 2.0,
        );
    }

    fn preview_at(&mut self, slot: usize, x: f32, y: f32) {
        let Some(Some(image)) = self.previews.get(slot) else {
            return;
        };
        self.image_at(image, x, y);
    }

    fn radial_glow(&mut self, area: Rect, x: f32, y: f32, radius: f32, color: Color) {
        if color.alpha <= 0.0 || radius <= 0.0 {
            return;
        }
        self.context.new_path();
        self.context.rectangle(
            f64::from(area.x + self.dx),
            f64::from(area.y + self.dy),
            f64::from(area.width),
            f64::from(area.height),
        );
        self.context.fill_radial(
            f64::from(x + self.dx),
            f64::from(y + self.dy),
            f64::from(radius),
            (
                f64::from(color.red),
                f64::from(color.green),
                f64::from(color.blue),
                f64::from(color.alpha * self.opacity),
            ),
        );
    }

    fn push_clip(&mut self, rect: Rect) {
        self.context.save();
        self.context.new_path();
        self.context.rectangle(
            f64::from(rect.x + self.dx),
            f64::from(rect.y + self.dy),
            f64::from(rect.width.max(0.0)),
            f64::from(rect.height.max(0.0)),
        );
        self.context.clip();
        self.clips += 1;
    }

    fn pop_clip(&mut self) {
        if self.clips > 0 {
            self.clips -= 1;
            self.context.restore();
        }
    }

    fn push_scale(&mut self, x: f32, y: f32, scale: f32) {
        let (x, y) = (f64::from(x + self.dx), f64::from(y + self.dy));
        self.context.save();
        self.context.translate(x, y);
        self.context.scale(f64::from(scale), f64::from(scale));
        self.context.translate(-x, -y);
        self.scales.push(self.pixel);
        self.pixel /= scale;
    }

    fn pop_scale(&mut self) {
        if let Some(pixel) = self.scales.pop() {
            self.pixel = pixel;
            self.context.restore();
        }
    }

    fn translate(&mut self, dx: f32, dy: f32) {
        self.dx += dx;
        self.dy += dy;
    }

    fn set_opacity(&mut self, opacity: f32) {
        self.opacity = opacity.clamp(0.0, 1.0);
    }
}

/// draw で描いたものを PNG に書き出す(見本の書き出し．--render-snapshots)．size は 96dpi のピクセルで，scale 倍のピクセルで描く．
/// preview はページの見本の画像(scale 倍のピクセルで作ったもの)．画面と同じく Canvas::preview で描く
pub fn write_png(
    graphics: &Graphics,
    size: (f32, f32),
    scale: f32,
    clear: Color,
    path: &std::path::Path,
    preview: Option<&PreviewPixels>,
    draw: impl FnOnce(&mut dyn Canvas),
) -> Result<()> {
    let width = (size.0 * scale).ceil().max(1.0) as u32;
    let height = (size.1 * scale).ceil().max(1.0) as u32;
    let picture = ImageSurface::new(width, height)?;
    {
        let context = picture.context()?;
        paint(
            graphics,
            &context,
            scale,
            clear,
            vec![preview.and_then(image)],
            draw,
        );
    }
    picture.write_png(path)
}

/// 外観の見本の描き方
pub struct PreviewRequest<'a> {
    pub theme: &'a candidate_ui::theme::ResolvedTheme,
    pub font_size: f32,
    pub dark: bool,
    /// 画面の DPI の倍率
    pub scale: f32,
    /// 見本の外の背景
    pub background: tokens::Rgb,
    /// 描く候補のウィンドウと置き方
    pub shown: candidate_ui::app::preview::Shown<'a>,
    pub placement: candidate_ui::app::preview::Placement,
}

/// ground で塗った width × height の画像に paint で描き，画素を返す(描けなければ None)
fn render_on(
    width: u32,
    height: u32,
    ground: tokens::Rgb,
    paint: impl FnOnce(&Context) -> bool,
) -> Option<Vec<u8>> {
    if width == 0 || height == 0 {
        return None;
    }
    let picture = ImageSurface::new(width, height).ok()?;
    {
        let context = picture.context().ok()?;
        let ground = Color::from(ground);
        context.set_color(
            f64::from(ground.red),
            f64::from(ground.green),
            f64::from(ground.blue),
            1.0,
        );
        context.new_path();
        context.rectangle(0.0, 0.0, f64::from(width), f64::from(height));
        context.fill();
        if !paint(&context) {
            return None;
        }
    }
    Some(picture.pixels())
}

/// 外観の見本を，ウィンドウの DPI のピクセルで width × height の画像にする
pub fn render_preview(
    preview: &candidate_ui::app::preview::Preview,
    width: u32,
    height: u32,
    request: &PreviewRequest,
) -> Option<Vec<u8>> {
    let rect = (
        0,
        0,
        i32::try_from(width).ok()?,
        i32::try_from(height).ok()?,
    );
    render_on(width, height, request.background, |context| {
        preview
            .paint(
                context,
                rect,
                request.theme,
                request.font_size,
                request.dark,
                request.scale,
                request.shown,
                request.placement,
            )
            .is_ok()
    })
}

/// 透明な背景に重ねる候補のウィンドウの部品(初期設定の実演)．rect はデバイスのピクセル(左・上・幅・高さ)
pub struct Layer<'a> {
    pub shown: candidate_ui::app::preview::Shown<'a>,
    pub rect: (i32, i32, i32, i32),
}

/// 候補のウィンドウの描き方と見た目(初期設定の実演)
pub struct LayerLook<'a> {
    pub theme: &'a candidate_ui::theme::ResolvedTheme,
    pub font_size: f32,
    pub dark: bool,
    /// 画面の DPI の倍率
    pub scale: f32,
}

/// layers を透明な背景に描いた画像(アルファを掛けた BGRA)．黒い背景と白い背景に描いて比べ，背景の透け具合を求める
/// (候補のウィンドウの見本は背景を塗って描くので，角の丸みや枠線のなめらかさを残したまま舞台の背景に重ねるため．Windows と同じ求め方)
pub fn render_layers(
    preview: &candidate_ui::app::preview::Preview,
    width: u32,
    height: u32,
    look: &LayerLook,
    layers: &[Layer],
) -> Option<Vec<u8>> {
    use candidate_ui::app::preview::Placement;
    let on = |ground: tokens::Rgb| {
        render_on(width, height, ground, |context| {
            layers.iter().all(|layer| {
                let (left, top, layer_width, layer_height) = layer.rect;
                preview
                    .paint(
                        context,
                        (left, top, left + layer_width, top + layer_height),
                        look.theme,
                        look.font_size,
                        look.dark,
                        look.scale,
                        layer.shown,
                        Placement::TopLeft { ground },
                    )
                    .is_ok()
            })
        })
    };
    let mut pixels = on(tokens::Rgb {
        red: 0,
        green: 0,
        blue: 0,
    })?;
    let light = on(tokens::Rgb {
        red: u8::MAX,
        green: u8::MAX,
        blue: u8::MAX,
    })?;
    for (pixel, light) in pixels.chunks_exact_mut(4).zip(light.chunks_exact(4)) {
        // 白い背景と黒い背景の差が透けている分．黒い背景の色はアルファを掛けた色になる
        let through = (0..3)
            .map(|channel| u32::from(light[channel].saturating_sub(pixel[channel])))
            .sum::<u32>()
            / 3;
        let alpha = u8::MAX - through.min(u32::from(u8::MAX)) as u8;
        for channel in pixel.iter_mut().take(3) {
            *channel = (*channel).min(alpha);
        }
        pixel[3] = alpha;
    }
    Some(pixels)
}

/// ICO の中の画像(1 辺の大きさと PNG のバイト列)
fn icon_images(ico: &[u8]) -> Vec<(u32, &[u8])> {
    let count = match ico.get(4..ICO_HEADER) {
        Some(&[low, high]) => usize::from(u16::from_le_bytes([low, high])),
        _ => 0,
    };
    (0..count)
        .filter_map(|index| {
            let entry = ico
                .get(ICO_HEADER + ICO_ENTRY * index..)?
                .get(..ICO_ENTRY)?;
            let side = match entry[0] {
                0 => ICO_LARGE,
                side => u32::from(side),
            };
            let length = u32::from_le_bytes(entry[8..12].try_into().ok()?) as usize;
            let offset = u32::from_le_bytes(entry[12..16].try_into().ok()?) as usize;
            Some((side, ico.get(offset..offset.checked_add(length)?)?))
        })
        .collect()
}

/// アプリのアイコンを，ウィンドウの DPI のピクセルで width × height の画像にする(情報のページ・タイトルバー)．
/// 透けるところは background の色にする．None なら透けたまま(アルファを掛けた BGRA)にする
pub fn render_icon(width: u32, height: u32, background: Option<tokens::Rgb>) -> Option<Vec<u8>> {
    if width == 0 || height == 0 {
        return None;
    }
    // 描く大きさより大きい画像のうちいちばん小さいものを縮める(無ければいちばん大きいものを広げる)
    let mut images = icon_images(APP_ICON);
    images.sort_by_key(|(side, _)| *side);
    let wanted = width.max(height);
    let (side, png) = images
        .iter()
        .find(|(side, _)| *side >= wanted)
        .or(images.last())?;
    let icon = ImageSurface::from_png(png).ok()?;
    let picture = ImageSurface::new(width, height).ok()?;
    {
        let context = picture.context().ok()?;
        context.clear();
        if let Some(background) = background {
            let background = Color::from(background);
            context.set_color(
                f64::from(background.red),
                f64::from(background.green),
                f64::from(background.blue),
                1.0,
            );
            context.new_path();
            context.rectangle(0.0, 0.0, f64::from(width), f64::from(height));
            context.fill();
        }
        context.scale(
            f64::from(width) / f64::from(*side),
            f64::from(height) / f64::from(*side),
        );
        context.draw_surface(&icon, 0.0, 0.0, 1.0);
    }
    Some(picture.pixels())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn アイコンの中の絵を大きさと一緒に取り出す() {
        let images = icon_images(APP_ICON);
        assert!(!images.is_empty());
        // どの画像も PNG(cairo で読む)
        assert!(images
            .iter()
            .all(|(_, png)| png.starts_with(b"\x89PNG\r\n\x1a\n")));
        assert!(images.iter().any(|(side, _)| *side == ICO_LARGE));
        // 壊れたファイルは読まずに空にする
        assert!(icon_images(&APP_ICON[..10]).is_empty());
        assert!(icon_images(&[]).is_empty());
    }

    /// 大きさ size の四角に置いた，softness ピクセルぼけた絵
    fn sprite(softness: f32, size: f32) -> Sprite {
        Sprite {
            from: [0.0, 0.0, 10.0, 10.0],
            place: Affine::placed(0.0, 0.0, size),
            color: Color::token(tokens::onboarding_sky::WHITE, 1.0),
            softness,
        }
    }

    #[test]
    fn 後ろから続けて十分にぼけた絵だけを粗い層に分ける() {
        const PLAIN: [f64; 6] = [1.0, 0.0, 0.0, 1.0, 0.0, 0.0];
        // 途中にくっきりした絵があれば，その前のぼけた絵は，順を守るためにそのまま描く
        let sprites = [
            sprite(20.0, 10.0),
            sprite(1.0, 10.0),
            sprite(6.0, 10.0),
            sprite(8.0, 10.0),
            sprite(12.0, 10.0),
        ];
        assert_eq!(
            soft_layers(PLAIN, &sprites),
            [(1.0, 0..2), (2.0, 2..4), (4.0, 4..5)]
        );
        // 画面の倍率が 2 倍なら，ぼけも 2 倍に見える
        assert_eq!(
            soft_layers([2.0, 0.0, 0.0, 2.0, 0.0, 0.0], &sprites),
            [(1.0, 0..2), (4.0, 2..5)]
        );
        assert_eq!(soft_layers(PLAIN, &sprites[1..2]), [(1.0, 0..1)]);
        assert!(soft_layers(PLAIN, &[]).is_empty());
    }

    #[test]
    fn 絵の書体の字だけの文字を線画にする() {
        assert!(is_icon("\u{E70D}"));
        assert!(!is_icon(""));
        assert!(!is_icon("設定"));
        assert!(!is_icon("\u{E70D} 設定"));
    }
}
