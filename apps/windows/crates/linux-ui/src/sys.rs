//! cairo・pango・fontconfig・GLib の C の関数の宣言．使うものだけを書く．
//! 型と引数は各ライブラリのヘッダー(cairo.h・pango/*.h・fontconfig/fontconfig.h・glib-object.h)のとおり
//! GIO・GDK・GTK の関数は，機能 gtk を外すと宣言もつなぐ先も無くなる(ウィンドウを持たずに画像だけを描く Fcitx 5 のアドオンに GTK を読み込ませないため)
#![allow(unsafe_code, non_camel_case_types, dead_code)]

use std::ffi::{c_char, c_double, c_int, c_uchar, c_uint, c_void};

pub type gboolean = c_int;
pub type gpointer = *mut c_void;

#[repr(C)]
pub struct cairo_t {
    _private: [u8; 0],
}
#[repr(C)]
pub struct cairo_surface_t {
    _private: [u8; 0],
}
#[repr(C)]
pub struct cairo_font_options_t {
    _private: [u8; 0],
}
#[repr(C)]
pub struct PangoFontMap {
    _private: [u8; 0],
}
#[repr(C)]
pub struct PangoContext {
    _private: [u8; 0],
}
#[repr(C)]
pub struct PangoLayout {
    _private: [u8; 0],
}
#[repr(C)]
pub struct PangoFontDescription {
    _private: [u8; 0],
}
#[repr(C)]
pub struct PangoFont {
    _private: [u8; 0],
}
#[repr(C)]
pub struct PangoLanguage {
    _private: [u8; 0],
}
#[repr(C)]
pub struct FcConfig {
    _private: [u8; 0],
}

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct PangoRectangle {
    pub x: c_int,
    pub y: c_int,
    pub width: c_int,
    pub height: c_int,
}

pub const CAIRO_FORMAT_ARGB32: c_int = 0;
pub const CAIRO_FORMAT_A8: c_int = 2;
pub const CAIRO_STATUS_SUCCESS: c_int = 0;
pub const CAIRO_OPERATOR_CLEAR: c_int = 0;
pub const CAIRO_EXTEND_PAD: std::ffi::c_int = 3;
pub const CAIRO_FILTER_BILINEAR: std::ffi::c_int = 4;
pub const CAIRO_OPERATOR_SOURCE: c_int = 1;
pub const CAIRO_OPERATOR_OVER: c_int = 2;
pub const CAIRO_LINE_CAP_BUTT: c_int = 0;
pub const CAIRO_LINE_CAP_ROUND: c_int = 1;
pub const CAIRO_LINE_JOIN_MITER: c_int = 0;
pub const CAIRO_LINE_JOIN_ROUND: c_int = 1;
pub const CAIRO_HINT_STYLE_NONE: c_int = 1;
pub const CAIRO_HINT_METRICS_OFF: c_int = 1;

pub const PANGO_SCALE: c_int = 1024;
pub const PANGO_STYLE_NORMAL: c_int = 0;
pub const PANGO_STYLE_ITALIC: c_int = 2;
pub const PANGO_ELLIPSIZE_NONE: c_int = 0;
pub const PANGO_ELLIPSIZE_END: c_int = 3;
pub const PANGO_WRAP_WORD_CHAR: c_int = 2;

/// 座標の移し方
#[repr(C)]
pub struct cairo_matrix_t {
    pub xx: c_double,
    pub yx: c_double,
    pub xy: c_double,
    pub yy: c_double,
    pub x0: c_double,
    pub y0: c_double,
}

