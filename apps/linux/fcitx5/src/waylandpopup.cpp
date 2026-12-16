#include "waylandpopup.h"

#include <algorithm>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <string_view>
#include <utility>
#include <vector>

#include <sys/mman.h>
#include <unistd.h>

#include <fcitx-utils/signals.h>
#include <fcitx/addonmanager.h>
#include <wayland-client.h>

#include "input-method-unstable-v2-client-protocol.h"
#include "wayland_public.h"

// waylandim が，入力欄の入力メソッドのインターフェースを返す関数(Fcitx 5 の src/frontend/waylandim/waylandim_public.h と同じ宣言)．
// このヘッダーは Fcitx 5 が入れない(どの distro の開発用パッケージにも無い)ので，同じ宣言をここに書く．
// 関数は名前で探すので，無い版の Fcitx 5 では呼び出しが例外を投げる(inputMethod で受け止める)
namespace fcitx::wayland {
class ZwpInputMethodV2;
}
FCITX_ADDON_DECLARE_FUNCTION(WaylandIMModule, getInputMethodV2, fcitx::wayland::ZwpInputMethodV2 *(fcitx::InputContext *));

namespace hajime {
namespace {

// マウスの左のボタン(linux/input-event-codes.h の BTN_LEFT)
constexpr uint32_t LEFT_BUTTON = 0x110;
// zwp_input_method_v2 の版．Fcitx 5 がオブジェクトを作るときの版で，これと違えば借りない
constexpr uint32_t INPUT_METHOD_VERSION = 1;
// つなぐインターフェースの版の上限．wl_surface の set_buffer_scale は 3 から，damage_buffer は 4 から，preferred_buffer_scale の知らせは 6 から．
// wl_seat は 1 にして，ポインタの知らせを最初の 5 つ(enter・leave・motion・button・axis)だけにする
constexpr uint32_t COMPOSITOR_VERSION = 6;
constexpr uint32_t SEAT_VERSION = 1;
constexpr uint32_t SHM_VERSION = 1;
constexpr uint32_t BUFFER_SCALE_SINCE = 3;
constexpr uint32_t DAMAGE_BUFFER_SINCE = 4;
// 1 つの画素のバイト数(ARGB8888)
constexpr size_t BYTES_PER_PIXEL = 4;
// 使い回す画像の置き場の数の上限．コンポジターが前の画像を返すまでのあいだ，もう 1 枚に描く
constexpr size_t MAXIMUM_BUFFERS = 3;
// 前のフレームを出し終えた知らせを待つ時間(マイクロ秒)．ウィンドウが見えていないとコンポジターは知らせないので，過ぎたら待たずに貼る
constexpr uint64_t FRAME_TIMEOUT = 100 * 1000;
// ウィンドウを出したあとに，ウィンドウを置き直させる時刻(出してからのマイクロ秒)．wlroots のコンポジター(sway)は，ウィンドウの中身を出し直したときにだけ
// ウィンドウを入力位置に置き直す．入力中の文字を書き換えた直後は，アプリがまだ新しい入力位置を知らせていないことがあり，
// そのあとアプリが知らせてもウィンドウは前の位置に残る．入力メソッドは入力位置の変化を知らされないので，少し待って出し直す
constexpr uint64_t SETTLE_TIMES[] = {40 * 1000, 120 * 1000, 300 * 1000};
constexpr size_t SETTLE_STEPS = sizeof(SETTLE_TIMES) / sizeof(SETTLE_TIMES[0]);
// 画面との接続の名前の前に付く，入力欄の画面の名前の頭(Fcitx 5 の wayland のモジュール)
constexpr std::string_view DISPLAY_PREFIX = "wayland:";
constexpr std::string_view POPUP_FRONTEND = "wayland_v2";
// Fcitx 5 に読ませる空の領域の大きさ(SurfaceTag)．Fcitx 5 が自分の型として読む範囲(数十バイト)より十分に大きくする
constexpr size_t DECOY_SIZE = 1024;

// Fcitx 5 が持つ入力メソッドのインターフェースの型(fcitx::wayland::ZwpInputMethodV2．src/lib/fcitx-wayland/input-method-v2/zwp_input_method_v2.h)と
// 同じ並び．この型のヘッダーは Fcitx 5 が入れないので，生のオブジェクト(zwp_input_method_v2)を取り出すために並びを写してある．
// 並びは 5.0.14 から 5.1.19 まで同じ．違う並びの版では version とインターフェースの種類の確かめ(rawInputMethod)で外れ，借りない
struct InputMethodMirror {
    InputMethodMirror() = delete;
    fcitx::Signal<void()> activate;
    fcitx::Signal<void()> deactivate;
    fcitx::Signal<void(const char *, uint32_t, uint32_t)> surroundingText;
    fcitx::Signal<void(uint32_t)> textChangeCause;
    fcitx::Signal<void(uint32_t, uint32_t)> contentType;
    fcitx::Signal<void()> done;
    fcitx::Signal<void()> unavailable;
    uint32_t version;
    void *userData;
    zwp_input_method_v2 *data;
};

zwp_input_method_v2 *rawInputMethod(fcitx::wayland::ZwpInputMethodV2 *wrapper) {
    if (wrapper == nullptr) {
        return nullptr;
    }
    const auto *mirror = reinterpret_cast<const InputMethodMirror *>(wrapper);
    // 並びが違えば，ここには版の番号ではない値(ポインタの一部など)が入っている
    if (mirror->version != INPUT_METHOD_VERSION || mirror->data == nullptr) {
        return nullptr;
    }
    auto *proxy = reinterpret_cast<wl_proxy *>(mirror->data);
    if (wl_proxy_get_version(proxy) != INPUT_METHOD_VERSION ||
        std::strcmp(wl_proxy_get_class(proxy), zwp_input_method_v2_interface.name) != 0) {
        return nullptr;
    }
    return mirror->data;
}

// 画像の置き場(コンポジターと共有するメモリ)
struct Buffer {
    wl_buffer *buffer = nullptr;
    void *data = nullptr;
    size_t size = 0;
    uint32_t width = 0;
    uint32_t height = 0;
    // コンポジターが使っているあいだは書き換えない
    bool busy = false;

