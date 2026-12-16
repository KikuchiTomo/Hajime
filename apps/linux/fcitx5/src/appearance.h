#pragma once

// デスクトップの外観の設定(ライト・ダーク，コントラストを上げる設定，アニメーション効果)を，デスクトップのポータル
// (xdg-desktop-portal の Settings)から読む．Wayland の入力位置のウィンドウの画像を，候補ウィンドウと同じく外観に合わせるのに使う．
// ポータルが無いデスクトップでは，何も知らせない(既定の外観のまま)

#include <functional>
#include <memory>
#include <string>
#include <vector>

#include <fcitx-utils/dbus/bus.h>
#include <fcitx-utils/dbus/message.h>

namespace hajime {

struct DesktopAppearance {
    bool dark = false;
    bool highContrast = false;
    // アニメーション効果がオフ
    bool reduceMotion = false;
};

class PortalAppearance {
public:
    // changed は，設定を読めたときと，設定が変わったときに呼ばれる
    PortalAppearance(fcitx::dbus::Bus *bus, std::function<void(const DesktopAppearance &)> changed);

private:
    void read(const char *group, const char *key);
    // value は，値を包んだ入れ物(variant)の手前まで読んだ知らせ・返事
    void apply(const std::string &group, const std::string &key, fcitx::dbus::Message &value);

    fcitx::dbus::Bus *bus_;
    std::function<void(const DesktopAppearance &)> changed_;
    DesktopAppearance appearance_;
    // アニメーション効果がオフという設定(GNOME の enable-animations と，KDE の速さ 0)．どちらかがオフなら動かさない
    bool animationsOff_ = false;
    bool durationZero_ = false;
    std::vector<std::unique_ptr<fcitx::dbus::Slot>> calls_;
    std::unique_ptr<fcitx::dbus::Slot> match_;
};

} // namespace hajime