#[link(name = "cairo")]
extern "C" {
    pub fn cairo_image_surface_create(
        format: c_int,
        width: c_int,
        height: c_int,
    ) -> *mut cairo_surface_t;
    pub fn cairo_surface_status(surface: *mut cairo_surface_t) -> c_int;
    pub fn cairo_surface_destroy(surface: *mut cairo_surface_t);
    pub fn cairo_surface_flush(surface: *mut cairo_surface_t);
    pub fn cairo_surface_write_to_png(
        surface: *mut cairo_surface_t,
        filename: *const c_char,
    ) -> c_int;
    pub fn cairo_image_surface_get_data(surface: *mut cairo_surface_t) -> *mut c_uchar;
    pub fn cairo_image_surface_get_width(surface: *mut cairo_surface_t) -> c_int;
    pub fn cairo_image_surface_get_height(surface: *mut cairo_surface_t) -> c_int;
    pub fn cairo_image_surface_get_stride(surface: *mut cairo_surface_t) -> c_int;

    pub fn cairo_create(target: *mut cairo_surface_t) -> *mut cairo_t;
    pub fn cairo_reference(cr: *mut cairo_t) -> *mut cairo_t;
    pub fn cairo_destroy(cr: *mut cairo_t);
    pub fn cairo_save(cr: *mut cairo_t);
    pub fn cairo_restore(cr: *mut cairo_t);
    pub fn cairo_scale(cr: *mut cairo_t, sx: c_double, sy: c_double);
    pub fn cairo_translate(cr: *mut cairo_t, tx: c_double, ty: c_double);
    pub fn cairo_transform(cr: *mut cairo_t, matrix: *const cairo_matrix_t);
    pub fn cairo_get_matrix(cr: *mut cairo_t, matrix: *mut cairo_matrix_t);
    pub fn cairo_set_matrix(cr: *mut cairo_t, matrix: *const cairo_matrix_t);
    pub fn cairo_identity_matrix(cr: *mut cairo_t);
    pub fn cairo_clip_extents(
        cr: *mut cairo_t,
        x1: *mut c_double,
        y1: *mut c_double,
        x2: *mut c_double,
        y2: *mut c_double,
    );
    pub fn cairo_surface_create_for_rectangle(
        target: *mut cairo_surface_t,
        x: c_double,
        y: c_double,
        width: c_double,
        height: c_double,
    ) -> *mut cairo_surface_t;
    pub fn cairo_pattern_create_for_surface(surface: *mut cairo_surface_t) -> *mut cairo_pattern_t;
    pub fn cairo_pattern_status(pattern: *mut cairo_pattern_t) -> c_int;
    pub fn cairo_mask(cr: *mut cairo_t, pattern: *mut cairo_pattern_t);
    pub fn cairo_mask_surface(
        cr: *mut cairo_t,
        surface: *mut cairo_surface_t,
        x: c_double,
        y: c_double,
    );
    pub fn cairo_set_operator(cr: *mut cairo_t, operator: c_int);
    pub fn cairo_set_source_rgba(
        cr: *mut cairo_t,
        red: c_double,
        green: c_double,
        blue: c_double,
        alpha: c_double,
    );
    pub fn cairo_set_source_surface(
        cr: *mut cairo_t,
        surface: *mut cairo_surface_t,
        x: c_double,
        y: c_double,
    );
    pub fn cairo_paint(cr: *mut cairo_t);
    pub fn cairo_paint_with_alpha(cr: *mut cairo_t, alpha: c_double);
    pub fn cairo_push_group(cr: *mut cairo_t);
    pub fn cairo_pop_group_to_source(cr: *mut cairo_t);
    pub fn cairo_new_path(cr: *mut cairo_t);
    pub fn cairo_new_sub_path(cr: *mut cairo_t);
    pub fn cairo_close_path(cr: *mut cairo_t);
    pub fn cairo_move_to(cr: *mut cairo_t, x: c_double, y: c_double);
    pub fn cairo_line_to(cr: *mut cairo_t, x: c_double, y: c_double);
    pub fn cairo_curve_to(
        cr: *mut cairo_t,
        x1: c_double,
        y1: c_double,
        x2: c_double,
        y2: c_double,
        x3: c_double,
        y3: c_double,
    );
    pub fn cairo_arc(
        cr: *mut cairo_t,
        xc: c_double,
        yc: c_double,
        radius: c_double,
        angle1: c_double,
        angle2: c_double,
    );
    pub fn cairo_arc_negative(
        cr: *mut cairo_t,
        xc: c_double,
        yc: c_double,
        radius: c_double,
        angle1: c_double,
        angle2: c_double,
    );
    pub fn cairo_rectangle(
        cr: *mut cairo_t,
        x: c_double,
        y: c_double,
        width: c_double,
        height: c_double,
    );
    pub fn cairo_fill(cr: *mut cairo_t);
    pub fn cairo_fill_preserve(cr: *mut cairo_t);
    pub fn cairo_stroke(cr: *mut cairo_t);
    pub fn cairo_clip(cr: *mut cairo_t);
    pub fn cairo_set_line_width(cr: *mut cairo_t, width: c_double);
    pub fn cairo_set_line_cap(cr: *mut cairo_t, line_cap: c_int);
    pub fn cairo_set_line_join(cr: *mut cairo_t, line_join: c_int);
    pub fn cairo_set_miter_limit(cr: *mut cairo_t, limit: c_double);
    pub fn cairo_set_dash(
        cr: *mut cairo_t,
        dashes: *const c_double,
        num_dashes: c_int,
        offset: c_double,
    );

    pub fn cairo_font_options_create() -> *mut cairo_font_options_t;
    pub fn cairo_font_options_destroy(options: *mut cairo_font_options_t);
    pub fn cairo_font_options_set_hint_style(options: *mut cairo_font_options_t, hint_style: c_int);
    pub fn cairo_font_options_set_hint_metrics(
        options: *mut cairo_font_options_t,
        hint_metrics: c_int,
    );
}

#[link(name = "gobject-2.0")]
extern "C" {
    pub fn g_object_unref(object: gpointer);
    pub fn g_object_ref(object: gpointer) -> gpointer;
}

#[link(name = "glib-2.0")]
extern "C" {
    pub fn g_free(memory: gpointer);
}

#[link(name = "pango-1.0")]
extern "C" {
    pub fn pango_font_map_create_context(fontmap: *mut PangoFontMap) -> *mut PangoContext;

    pub fn pango_context_set_language(context: *mut PangoContext, language: *mut PangoLanguage);
    pub fn pango_context_load_font(
        context: *mut PangoContext,
        description: *const PangoFontDescription,
    ) -> *mut PangoFont;
    pub fn pango_language_from_string(language: *const c_char) -> *mut PangoLanguage;
    pub fn pango_font_has_char(font: *mut PangoFont, wc: c_uint) -> gboolean;

    pub fn pango_font_description_new() -> *mut PangoFontDescription;
    pub fn pango_font_description_free(description: *mut PangoFontDescription);
    pub fn pango_font_description_set_family(
        description: *mut PangoFontDescription,
        family: *const c_char,
    );
    pub fn pango_font_description_set_absolute_size(
        description: *mut PangoFontDescription,
        size: c_double,
    );
    pub fn pango_font_description_set_weight(description: *mut PangoFontDescription, weight: c_int);
    pub fn pango_font_description_set_style(description: *mut PangoFontDescription, style: c_int);
    pub fn pango_font_description_set_stretch(
        description: *mut PangoFontDescription,
        stretch: c_int,
    );

    pub fn pango_layout_new(context: *mut PangoContext) -> *mut PangoLayout;
    pub fn pango_layout_set_text(layout: *mut PangoLayout, text: *const c_char, length: c_int);
    pub fn pango_layout_set_font_description(
        layout: *mut PangoLayout,
        description: *const PangoFontDescription,
    );
    pub fn pango_layout_set_width(layout: *mut PangoLayout, width: c_int);
    pub fn pango_layout_set_height(layout: *mut PangoLayout, height: c_int);
    pub fn pango_layout_set_wrap(layout: *mut PangoLayout, wrap: c_int);
    pub fn pango_layout_set_ellipsize(layout: *mut PangoLayout, ellipsize: c_int);
    pub fn pango_layout_set_single_paragraph_mode(layout: *mut PangoLayout, setting: gboolean);
    pub fn pango_layout_get_extents(
        layout: *mut PangoLayout,
        ink: *mut PangoRectangle,
        logical: *mut PangoRectangle,
    );
    pub fn pango_layout_get_baseline(layout: *mut PangoLayout) -> c_int;
    pub fn pango_layout_get_line_count(layout: *mut PangoLayout) -> c_int;
}