    Buffer() = default;
    Buffer(const Buffer &) = delete;
    Buffer &operator=(const Buffer &) = delete;
    ~Buffer() {
        if (buffer != nullptr) {
            wl_buffer_destroy(buffer);
        }
        if (data != nullptr) {
            munmap(data, size);
        }
    }
};

void bufferReleased(void *data, wl_buffer *) { static_cast<Buffer *>(data)->busy = false; }
const wl_buffer_listener BUFFER_LISTENER = {bufferReleased};

std::unique_ptr<Buffer> makeBuffer(wl_shm *shm, uint32_t width, uint32_t height) {
    const size_t stride = static_cast<size_t>(width) * BYTES_PER_PIXEL;
    const size_t size = stride * height;
    if (size == 0 || size > static_cast<size_t>(INT32_MAX)) {
        return nullptr;
    }
    int fd = memfd_create("hajime-ime-popup", MFD_CLOEXEC);
    if (fd < 0) {
        return nullptr;
    }
    int result;
    do {
        result = ftruncate(fd, static_cast<off_t>(size));
    } while (result < 0 && errno == EINTR);
    void *data = result == 0 ? mmap(nullptr, size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0) : MAP_FAILED;
    if (data == MAP_FAILED) {
        close(fd);
        return nullptr;
    }
    auto buffer = std::make_unique<Buffer>();
    buffer->data = data;
    buffer->size = size;
    buffer->width = width;
    buffer->height = height;
    wl_shm_pool *pool = wl_shm_create_pool(shm, fd, static_cast<int32_t>(size));
    // コンポジターは fd を自分で写して持つ
    close(fd);
    if (pool == nullptr) {
        return nullptr;
    }
    buffer->buffer = wl_shm_pool_create_buffer(pool, 0, static_cast<int32_t>(width), static_cast<int32_t>(height),
                                               static_cast<int32_t>(stride), WL_SHM_FORMAT_ARGB8888);
    wl_shm_pool_destroy(pool);
    if (buffer->buffer == nullptr) {
        return nullptr;
    }
    wl_buffer_add_listener(buffer->buffer, &BUFFER_LISTENER, buffer.get());
    return buffer;
}

// wl_surface の知らせを受け取る関数の表(版 6 までの 4 つ)．libwayland のヘッダーの表は，古い版(Ubuntu 22.04 の 1.20)では
// はじめの 2 つしか無い．新しい版の知らせを受け取っても表の外を読まないよう，ヘッダーの版によらない自前の表を使う
struct SurfaceListener {
    void (*enter)(void *, wl_surface *, wl_output *);
    void (*leave)(void *, wl_surface *, wl_output *);
    void (*preferredBufferScale)(void *, wl_surface *, int32_t);
    void (*preferredBufferTransform)(void *, wl_surface *, uint32_t);
};

} // namespace

class WaylandPopup::Connection {
public:
    Connection(WaylandPopup *parent, wl_display *display) : parent_(parent), display_(display) {
        tag_.owner = this;
        // オブジェクトは Fcitx 5 の画面との接続の既定のキューに作る(classicui と同じ)．知らせは，Fcitx 5 の wayland のモジュールが
        // イベントループの中でこのキューを処理するときに届く．こちらではキューを読まず，待たない
        registry_ = wl_display_get_registry(display_);
        if (registry_ != nullptr) {
            wl_registry_add_listener(registry_, &REGISTRY_LISTENER, this);
            wl_display_flush(display_);
        }
    }
    Connection(const Connection &) = delete;
    Connection &operator=(const Connection &) = delete;

