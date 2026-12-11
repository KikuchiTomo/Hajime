#include "appearance.h"

#include <cstdint>
#include <cstdlib>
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
// KDE のアニメーションの速さ(文字で書いた数．0 ならアニメーション効果がオフ)．KDE のポータルは enable-animations を答えない
constexpr const char *KDE_GROUP = "org.kde.kdeglobals.KDE";
constexpr const char *KDE_ANIMATION_KEY = "AnimationDurationFactor";
// color-scheme の「ダークを好む」と，contrast の「コントラストを上げる」
constexpr uint32_t PREFER_DARK = 1;
constexpr uint32_t HIGH_CONTRAST = 1;
// 返事を待つ時間(マイクロ秒)．ログインの直後は，ポータルのプログラムが起動し終えるまで時間がかかる(待つあいだも Fcitx 5 は止まらない)
constexpr uint64_t TIMEOUT = 30000000;
// 値を包む入れ物を開ける回数の上限(Read は値を二重に包んで返す)
constexpr int MAXIMUM_NESTING = 4;
// D-Bus の型の印(入れ物)と，型の書き方(入れ物，符号なし 32 ビットの数，真偽)
constexpr char VARIANT_TYPE = 'v';
constexpr const char *VARIANT_SIGNATURE = "v";
constexpr const char *UINT32_SIGNATURE = "u";
constexpr const char *BOOLEAN_SIGNATURE = "b";
constexpr const char *STRING_SIGNATURE = "s";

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
                                message >> group >> key;
                                apply(group, key, message);
                                return true;
                            });
    read(APPEARANCE_GROUP, COLOR_SCHEME_KEY);
    read(APPEARANCE_GROUP, CONTRAST_KEY);
    read(INTERFACE_GROUP, ANIMATIONS_KEY);
    read(KDE_GROUP, KDE_ANIMATION_KEY);
}

void PortalAppearance::read(const char *group, const char *key) {
    auto call = bus_->createMethodCall(PORTAL_SERVICE, PORTAL_PATH, SETTINGS_INTERFACE, "Read");
    call << group << key;
    calls_.push_back(call.callAsync(TIMEOUT, [this, group = std::string(group), key = std::string(key)](fcitx::dbus::Message &reply) {
        // ポータルが無い・その設定を持たないデスクトップでは，誤りが返る．既定のままにする
        if (reply.isError() || reply.signature() != "v") {
            return true;
        }
        apply(group, key, reply);
        return true;
    }));
}

void PortalAppearance::apply(const std::string &group, const std::string &key, fcitx::dbus::Message &value) {
    // 値を包んだ入れ物を開けていく(Read は二重に包んで返す)．入れ物を扱う型(Variant)のヘッダーは，Fcitx 5 の開発用パッケージに
    // 入っていない版がある(Ubuntu 22.04)ので，知らせを直に読む．
    // 型を覗く peekType は，入れ物でない値では落ちる(中身の型が無い)．呼ぶのは次が入れ物と分かっているときだけにして，
    // 値の型は，それを包む入れ物の中身の型で知る
    std::string type;
    for (int depth = 0; depth < MAXIMUM_NESTING; ++depth) {
        const auto container = value.peekType();
        if (container.first != VARIANT_TYPE) {
            return;
        }
        if (!(value >> fcitx::dbus::Container(fcitx::dbus::Container::Type::Variant, fcitx::dbus::Signature(container.second)))) {
            return;
        }
        if (container.second != VARIANT_SIGNATURE) {
            type = container.second;
            break;
        }
    }
    if (group == APPEARANCE_GROUP && key == COLOR_SCHEME_KEY && type == UINT32_SIGNATURE) {
        uint32_t scheme = 0;
        value >> scheme;
        appearance_.dark = scheme == PREFER_DARK;
    } else if (group == APPEARANCE_GROUP && key == CONTRAST_KEY && type == UINT32_SIGNATURE) {
        uint32_t contrast = 0;
        value >> contrast;
        appearance_.highContrast = contrast == HIGH_CONTRAST;
    } else if (group == INTERFACE_GROUP && key == ANIMATIONS_KEY && type == BOOLEAN_SIGNATURE) {
        bool animations = true;
        value >> animations;
        animationsOff_ = !animations;
    } else if (group == KDE_GROUP && key == KDE_ANIMATION_KEY && type == STRING_SIGNATURE) {
        std::string factor;
        value >> factor;
        char *end = nullptr;
        const double number = std::strtod(factor.c_str(), &end);
        // 数として読めたときだけ見る
        durationZero_ = end != factor.c_str() && number == 0.0;
    } else {
        return;
    }
    appearance_.reduceMotion = animationsOff_ || durationZero_;
    if (changed_) {
        changed_(appearance_);
    }
}

} // namespace hajime
