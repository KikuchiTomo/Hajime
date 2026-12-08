//! cairo・pango・fontconfig・GLib の C の関数の宣言．使うものだけを書く．
//! 型と引数は各ライブラリのヘッダー(cairo.h・pango/*.h・fontconfig/fontconfig.h・glib-object.h)のとおり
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
pub const CAIRO_STATUS_SUCCESS: c_int = 0;
pub const CAIRO_OPERATOR_CLEAR: c_int = 0;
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
#[derive(Clone, Copy, Default)]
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

#[link(name = "gtk-3")]
extern "C" {
    pub fn gtk_init_check(argc: *mut c_int, argv: *mut *mut *mut c_char) -> gboolean;
    pub fn gtk_main();
    pub fn gtk_main_quit();
    pub fn gtk_window_new(window_type: c_int) -> *mut GtkWidget;
    pub fn gtk_window_set_accept_focus(window: *mut GtkWidget, setting: gboolean);
    pub fn gtk_window_set_focus_on_map(window: *mut GtkWidget, setting: gboolean);
    pub fn gtk_window_set_keep_above(window: *mut GtkWidget, setting: gboolean);
    pub fn gtk_window_move(window: *mut GtkWidget, x: c_int, y: c_int);
    pub fn gtk_window_resize(window: *mut GtkWidget, width: c_int, height: c_int);
    pub fn gtk_widget_set_app_paintable(widget: *mut GtkWidget, app_paintable: gboolean);
    pub fn gtk_widget_set_visual(widget: *mut GtkWidget, visual: *mut GdkVisual);
    pub fn gtk_widget_add_events(widget: *mut GtkWidget, events: c_int);
    pub fn gtk_widget_realize(widget: *mut GtkWidget);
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