    ~Connection() {
        destroySurface();
        buffers_.clear();
        if (pointer_ != nullptr) {
            wl_pointer_destroy(pointer_);
        }
        if (seat_ != nullptr) {
            wl_seat_destroy(seat_);
        }
        if (shm_ != nullptr) {
            wl_shm_destroy(shm_);
        }
        if (compositor_ != nullptr) {
            wl_compositor_destroy(compositor_);
        }
        if (registry_ != nullptr) {
            wl_registry_destroy(registry_);
        }
        wl_display_flush(display_);
    }

    // ウィンドウを作って画像を貼るためのインターフェースがそろっているか
    bool ready() const { return compositor_ != nullptr && shm_ != nullptr; }
    bool shown() const { return surface_ != nullptr; }

    // 今の中身を inputMethod の入力位置のウィンドウに出す．出すものが無ければ隠す．force なら前と同じ画像でも貼り直す
    void present(zwp_input_method_v2 *inputMethod, bool force) {
        if (!ready() || inputMethod == nullptr) {
            destroySurface();
            return;
        }
        const bool created = surface_ == nullptr || inputMethod_ != inputMethod;
        const int32_t scale = scale_;
        HajimePicture picture{};
        const uint32_t result = hajime_bridge_popup_render(parent_->bridge_, static_cast<uint32_t>(scale),
                                                           (force || created || dirty_ || scale != shownScale_) ? 1 : 0, &picture);
        // 隠すのは待たない
        if (result == HAJIME_POPUP_HIDDEN) {
            destroySurface();
            return;
        }
        if (result != HAJIME_POPUP_PICTURE) {
            return;
        }
        if (!created && frame_ != nullptr && fcitx::now(CLOCK_MONOTONIC) - frameRequested_ < FRAME_TIMEOUT) {
            // 前のフレームを出し終えるまで待ち，終えた知らせで今の中身を描き直す(打つたびに何枚も貼らない)
            dirty_ = true;
            return;
        }
        // 画素の数が拡大率で割り切れない画像を貼ると，コンポジターが接続を切る．Fcitx 5 の接続なので，貼らずに隠す
        if (picture.pixels == nullptr || picture.width == 0 || picture.height == 0 || picture.width % scale != 0 ||
            picture.height % scale != 0 || picture.stride != picture.width * BYTES_PER_PIXEL) {
            destroySurface();
            return;
        }
        if (created && !createSurface(inputMethod)) {
            return;
        }
        // 拡大率を決められない古いコンポジターには，等倍の画像だけを貼る
        if (scale != 1 && surfaceVersion_ < BUFFER_SCALE_SINCE) {
            destroySurface();
            return;
        }
        Buffer *buffer = acquireBuffer(picture.width, picture.height);
        if (buffer == nullptr) {
            destroySurface();
            return;
        }
        std::memcpy(buffer->data, picture.pixels, buffer->size);
        buffer->busy = true;
        wl_surface_attach(surface_, buffer->buffer, 0, 0);
        if (surfaceVersion_ >= BUFFER_SCALE_SINCE) {
            wl_surface_set_buffer_scale(surface_, scale);
        }
        // 押せるのは候補のウィンドウの本体だけにする(まわりの影と吹き出しは，下のアプリに押させる)
        if (wl_region *region = wl_compositor_create_region(compositor_)) {
            wl_region_add(region, picture.body.x, picture.body.y, picture.body.width, picture.body.height);
            wl_surface_set_input_region(surface_, region);
            wl_region_destroy(region);
        }
        if (surfaceVersion_ >= DAMAGE_BUFFER_SINCE) {
            wl_surface_damage_buffer(surface_, 0, 0, static_cast<int32_t>(picture.width), static_cast<int32_t>(picture.height));
        } else {
            wl_surface_damage(surface_, 0, 0, INT32_MAX, INT32_MAX);
        }
        if (frame_ != nullptr) {
            wl_callback_destroy(frame_);
        }
        frame_ = wl_surface_frame(surface_);
        if (frame_ != nullptr) {
            wl_callback_add_listener(frame_, &FRAME_LISTENER, this);
            frameRequested_ = fcitx::now(CLOCK_MONOTONIC);
        }
        dirty_ = false;
        shownScale_ = scale;
        wl_surface_commit(surface_);
        wl_display_flush(display_);
    }

