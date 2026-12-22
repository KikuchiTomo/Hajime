// Hajime IME の Fcitx 5 のアドオン．キーを Rust のブリッジ(bridge/)に渡し，返ってきた入力中の文字・確定・候補の一覧を Fcitx 5 に出す．
// 入力の状態・候補・補正はすべてエンジン(hajime-engine-host)が決める(docs/dev/adr/0012-linux.md)
#ifndef HAJIME_FCITX5_ENGINE_H
#define HAJIME_FCITX5_ENGINE_H

#include <memory>
#include <optional>
#include <string>
#include <vector>

#include <fcitx-utils/event.h>
#include <fcitx-utils/handlertable.h>
#include <fcitx-utils/trackableobject.h>
#include <fcitx/action.h>
#include <fcitx/addonfactory.h>
#include <fcitx/addonmanager.h>
#include <fcitx/event.h>
#include <fcitx/inputcontext.h>
#include <fcitx/inputmethodengine.h>
#include <fcitx/instance.h>

#include "hajime_bridge.h"

#ifdef HAJIME_PORTAL_APPEARANCE
#include "appearance.h"
#endif
#ifdef HAJIME_WAYLAND_POPUP
#include "waylandpopup.h"
#endif

namespace hajime {

class Engine : public fcitx::InputMethodEngineV2 {
public:
    explicit Engine(fcitx::Instance *instance);
    ~Engine() override;

    void keyEvent(const fcitx::InputMethodEntry &entry, fcitx::KeyEvent &keyEvent) override;
    void activate(const fcitx::InputMethodEntry &entry, fcitx::InputContextEvent &event) override;
    void deactivate(const fcitx::InputMethodEntry &entry, fcitx::InputContextEvent &event) override;
    void reset(const fcitx::InputMethodEntry &entry, fcitx::InputContextEvent &event) override;
    // 入力モード(あ・A)を，入力メソッドの名前の横に出す
    std::string subModeLabelImpl(const fcitx::InputMethodEntry &entry, fcitx::InputContext &inputContext) override;

    // Fcitx 5 の候補の一覧で候補を押した
    void choose(fcitx::InputContext *inputContext, size_t index);

private:
    // 候補を候補ウィンドウに出すか，アドオンが描く入力位置のウィンドウに出すか，Fcitx 5 の候補の一覧に出すか
    uint32_t display(fcitx::InputContext *inputContext);
    // アドオンが描く入力位置のウィンドウ(Wayland)．使えない作り・使えない入力欄では何もしない
    bool popupAvailable(fcitx::InputContext *inputContext);
    void presentPopup(fcitx::InputContext *inputContext);
    void hidePopup();
    // 入力位置のウィンドウで候補を押した(エンジンには知らせ終えている)
    void chosenInPopup(fcitx::InputContext *inputContext);
    // 直前の要求の結果(確定・入力中の文字・再変換の求め)を入力欄に反映し，続きの wake を予約する
    // 再変換を頼まれたのに始められなかった(選んでいる文字が無い・変換し直せない)ときは false
    bool apply(fcitx::InputContext *inputContext, uint32_t display);
    // 候補のウィンドウを置く基準をエンジンに知らせる
    void reportCaret(fcitx::InputContext *inputContext, uint32_t display);
    // Fcitx 5 の候補の一覧を出し直す
    void showPanel(fcitx::InputContext *inputContext);
    // エンジンが求めた時間のあとに wake を送る
    void scheduleWake(fcitx::InputContext *inputContext, uint32_t display);
    void cancelWake();
    void finish(fcitx::InputContext *inputContext, bool committed, bool keepsFocus);
    // 入力メニュー(状態の表示の右クリックのメニュー)の項目を，今の設定に合わせて並べ直す
    void updateMenu(fcitx::InputContext *inputContext);
    // 入力メニューの項目を選んだ
    void selectMenu(fcitx::InputContext *inputContext, uint32_t id);

    fcitx::Instance *instance_;
    HajimeBridge *bridge_ = nullptr;
    // 候補の一覧と wake の結果を出す先(最後にキーを受け取った入力欄)と，その候補の出し方
    fcitx::TrackableObjectReference<fcitx::InputContext> target_;
    uint32_t targetDisplay_ = HAJIME_DISPLAY_WINDOW;
    std::unique_ptr<fcitx::EventSourceIO> panelEvent_;
    std::unique_ptr<fcitx::EventSourceTime> wakeEvent_;
    std::unique_ptr<fcitx::HandlerTableEntry<fcitx::EventHandler>> cursorEvent_;
    // 組み立てを始めたときの入力位置(入力中の文字の頭)．候補のウィンドウはここにそろえる
    std::optional<HajimeRect> start_;
    // 候補のウィンドウを，入力中の文字の頭ではなくカーソルの位置(選んでいる文節)にそろえるか
    bool followsCursor_ = false;
    // 最後にエンジンに知らせた基準と，入力中の文字全体の位置
    std::optional<HajimeRect> sentAnchor_;
    std::optional<HajimeRect> sentComposition_;
    // 入力モードの表示を出し直すために，最後に出したモードを覚える
    int shownDirect_ = -1;
    // 「変換の準備をしています」を出しているか
    bool showsPreparing_ = false;
    // 入力メニューの項目(項目の数の上限まで先に作っておき，名前と印を入れ替えて使う)と，それぞれの項目の番号
    std::vector<std::unique_ptr<fcitx::SimpleAction>> menuActions_;
    std::vector<uint32_t> menuIds_;
#ifdef HAJIME_WAYLAND_POPUP
    // Wayland の入力欄に出す入力位置のウィンドウ
    std::unique_ptr<WaylandPopup> popup_;
#ifdef HAJIME_PORTAL_APPEARANCE
    // デスクトップの外観(ライト・ダーク，コントラスト，アニメーション効果)を，入力位置のウィンドウの画像に伝える
    std::unique_ptr<PortalAppearance> appearance_;
#endif
#endif
};

class EngineFactory : public fcitx::AddonFactory {
public:
    fcitx::AddonInstance *create(fcitx::AddonManager *manager) override;
};

} // namespace hajime

#endif