#[link(name = "pangocairo-1.0")]
extern "C" {
    pub fn pango_cairo_font_map_new() -> *mut PangoFontMap;
    pub fn pango_cairo_context_set_resolution(context: *mut PangoContext, dpi: c_double);
    pub fn pango_cairo_context_set_font_options(
        context: *mut PangoContext,
        options: *const cairo_font_options_t,
    );
    pub fn pango_cairo_update_context(cr: *mut cairo_t, context: *mut PangoContext);
    pub fn pango_cairo_show_layout(cr: *mut cairo_t, layout: *mut PangoLayout);
}

#[repr(C)]
pub struct FcPattern {
    _private: [u8; 0],
}
#[repr(C)]
pub struct FcObjectSet {
    _private: [u8; 0],
}
#[repr(C)]
pub struct FcFontSet {
    pub nfont: c_int,
    pub sfont: c_int,
    pub fonts: *mut *mut FcPattern,
}

pub const FC_RESULT_MATCH: c_int = 0;
pub const FC_SLANT_ROMAN: c_int = 0;

#[link(name = "fontconfig")]
extern "C" {
    pub fn FcConfigGetCurrent() -> *mut FcConfig;
    pub fn FcConfigAppFontAddFile(config: *mut FcConfig, file: *const c_uchar) -> c_int;
    pub fn FcPatternCreate() -> *mut FcPattern;
    pub fn FcPatternDestroy(pattern: *mut FcPattern);
    pub fn FcObjectSetCreate() -> *mut FcObjectSet;
    pub fn FcObjectSetAdd(set: *mut FcObjectSet, object: *const c_char) -> c_int;
    pub fn FcObjectSetDestroy(set: *mut FcObjectSet);
    pub fn FcFontList(
        config: *mut FcConfig,
        pattern: *mut FcPattern,
        set: *mut FcObjectSet,
    ) -> *mut FcFontSet;
    pub fn FcFontSetDestroy(set: *mut FcFontSet);
    pub fn FcPatternGetString(
        pattern: *const FcPattern,
        object: *const c_char,
        index: c_int,
        value: *mut *mut c_uchar,
    ) -> c_int;
    pub fn FcPatternGetInteger(
        pattern: *const FcPattern,
        object: *const c_char,
        index: c_int,
        value: *mut c_int,
    ) -> c_int;
    pub fn FcWeightToOpenType(weight: c_int) -> c_int;
}

// MARK: - GLib・GIO・GDK・GTK