    // 中身を変えずに出し直して，コンポジターにウィンドウを今の入力位置に置き直させる
    void settle() {
        if (surface_ != nullptr) {
            wl_surface_commit(surface_);
            wl_display_flush(display_);
        }
    }

    // ウィンドウを消す．入力メソッドのインターフェースは入力欄ごとに違うことがあるので，ウィンドウごと作り直す(classicui と同じ)
    void destroySurface() {
        if (frame_ != nullptr) {
            wl_callback_destroy(frame_);
            frame_ = nullptr;
        }
        dirty_ = false;
        pointerInside_ = false;
        shownScale_ = 0;
        inputMethod_ = nullptr;
        if (popupSurface_ != nullptr) {
            zwp_input_popup_surface_v2_destroy(popupSurface_);
            popupSurface_ = nullptr;
        }
        if (surface_ != nullptr) {
            wl_surface_destroy(surface_);
            surface_ = nullptr;
            wl_display_flush(display_);
        }
    }

private:
    // wl_surface の知らせに付けておく値．先頭を 0 で埋めた領域にする．
    // このプロセスには Fcitx 5 のウィンドウ(classicui)もあり，Fcitx 5 は，ポインタやタッチが入った面(wl_surface)に付いている値を
    // 自分の型(fcitx::wayland::WlSurface)として読んで，その中の「この面のウィンドウ」を取り出す．こちらの面に入ったという知らせも
    // Fcitx 5 に届くので，こちらの型をそのまま付けると，Fcitx 5 が中身を取り違えて落ちる．0 で埋めておけば，
    // Fcitx 5 は「ウィンドウの無い面」として読み飛ばす(5.0.14 から 5.1.19 までの classicui の waylandpointer.cpp で確かめた)
    struct SurfaceTag {
        unsigned char decoy[DECOY_SIZE] = {};
        Connection *owner = nullptr;
    };

    bool createSurface(zwp_input_method_v2 *inputMethod) {
        destroySurface();
        surface_ = wl_compositor_create_surface(compositor_);
        if (surface_ == nullptr) {
            return false;
        }
        surfaceVersion_ = wl_proxy_get_version(reinterpret_cast<wl_proxy *>(surface_));
        wl_proxy_add_listener(reinterpret_cast<wl_proxy *>(surface_),
                              reinterpret_cast<void (**)(void)>(const_cast<SurfaceListener *>(&SURFACE_LISTENER)), &tag_);
        // 作ったばかりの面(役割をまだ持たない)にだけ，入力位置のウィンドウの役割を付ける
        popupSurface_ = zwp_input_method_v2_get_input_popup_surface(inputMethod, surface_);
        if (popupSurface_ == nullptr) {
            destroySurface();
            return false;
        }
        zwp_input_popup_surface_v2_add_listener(popupSurface_, &POPUP_LISTENER, this);
        inputMethod_ = inputMethod;
        return true;
    }

