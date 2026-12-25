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

/// 画像の一部を切り出した塗り(外は透明)．何度も描く小さい絵を，そのたびに切り抜かずに描く
pub struct Part {
    raw: NonNull<sys::cairo_pattern_t>,
    width: f64,
    height: f64,
}

impl Drop for Part {
    fn drop(&mut self) {
        // SAFETY: raw は part で作った塗りで，ここで 1 回だけ手放す
        unsafe { sys::cairo_pattern_destroy(self.raw.as_ptr()) }
    }
}

/// メモリの上の画像(ARGB．乗算済みのアルファ)
pub struct ImageSurface {
    raw: NonNull<sys::cairo_surface_t>,
}

impl ImageSurface {
    pub fn new(width: u32, height: u32) -> Result<Self, Error> {
        Self::with_format(sys::CAIRO_FORMAT_ARGB32, width, height)
    }

    fn with_format(format: std::ffi::c_int, width: u32, height: u32) -> Result<Self, Error> {
        let width = i32::try_from(width).map_err(|_| Error)?;
        let height = i32::try_from(height).map_err(|_| Error)?;
        // SAFETY: 引数は値だけ．返った描き先は，失敗していてもこの型が destroy する
        let raw = unsafe { sys::cairo_image_surface_create(format, width, height) };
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

    /// from(左・上・幅・高さ)の所を切り出した塗り．塗りが元の画像への参照を持つ．縮めて描くときも滑らかになるよう，cairo の標準の描き方のままにする
    pub fn part(&self, from: [f64; 4]) -> Result<Part, Error> {
        let [x, y, width, height] = from;
        if width <= 0.0 || height <= 0.0 {
            return Err(Error);
        }
        // SAFETY: raw は生きている描き先．切り出した描き先は塗りが参照を持つので，ここで手放してよい
        unsafe {
            let sub =
                sys::cairo_surface_create_for_rectangle(self.raw.as_ptr(), x, y, width, height);
            if sub.is_null() {
                return Err(Error);
            }
            if sys::cairo_surface_status(sub) != sys::CAIRO_STATUS_SUCCESS {
                sys::cairo_surface_destroy(sub);
                return Err(Error);
            }
            let pattern = sys::cairo_pattern_create_for_surface(sub);
            sys::cairo_surface_destroy(sub);
            let raw = NonNull::new(pattern).ok_or(Error)?;
            let part = Part { raw, width, height };
            if sys::cairo_pattern_status(pattern) != sys::CAIRO_STATUS_SUCCESS {
                return Err(Error);
            }
            Ok(part)
        }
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
    #[cfg(feature = "gtk")]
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

    /// 今の形の中を，surface を (x, y) から width × height に引き伸ばした絵で，alpha の濃さで塗る(外側は端の色を続ける)
    #[allow(clippy::too_many_arguments)]
    pub fn fill_surface(
        &self,
        surface: &ImageSurface,
        x: f64,
        y: f64,
        width: f64,
        height: f64,
        alpha: f64,
    ) {
        if alpha < 1.0 {
            self.save();
            self.clip();
            self.with_stretched(surface, x, y, width, height, |cr| {
                // SAFETY: raw は生きている cairo_t
                unsafe { sys::cairo_paint_with_alpha(cr, alpha) }
            });
            self.restore();
            return;
        }
        self.with_stretched(surface, x, y, width, height, |cr| {
            // SAFETY: raw は生きている cairo_t．形は描き先の座標で覚えているので，座標の移し方を替えても動かない
            unsafe { sys::cairo_fill(cr) }
        });
    }

    /// surface を (x, y) から width × height に引き伸ばし，alpha の濃さで重ねる
    pub fn draw_stretched(
        &self,
        surface: &ImageSurface,
        x: f64,
        y: f64,
        width: f64,
        height: f64,
        alpha: f64,
    ) {
        self.save();
        self.new_path();
        self.rectangle(x, y, width, height);
        self.clip();
        self.with_stretched(surface, x, y, width, height, |cr| {
            // SAFETY: 同上
            unsafe { sys::cairo_paint_with_alpha(cr, alpha) }
        });
        self.restore();
    }

    /// 今の座標から描き先のピクセルへの移し方([xx, yx, xy, yy, x0, y0]．x' = xx x + xy y + x0，y' = yx x + yy y + y0)
    pub fn matrix(&self) -> [f64; 6] {
        let mut matrix = sys::cairo_matrix_t {
            xx: 1.0,
            yx: 0.0,
            xy: 0.0,
            yy: 1.0,
            x0: 0.0,
            y0: 0.0,
        };
        // SAFETY: raw は生きている cairo_t．matrix は呼び出しのあいだ有効
        self.with(|cr| unsafe { sys::cairo_get_matrix(cr, &mut matrix) });
        [
            matrix.xx, matrix.yx, matrix.xy, matrix.yy, matrix.x0, matrix.y0,
        ]
    }

    /// 今の座標から描き先のピクセルへの移し方を決める(matrix と同じ並び)
    pub fn set_matrix(&self, matrix: [f64; 6]) {
        let [xx, yx, xy, yy, x0, y0] = matrix;
        let matrix = sys::cairo_matrix_t {
            xx,
            yx,
            xy,
            yy,
            x0,
            y0,
        };
        // SAFETY: raw は生きている cairo_t．matrix は呼び出しのあいだ有効
        self.with(|cr| unsafe { sys::cairo_set_matrix(cr, &matrix) });
    }

    /// 描ける所(切り抜きの中)を，描き先のピクセルで囲む四角(左・上・右・下)．移し方は拡大とずらしだけのときに使う
    pub fn clip_box(&self) -> [f64; 4] {
        let (mut x1, mut y1, mut x2, mut y2) = (0.0, 0.0, 0.0, 0.0);
        // SAFETY: raw は生きている cairo_t．四隅の値は呼び出しのあいだ有効
        self.with(|cr| unsafe { sys::cairo_clip_extents(cr, &mut x1, &mut y1, &mut x2, &mut y2) });
        let [xx, yx, xy, yy, x0, y0] = self.matrix();
        let (left, top) = (xx * x1 + xy * y1 + x0, yx * x1 + yy * y1 + y0);
        let (right, bottom) = (xx * x2 + xy * y2 + x0, yx * x2 + yy * y2 + y0);
        [
            left.min(right),
            top.min(bottom),
            left.max(right),
            top.max(bottom),
        ]
    }

    /// surface を，描き先のピクセルの (x, y) を左上にして scale 倍に引き伸ばして重ねる(切り抜きは効く)
    pub fn paint_enlarged(&self, surface: &ImageSurface, x: f64, y: f64, scale: f64) {
        // SAFETY: raw は生きている cairo_t．surface は生きている描き先で，塗りは cairo が参照を持つ
        self.with(|cr| unsafe {
            sys::cairo_save(cr);
            sys::cairo_identity_matrix(cr);
            sys::cairo_translate(cr, x, y);
            sys::cairo_scale(cr, scale, scale);
            sys::cairo_set_source_surface(cr, surface.as_ptr(), 0.0, 0.0);
            sys::cairo_pattern_set_filter(sys::cairo_get_source(cr), sys::CAIRO_FILTER_BILINEAR);
            sys::cairo_paint(cr);
            sys::cairo_restore(cr);
        });
    }

    /// part を，matrix で移した 1 × 1 の四角に引き伸ばし，今の色を part の濃さで塗る
    pub fn mask_part(&self, part: &Part, matrix: [f64; 6]) {
        let [xx, yx, xy, yy, x0, y0] = matrix;
        let matrix = sys::cairo_matrix_t {
            xx,
            yx,
            xy,
            yy,
            x0,
            y0,
        };
        // SAFETY: raw は生きている cairo_t．part の塗りは生きていて，matrix は呼び出しのあいだ有効
        self.with(|cr| unsafe {
            sys::cairo_save(cr);
            sys::cairo_transform(cr, &matrix);
            sys::cairo_scale(cr, 1.0 / part.width, 1.0 / part.height);
            sys::cairo_mask(cr, part.raw.as_ptr());
            sys::cairo_restore(cr);
        });
    }

    fn with_stretched(
        &self,
        surface: &ImageSurface,
        x: f64,
        y: f64,
        width: f64,
        height: f64,
        draw: impl FnOnce(*mut sys::cairo_t),
    ) {
        // SAFETY: raw は生きている cairo_t．surface は生きている描き先で，塗りは cairo が参照を持つ
        self.with(|cr| unsafe {
            sys::cairo_save(cr);
            sys::cairo_translate(cr, x, y);
            sys::cairo_scale(
                cr,
                width / f64::from(surface.width().max(1)),
                height / f64::from(surface.height().max(1)),
            );
            sys::cairo_set_source_surface(cr, surface.as_ptr(), 0.0, 0.0);
            let pattern = sys::cairo_get_source(cr);
            sys::cairo_pattern_set_extend(pattern, sys::CAIRO_EXTEND_PAD);
            sys::cairo_pattern_set_filter(pattern, sys::CAIRO_FILTER_BILINEAR);
            draw(cr);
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

impl Context {
    /// 今の形を，(x, y) を中心に半径 radius まで inner の色から透明へ変わる塗りで塗る(色は red・green・blue・alpha)
    pub fn fill_radial(&self, x: f64, y: f64, radius: f64, inner: (f64, f64, f64, f64)) {
        let (red, green, blue, alpha) = inner;
        // SAFETY: raw は生きている cairo_t．作った塗りは cairo が参照を持つので，渡したあと destroy する
        self.with(|cr| unsafe {
            let pattern = sys::cairo_pattern_create_radial(x, y, 0.0, x, y, radius);
            sys::cairo_pattern_add_color_stop_rgba(pattern, 0.0, red, green, blue, alpha);
            sys::cairo_pattern_add_color_stop_rgba(pattern, 1.0, red, green, blue, 0.0);
            sys::cairo_set_source(cr, pattern);
            sys::cairo_pattern_destroy(pattern);
            sys::cairo_fill(cr);
        });
    }

    /// 今の形を，from の点から to の点へ，色(red・green・blue)の濃さが from_alpha から to_alpha へ変わる塗りで塗る
    pub fn fill_linear(
        &self,
        from: (f64, f64),
        to: (f64, f64),
        color: (f64, f64, f64),
        from_alpha: f64,
        to_alpha: f64,
    ) {
        let (red, green, blue) = color;
        // SAFETY: raw は生きている cairo_t．作った塗りは cairo が参照を持つので，渡したあと destroy する
        self.with(|cr| unsafe {
            let pattern = sys::cairo_pattern_create_linear(from.0, from.1, to.0, to.1);
            sys::cairo_pattern_add_color_stop_rgba(pattern, 0.0, red, green, blue, from_alpha);
            sys::cairo_pattern_add_color_stop_rgba(pattern, 1.0, red, green, blue, to_alpha);
            sys::cairo_set_source(cr, pattern);
            sys::cairo_pattern_destroy(pattern);
            sys::cairo_fill(cr);
        });
    }
}

/// PNG のバイト列を読む位置(cairo の読む関数に渡す)
struct PngReader<'a> {
    bytes: &'a [u8],
    position: usize,
}

impl ImageSurface {
    /// 濃さだけの画像(1 画素 1 バイト)を，B・G・R・A の画素の A から作る．塗りの濃さ(mask_part)にだけ使う．
    /// 長さが width × height × 4 に足りなければ失敗する
    pub fn alpha_from_pixels(width: u32, height: u32, pixels: &[u8]) -> Result<Self, Error> {
        let surface = Self::with_format(sys::CAIRO_FORMAT_A8, width, height)?;
        let (columns, rows) = (width as usize, height as usize);
        if pixels.len() < columns * rows * 4 {
            return Err(Error);
        }
        // SAFETY: flush のあと，data は stride × height バイトの書き込める領域．行ごとに width バイトだけ書く
        unsafe {
            sys::cairo_surface_flush(surface.raw.as_ptr());
            let data = sys::cairo_image_surface_get_data(surface.raw.as_ptr());
            let stride = sys::cairo_image_surface_get_stride(surface.raw.as_ptr()).max(0) as usize;
            if data.is_null() || stride < columns {
                return Err(Error);
            }
            for row in 0..rows {
                let line = std::slice::from_raw_parts_mut(data.add(row * stride), columns);
                for (column, value) in line.iter_mut().enumerate() {
                    *value = pixels[(row * columns + column) * 4 + 3];
                }
            }
            sys::cairo_surface_mark_dirty(surface.raw.as_ptr());
        }
        Ok(surface)
    }

    /// 行ごとに並んだ画素(1 画素は B・G・R・A の 4 バイト．乗算済みのアルファ．pixels の写し方と同じ)から作る．
    /// 長さが width × height × 4 に足りなければ失敗する
    pub fn from_pixels(width: u32, height: u32, pixels: &[u8]) -> Result<Self, Error> {
        let surface = Self::new(width, height)?;
        let (columns, rows) = (width as usize, height as usize);
        if pixels.len() < columns * rows * 4 {
            return Err(Error);
        }
        // SAFETY: flush のあと，data は stride × height バイトの書き込める領域．行ごとに width × 4 バイトだけ書く
        unsafe {
            sys::cairo_surface_flush(surface.raw.as_ptr());
            let data = sys::cairo_image_surface_get_data(surface.raw.as_ptr());
            let stride = sys::cairo_image_surface_get_stride(surface.raw.as_ptr()).max(0) as usize;
            if data.is_null() || stride < columns * 4 {
                return Err(Error);
            }
            for row in 0..rows {
                std::ptr::copy_nonoverlapping(
                    pixels.as_ptr().add(row * columns * 4),
                    data.add(row * stride),
                    columns * 4,
                );
            }
            sys::cairo_surface_mark_dirty(surface.raw.as_ptr());
        }
        Ok(surface)
    }

    /// PNG のバイト列から作る
    pub fn from_png(bytes: &[u8]) -> Result<Self, Error> {
        unsafe extern "C" fn read(
            closure: *mut std::ffi::c_void,
            data: *mut std::ffi::c_uchar,
            length: std::ffi::c_uint,
        ) -> std::ffi::c_int {
            // SAFETY: closure は from_png が渡した PngReader で，呼び出しのあいだ有効．data は length バイトの書き込める領域
            unsafe {
                let reader = &mut *(closure as *mut PngReader);
                let length = length as usize;
                let Some(end) = reader.position.checked_add(length) else {
                    return sys::CAIRO_STATUS_READ_ERROR;
                };
                let Some(chunk) = reader.bytes.get(reader.position..end) else {
                    return sys::CAIRO_STATUS_READ_ERROR;
                };
                std::ptr::copy_nonoverlapping(chunk.as_ptr(), data, length);
                reader.position = end;
            }
            sys::CAIRO_STATUS_SUCCESS
        }
        let mut reader = PngReader { bytes, position: 0 };
        // SAFETY: read は reader を呼び出しのあいだだけ使う．返った描き先は，失敗していてもこの型が destroy する
        let raw = unsafe {
            sys::cairo_image_surface_create_from_png_stream(
                read,
                (&raw mut reader).cast::<std::ffi::c_void>(),
            )
        };
        let surface = Self {
            raw: NonNull::new(raw).ok_or(Error)?,
        };
        // SAFETY: raw は生きている描き先
        if unsafe { sys::cairo_surface_status(surface.raw.as_ptr()) } != sys::CAIRO_STATUS_SUCCESS {
            return Err(Error);
        }
        Ok(surface)
    }
}

impl Drop for Context {
    fn drop(&mut self) {
        // SAFETY: raw はこの型が持つ参照
        unsafe { sys::cairo_destroy(self.raw.as_ptr()) };
    }
}
