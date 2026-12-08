//! cairo の描き先(Windows の Direct2D の描き先に当たる)．長さの単位は呼ぶ側が決めた論理ピクセル
#![allow(unsafe_code)]

use crate::sys;
use std::ffi::CString;
use std::os::unix::ffi::OsStrExt;
use std::path::Path;
use std::ptr::NonNull;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Error;

impl std::fmt::Display for Error {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str("cairo で描けませんでした")
    }
}

impl std::error::Error for Error {}

/// 線の端の形
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Cap {
    Flat,
    Round,
}

/// 線の角の形．Miter は尖らせる
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Join {
    Miter,
    Round,
}

/// メモリの上の絵(ARGB．乗算済みのアルファ)
pub struct ImageSurface {
    raw: NonNull<sys::cairo_surface_t>,
}

impl ImageSurface {
    pub fn new(width: u32, height: u32) -> Result<Self, Error> {
        let width = i32::try_from(width).map_err(|_| Error)?;
        let height = i32::try_from(height).map_err(|_| Error)?;
        // SAFETY: 引数は値だけ．返った描き先は，失敗していてもこの型が destroy する
        let raw =
            unsafe { sys::cairo_image_surface_create(sys::CAIRO_FORMAT_ARGB32, width, height) };
        let surface = Self {
            raw: NonNull::new(raw).ok_or(Error)?,
        };
        // SAFETY: raw は生きている描き先
        if unsafe { sys::cairo_surface_status(surface.raw.as_ptr()) } != sys::CAIRO_STATUS_SUCCESS {
            return Err(Error);
        }
        Ok(surface)
    }

    pub fn context(&self) -> Result<Context, Error> {
        // SAFETY: raw は生きている描き先．cairo_t は描き先への参照を自分で持つ
        let raw = unsafe { sys::cairo_create(self.raw.as_ptr()) };
        NonNull::new(raw).map(|raw| Context { raw }).ok_or(Error)
    }

    pub fn width(&self) -> u32 {
        // SAFETY: raw は生きている描き先
        unsafe { sys::cairo_image_surface_get_width(self.raw.as_ptr()) }.max(0) as u32
    }

    pub fn height(&self) -> u32 {
        // SAFETY: raw は生きている描き先
        unsafe { sys::cairo_image_surface_get_height(self.raw.as_ptr()) }.max(0) as u32
    }

    /// 画素を行ごとに写す(1 画素は B・G・R・A の 4 バイト．乗算済みのアルファ)
    pub fn pixels(&self) -> Vec<u8> {
        let (width, height) = (self.width() as usize, self.height() as usize);
        let mut pixels = Vec::with_capacity(width * height * 4);
        // SAFETY: flush のあと，data は stride × height バイトの読める領域．行ごとに width × 4 バイトだけ読む
        unsafe {
            sys::cairo_surface_flush(self.raw.as_ptr());
            let data = sys::cairo_image_surface_get_data(self.raw.as_ptr());
            let stride = sys::cairo_image_surface_get_stride(self.raw.as_ptr()).max(0) as usize;
            if data.is_null() || stride < width * 4 {
                return Vec::new();
            }
            for row in 0..height {
                pixels.extend_from_slice(std::slice::from_raw_parts(
                    data.add(row * stride),
                    width * 4,
                ));
            }
        }
        pixels
    }

    pub fn write_png(&self, path: &Path) -> Result<(), Error> {
        let path = CString::new(path.as_os_str().as_bytes()).map_err(|_| Error)?;
        // SAFETY: raw は生きている描き先．path は NUL で終わる
        let status = unsafe { sys::cairo_surface_write_to_png(self.raw.as_ptr(), path.as_ptr()) };
        if status == sys::CAIRO_STATUS_SUCCESS {
            Ok(())
        } else {
            Err(Error)
        }
    }

    pub(crate) fn as_ptr(&self) -> *mut sys::cairo_surface_t {
        self.raw.as_ptr()
    }
}

impl Drop for ImageSurface {
    fn drop(&mut self) {
        // SAFETY: raw はこの型が持つ参照
        unsafe { sys::cairo_surface_destroy(self.raw.as_ptr()) };
    }
}

/// 描く手．1 本のスレッドで使う
pub struct Context {
    raw: NonNull<sys::cairo_t>,
}

impl Context {
    /// GTK が描くときに渡す cairo_t を借りる(参照を 1 つ足し，drop で返す)
    ///
    /// # Safety
    /// raw は生きている cairo_t
    pub(crate) unsafe fn borrow(raw: *mut sys::cairo_t) -> Option<Self> {
        // SAFETY: 呼ぶ側の約束どおり
        NonNull::new(unsafe { sys::cairo_reference(raw) }).map(|raw| Self { raw })
    }

    pub(crate) fn as_ptr(&self) -> *mut sys::cairo_t {
        self.raw.as_ptr()
    }

    fn with(&self, action: impl FnOnce(*mut sys::cairo_t)) {
        action(self.raw.as_ptr());
    }

    /// 描き先をすべて透明にする
    pub fn clear(&self) {
        // SAFETY: raw は生きている cairo_t(以下この型のメソッドはどれも同じ)
        self.with(|cr| unsafe {
            sys::cairo_save(cr);
            sys::cairo_set_operator(cr, sys::CAIRO_OPERATOR_CLEAR);
            sys::cairo_paint(cr);
            sys::cairo_restore(cr);
        });
    }