    // 同じ大きさで空いている置き場を使い回す．無ければ作る
    Buffer *acquireBuffer(uint32_t width, uint32_t height) {
        for (auto &buffer : buffers_) {
            if (!buffer->busy && buffer->width == width && buffer->height == height) {
                return buffer.get();
            }
        }
        // 空いているが大きさの違う置き場は捨てる
        buffers_.erase(std::remove_if(buffers_.begin(), buffers_.end(), [](const auto &buffer) { return !buffer->busy; }),
                       buffers_.end());
        if (buffers_.size() >= MAXIMUM_BUFFERS) {
            // コンポジターが返さない置き場が溜まった．古いものから手放す(コンポジターは自分の写しを持っている)
            buffers_.erase(buffers_.begin());
        }
        auto buffer = makeBuffer(shm_, width, height);
        if (!buffer) {
            return nullptr;
        }
        buffers_.push_back(std::move(buffer));
        return buffers_.back().get();
    }

    static void global(void *data, wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
        auto *self = static_cast<Connection *>(data);
        const std::string_view kind(interface);
        if (kind == wl_compositor_interface.name && self->compositor_ == nullptr) {
            // 動かしている libwayland が知っている版までにする(知らない版でつなぐと，知らない知らせが届いて接続が切れる)
            const uint32_t known = static_cast<uint32_t>(std::max(wl_compositor_interface.version, 1));
            self->compositor_ = static_cast<wl_compositor *>(
                wl_registry_bind(registry, name, &wl_compositor_interface, std::min({version, COMPOSITOR_VERSION, known})));
        } else if (kind == wl_shm_interface.name && self->shm_ == nullptr) {
            self->shm_ = static_cast<wl_shm *>(wl_registry_bind(registry, name, &wl_shm_interface, std::min(version, SHM_VERSION)));
        } else if (kind == wl_seat_interface.name && self->seat_ == nullptr) {
            self->seat_ = static_cast<wl_seat *>(wl_registry_bind(registry, name, &wl_seat_interface, std::min(version, SEAT_VERSION)));
            if (self->seat_ != nullptr) {
                wl_seat_add_listener(self->seat_, &SEAT_LISTENER, self);
            }
        }
        wl_display_flush(self->display_);
    }

    static void globalRemoved(void *, wl_registry *, uint32_t) {}

    static void seatCapabilities(void *data, wl_seat *seat, uint32_t capabilities) {
        auto *self = static_cast<Connection *>(data);
        const bool hasPointer = (capabilities & WL_SEAT_CAPABILITY_POINTER) != 0;
        if (hasPointer && self->pointer_ == nullptr) {
            self->pointer_ = wl_seat_get_pointer(seat);
            if (self->pointer_ != nullptr) {
                wl_pointer_add_listener(self->pointer_, &POINTER_LISTENER, self);
            }
        } else if (!hasPointer && self->pointer_ != nullptr) {
            wl_pointer_destroy(self->pointer_);
            self->pointer_ = nullptr;
            self->pointerInside_ = false;
        }
        wl_display_flush(self->display_);
    }

    // ポインタの知らせは，このプロセスのどのウィンドウのものも届く(Fcitx 5 の標準の候補のウィンドウのものも)．自分のウィンドウのものだけを見る．
    // 面は番地で見分けるだけで，中身は読まない
    static void pointerEnter(void *data, wl_pointer *, uint32_t, wl_surface *surface, wl_fixed_t x, wl_fixed_t y) {
        auto *self = static_cast<Connection *>(data);
        self->pointerInside_ = surface != nullptr && surface == self->surface_;
        self->pointerX_ = wl_fixed_to_double(x);
        self->pointerY_ = wl_fixed_to_double(y);
    }
    static void pointerLeave(void *data, wl_pointer *, uint32_t, wl_surface *) { static_cast<Connection *>(data)->pointerInside_ = false; }
    static void pointerMotion(void *data, wl_pointer *, uint32_t, wl_fixed_t x, wl_fixed_t y) {
        auto *self = static_cast<Connection *>(data);
        self->pointerX_ = wl_fixed_to_double(x);
        self->pointerY_ = wl_fixed_to_double(y);
    }
    static void pointerButton(void *data, wl_pointer *, uint32_t, uint32_t, uint32_t button, uint32_t state) {
        auto *self = static_cast<Connection *>(data);
        if (self->pointerInside_ && self->surface_ != nullptr && button == LEFT_BUTTON && state == WL_POINTER_BUTTON_STATE_PRESSED) {
            self->parent_->click(self->pointerX_, self->pointerY_);
        }
    }
    static void pointerAxis(void *, wl_pointer *, uint32_t, uint32_t, wl_fixed_t) {}

