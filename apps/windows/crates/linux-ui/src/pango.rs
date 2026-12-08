//! pango で文字を測り，cairo に描く(Windows の DirectWrite に当たる)．大きさの単位は論理ピクセル
#![allow(unsafe_code)]

use crate::cairo::Context;
use crate::sys;
use std::ffi::CString;
use std::ptr::NonNull;

const UNITS: f64 = sys::PANGO_SCALE as f64;
/// 1 インチを 96 論理ピクセルとして扱う(絶対の大きさで書体を決めるので，測った値は画面の DPI に左右されない)
const RESOLUTION: f64 = 96.0;

/// 書体の指定(ファミリー・大きさ・太さ・斜体・幅)
pub struct FontDescription {
    raw: NonNull<sys::PangoFontDescription>,
}

impl FontDescription {
    /// family は前から順に探す書体の名前をカンマで区切ったもの．size は論理ピクセル，weight は 100〜900，stretch は 1〜9(5 が標準)
    pub fn new(family: &str, size: f32, weight: u32, italic: bool, stretch: u32) -> Option<Self> {
        let family = CString::new(family).ok()?;
        // SAFETY: 作った指定はこの型が free する．family は呼び出しのあいだ有効(pango が写して持つ)
        unsafe {
            let raw = NonNull::new(sys::pango_font_description_new())?;
            sys::pango_font_description_set_family(raw.as_ptr(), family.as_ptr());
            sys::pango_font_description_set_absolute_size(raw.as_ptr(), f64::from(size) * UNITS);
            sys::pango_font_description_set_weight(raw.as_ptr(), weight.clamp(100, 1000) as i32);
            sys::pango_font_description_set_style(
                raw.as_ptr(),
                if italic {
                    sys::PANGO_STYLE_ITALIC
                } else {
                    sys::PANGO_STYLE_NORMAL
                },
            );
            // pango の幅は 0(極めて狭い)〜8(極めて広い)．標準は 4
            sys::pango_font_description_set_stretch(raw.as_ptr(), stretch.clamp(1, 9) as i32 - 1);
            Some(Self { raw })
        }
    }
}

impl Drop for FontDescription {
    fn drop(&mut self) {
        // SAFETY: raw はこの型が持つ指定
        unsafe { sys::pango_font_description_free(self.raw.as_ptr()) };
    }
}

/// 文字を並べるための文脈．書体の一覧と，日本語の字の形を選ぶ言語の指定を持つ
pub struct TextContext {
    map: NonNull<sys::PangoFontMap>,
    raw: NonNull<sys::PangoContext>,
}

impl TextContext {
    pub fn new() -> Option<Self> {
        // SAFETY: 作った書体の一覧と文脈はこの型が unref する．言語の名前は定数
        unsafe {
            let map = NonNull::new(sys::pango_cairo_font_map_new())?;
            let Some(raw) = NonNull::new(sys::pango_font_map_create_context(map.as_ptr())) else {
                sys::g_object_unref(map.as_ptr().cast());
                return None;
            };
            // 漢字は日本語の字の形で描く(言語を決めないと，書体の並びによっては中国語の字の形になる)
            sys::pango_context_set_language(
                raw.as_ptr(),
                sys::pango_language_from_string(c"ja".as_ptr()),
            );
            sys::pango_cairo_context_set_resolution(raw.as_ptr(), RESOLUTION);
            // 字の幅を画素にそろえない．そろえると，拡大率によって測った幅が変わり，配置がずれる
            let options = sys::cairo_font_options_create();
            if !options.is_null() {
                sys::cairo_font_options_set_hint_metrics(options, sys::CAIRO_HINT_METRICS_OFF);
                sys::cairo_font_options_set_hint_style(options, sys::CAIRO_HINT_STYLE_NONE);
                sys::pango_cairo_context_set_font_options(raw.as_ptr(), options);
                sys::cairo_font_options_destroy(options);
            }
            Some(Self { map, raw })
        }
    }

    /// 1 行に並べた文字
    pub fn layout(&self, text: &str, font: &FontDescription) -> Option<Layout> {
        let length = i32::try_from(text.len()).ok()?;
        // SAFETY: raw は生きている文脈．text は長さを渡すので NUL で終わらなくてよい．作った配置は Layout が unref する
        unsafe {
            let raw = NonNull::new(sys::pango_layout_new(self.raw.as_ptr()))?;
            sys::pango_layout_set_font_description(raw.as_ptr(), font.raw.as_ptr());
            sys::pango_layout_set_single_paragraph_mode(raw.as_ptr(), 1);
            sys::pango_layout_set_text(raw.as_ptr(), text.as_ptr().cast(), length);
            Some(Layout { raw })
        }
    }

    /// font で選ばれる書体に glyph の字があるか
    pub fn has_glyph(&self, font: &FontDescription, glyph: char) -> bool {
        // SAFETY: raw と font は生きている．読み込んだ書体は使い終えたら unref する
        unsafe {
            let loaded = sys::pango_context_load_font(self.raw.as_ptr(), font.raw.as_ptr());
            if loaded.is_null() {
                return false;
            }
            let has = sys::pango_font_has_char(loaded, u32::from(glyph)) != 0;
            sys::g_object_unref(loaded.cast());
            has
        }
    }
}

