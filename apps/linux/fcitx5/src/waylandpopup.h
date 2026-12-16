// Wayland の入力欄に出す，入力位置のウィンドウ．候補ウィンドウと同じ画像(Rust のブリッジが描く)を，入力メソッドだけが作れる
// ウィンドウ(zwp_input_popup_surface_v2)に貼る．置く場所はコンポジターが入力位置に合わせて決める(docs/dev/adr/0012-linux.md)．
//
// Wayland では，ほかのアプリの入力位置にウィンドウを置けるのは入力メソッド(Fcitx 5 の waylandim)だけなので，候補ウィンドウの
// プロセス(hajime-candidate-ui)はウィンドウを出せない．Fcitx 5 の標準の候補のウィンドウ(classicui)と同じく，Fcitx 5 の wayland のモジュールから
// 画面との接続(wl_display)を，waylandim から入力メソッドのインターフェース(zwp_input_method_v2)を借りて，このアドオンがウィンドウを持つ．
// インターフェースを借りられない(GNOME・KDE Plasma など zwp_input_method_v2 の無いコンポジター，アプリの側で候補を描く入力欄)ときは使わない
#ifndef HAJIME_FCITX5_WAYLANDPOPUP_H
#define HAJIME_FCITX5_WAYLANDPOPUP_H

#include <functional>
#include <map>
#include <memory>
#include <string>

#include <fcitx-utils/event.h>
#include <fcitx-utils/trackableobject.h>
#include <fcitx/addoninstance.h>
#include <fcitx/inputcontext.h>
#include <fcitx/instance.h>

#include "hajime_bridge.h"

struct wl_display;

namespace hajime {

class WaylandPopup {
public:
    // chosen は，ウィンドウの中の候補を押してエンジンに知らせたあとに呼ぶ(続きの wake を送ってもらう)
    WaylandPopup(fcitx::Instance *instance, HajimeBridge *bridge, std::function<void(fcitx::InputContext *)> chosen);
    ~WaylandPopup();
    WaylandPopup(const WaylandPopup &) = delete;
    WaylandPopup &operator=(const WaylandPopup &) = delete;

    // この入力欄に入力位置のウィンドウを出せるか(Wayland の入力メソッドのインターフェースの入力欄で，画面との接続と描く層を使える)
    bool available(fcitx::InputContext *inputContext);
    // 届いた候補の指示を取り込んで，ウィンドウを出し直す(出すものが無ければ隠す)
    void present(fcitx::InputContext *inputContext);
    void hide();

    // 画面との接続 1 本ぶんの，ウィンドウと入力のオブジェクト(waylandpopup.cpp)
    class Connection;

private:
    friend class Connection;

    // wayland のモジュールと waylandim を探して，画面との接続ができた・切れたという知らせを受け取り始める
    void connectModules();
    Connection *connection(fcitx::InputContext *inputContext);
    // 出しているウィンドウを，同じ入力欄に描き直す(画面の拡大率が変わった・前のフレームを出し終えた)
    void redraw();
    // ウィンドウの (x, y)(論理ピクセル)を押した
    void click(double x, double y);
    // モード表示を消す時刻に，描き直しを予約する
    void scheduleExpiry();
    // ウィンドウを出したあと，コンポジターにウィンドウを置き直させる(step 回目の予約)
    void scheduleSettle(size_t step);

    fcitx::Instance *instance_;
    HajimeBridge *bridge_;
    std::function<void(fcitx::InputContext *)> chosen_;
    // 環境変数 HAJIME_WAYLAND_POPUP=0 で止めたか
    bool disabled_ = false;
    fcitx::AddonInstance *waylandim_ = nullptr;
    // 画面との接続ができた・切れたという知らせの登録(型は wayland のモジュールのヘッダーにあるので，ここでは持ち主だけを持つ)
    std::shared_ptr<void> createdCallback_;
    std::shared_ptr<void> closedCallback_;
    // 画面との接続(名前ごと．ふつうは 1 本)
    std::map<std::string, std::unique_ptr<Connection>> connections_;
    // ウィンドウを出している入力欄と，その接続
    fcitx::TrackableObjectReference<fcitx::InputContext> shownFor_;
    Connection *shownOn_ = nullptr;
    std::unique_ptr<fcitx::EventSourceTime> expiryEvent_;
    // ウィンドウを置き直させる予約と，何回目か
    std::unique_ptr<fcitx::EventSourceTime> settleEvent_;
    size_t settleStep_ = 0;
};

} // namespace hajime

#endif
