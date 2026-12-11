#pragma once

// GNOME Shell の拡張(apps/linux/gnome-shell)に，候補ウィンドウと同じ絵を入力位置に出してもらう接続．
// Wayland の GNOME では，ほかのアプリの入力位置にウィンドウを置けるのは GNOME Shell だけなので，橋渡しが描いた絵を
// セッションの D-Bus で拡張に渡す．拡張が入っていない・無効のときは使えない(IBus の候補の一覧に出す)

#include <cstdint>
#include <functional>

#include <gio/gio.h>

#include "hajime_bridge.h"

namespace hajime {

class ShellPopup {
public:
    // pressed は，利用者が絵の (x, y)(論理ピクセル)を押したときに呼ばれる
    explicit ShellPopup(std::function<void(double, double)> pressed);
    ~ShellPopup();
    ShellPopup(const ShellPopup &) = delete;
    ShellPopup &operator=(const ShellPopup &) = delete;

    // 拡張が動いていて，絵を渡せるか
    bool available() const;
    // 絵を描く拡大率(拡張が知らせる．分からなければ 1)
    uint32_t scale() const;
    // 文字の組み立てを始める(拡張が，入力中の文字の頭を覚え直す)
    void begin();
    // 絵を出す．scale は絵を描いた拡大率．follows なら入力位置(カーソル)に付いていかせ，そうでなければ入力中の文字の頭に置かせる
    void show(const HajimePicture &picture, uint32_t scale, bool follows);
    void hide();
    // スクリーンリーダーに text を読み上げてもらう(GNOME Shell が読み上げの API に知らせる)
    void announce(const char *text);

private:
    static void created(GObject *source, GAsyncResult *result, gpointer data);
    static void signalled(GDBusProxy *proxy, const gchar *sender, const gchar *signal, GVariant *parameters, gpointer data);

    std::function<void(double, double)> pressed_;
    GCancellable *cancellable_ = nullptr;
    GDBusProxy *proxy_ = nullptr;
};

} // namespace hajime
