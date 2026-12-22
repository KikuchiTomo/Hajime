#include "shellpopup.h"

#include <algorithm>
#include <utility>

namespace hajime {
namespace {

constexpr const char *BUS_NAME = "men.haji.IME.Shell";
constexpr const char *OBJECT_PATH = "/men/haji/IME/Shell";
constexpr const char *INTERFACE = "men.haji.IME.Shell";
// 画像の 1 画素のバイト数(B・G・R・A)
constexpr uint32_t BYTES_PER_PIXEL = 4;
// 拡張に頼む拡大率の上限(ブリッジが描ける上限と同じ)
constexpr uint32_t MAXIMUM_SCALE = 4;

} // namespace

ShellPopup::ShellPopup(std::function<void(double, double)> pressed, std::function<void()> applicationChanged)
    : pressed_(std::move(pressed)), applicationChanged_(std::move(applicationChanged)), cancellable_(g_cancellable_new()) {
    // 拡張が居なくても起こさない(拡張は GNOME Shell の中で動く)．居るか・拡大率は，つないだあとに知らせで受け取る
    g_dbus_proxy_new_for_bus(G_BUS_TYPE_SESSION, G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START, nullptr, BUS_NAME, OBJECT_PATH, INTERFACE, cancellable_,
                             created, this);
}

ShellPopup::~ShellPopup() {
    g_cancellable_cancel(cancellable_);
    g_object_unref(cancellable_);
    if (proxy_ != nullptr) {
        g_signal_handlers_disconnect_by_data(proxy_, this);
        g_object_unref(proxy_);
    }
}

void ShellPopup::created(GObject *, GAsyncResult *result, gpointer data) {
    g_autoptr(GError) error = nullptr;
    GDBusProxy *proxy = g_dbus_proxy_new_for_bus_finish(result, &error);
    if (proxy == nullptr) {
        // 取りやめたとき(この接続を壊したあと)は data が指す先が無いので，触らない
        return;
    }
    auto *self = static_cast<ShellPopup *>(data);
    self->proxy_ = proxy;
    g_signal_connect(proxy, "g-signal", G_CALLBACK(signalled), self);
    g_signal_connect(proxy, "g-properties-changed", G_CALLBACK(changed), self);
}

void ShellPopup::changed(GDBusProxy *, GVariant *properties, const gchar *const *, gpointer data) {
    auto *self = static_cast<ShellPopup *>(data);
    g_autoptr(GVariant) application = g_variant_lookup_value(properties, "Application", G_VARIANT_TYPE_STRING);
    if (application != nullptr && self->applicationChanged_) {
        self->applicationChanged_();
    }
}

void ShellPopup::signalled(GDBusProxy *, const gchar *, const gchar *signal, GVariant *parameters, gpointer data) {
    auto *self = static_cast<ShellPopup *>(data);
    if (g_strcmp0(signal, "Pressed") != 0 || !g_variant_is_of_type(parameters, G_VARIANT_TYPE("(dd)"))) {
        return;
    }
    gdouble x = 0;
    gdouble y = 0;
    g_variant_get(parameters, "(dd)", &x, &y);
    if (self->pressed_) {
        self->pressed_(x, y);
    }
}

bool ShellPopup::available() const {
    if (proxy_ == nullptr) {
        return false;
    }
    g_autofree gchar *owner = g_dbus_proxy_get_name_owner(proxy_);
    return owner != nullptr;
}

uint32_t ShellPopup::scale() const {
    if (proxy_ == nullptr) {
        return 1;
    }
    g_autoptr(GVariant) value = g_dbus_proxy_get_cached_property(proxy_, "Scale");
    if (value == nullptr || !g_variant_is_of_type(value, G_VARIANT_TYPE_INT32)) {
        return 1;
    }
    return static_cast<uint32_t>(std::clamp<gint32>(g_variant_get_int32(value), 1, static_cast<gint32>(MAXIMUM_SCALE)));
}

std::string ShellPopup::application() const { return property("Application"); }

std::string ShellPopup::window() const { return property("Window"); }

std::string ShellPopup::property(const char *name) const {
    if (proxy_ == nullptr) {
        return {};
    }
    g_autoptr(GVariant) value = g_dbus_proxy_get_cached_property(proxy_, name);
    if (value == nullptr || !g_variant_is_of_type(value, G_VARIANT_TYPE_STRING)) {
        return {};
    }
    return g_variant_get_string(value, nullptr);
}

void ShellPopup::show(const HajimePicture &picture, uint32_t scale, bool follows) {
    if (proxy_ == nullptr || picture.pixels == nullptr || picture.width == 0 || picture.height == 0 ||
        picture.stride != picture.width * BYTES_PER_PIXEL) {
        hide();
        return;
    }
    const gsize size = static_cast<gsize>(picture.stride) * picture.height;
    GVariant *pixels = g_variant_new_fixed_array(G_VARIANT_TYPE_BYTE, picture.pixels, size, sizeof(guint8));
    g_dbus_proxy_call(proxy_, "Show",
                      g_variant_new("(@ayiii(iiii)b)", pixels, static_cast<gint32>(picture.width), static_cast<gint32>(picture.height),
                                    static_cast<gint32>(scale), picture.body.x, picture.body.y, picture.body.width, picture.body.height,
                                    follows ? TRUE : FALSE),
                      G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, nullptr, nullptr, nullptr);
}

void ShellPopup::begin() {
    if (proxy_ == nullptr) {
        return;
    }
    g_dbus_proxy_call(proxy_, "Begin", nullptr, G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, nullptr, nullptr, nullptr);
}

void ShellPopup::announce(const char *text) {
    if (proxy_ == nullptr || text == nullptr || text[0] == '\0') {
        return;
    }
    g_dbus_proxy_call(proxy_, "Announce", g_variant_new("(s)", text), G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, nullptr, nullptr, nullptr);
}

void ShellPopup::hide() {
    if (proxy_ == nullptr) {
        return;
    }
    g_dbus_proxy_call(proxy_, "Hide", nullptr, G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, nullptr, nullptr, nullptr);
}

} // namespace hajime