impl Drop for TextContext {
    fn drop(&mut self) {
        // SAFETY: どちらもこの型が持つ参照
        unsafe {
            sys::g_object_unref(self.raw.as_ptr().cast());
            sys::g_object_unref(self.map.as_ptr().cast());
        }
    }
}

/// 長方形(論理ピクセル)
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct Extent {
    pub x: f32,
    pub y: f32,
    pub width: f32,
    pub height: f32,
}

impl From<sys::PangoRectangle> for Extent {
    fn from(rectangle: sys::PangoRectangle) -> Self {
        let units = |value: i32| (f64::from(value) / UNITS) as f32;
        Self {
            x: units(rectangle.x),
            y: units(rectangle.y),
            width: units(rectangle.width),
            height: units(rectangle.height),
        }
    }
}

/// 行の寄せ方
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Alignment {
    Leading,
    Center,
    Trailing,
}

/// 並べた文字
pub struct Layout {
    raw: NonNull<sys::PangoLayout>,
}

impl Layout {
    /// 幅 width で折り返す．lines を超える行は末尾を「…」にする(0 なら行の数を限らない)
    pub fn wrap(&self, width: f32, lines: u32) {
        // SAFETY: raw は生きている配置
        unsafe {
            sys::pango_layout_set_single_paragraph_mode(self.raw.as_ptr(), 0);
            sys::pango_layout_set_width(self.raw.as_ptr(), (f64::from(width) * UNITS) as i32);
            sys::pango_layout_set_wrap(self.raw.as_ptr(), sys::PANGO_WRAP_WORD_CHAR);
            if lines > 0 {
                // 負の高さは行の数の上限
                sys::pango_layout_set_height(self.raw.as_ptr(), -(lines as i32));
                sys::pango_layout_set_ellipsize(self.raw.as_ptr(), sys::PANGO_ELLIPSIZE_END);
            }
        }
    }

    /// 幅 width に入らなければ末尾を「…」にする(1 行)
    pub fn truncate(&self, width: f32) {
        // SAFETY: raw は生きている配置
        unsafe {
            sys::pango_layout_set_width(self.raw.as_ptr(), (f64::from(width) * UNITS) as i32);
            sys::pango_layout_set_ellipsize(self.raw.as_ptr(), sys::PANGO_ELLIPSIZE_END);
        }
    }

    /// 改行で行を分ける(作ったばかりの配置は，改行も 1 行の中の字として並べる)
    pub fn break_paragraphs(&self) {
        // SAFETY: raw は生きている配置
        unsafe { sys::pango_layout_set_single_paragraph_mode(self.raw.as_ptr(), 0) };
    }

    /// 行を幅 width の中で左・真ん中・右に寄せる(折り返さない)
    pub fn align(&self, width: f32, alignment: Alignment) {
        // SAFETY: raw は生きている配置
        unsafe {
            sys::pango_layout_set_width(self.raw.as_ptr(), (f64::from(width) * UNITS) as i32);
            sys::pango_layout_set_alignment(
                self.raw.as_ptr(),
                match alignment {
                    Alignment::Leading => sys::PANGO_ALIGN_LEFT,
                    Alignment::Center => sys::PANGO_ALIGN_CENTER,
                    Alignment::Trailing => sys::PANGO_ALIGN_RIGHT,
                },
            );
        }
    }

    fn extents(&self) -> (sys::PangoRectangle, sys::PangoRectangle) {
        let mut ink = sys::PangoRectangle::default();
        let mut logical = sys::PangoRectangle::default();
        // SAFETY: raw は生きている配置．ink と logical は書き込める領域
        unsafe { sys::pango_layout_get_extents(self.raw.as_ptr(), &mut ink, &mut logical) };
        (ink, logical)
    }

    /// 行の箱の幅と高さ(末尾の空白を含む)
    pub fn size(&self) -> (f32, f32) {
        let logical = Extent::from(self.extents().1);
        (logical.width, logical.height)
    }

    /// 字の外形(行の箱の左上からの位置)
    pub fn ink(&self) -> Extent {
        Extent::from(self.extents().0)
    }

    /// 行の箱の上の端から 1 行目のベースラインまで
    pub fn baseline(&self) -> f32 {
        // SAFETY: raw は生きている配置
        (f64::from(unsafe { sys::pango_layout_get_baseline(self.raw.as_ptr()) }) / UNITS) as f32
    }

    pub fn line_count(&self) -> u32 {
        // SAFETY: raw は生きている配置
        unsafe { sys::pango_layout_get_line_count(self.raw.as_ptr()) }.max(0) as u32
    }

    /// 行の箱の左上を (x, y) に置いて，context の今の色で描く(色の付いた絵文字は絵文字の色のまま)
    pub fn draw(&self, context: &Context, x: f64, y: f64) {
        // SAFETY: どちらも生きている．今の変形(拡大率)に合わせて並べ直してから描く
        unsafe {
            sys::cairo_move_to(context.as_ptr(), x, y);
            sys::pango_cairo_show_layout(context.as_ptr(), self.raw.as_ptr());
        }
    }
}

impl Drop for Layout {
    fn drop(&mut self) {
        // SAFETY: raw はこの型が持つ参照
        unsafe { sys::g_object_unref(self.raw.as_ptr().cast()) };
    }
}
