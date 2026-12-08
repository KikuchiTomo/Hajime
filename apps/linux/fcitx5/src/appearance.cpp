#include "appearance.h"

#include <cstdint>
#include <utility>

#include <fcitx-utils/dbus/matchrule.h>
#include <fcitx-utils/dbus/message.h>

namespace hajime {
namespace {

constexpr const char *PORTAL_SERVICE = "org.freedesktop.portal.Desktop";
constexpr const char *PORTAL_PATH = "/org/freedesktop/portal/desktop";
constexpr const char *SETTINGS_INTERFACE = "org.freedesktop.portal.Settings";
// どのデスクトップでも同じ名前で読める外観の設定と，GNOME の設定(GTK のアプリが見るもの．KDE なども同じ名前で答える)
constexpr const char *APPEARANCE_GROUP = "org.freedesktop.appearance";
constexpr const char *COLOR_SCHEME_KEY = "color-scheme";
constexpr const char *CONTRAST_KEY = "contrast";
constexpr const char *INTERFACE_GROUP = "org.gnome.desktop.interface";
constexpr const char *ANIMATIONS_KEY = "enable-animations";
// color-scheme の「ダークを好む」と，contrast の「コントラストを上げる」
constexpr uint32_t PREFER_DARK = 1;
constexpr uint32_t HIGH_CONTRAST = 1;
// 返事を待つ時間(マイクロ秒)
constexpr uint64_t TIMEOUT = 1000000;
// 値を包む入れ物を開ける回数の上限(Read は値を二重に包んで返す)
constexpr int MAXIMUM_NESTING = 4;

} // namespace

PortalAppearance::PortalAppearance(fcitx::dbus::Bus *bus, std::function<void(const DesktopAppearance &)> changed)
    : bus_(bus), changed_(std::move(changed)) {
    if (bus_ == nullptr) {
        return;
    }
    match_ = bus_->addMatch(fcitx::dbus::MatchRule(PORTAL_SERVICE, PORTAL_PATH, SETTINGS_INTERFACE, "SettingChanged"),
                            [this](fcitx::dbus::Message &message) {
                                if (message.signature() != "ssv") {
                                    return true;
                                }
                                std::string group;
                                std::string key;
                                fcitx::dbus::Variant value;
                                message >> group >> key >> value;
                                apply(group, key, std::move(value));
                                return true;
                            });
    read(APPEARANCE_GROUP, COLOR_SCHEME_KEY);
    read(APPEARANCE_GROUP, CONTRAST_KEY);
    read(INTERFACE_GROUP, ANIMATIONS_KEY);
}

void PortalAppearance::read(const char *group, const char *key) {
    auto call = bus_->createMethodCall(PORTAL_SERVICE, PORTAL_PATH, SETTINGS_INTERFACE, "Read");
    call << group << key;
    calls_.push_back(call.callAsync(TIMEOUT, [this, group = std::string(group), key = std::string(key)](fcitx::dbus::Message &reply) {
        // 入り口が無い・その設定を持たないデスクトップでは，誤りが返る．既定のままにする
        if (reply.isError() || reply.signature() != "v") {
            return true;
        }
        fcitx::dbus::Variant value;
        reply >> value;
        apply(group, key, std::move(value));
        return true;
    }));
}

void PortalAppearance::apply(const std::string &group, const std::string &key, fcitx::dbus::Variant value) {
    for (int depth = 0; depth < MAXIMUM_NESTING && value.signature() == "v"; ++depth) {
        value = fcitx::dbus::Variant(value.dataAs<fcitx::dbus::Variant>());
    }
    if (group == APPEARANCE_GROUP && key == COLOR_SCHEME_KEY && value.signature() == "u") {
        appearance_.dark = value.dataAs<uint32_t>() == PREFER_DARK;
    } else if (group == APPEARANCE_GROUP && key == CONTRAST_KEY && value.signature() == "u") {
        appearance_.highContrast = value.dataAs<uint32_t>() == HIGH_CONTRAST;
    } else if (group == INTERFACE_GROUP && key == ANIMATIONS_KEY && value.signature() == "b") {
        appearance_.reduceMotion = !value.dataAs<bool>();
    } else {
        return;
    }
    if (changed_) {
        changed_(appearance_);
    }
}

} // namespace hajime