    // ウィンドウが載った画面の知らせ．届く画面のオブジェクトは Fcitx 5 が作ったものなので，触らない．拡大率は preferred_buffer_scale で受け取る
    static void surfaceEnter(void *, wl_surface *, wl_output *) {}
    static void surfaceLeave(void *, wl_surface *, wl_output *) {}
    static void surfaceScale(void *data, wl_surface *, int32_t factor) {
        auto *self = static_cast<SurfaceTag *>(data)->owner;
        // 次に出すウィンドウも，はじめからこの拡大率で描く
        self->scale_ = std::max(factor, 1);
        if (self->surface_ != nullptr && self->shownScale_ != 0 && self->scale_ != self->shownScale_) {
            self->parent_->redraw();
        }
    }
    static void surfaceTransform(void *, wl_surface *, uint32_t) {}

    // 入力位置(ウィンドウから見た位置)の知らせ．置く場所はコンポジターが決めるので使わない
    static void popupRectangle(void *, zwp_input_popup_surface_v2 *, int32_t, int32_t, int32_t, int32_t) {}

    static void frameDone(void *data, wl_callback *callback, uint32_t) {
        auto *self = static_cast<Connection *>(data);
        if (self->frame_ == callback) {
            wl_callback_destroy(callback);
            self->frame_ = nullptr;
            if (self->dirty_) {
                self->parent_->redraw();
            }
        }
    }

    // 知らせを受け取る関数の表．新しい版の libwayland は表の後ろに項目を足すが，つなぐ版を上で決めているので，足された知らせは届かない
    static const wl_registry_listener REGISTRY_LISTENER;
    static const wl_seat_listener SEAT_LISTENER;
    static const wl_pointer_listener POINTER_LISTENER;
    static const SurfaceListener SURFACE_LISTENER;
    static const zwp_input_popup_surface_v2_listener POPUP_LISTENER;
    static const wl_callback_listener FRAME_LISTENER;