#[repr(C)]
pub struct GtkWidget {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GdkWindow {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GdkScreen {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GdkVisual {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GdkDisplay {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GdkMonitor {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GdkKeymap {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GdkEvent {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GtkSettings {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GSettings {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GSettingsSchemaSource {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GSettingsSchema {
    _private: [u8; 0],
}
#[repr(C)]
pub struct cairo_region_t {
    _private: [u8; 0],
}

#[repr(C)]
#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub struct GdkRectangle {
    pub x: c_int,
    pub y: c_int,
    pub width: c_int,
    pub height: c_int,
}

pub type GSourceFunc = unsafe extern "C" fn(data: gpointer) -> gboolean;
pub type GDestroyNotify = unsafe extern "C" fn(data: gpointer);
/// g_signal_connect_data に渡す関数．実際の引数は合図ごとに違うので，つなぐ側が合図に合う関数を transmute して渡す
pub type GCallback = unsafe extern "C" fn();

pub const G_PRIORITY_DEFAULT: c_int = 0;
pub const GTK_WINDOW_POPUP: c_int = 1;
pub const GDK_BUTTON_PRESS_MASK: c_int = 1 << 8;
pub const GDK_SHIFT_MASK: c_uint = 1 << 0;
pub const GDK_CONTROL_MASK: c_uint = 1 << 2;
pub const GDK_MOD1_MASK: c_uint = 1 << 3;

#[link(name = "cairo")]
extern "C" {
    pub fn cairo_region_create() -> *mut cairo_region_t;
    pub fn cairo_region_create_rectangle(rectangle: *const GdkRectangle) -> *mut cairo_region_t;
    pub fn cairo_region_destroy(region: *mut cairo_region_t);
}

#[link(name = "glib-2.0")]
extern "C" {
    pub fn g_idle_add_full(
        priority: c_int,
        function: GSourceFunc,
        data: gpointer,
        notify: Option<GDestroyNotify>,
    ) -> c_uint;
    pub fn g_timeout_add_full(
        priority: c_int,
        interval: c_uint,
        function: GSourceFunc,
        data: gpointer,
        notify: Option<GDestroyNotify>,
    ) -> c_uint;
    pub fn g_source_remove(tag: c_uint) -> gboolean;
}

#[link(name = "gobject-2.0")]
extern "C" {
    pub fn g_signal_connect_data(
        instance: gpointer,
        detailed_signal: *const c_char,
        handler: GCallback,
        data: gpointer,
        destroy_data: Option<unsafe extern "C" fn(gpointer, gpointer)>,
        connect_flags: c_int,
    ) -> std::ffi::c_ulong;
    pub fn g_object_get(object: gpointer, first_property_name: *const c_char, ...);
}

#[cfg(feature = "gtk")]
#[link(name = "gio-2.0")]
extern "C" {
    pub fn g_settings_schema_source_get_default() -> *mut GSettingsSchemaSource;
    pub fn g_settings_schema_source_lookup(
        source: *mut GSettingsSchemaSource,
        schema_id: *const c_char,
        recursive: gboolean,
    ) -> *mut GSettingsSchema;
    pub fn g_settings_schema_has_key(schema: *mut GSettingsSchema, name: *const c_char)
        -> gboolean;
    pub fn g_settings_schema_unref(schema: *mut GSettingsSchema);
    pub fn g_settings_new(schema_id: *const c_char) -> *mut GSettings;
    pub fn g_settings_get_string(settings: *mut GSettings, key: *const c_char) -> *mut c_char;
    pub fn g_settings_get_boolean(settings: *mut GSettings, key: *const c_char) -> gboolean;
}

/// 読み上げ(スクリーンリーダー)に渡す要素(ATK)
#[cfg(feature = "gtk")]
#[repr(C)]
pub struct AtkObject {
    _private: [u8; 0],
}

// ATK は GTK 3 がいつも連れてくる(GTK 3 の読み上げの API)
#[cfg(feature = "gtk")]
#[link(name = "atk-1.0")]
extern "C" {
    pub fn atk_object_get_type() -> usize;
}

#[cfg(feature = "gtk")]
#[link(name = "gobject-2.0")]
extern "C" {
    /// 型 itype に名前 name の知らせ(シグナル)があれば，その番号．無ければ 0
    pub fn g_signal_lookup(name: *const c_char, itype: usize) -> c_uint;
    pub fn g_signal_emit_by_name(instance: gpointer, detailed_signal: *const c_char, ...);
}

#[cfg(feature = "gtk")]
#[link(name = "gdk-3")]
extern "C" {
    pub fn gdk_set_allowed_backends(backends: *const c_char);
    pub fn gdk_display_get_default() -> *mut GdkDisplay;
    pub fn gdk_display_get_monitor_at_point(
        display: *mut GdkDisplay,
        x: c_int,
        y: c_int,
    ) -> *mut GdkMonitor;
    pub fn gdk_monitor_get_workarea(monitor: *mut GdkMonitor, workarea: *mut GdkRectangle);
    pub fn gdk_monitor_get_scale_factor(monitor: *mut GdkMonitor) -> c_int;
    pub fn gdk_screen_get_default() -> *mut GdkScreen;
    pub fn gdk_screen_get_rgba_visual(screen: *mut GdkScreen) -> *mut GdkVisual;
    pub fn gdk_screen_is_composited(screen: *mut GdkScreen) -> gboolean;
    pub fn gdk_keymap_get_for_display(display: *mut GdkDisplay) -> *mut GdkKeymap;
    pub fn gdk_keymap_get_modifier_state(keymap: *mut GdkKeymap) -> c_uint;
    pub fn gdk_window_raise(window: *mut GdkWindow);
    pub fn gdk_event_get_coords(
        event: *const GdkEvent,
        x: *mut c_double,
        y: *mut c_double,
    ) -> gboolean;
    pub fn gdk_event_get_button(event: *const GdkEvent, button: *mut c_uint) -> gboolean;
    pub fn gdk_cairo_region_create_from_surface(
        surface: *mut cairo_surface_t,
    ) -> *mut cairo_region_t;
}

#[cfg(feature = "gtk")]
#[link(name = "gtk-3")]
extern "C" {
    pub fn gtk_init_check(argc: *mut c_int, argv: *mut *mut *mut c_char) -> gboolean;
    pub fn gtk_widget_get_accessible(widget: *mut GtkWidget) -> *mut AtkObject;
    pub fn gtk_main();
    pub fn gtk_main_quit();
    pub fn gtk_window_new(window_type: c_int) -> *mut GtkWidget;
    pub fn gtk_window_set_accept_focus(window: *mut GtkWidget, setting: gboolean);
    pub fn gtk_window_set_focus_on_map(window: *mut GtkWidget, setting: gboolean);
    pub fn gtk_window_set_keep_above(window: *mut GtkWidget, setting: gboolean);
    pub fn gtk_window_present(window: *mut GtkWidget);
    pub fn gtk_window_deiconify(window: *mut GtkWidget);
    pub fn gtk_window_move(window: *mut GtkWidget, x: c_int, y: c_int);
    pub fn gtk_window_resize(window: *mut GtkWidget, width: c_int, height: c_int);
    pub fn gtk_widget_set_app_paintable(widget: *mut GtkWidget, app_paintable: gboolean);
    pub fn gtk_widget_set_visual(widget: *mut GtkWidget, visual: *mut GdkVisual);
    pub fn gtk_widget_get_visual(widget: *mut GtkWidget) -> *mut GdkVisual;
    pub fn gtk_widget_get_screen(widget: *mut GtkWidget) -> *mut GdkScreen;
    pub fn gtk_widget_add_events(widget: *mut GtkWidget, events: c_int);
    pub fn gtk_widget_realize(widget: *mut GtkWidget);
    pub fn gtk_widget_unrealize(widget: *mut GtkWidget);
    pub fn gtk_widget_get_realized(widget: *mut GtkWidget) -> gboolean;
    pub fn gtk_widget_get_mapped(widget: *mut GtkWidget) -> gboolean;
    pub fn gtk_widget_show(widget: *mut GtkWidget);
    pub fn gtk_widget_hide(widget: *mut GtkWidget);
    pub fn gtk_widget_queue_draw(widget: *mut GtkWidget);
    pub fn gtk_widget_get_window(widget: *mut GtkWidget) -> *mut GdkWindow;
    pub fn gtk_widget_get_scale_factor(widget: *mut GtkWidget) -> c_int;
    pub fn gtk_widget_input_shape_combine_region(
        widget: *mut GtkWidget,
        region: *mut cairo_region_t,
    );
    pub fn gtk_widget_shape_combine_region(widget: *mut GtkWidget, region: *mut cairo_region_t);
    pub fn gtk_settings_get_default() -> *mut GtkSettings;
}

// MARK: - 設定の画面が使うもの(ウィンドウ・打つ欄・標準のウィンドウ・メニュー・画像の読み込み)

#[repr(C)]
pub struct cairo_pattern_t {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GtkCssProvider {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GtkStyleContext {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GtkFileFilter {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GDateTime {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GSList {
    pub data: gpointer,
    pub next: *mut GSList,
}
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct GdkRGBA {
    pub red: c_double,
    pub green: c_double,
    pub blue: c_double,
    pub alpha: c_double,
}
/// ウィンドウの大きさの決まり(gdk/gdkwindow.h の GdkGeometry)
#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct GdkGeometry {
    pub min_width: c_int,
    pub min_height: c_int,
    pub max_width: c_int,
    pub max_height: c_int,
    pub base_width: c_int,
    pub base_height: c_int,
    pub width_inc: c_int,
    pub height_inc: c_int,
    pub min_aspect: c_double,
    pub max_aspect: c_double,
    pub win_gravity: c_int,
}

/// cairo_image_surface_create_from_png_stream に渡す読む関数(closure・書き込み先・長さ)．戻り値は cairo_status_t
pub type cairo_read_func_t =
    unsafe extern "C" fn(closure: *mut c_void, data: *mut c_uchar, length: c_uint) -> c_int;

pub const CAIRO_STATUS_READ_ERROR: c_int = 10;
pub const PANGO_ALIGN_LEFT: c_int = 0;
pub const PANGO_ALIGN_CENTER: c_int = 1;
pub const PANGO_ALIGN_RIGHT: c_int = 2;

pub const G_PRIORITY_DEFAULT_IDLE: c_int = 200;
pub const G_CONNECT_AFTER: c_int = 1;

pub const GTK_WINDOW_TOPLEVEL: c_int = 0;
pub const GTK_STYLE_PROVIDER_PRIORITY_APPLICATION: c_uint = 600;
pub const GTK_DIALOG_MODAL: c_int = 1;
pub const GTK_MESSAGE_INFO: c_int = 0;
pub const GTK_MESSAGE_WARNING: c_int = 1;
pub const GTK_MESSAGE_QUESTION: c_int = 2;
pub const GTK_BUTTONS_OK: c_int = 1;
pub const GTK_BUTTONS_YES_NO: c_int = 4;
pub const GTK_BUTTONS_OK_CANCEL: c_int = 5;
pub const GTK_RESPONSE_ACCEPT: c_int = -3;
pub const GTK_RESPONSE_OK: c_int = -5;
pub const GTK_RESPONSE_YES: c_int = -8;
pub const GTK_FILE_CHOOSER_ACTION_OPEN: c_int = 0;
pub const GTK_FILE_CHOOSER_ACTION_SAVE: c_int = 1;
pub const GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER: c_int = 2;

pub const GDK_POINTER_MOTION_MASK: c_int = 1 << 2;
pub const GDK_BUTTON_RELEASE_MASK: c_int = 1 << 9;
pub const GDK_KEY_PRESS_MASK: c_int = 1 << 10;
pub const GDK_LEAVE_NOTIFY_MASK: c_int = 1 << 13;
pub const GDK_FOCUS_CHANGE_MASK: c_int = 1 << 14;
pub const GDK_SCROLL_MASK: c_int = 1 << 21;
pub const GDK_BUTTON_PRESS: c_int = 4;
pub const GDK_SCROLL_UP: c_int = 0;
pub const GDK_SCROLL_DOWN: c_int = 1;
pub const GDK_SCROLL_SMOOTH: c_int = 4;
pub const GDK_HINT_MIN_SIZE: c_int = 1 << 1;
pub const GDK_GRAVITY_NORTH_WEST: c_int = 1;
pub const GDK_WINDOW_TYPE_HINT_COMBO: c_int = 12;

#[link(name = "cairo")]
extern "C" {
    pub fn cairo_image_surface_create_from_png_stream(
        read: cairo_read_func_t,
        closure: *mut c_void,
    ) -> *mut cairo_surface_t;
    pub fn cairo_surface_mark_dirty(surface: *mut cairo_surface_t);
    pub fn cairo_pattern_create_radial(
        cx0: c_double,
        cy0: c_double,
        radius0: c_double,
        cx1: c_double,
        cy1: c_double,
        radius1: c_double,
    ) -> *mut cairo_pattern_t;
    pub fn cairo_pattern_add_color_stop_rgba(
        pattern: *mut cairo_pattern_t,
        offset: c_double,
        red: c_double,
        green: c_double,
        blue: c_double,
        alpha: c_double,
    );
    pub fn cairo_pattern_destroy(pattern: *mut cairo_pattern_t);
    pub fn cairo_pattern_set_extend(pattern: *mut cairo_pattern_t, extend: std::ffi::c_int);
    pub fn cairo_pattern_set_filter(pattern: *mut cairo_pattern_t, filter: std::ffi::c_int);
    pub fn cairo_get_source(cr: *mut cairo_t) -> *mut cairo_pattern_t;
    pub fn cairo_set_source(cr: *mut cairo_t, source: *mut cairo_pattern_t);
}

#[link(name = "pango-1.0")]
extern "C" {
    pub fn pango_layout_set_alignment(layout: *mut PangoLayout, alignment: c_int);
}

#[link(name = "glib-2.0")]
extern "C" {
    pub fn g_slist_free(list: *mut GSList);
    pub fn g_date_time_new_utc(
        year: c_int,
        month: c_int,
        day: c_int,
        hour: c_int,
        minute: c_int,
        seconds: c_double,
    ) -> *mut GDateTime;
    pub fn g_date_time_to_local(datetime: *mut GDateTime) -> *mut GDateTime;
    pub fn g_date_time_unref(datetime: *mut GDateTime);
    pub fn g_date_time_get_year(datetime: *mut GDateTime) -> c_int;
    pub fn g_date_time_get_month(datetime: *mut GDateTime) -> c_int;
    pub fn g_date_time_get_day_of_month(datetime: *mut GDateTime) -> c_int;
    pub fn g_date_time_get_hour(datetime: *mut GDateTime) -> c_int;
    pub fn g_date_time_get_minute(datetime: *mut GDateTime) -> c_int;
    pub fn g_date_time_get_second(datetime: *mut GDateTime) -> c_int;
    pub fn g_set_prgname(prgname: *const c_char);
}

#[link(name = "gobject-2.0")]
extern "C" {
    pub fn g_object_set_data_full(
        object: gpointer,
        key: *const c_char,
        data: gpointer,
        destroy: Option<GDestroyNotify>,
    );
    pub fn g_object_get_data(object: gpointer, key: *const c_char) -> gpointer;
}

#[cfg(feature = "gtk")]
#[link(name = "gdk-3")]
extern "C" {
    pub fn gdk_event_get_root_coords(
        event: *const GdkEvent,
        x_root: *mut c_double,
        y_root: *mut c_double,
    ) -> gboolean;
    pub fn gdk_event_get_event_type(event: *const GdkEvent) -> c_int;
    pub fn gdk_event_get_time(event: *const GdkEvent) -> c_uint;
    pub fn gdk_event_get_state(event: *const GdkEvent, state: *mut c_uint) -> gboolean;
    pub fn gdk_event_get_keyval(event: *const GdkEvent, keyval: *mut c_uint) -> gboolean;
    pub fn gdk_event_get_keycode(event: *const GdkEvent, keycode: *mut u16) -> gboolean;
    pub fn gdk_event_get_scroll_direction(
        event: *const GdkEvent,
        direction: *mut c_int,
    ) -> gboolean;
    pub fn gdk_event_get_scroll_deltas(
        event: *const GdkEvent,
        delta_x: *mut c_double,
        delta_y: *mut c_double,
    ) -> gboolean;
    pub fn gdk_keyval_to_unicode(keyval: c_uint) -> c_uint;
    pub fn gdk_window_get_origin(window: *mut GdkWindow, x: *mut c_int, y: *mut c_int) -> c_int;
    pub fn gdk_display_get_monitor_at_window(
        display: *mut GdkDisplay,
        window: *mut GdkWindow,
    ) -> *mut GdkMonitor;
}

#[cfg(feature = "gtk")]
#[link(name = "gtk-3")]
extern "C" {
    pub fn gtk_widget_destroy(widget: *mut GtkWidget);
    pub fn gtk_widget_set_size_request(widget: *mut GtkWidget, width: c_int, height: c_int);
    pub fn gtk_widget_get_allocated_width(widget: *mut GtkWidget) -> c_int;
    pub fn gtk_widget_get_allocated_height(widget: *mut GtkWidget) -> c_int;
    pub fn gtk_widget_set_sensitive(widget: *mut GtkWidget, sensitive: gboolean);
    pub fn gtk_widget_grab_focus(widget: *mut GtkWidget);
    pub fn gtk_widget_has_focus(widget: *mut GtkWidget) -> gboolean;
    pub fn gtk_widget_get_style_context(widget: *mut GtkWidget) -> *mut GtkStyleContext;
    pub fn gtk_style_context_add_class(context: *mut GtkStyleContext, class_name: *const c_char);
    pub fn gtk_style_context_lookup_color(
        context: *mut GtkStyleContext,
        color_name: *const c_char,
        color: *mut GdkRGBA,
    ) -> gboolean;
    pub fn gtk_style_context_add_provider_for_screen(
        screen: *mut GdkScreen,
        provider: *mut GtkCssProvider,
        priority: c_uint,
    );
    pub fn gtk_css_provider_new() -> *mut GtkCssProvider;
    pub fn gtk_css_provider_load_from_data(
        provider: *mut GtkCssProvider,
        data: *const c_char,
        length: isize,
        error: *mut gpointer,
    ) -> gboolean;

    pub fn gtk_window_set_title(window: *mut GtkWidget, title: *const c_char);
    pub fn gtk_window_set_default_size(window: *mut GtkWidget, width: c_int, height: c_int);
    pub fn gtk_window_set_resizable(window: *mut GtkWidget, resizable: gboolean);
    pub fn gtk_window_set_decorated(window: *mut GtkWidget, setting: gboolean);
    pub fn gtk_window_maximize(window: *mut GtkWidget);
    pub fn gtk_window_set_transient_for(window: *mut GtkWidget, parent: *mut GtkWidget);
    pub fn gtk_window_set_type_hint(window: *mut GtkWidget, hint: c_int);
    pub fn gtk_window_set_geometry_hints(
        window: *mut GtkWidget,
        geometry_widget: *mut GtkWidget,
        geometry: *const GdkGeometry,
        geometry_mask: c_int,
    );
    pub fn gtk_window_set_focus(window: *mut GtkWidget, focus: *mut GtkWidget);
    pub fn gtk_window_get_focus(window: *mut GtkWidget) -> *mut GtkWidget;
    pub fn gtk_window_is_active(window: *mut GtkWidget) -> gboolean;
    pub fn gtk_container_add(container: *mut GtkWidget, widget: *mut GtkWidget);

    pub fn gtk_layout_new(hadjustment: gpointer, vadjustment: gpointer) -> *mut GtkWidget;
    pub fn gtk_layout_put(layout: *mut GtkWidget, child: *mut GtkWidget, x: c_int, y: c_int);
    pub fn gtk_layout_move(layout: *mut GtkWidget, child: *mut GtkWidget, x: c_int, y: c_int);

    pub fn gtk_entry_new() -> *mut GtkWidget;
    pub fn gtk_entry_set_text(entry: *mut GtkWidget, text: *const c_char);
    pub fn gtk_entry_get_text(entry: *mut GtkWidget) -> *const c_char;
    pub fn gtk_entry_set_placeholder_text(entry: *mut GtkWidget, text: *const c_char);
    pub fn gtk_entry_set_has_frame(entry: *mut GtkWidget, setting: gboolean);
    pub fn gtk_entry_set_width_chars(entry: *mut GtkWidget, n_chars: c_int);
    pub fn gtk_editable_get_selection_bounds(
        editable: *mut GtkWidget,
        start: *mut c_int,
        end: *mut c_int,
    ) -> gboolean;
    pub fn gtk_editable_get_position(editable: *mut GtkWidget) -> c_int;
    pub fn gtk_editable_set_position(editable: *mut GtkWidget, position: c_int);
    pub fn gtk_editable_delete_text(editable: *mut GtkWidget, start: c_int, end: c_int);
    pub fn gtk_editable_insert_text(
        editable: *mut GtkWidget,
        text: *const c_char,
        length: c_int,
        position: *mut c_int,
    );

    pub fn gtk_message_dialog_new(
        parent: *mut GtkWidget,
        flags: c_int,
        message_type: c_int,
        buttons: c_int,
        format: *const c_char,
        ...
    ) -> *mut GtkWidget;
    pub fn gtk_dialog_run(dialog: *mut GtkWidget) -> c_int;
    pub fn gtk_file_chooser_native_new(
        title: *const c_char,
        parent: *mut GtkWidget,
        action: c_int,
        accept_label: *const c_char,
        cancel_label: *const c_char,
    ) -> gpointer;
    pub fn gtk_native_dialog_run(dialog: gpointer) -> c_int;
    pub fn gtk_file_chooser_set_select_multiple(chooser: gpointer, select_multiple: gboolean);
    pub fn gtk_file_chooser_set_do_overwrite_confirmation(chooser: gpointer, setting: gboolean);
    pub fn gtk_file_chooser_set_current_name(chooser: gpointer, name: *const c_char);
    pub fn gtk_file_chooser_set_current_folder(
        chooser: gpointer,
        filename: *const c_char,
    ) -> gboolean;
    pub fn gtk_file_chooser_add_filter(chooser: gpointer, filter: *mut GtkFileFilter);
    pub fn gtk_file_chooser_get_filenames(chooser: gpointer) -> *mut GSList;
    pub fn gtk_file_filter_new() -> *mut GtkFileFilter;
    pub fn gtk_file_filter_set_name(filter: *mut GtkFileFilter, name: *const c_char);
    pub fn gtk_file_filter_add_pattern(filter: *mut GtkFileFilter, pattern: *const c_char);
    pub fn gtk_color_chooser_dialog_new(
        title: *const c_char,
        parent: *mut GtkWidget,
    ) -> *mut GtkWidget;
    pub fn gtk_color_chooser_set_rgba(chooser: *mut GtkWidget, color: *const GdkRGBA);
    pub fn gtk_color_chooser_get_rgba(chooser: *mut GtkWidget, color: *mut GdkRGBA);
    pub fn gtk_color_chooser_set_use_alpha(chooser: *mut GtkWidget, use_alpha: gboolean);

    pub fn gtk_menu_new() -> *mut GtkWidget;
    pub fn gtk_menu_item_new_with_label(label: *const c_char) -> *mut GtkWidget;
    pub fn gtk_menu_shell_append(menu_shell: *mut GtkWidget, child: *mut GtkWidget);
    pub fn gtk_menu_popup_at_pointer(menu: *mut GtkWidget, trigger_event: *const GdkEvent);
    pub fn gtk_menu_popup_at_rect(
        menu: *mut GtkWidget,
        rect_window: *mut GdkWindow,
        rect: *const GdkRectangle,
        rect_anchor: c_int,
        menu_anchor: c_int,
        trigger_event: *const GdkEvent,
    );
    pub fn gtk_menu_attach_to_widget(
        menu: *mut GtkWidget,
        attach_widget: *mut GtkWidget,
        detacher: gpointer,
    );
    pub fn gtk_widget_get_toplevel(widget: *mut GtkWidget) -> *mut GtkWidget;
    pub fn gtk_entry_grab_focus_without_selecting(entry: *mut GtkWidget);
    pub fn gtk_widget_get_visible(widget: *mut GtkWidget) -> gboolean;
    pub fn gtk_widget_show_all(widget: *mut GtkWidget);
    pub fn gtk_widget_size_allocate(widget: *mut GtkWidget, allocation: *const GdkRectangle);
}

#[link(name = "gobject-2.0")]
extern "C" {
    pub fn g_object_ref_sink(object: gpointer) -> gpointer;
}

/// キーの位置と，配列の組と段(gdk/gdkkeys.h の GdkKeymapKey)
#[repr(C)]
pub struct GdkKeymapKey {
    pub keycode: c_uint,
    pub group: c_int,
    pub level: c_int,
}

#[cfg(feature = "gtk")]
#[link(name = "gdk-3")]
extern "C" {
    pub fn gdk_keymap_lookup_key(keymap: *mut GdkKeymap, key: *const GdkKeymapKey) -> c_uint;
}

#[cfg(feature = "gtk")]
#[link(name = "gtk-3")]
extern "C" {
    pub fn gtk_widget_create_pango_layout(
        widget: *mut GtkWidget,
        text: *const c_char,
    ) -> *mut PangoLayout;
}

#[link(name = "pango-1.0")]
extern "C" {
    pub fn pango_layout_get_pixel_size(
        layout: *mut PangoLayout,
        width: *mut c_int,
        height: *mut c_int,
    );
}

// MARK: - ポインタの位置(パレットと手書きのウィンドウ)

#[repr(C)]
pub struct GdkSeat {
    _private: [u8; 0],
}
#[repr(C)]
pub struct GdkDevice {
    _private: [u8; 0],
}

pub const GDK_SMOOTH_SCROLL_MASK: c_int = 1 << 23;

#[cfg(feature = "gtk")]
#[link(name = "gdk-3")]
extern "C" {
    pub fn gdk_display_get_default_seat(display: *mut GdkDisplay) -> *mut GdkSeat;
    pub fn gdk_seat_get_pointer(seat: *mut GdkSeat) -> *mut GdkDevice;
    pub fn gdk_device_get_position(
        device: *mut GdkDevice,
        screen: *mut *mut GdkScreen,
        x: *mut c_int,
        y: *mut c_int,
    );
}

// MARK: - 手書きのウィンドウ(候補の行の端を薄れさせる塗り・枠をつかむときのポインタの形)と，手書き認識(Zinnia)を実行時に読み込む関数

#[repr(C)]
pub struct GdkCursor {
    _private: [u8; 0],
}

pub const RTLD_NOW: c_int = 2;

#[link(name = "cairo")]
extern "C" {
    pub fn cairo_pattern_create_linear(
        x0: c_double,
        y0: c_double,
        x1: c_double,
        y1: c_double,
    ) -> *mut cairo_pattern_t;
}

#[cfg(feature = "gtk")]
#[link(name = "gdk-3")]
extern "C" {
    pub fn gdk_cursor_new_from_name(
        display: *mut GdkDisplay,
        name: *const c_char,
    ) -> *mut GdkCursor;
    pub fn gdk_window_set_cursor(window: *mut GdkWindow, cursor: *mut GdkCursor);
}

// dlfcn.h．Rust の標準ライブラリが libc(と古い glibc の libdl)をつないでいるので，つなぐ先は書かない
extern "C" {
    pub fn dlopen(filename: *const c_char, flags: c_int) -> *mut c_void;
    pub fn dlsym(handle: *mut c_void, symbol: *const c_char) -> *mut c_void;
}

/// セッションの D-Bus と GSettings で受け渡す値
#[cfg(feature = "gtk")]
#[repr(C)]
pub struct GVariant {
    _private: [u8; 0],
}

#[cfg(feature = "gtk")]
#[link(name = "glib-2.0")]
extern "C" {
    pub fn g_variant_ref_sink(value: *mut GVariant) -> *mut GVariant;
    pub fn g_variant_unref(value: *mut GVariant);
    pub fn g_variant_get_type_string(value: *mut GVariant) -> *const c_char;
    pub fn g_variant_n_children(value: *mut GVariant) -> usize;
    pub fn g_variant_get_child_value(value: *mut GVariant, index: usize) -> *mut GVariant;
    pub fn g_variant_get_string(value: *mut GVariant, length: *mut usize) -> *const c_char;
    pub fn g_variant_get_boolean(value: *mut GVariant) -> gboolean;
    pub fn g_variant_new_string(string: *const c_char) -> *mut GVariant;
    pub fn g_variant_new_boolean(value: gboolean) -> *mut GVariant;
    pub fn g_variant_new_tuple(children: *const *mut GVariant, count: usize) -> *mut GVariant;
    /// child_type は GVariantType(型を表す文字列と同じ表し方)
    pub fn g_variant_new_array(
        child_type: *const c_char,
        children: *const *mut GVariant,
        count: usize,
    ) -> *mut GVariant;
}

#[cfg(feature = "gtk")]
#[link(name = "gio-2.0")]
extern "C" {
    pub fn g_settings_get_value(settings: *mut GSettings, key: *const c_char) -> *mut GVariant;
    pub fn g_settings_set_value(
        settings: *mut GSettings,
        key: *const c_char,
        value: *mut GVariant,
    ) -> gboolean;
    pub fn g_settings_sync();
    pub fn g_bus_get_sync(bus: c_int, cancellable: gpointer, error: gpointer) -> gpointer;
    pub fn g_dbus_connection_call_sync(
        connection: gpointer,
        bus_name: *const c_char,
        object_path: *const c_char,
        interface_name: *const c_char,
        method_name: *const c_char,
        parameters: *mut GVariant,
        reply_type: *const c_char,
        flags: c_int,
        timeout: c_int,
        cancellable: gpointer,
        error: gpointer,
    ) -> *mut GVariant;
}