    pub fn save(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_save(cr) });
    }

    pub fn restore(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_restore(cr) });
    }

    pub fn scale(&self, x: f64, y: f64) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_scale(cr, x, y) });
    }

    pub fn translate(&self, x: f64, y: f64) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_translate(cr, x, y) });
    }

    pub fn set_color(&self, red: f64, green: f64, blue: f64, alpha: f64) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_set_source_rgba(cr, red, green, blue, alpha) });
    }

    /// surface を (x, y) に alpha の濃さで重ねる
    pub fn draw_surface(&self, surface: &ImageSurface, x: f64, y: f64, alpha: f64) {
        // SAFETY: 同上．surface は生きている描き先
        self.with(|cr| unsafe {
            sys::cairo_save(cr);
            sys::cairo_set_source_surface(cr, surface.as_ptr(), x, y);
            sys::cairo_paint_with_alpha(cr, alpha);
            sys::cairo_restore(cr);
        });
    }

    /// このあとに描くものを 1 枚の層にまとめる．pop_group で濃さを決めて重ねる
    pub fn push_group(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_push_group(cr) });
    }

    pub fn pop_group(&self, alpha: f64) {
        // SAFETY: 同上．push_group と対にして呼ぶ
        self.with(|cr| unsafe {
            sys::cairo_pop_group_to_source(cr);
            sys::cairo_paint_with_alpha(cr, alpha);
        });
    }

    pub fn new_path(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_new_path(cr) });
    }

    pub fn new_sub_path(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_new_sub_path(cr) });
    }

    pub fn close_path(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_close_path(cr) });
    }

    pub fn move_to(&self, x: f64, y: f64) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_move_to(cr, x, y) });
    }

    pub fn line_to(&self, x: f64, y: f64) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_line_to(cr, x, y) });
    }

    pub fn curve_to(&self, control1: (f64, f64), control2: (f64, f64), to: (f64, f64)) {
        // SAFETY: 同上
        self.with(|cr| unsafe {
            sys::cairo_curve_to(
                cr, control1.0, control1.1, control2.0, control2.1, to.0, to.1,
            );
        });
    }

    /// 中心 (x, y)・半径 radius の円弧を，角度 from から to へ引く．clockwise は y が下へ増える画面で見た向き
    pub fn arc(&self, x: f64, y: f64, radius: f64, from: f64, to: f64, clockwise: bool) {
        // SAFETY: 同上
        self.with(|cr| unsafe {
            if clockwise {
                sys::cairo_arc(cr, x, y, radius, from, to);
            } else {
                sys::cairo_arc_negative(cr, x, y, radius, from, to);
            }
        });
    }

    pub fn rectangle(&self, x: f64, y: f64, width: f64, height: f64) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_rectangle(cr, x, y, width, height) });
    }

    /// 角丸の長方形の形を作る
    pub fn round_rectangle(&self, x: f64, y: f64, width: f64, height: f64, radius: f64) {
        let radius = radius.min(width / 2.0).min(height / 2.0).max(0.0);
        if radius <= 0.0 {
            self.rectangle(x, y, width, height);
            return;
        }
        use std::f64::consts::{FRAC_PI_2, PI};
        self.new_sub_path();
        self.arc(
            x + width - radius,
            y + radius,
            radius,
            -FRAC_PI_2,
            0.0,
            true,
        );
        self.arc(
            x + width - radius,
            y + height - radius,
            radius,
            0.0,
            FRAC_PI_2,
            true,
        );
        self.arc(x + radius, y + height - radius, radius, FRAC_PI_2, PI, true);
        self.arc(x + radius, y + radius, radius, PI, PI + FRAC_PI_2, true);
        self.close_path();
    }

    pub fn fill(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_fill(cr) });
    }

    /// 塗ったあとも形を残す(続けて枠線を引く)
    pub fn fill_preserve(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_fill_preserve(cr) });
    }

    pub fn stroke(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_stroke(cr) });
    }

    /// 今の形の中だけに描く(restore で戻す)
    pub fn clip(&self) {
        // SAFETY: 同上
        self.with(|cr| unsafe { sys::cairo_clip(cr) });
    }

    /// 線の太さ・端・角．dash は線と隙間の長さの繰り返し(空なら実線)
    pub fn set_line(&self, width: f64, cap: Cap, join: Join, miter_limit: f64, dash: &[f64]) {
        // SAFETY: 同上．dash は呼び出しのあいだ有効
        self.with(|cr| unsafe {
            sys::cairo_set_line_width(cr, width);
            sys::cairo_set_line_cap(
                cr,
                match cap {
                    Cap::Flat => sys::CAIRO_LINE_CAP_BUTT,
                    Cap::Round => sys::CAIRO_LINE_CAP_ROUND,
                },
            );
            sys::cairo_set_line_join(
                cr,
                match join {
                    Join::Miter => sys::CAIRO_LINE_JOIN_MITER,
                    Join::Round => sys::CAIRO_LINE_JOIN_ROUND,
                },
            );
            sys::cairo_set_miter_limit(cr, miter_limit);
            sys::cairo_set_dash(cr, dash.as_ptr(), dash.len() as i32, 0.0);
        });
    }
}

impl Drop for Context {
    fn drop(&mut self) {
        // SAFETY: raw はこの型が持つ参照
        unsafe { sys::cairo_destroy(self.raw.as_ptr()) };
    }
}