    WaylandPopup *parent_;
    wl_display *display_;
    SurfaceTag tag_;
    wl_registry *registry_ = nullptr;
    wl_compositor *compositor_ = nullptr;
    wl_shm *shm_ = nullptr;
    wl_seat *seat_ = nullptr;
    wl_pointer *pointer_ = nullptr;
    // ウィンドウと，その役割(入力位置のウィンドウ)と，ウィンドウを作った入力メソッドのインターフェース
    wl_surface *surface_ = nullptr;
    uint32_t surfaceVersion_ = 1;
    zwp_input_popup_surface_v2 *popupSurface_ = nullptr;
    zwp_input_method_v2 *inputMethod_ = nullptr;
    // 前のフレームを出し終えた知らせと，頼んだ時刻．待っているあいだに中身が変わったら dirty_
    wl_callback *frame_ = nullptr;
    uint64_t frameRequested_ = 0;
    bool dirty_ = false;
    std::vector<std::unique_ptr<Buffer>> buffers_;
    // コンポジターが知らせた画面の拡大率(知らせない古いコンポジターでは 1 のまま)と，最後に貼った画像の拡大率(貼っていなければ 0)
    int32_t scale_ = 1;
    int32_t shownScale_ = 0;
    bool pointerInside_ = false;
    double pointerX_ = 0;
    double pointerY_ = 0;
};

// 表は，関数を 1 つずつ入れて作る(並べて書くと，libwayland の版で項目の数が違うときに警告が出る)
const wl_registry_listener WaylandPopup::Connection::REGISTRY_LISTENER = [] {
    wl_registry_listener listener{};
    listener.global = global;
    listener.global_remove = globalRemoved;
    return listener;
}();
const wl_seat_listener WaylandPopup::Connection::SEAT_LISTENER = [] {
    wl_seat_listener listener{};
    listener.capabilities = seatCapabilities;
    return listener;
}();
const wl_pointer_listener WaylandPopup::Connection::POINTER_LISTENER = [] {
    wl_pointer_listener listener{};
    listener.enter = pointerEnter;
    listener.leave = pointerLeave;
    listener.motion = pointerMotion;
    listener.button = pointerButton;
    listener.axis = pointerAxis;
    return listener;
}();
const SurfaceListener WaylandPopup::Connection::SURFACE_LISTENER = {surfaceEnter, surfaceLeave, surfaceScale, surfaceTransform};
const zwp_input_popup_surface_v2_listener WaylandPopup::Connection::POPUP_LISTENER = [] {
    zwp_input_popup_surface_v2_listener listener{};
    listener.text_input_rectangle = popupRectangle;
    return listener;
}();
const wl_callback_listener WaylandPopup::Connection::FRAME_LISTENER = [] {
    wl_callback_listener listener{};
    listener.done = frameDone;
    return listener;
}();

WaylandPopup::WaylandPopup(fcitx::Instance *instance, HajimeBridge *bridge, std::function<void(fcitx::InputContext *)> chosen)
    : instance_(instance), bridge_(bridge), chosen_(std::move(chosen)) {
    // うまく動かないコンポジターで，設定を書き換えずに止められるようにする
    const char *setting = std::getenv("HAJIME_WAYLAND_POPUP");
    disabled_ = setting != nullptr && std::string_view(setting) == "0";
}

WaylandPopup::~WaylandPopup() {
    expiryEvent_.reset();
    settleEvent_.reset();
    createdCallback_.reset();
    closedCallback_.reset();
    // 画面との接続が生きているうちに，作ったオブジェクトを返す(アドオンの設定で，wayland のモジュールより先に片付けられるようにしてある)
    connections_.clear();
}

void WaylandPopup::connectModules() {
    if (createdCallback_ || disabled_) {
        return;
    }
    auto &addons = instance_->addonManager();
    auto *wayland = addons.addon("wayland");
    waylandim_ = addons.addon("waylandim");
    if (wayland == nullptr || waylandim_ == nullptr) {
        return;
    }
    try {
        // いまある接続については，すぐに呼ばれる
        createdCallback_ = wayland->call<fcitx::IWaylandModule::addConnectionCreatedCallback>(
            [this](const std::string &name, wl_display *display, fcitx::FocusGroup *) {
                if (display != nullptr) {
                    connections_[name] = std::make_unique<Connection>(this, display);
                }
            });
        closedCallback_ = wayland->call<fcitx::IWaylandModule::addConnectionClosedCallback>([this](const std::string &name, wl_display *) {
            auto found = connections_.find(name);
            if (found == connections_.end()) {
                return;
            }
            if (shownOn_ == found->second.get()) {
                shownOn_ = nullptr;
                shownFor_.unwatch();
            }
            // 接続が閉じられる前に，作ったオブジェクトを返す
            connections_.erase(found);
        });
    } catch (const std::exception &) {
        // この関数を持たない版の wayland のモジュール．入力位置のウィンドウは使わない
        createdCallback_.reset();
        closedCallback_.reset();
        disabled_ = true;
    }
}

WaylandPopup::Connection *WaylandPopup::connection(fcitx::InputContext *inputContext) {
    const std::string_view display(inputContext->display());
    if (display.substr(0, DISPLAY_PREFIX.size()) != DISPLAY_PREFIX) {
        return nullptr;
    }
    auto found = connections_.find(std::string(display.substr(DISPLAY_PREFIX.size())));
    return found == connections_.end() ? nullptr : found->second.get();
}

namespace {

// 入力欄の入力メソッドのインターフェース．借りられなければ nullptr
zwp_input_method_v2 *inputMethod(fcitx::AddonInstance *waylandim, fcitx::InputContext *inputContext) {
    if (waylandim == nullptr || std::string_view(inputContext->frontend()) != POPUP_FRONTEND) {
        return nullptr;
    }
    try {
        return rawInputMethod(waylandim->call<fcitx::IWaylandIMModule::getInputMethodV2>(inputContext));
    } catch (const std::exception &) {
        return nullptr;
    }
}

} // namespace

bool WaylandPopup::available(fcitx::InputContext *inputContext) {
    if (disabled_ || std::string_view(inputContext->frontend()) != POPUP_FRONTEND) {
        return false;
    }
    connectModules();
    auto *target = connection(inputContext);
    return target != nullptr && target->ready() && inputMethod(waylandim_, inputContext) != nullptr &&
           hajime_bridge_popup_supported(bridge_) != 0;
}

void WaylandPopup::present(fcitx::InputContext *inputContext) {
    auto *target = connection(inputContext);
    if (target == nullptr) {
        hide();
        return;
    }
    if (shownOn_ != nullptr && shownOn_ != target) {
        shownOn_->destroySurface();
    }
    // 別の入力欄に移ったら，同じ画像でも貼り直す
    const bool moved = shownFor_.get() != inputContext;
    shownOn_ = target;
    shownFor_ = inputContext->watch();
    target->present(inputMethod(waylandim_, inputContext), moved);
    scheduleExpiry();
    scheduleSettle(0);
}

void WaylandPopup::hide() {
    if (shownOn_ != nullptr) {
        shownOn_->destroySurface();
    }
    shownOn_ = nullptr;
    shownFor_.unwatch();
    if (expiryEvent_) {
        expiryEvent_->setEnabled(false);
    }
    if (settleEvent_) {
        settleEvent_->setEnabled(false);
    }
}

void WaylandPopup::scheduleSettle(size_t step) {
    if (step >= SETTLE_STEPS || shownOn_ == nullptr || !shownOn_->shown()) {
        if (settleEvent_) {
            settleEvent_->setEnabled(false);
        }
        return;
    }
    settleStep_ = step;
    // 予約は，ウィンドウを出した時刻からではなく前の予約からの間隔で数える
    const uint64_t time = fcitx::now(CLOCK_MONOTONIC) + SETTLE_TIMES[step] - (step == 0 ? 0 : SETTLE_TIMES[step - 1]);
    if (settleEvent_) {
        settleEvent_->setTime(time);
        settleEvent_->setOneShot();
        return;
    }
    settleEvent_ = instance_->eventLoop().addTimeEvent(CLOCK_MONOTONIC, time, 0, [this](fcitx::EventSourceTime *source, uint64_t) {
        source->setEnabled(false);
        if (shownOn_ != nullptr) {
            shownOn_->settle();
            scheduleSettle(settleStep_ + 1);
        }
        return true;
    });
}

void WaylandPopup::redraw() {
    auto *inputContext = shownFor_.get();
    if (inputContext == nullptr || shownOn_ == nullptr) {
        hide();
        return;
    }
    present(inputContext);
}

void WaylandPopup::click(double x, double y) {
    auto *inputContext = shownFor_.get();
    if (inputContext == nullptr || hajime_bridge_popup_choose(bridge_, x, y) == 0) {
        return;
    }
    chosen_(inputContext);
}

void WaylandPopup::scheduleExpiry() {
    const uint32_t milliseconds = hajime_bridge_popup_wake_after(bridge_);
    if (milliseconds == 0 || shownOn_ == nullptr || !shownOn_->shown()) {
        if (expiryEvent_) {
            expiryEvent_->setEnabled(false);
        }
        return;
    }
    const uint64_t time = fcitx::now(CLOCK_MONOTONIC) + static_cast<uint64_t>(milliseconds) * 1000;
    // 時計の事象は 1 つだけ作り，時刻を進めて使い回す
    if (expiryEvent_) {
        expiryEvent_->setTime(time);
        expiryEvent_->setOneShot();
        return;
    }
    expiryEvent_ = instance_->eventLoop().addTimeEvent(CLOCK_MONOTONIC, time, 0, [this](fcitx::EventSourceTime *source, uint64_t) {
        source->setEnabled(false);
        // 出しておく時間が過ぎていれば，描く層が「出すものが無い」と答えてウィンドウが消える
        redraw();
        return true;
    });
}

} // namespace hajime
