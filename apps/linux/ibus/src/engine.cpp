// Hajime IME の IBus のエンジン．キーを Rust のブリッジ(../fcitx5/bridge)に渡し，返ってきた入力中の文字・確定・候補の一覧を IBus に出す．
// 入力の状態・候補・補正はすべてエンジン(hajime-engine-host)が決める(docs/dev/adr/0012-linux.md)．
// Fcitx 5 のアドオン(../fcitx5/src/engine.cpp)と同じ役で，入力の枠組みとのやりとりだけが違う
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include <glib-unix.h>
#include <ibus.h>

#include "hajime_bridge.h"
#ifdef HAJIME_SHELL_POPUP
#include "shellpopup.h"
#endif

#ifndef HAJIME_ENGINE_PATH
#error "HAJIME_ENGINE_PATH(エンジンの実行ファイルの場所)を CMake で渡してください"
#endif

namespace {

// IBus に知らせる名前(conf/hajime.xml と同じ)
constexpr const char *COMPONENT_NAME = "men.haji.IBus.Hajime";
constexpr const char *ENGINE_NAME = "hajime";
// 入力モードの表示(パネルの「あ」「A」)と，入力メニューの項目の名前の頭
constexpr const char *MODE_PROPERTY = "InputMode";
constexpr const char *MENU_PROPERTY = "HajimeMenu";
constexpr const char *MENU_ITEM_PREFIX = "HajimeMenu.";
constexpr const char *MENU_SEPARATOR_PREFIX = "HajimeMenuSeparator.";
// JIS 配列の ¥ キーのキーの番号(evdev の KEY_YEN)．このキーは，日本語の配列では「\」の字を出す
constexpr guint JIS_YEN_KEYCODE = 124;
// 入力メニューの「単語の登録…」で，入力先で選んでいる文字として読む字数の上限(これより長ければ，語を入れずに登録の画面を開く)
constexpr glong MAXIMUM_REGISTRATION_LENGTH = 64;
// 選んでいる文節の背景と文字の色(IBus は入力中の文字の色を枠組みの側で決めないので，読みやすい組を渡す)
constexpr guint FOCUSED_BACKGROUND = 0x00C8D8F0;
constexpr guint FOCUSED_FOREGROUND = 0x00000000;
// 変換の見直しで別の候補を出しているあいだの，結果がそろった所の字の色(DefaultSettings.agreedTextGray と同じ中間の灰色)
constexpr guint AGREED_FOREGROUND = 0x008E8E93;

struct KeyCode {
    uint32_t kind;
    std::string text;
    uint32_t number = 0;
    bool keypad = false;
};

std::string utf8(gunichar character) {
    char buffer[8] = {0};
    const gint length = g_unichar_to_utf8(character, buffer);
    return std::string(buffer, static_cast<size_t>(length));
}

// IBus のキーを，エンジンのキー(hajime_bridge.h の HajimeKeyKind)にする．エンジンが扱わないキー(修飾キーだけなど)は nullopt
std::optional<KeyCode> keyCode(guint keyval, guint keycode) {
    // ¥ キーは，出す字(\)ではなくキーの位置で見分ける(R-04．「ろ」のキーも「\」を出すため)．
    // Shift+¥ の | は，配列の文字のまま使う(Windows・macOS と同じ)
    if (keycode == JIS_YEN_KEYCODE && (keyval == IBUS_KEY_backslash || keyval == IBUS_KEY_yen)) {
        return KeyCode{HAJIME_KEY_YEN, {}};
    }
    switch (keyval) {
    case IBUS_KEY_space:
    case IBUS_KEY_KP_Space:
        return KeyCode{HAJIME_KEY_SPACE, {}};
    case IBUS_KEY_Return:
        return KeyCode{HAJIME_KEY_ENTER, {}};
    case IBUS_KEY_KP_Enter:
        // テンキーの Enter で計算する設定のために，テンキーのキーとして渡す
        return KeyCode{HAJIME_KEY_ENTER, {}, 0, true};
    case IBUS_KEY_BackSpace:
        return KeyCode{HAJIME_KEY_BACKSPACE, {}};
    case IBUS_KEY_Delete:
    case IBUS_KEY_KP_Delete:
        return KeyCode{HAJIME_KEY_DELETE, {}};
    case IBUS_KEY_Escape:
        return KeyCode{HAJIME_KEY_ESCAPE, {}};
    case IBUS_KEY_Tab:
    case IBUS_KEY_ISO_Left_Tab:
        return KeyCode{HAJIME_KEY_TAB, {}};
    case IBUS_KEY_Up:
    case IBUS_KEY_KP_Up:
        return KeyCode{HAJIME_KEY_UP, {}};
    case IBUS_KEY_Down:
    case IBUS_KEY_KP_Down:
        return KeyCode{HAJIME_KEY_DOWN, {}};
    case IBUS_KEY_Left:
    case IBUS_KEY_KP_Left:
        return KeyCode{HAJIME_KEY_LEFT, {}};
    case IBUS_KEY_Right:
    case IBUS_KEY_KP_Right:
        return KeyCode{HAJIME_KEY_RIGHT, {}};
    case IBUS_KEY_Home:
    case IBUS_KEY_KP_Home:
        return KeyCode{HAJIME_KEY_HOME, {}};
    case IBUS_KEY_End:
    case IBUS_KEY_KP_End:
        return KeyCode{HAJIME_KEY_END, {}};
    case IBUS_KEY_Page_Up:
    case IBUS_KEY_KP_Page_Up:
        return KeyCode{HAJIME_KEY_PAGE_UP, {}};
    case IBUS_KEY_Page_Down:
    case IBUS_KEY_KP_Page_Down:
        return KeyCode{HAJIME_KEY_PAGE_DOWN, {}};
    case IBUS_KEY_Eisu_toggle:
    case IBUS_KEY_Eisu_Shift:
        return KeyCode{HAJIME_KEY_EISU, {}};
    case IBUS_KEY_Hiragana_Katakana:
    case IBUS_KEY_Hiragana:
    case IBUS_KEY_Katakana:
        return KeyCode{HAJIME_KEY_KANA, {}};
    case IBUS_KEY_yen:
        return KeyCode{HAJIME_KEY_YEN, {}};
    case IBUS_KEY_Zenkaku_Hankaku:
    case IBUS_KEY_Zenkaku:
    case IBUS_KEY_Hankaku:
        return KeyCode{HAJIME_KEY_HANKAKU_ZENKAKU, {}};
    case IBUS_KEY_Henkan_Mode:
        return KeyCode{HAJIME_KEY_HENKAN, {}};
    case IBUS_KEY_Muhenkan:
        return KeyCode{HAJIME_KEY_MUHENKAN, {}};
    case IBUS_KEY_Caps_Lock:
        return KeyCode{HAJIME_KEY_CAPS_LOCK, {}};
    default:
        break;
    }
    if (keyval >= IBUS_KEY_F1 && keyval <= IBUS_KEY_F24) {
        return KeyCode{HAJIME_KEY_FUNCTION, {}, keyval - IBUS_KEY_F1 + 1};
    }
    const gunichar character = ibus_keyval_to_unicode(keyval);
    if (character == 0 || g_unichar_iscntrl(character)) {
        return std::nullopt;
    }
    const bool keypad = (keyval >= IBUS_KEY_KP_Space && keyval <= IBUS_KEY_KP_9) || keyval == IBUS_KEY_KP_Equal;
    return KeyCode{HAJIME_KEY_CHARACTER, utf8(character), 0, keypad};
}

uint32_t modifiers(guint state) {
    uint32_t result = 0;
    if ((state & IBUS_LOCK_MASK) != 0) {
        result |= HAJIME_MODIFIER_CAPS_LOCK;
    }
    if ((state & IBUS_SHIFT_MASK) != 0) {
        result |= HAJIME_MODIFIER_SHIFT;
    }
    if ((state & IBUS_CONTROL_MASK) != 0) {
        result |= HAJIME_MODIFIER_CONTROL;
    }
    if ((state & IBUS_MOD1_MASK) != 0) {
        result |= HAJIME_MODIFIER_ALT;
    }
    return result;
}

bool sameRect(const std::optional<HajimeRect> &left, const HajimeRect &right) {
    return left && left->x == right.x && left->y == right.y && left->width == right.width && left->height == right.height;
}

// Wayland のセッションでは，入力位置を画面の上の位置で受け取れない(GNOME はウィンドウの中の位置を知らせる)．候補は IBus の候補の一覧に出す
bool waylandSession() {
    const char *type = g_getenv("XDG_SESSION_TYPE");
    return (type != nullptr && std::string_view(type) == "wayland") || g_getenv("WAYLAND_DISPLAY") != nullptr;
}

// ブリッジは，IBus が起動するこのプロセスに 1 つだけ作る(入力欄ごとのエンジンが共有する)
HajimeBridge *bridge = nullptr;

} // namespace

struct HajimeEngine {
    IBusEngine parent;
    // 組み立てを始めたときの入力位置(入力中の文字の頭)．候補のウィンドウはここにそろえる
    std::optional<HajimeRect> *start;
    // アプリが最後に知らせたカーソルの位置
    HajimeRect cursor;
    // 候補のウィンドウを，入力中の文字の頭ではなくカーソルの位置(選んでいる文節)にそろえるか
    gboolean followsCursor;
    // 最後にエンジンに知らせた基準と，入力中の文字全体の位置
    std::optional<HajimeRect> *sentAnchor;
    std::optional<HajimeRect> *sentComposition;
    // パスワードなどの欄か(set-content-type で知る)
    gboolean secure;
    // 打った内容を覚えてほしくない欄か(同じく set-content-type で知る)．変換はするが，学習しない
    gboolean isPrivate;
    // 最後に使った候補の出し先(displayOf)
    uint32_t display;
    // この入力欄が入力先か(入力先でないときは，候補の一覧を出さない)
    gboolean focused;
    // 入力モードの表示を出し直すために，最後に出したモードを覚える
    gint shownDirect;
    // 「変換の準備をしています」を出しているか
    gboolean showsPreparing;
    guint wakeSource;
    guint panelSource;
    // 今の入力メニューにある項目の番号(押された項目が，まだあるかを確かめる)
    std::vector<uint32_t> *menuIds;
    // 入力先のアプリの名前(IBus 1.5.27 からの focus-in-id で知る．知らなければ空)
    std::string *application;
    // 入力先を見分ける値(IBus が入力先ごとに付ける場所の名前)．分からなければ空
    std::string *window;
};

struct HajimeEngineClass {
    IBusEngineClass parent;
};

G_DEFINE_TYPE(HajimeEngine, hajime_engine, IBUS_TYPE_ENGINE)

namespace {

// いま入力先になっているエンジン(GNOME Shell の拡張で押した候補を，このエンジンの入力欄に入れる)
HajimeEngine *focusedEngine = nullptr;

#ifdef HAJIME_SHELL_POPUP
// GNOME Shell の拡張に画像を渡す接続と，画像を出しているか，モード表示を消すための予約
hajime::ShellPopup *shell = nullptr;
bool shellShown = false;
guint shellSource = 0;

bool shellAvailable() {
    return shell != nullptr && shell->available() && hajime_bridge_popup_supported(bridge) != 0;
}

void presentShell();
bool screenReader();

gboolean onShellWake(gpointer) {
    shellSource = 0;
    presentShell();
    return G_SOURCE_REMOVE;
}

// 今の中身を GNOME Shell の拡張に出してもらう．出すものが無ければ隠す
void presentShell() {
    if (shell == nullptr) {
        return;
    }
    if (shellSource != 0) {
        g_source_remove(shellSource);
        shellSource = 0;
    }
    const uint32_t scale = shell->scale();
    HajimePicture picture{};
    // 隠したあとに出し直すときは，前と同じ画像でも描く(拡張は隠すときに画像を捨てる)
    const uint32_t result = hajime_bridge_popup_render(bridge, scale, shellShown ? 0 : 1, &picture);
    if (result == HAJIME_POPUP_HIDDEN) {
        if (shellShown) {
            shell->hide();
            shellShown = false;
        }
        return;
    }
    if (result == HAJIME_POPUP_PICTURE) {
        // 候補ウィンドウと同じく，入力中の文字の頭にそろえる．変換して文節を選んでいるあいだは，カーソルを選んでいる文節に
        // 置いてあるので，入力位置に付いていかせる．頭の場所は拡張が覚える(アプリが知らせる入力位置は遅れることがあり，
        // 組み立てを始めたときにここで覚えた入力位置は当てにならない)
        const HajimeEngine *self = focusedEngine;
        shell->show(picture, scale, self == nullptr || self->followsCursor != FALSE);
        shellShown = true;
    }
    // スクリーンリーダーを使う設定のときは，選んでいる候補などを読み上げてもらう(候補ウィンドウと同じ文．変わったときだけ)
    if (screenReader()) {
        shell->announce(hajime_bridge_popup_announcement(bridge));
    }
    // モード表示は，出しておく時間が過ぎたら消す
    const uint32_t wake = hajime_bridge_popup_wake_after(bridge);
    if (wake != 0) {
        shellSource = g_timeout_add(wake, onShellWake, nullptr);
    }
}

// 文字の組み立てを始める
void beginShell() {
    if (shell != nullptr) {
        shell->begin();
    }
}

void hideShell() {
    if (shellSource != 0) {
        g_source_remove(shellSource);
        shellSource = 0;
    }
    if (shell != nullptr && shellShown) {
        shell->hide();
        shellShown = false;
    }
}
#else
// 画像を描く層(cairo・pango・fontconfig)を入れないビルド
bool shellAvailable() { return false; }
void presentShell() {}
void beginShell() {}
void hideShell() {}
#endif

// 候補の出し先．X11 のセッションは候補ウィンドウ(hajime-candidate-ui)．Wayland のセッションは，GNOME Shell の拡張が動いていれば
// 拡張に候補ウィンドウと同じ画像を出してもらい，動いていなければ IBus の候補の一覧に出す．
// 組み立てている途中で出し先が変わっても(候補ウィンドウが起動した・落ちた)，組み立てを終えるまでは同じ出し先を使う
uint32_t displayOf(HajimeEngine *self) {
    if (hajime_bridge_is_busy(bridge, self->display) != 0) {
        return self->display;
    }
    if (waylandSession()) {
        self->display = shellAvailable() ? HAJIME_DISPLAY_POPUP : HAJIME_DISPLAY_CLIENT;
    } else {
        self->display = hajime_bridge_window_available(bridge) != 0 ? HAJIME_DISPLAY_WINDOW : HAJIME_DISPLAY_CLIENT;
    }
    return self->display;
}

// 入力位置の前の文字(最後の length 字)．欄の先頭では空，読めない欄・パスワードなどの欄では nullopt
std::optional<std::string> precedingText(HajimeEngine *self, uint32_t length) {
    auto *engine = IBUS_ENGINE(self);
    if (length == 0 || self->secure || (engine->client_capabilities & IBUS_CAP_SURROUNDING_TEXT) == 0) {
        return std::nullopt;
    }
    IBusText *text = nullptr;
    guint cursor = 0;
    guint anchor = 0;
    ibus_engine_get_surrounding_text(engine, &text, &cursor, &anchor);
    if (text == nullptr) {
        return std::nullopt;
    }
    const gchar *content = ibus_text_get_text(text);
    const glong total = g_utf8_strlen(content, -1);
    // 選んでいる範囲があれば，その頭までを前の文字とする
    const glong end = std::min<glong>(std::min(cursor, anchor), total);
    const glong begin = end > static_cast<glong>(length) ? end - static_cast<glong>(length) : 0;
    const gchar *from = g_utf8_offset_to_pointer(content, begin);
    const gchar *to = g_utf8_offset_to_pointer(content, end);
    return std::string(from, static_cast<size_t>(to - from));
}

// 入力先で選んでいる文字(最大 maximum 字)．選んでいない・読めない・長すぎるなら空
std::string selectedText(HajimeEngine *self, glong maximum) {
    auto *engine = IBUS_ENGINE(self);
    if (self->secure || (engine->client_capabilities & IBUS_CAP_SURROUNDING_TEXT) == 0) {
        return {};
    }
    IBusText *text = nullptr;
    guint cursor = 0;
    guint anchor = 0;
    ibus_engine_get_surrounding_text(engine, &text, &cursor, &anchor);
    if (text == nullptr || cursor == anchor) {
        return {};
    }
    const gchar *content = ibus_text_get_text(text);
    const glong total = g_utf8_strlen(content, -1);
    const glong begin = std::min<glong>(std::min(cursor, anchor), total);
    const glong end = std::min<glong>(std::max(cursor, anchor), total);
    if (end - begin > maximum) {
        return {};
    }
    const gchar *from = g_utf8_offset_to_pointer(content, begin);
    const gchar *to = g_utf8_offset_to_pointer(content, end);
    return std::string(from, static_cast<size_t>(to - from));
}

// 入力先のアプリの名前．Wayland では IBus に GNOME Shell の名前しか届かないので，GNOME Shell の拡張に聞く．分からなければ空
std::string applicationName(const HajimeEngine *self) {
#ifdef HAJIME_SHELL_POPUP
    if (self->application->empty() && shell != nullptr && waylandSession()) {
        return shell->application();
    }
#endif
    return *self->application;
}

// 入力先のウィンドウを見分ける値．Wayland では，どのウィンドウでも IBus の入力先は GNOME Shell の 1 つなので，拡張に聞く．
// 分からなければ空
std::string windowIdentifier(const HajimeEngine *self) {
#ifdef HAJIME_SHELL_POPUP
    if (self->application->empty() && shell != nullptr && waylandSession()) {
        return shell->window();
    }
#endif
    return *self->window;
}

// エンジンに渡す入力欄のようす．文字列と入力位置は，この値が生きているあいだ有効
struct Field {
    std::string application;
    std::string window;
    std::optional<std::string> preceding;
    std::optional<HajimeRect> caret;
    HajimeContext context{};

    Field(HajimeEngine *self, uint32_t precedingLength, std::optional<HajimeRect> anchor)
        : application(applicationName(self)), window(windowIdentifier(self)), preceding(precedingText(self, precedingLength)), caret(anchor) {
        context.application_id = application.empty() ? nullptr : application.c_str();
        context.window_id = window.empty() ? nullptr : window.c_str();
        context.secure = self->secure ? 1 : 0;
        context.is_private = self->isPrivate ? 1 : 0;
        context.preceding_text = preceding ? preceding->c_str() : nullptr;
        context.caret = caret ? &*caret : nullptr;
    }
    Field(const Field &) = delete;
    Field &operator=(const Field &) = delete;
};

// 入力位置(画面の上の位置)．候補ウィンドウ(X11)を置く基準にする．GNOME の Wayland では，候補の画像は拡張が置くが，
// パレットと手書きのウィンドウは XWayland のウィンドウなので，GNOME Shell が知らせる入力位置に置ける
std::optional<HajimeRect> anchorFor(HajimeEngine *self, uint32_t display) {
    return display == HAJIME_DISPLAY_WINDOW || display == HAJIME_DISPLAY_POPUP ? *self->start : std::nullopt;
}

bool apply(HajimeEngine *self, uint32_t display);

// 候補のウィンドウは，入力中の文字の頭(組み立てを始めたときの入力位置)にそろえる．変換して文節を選んでいるあいだは，
// カーソルを選んでいる文節に置いてあるので，アプリが知らせるカーソルの位置にそろえる
void reportCaret(HajimeEngine *self, uint32_t display) {
    if (hajime_bridge_is_composing(bridge, display) == 0 || !*self->start) {
        return;
    }
    const HajimeRect &begin = **self->start;
    const HajimeRect anchor = self->followsCursor ? self->cursor : begin;
    std::optional<HajimeRect> composition;
    if (self->cursor.y == begin.y && self->cursor.x >= begin.x) {
        composition = HajimeRect{begin.x, begin.y, std::max(self->cursor.x - begin.x, 1), begin.height};
    }
    const bool sameComposition = composition ? sameRect(*self->sentComposition, *composition) : !*self->sentComposition;
    if (sameRect(*self->sentAnchor, anchor) && sameComposition) {
        return;
    }
    *self->sentAnchor = anchor;
    *self->sentComposition = composition;
    hajime_bridge_caret(bridge, display, &anchor, composition ? &*composition : nullptr);
}

void updateModeProperty(HajimeEngine *self, uint32_t display) {
    const gint direct = hajime_bridge_is_direct(bridge, display);
    if (direct == self->shownDirect) {
        return;
    }
    self->shownDirect = direct;
    const char *symbol = direct != 0 ? "A" : "あ";
    IBusProperty *property = ibus_property_new(MODE_PROPERTY, PROP_TYPE_NORMAL, ibus_text_new_from_string("入力モード"), nullptr,
                                               ibus_text_new_from_string("入力モード"), TRUE, TRUE, PROP_STATE_UNCHECKED, nullptr);
    ibus_property_set_symbol(property, ibus_text_new_from_string(symbol));
    ibus_engine_update_property(IBUS_ENGINE(self), property);
}

// 入力モードの表示と入力メニュー(Windows の入力メニューと同じ項目)を，今の設定に合わせて登録し直す
void registerProperties(HajimeEngine *self, uint32_t display) {
    IBusPropList *list = ibus_prop_list_new();
    const gint direct = hajime_bridge_is_direct(bridge, display);
    self->shownDirect = direct;
    IBusProperty *mode = ibus_property_new(MODE_PROPERTY, PROP_TYPE_NORMAL, ibus_text_new_from_string("入力モード"), nullptr,
                                           ibus_text_new_from_string("入力モード"), TRUE, TRUE, PROP_STATE_UNCHECKED, nullptr);
    ibus_property_set_symbol(mode, ibus_text_new_from_string(direct != 0 ? "A" : "あ"));
    ibus_prop_list_append(list, mode);

    IBusPropList *items = ibus_prop_list_new();
    const size_t count = hajime_bridge_load_menu(bridge);
    self->menuIds->assign(count, 0);
    std::vector<IBusProperty *> checkables;
    for (size_t index = 0; index < count; ++index) {
        const uint32_t id = hajime_bridge_menu_id(bridge, index);
        const char *label = hajime_bridge_menu_label(bridge, index);
        const bool checked = hajime_bridge_menu_checked(bridge, index) != 0;
        (*self->menuIds)[index] = id;
        const bool checkable = hajime_bridge_menu_checkable(bridge, index) != 0;
        // 名前は並びの順ではなく項目の番号から作る．GNOME Shell は，エンジンを選んだときに受け取った項目を出し続けるので，
        // あとで項目が増減しても(「手書き入力」など)，押した項目と名前が食い違わない
        const std::string name = id == 0 ? MENU_SEPARATOR_PREFIX + std::to_string(index) : MENU_ITEM_PREFIX + std::to_string(id);
        IBusProperty *item = ibus_property_new(name.c_str(), id == 0 ? PROP_TYPE_SEPARATOR : (checkable ? PROP_TYPE_TOGGLE : PROP_TYPE_NORMAL),
                                               ibus_text_new_from_string(label != nullptr ? label : ""), nullptr, nullptr, TRUE, TRUE,
                                               checked ? PROP_STATE_CHECKED : PROP_STATE_UNCHECKED, nullptr);
        ibus_prop_list_append(items, item);
        if (checkable) {
            checkables.push_back(IBUS_PROPERTY(g_object_ref(item)));
        }
    }
    IBusProperty *menu = ibus_property_new(MENU_PROPERTY, PROP_TYPE_MENU, ibus_text_new_from_string("Hajime IME"), nullptr, nullptr, TRUE, TRUE,
                                           PROP_STATE_UNCHECKED, items);
    ibus_prop_list_append(list, menu);
    ibus_engine_register_properties(IBUS_ENGINE(self), list);
    // GNOME Shell は，登録し直した項目を読まず，1 つずつの更新(名前と種類が同じもの)だけを読む．印の付け外しは更新でも知らせる
    for (IBusProperty *item : checkables) {
        ibus_engine_update_property(IBUS_ENGINE(self), item);
        g_object_unref(item);
    }
}

// IBus の候補の一覧を出し直す(候補のウィンドウを入力位置に置けないとき)
void showPanel(HajimeEngine *self) {
    auto *engine = IBUS_ENGINE(self);
    hajime_bridge_load_panel(bridge);
    const size_t count = hajime_bridge_candidate_count(bridge);
    const char *note = hajime_bridge_note(bridge);
    const char *hints = hajime_bridge_hints(bridge);
    std::string auxiliary = note != nullptr ? note : "";
    if (hints != nullptr && hints[0] != '\0') {
        auxiliary += auxiliary.empty() ? "" : "　";
        auxiliary += hints;
    }
    ibus_engine_update_auxiliary_text(engine, ibus_text_new_from_string(auxiliary.c_str()), auxiliary.empty() ? FALSE : TRUE);
    if (count == 0) {
        ibus_engine_hide_lookup_table(engine);
        return;
    }
    const int32_t selected = hajime_bridge_selected(bridge);
    // エンジンが 1 ページ分の候補を送るので，すべてを 1 ページに出す
    IBusLookupTable *table = ibus_lookup_table_new(static_cast<guint>(count), selected >= 0 ? static_cast<guint>(selected) : 0,
                                                   selected >= 0 ? TRUE : FALSE, FALSE);
    ibus_lookup_table_set_orientation(table, IBUS_ORIENTATION_VERTICAL);
    for (size_t index = 0; index < count; ++index) {
        const char *text = hajime_bridge_candidate(bridge, index);
        const char *comment = hajime_bridge_candidate_comment(bridge, index);
        std::string label = text != nullptr ? text : "";
        if (comment != nullptr && comment[0] != '\0') {
            label += "  ";
            label += comment;
        }
        ibus_lookup_table_append_candidate(table, ibus_text_new_from_string(label.c_str()));
    }
    ibus_engine_update_lookup_table(engine, table, TRUE);
}

gboolean onWake(gpointer data) {
    auto *self = static_cast<HajimeEngine *>(data);
    self->wakeSource = 0;
    const uint32_t display = displayOf(self);
    const Field field(self, hajime_bridge_preceding_text_length(bridge, display), anchorFor(self, display));
    hajime_bridge_wake(bridge, display, &field.context);
    apply(self, display);
    return G_SOURCE_REMOVE;
}

void cancelWake(HajimeEngine *self) {
    if (self->wakeSource != 0) {
        g_source_remove(self->wakeSource);
        self->wakeSource = 0;
    }
}

// 直前の要求の結果(確定・入力中の文字・再変換の求め)を入力欄に反映し，続きの wake を予約する．
// 再変換を頼まれたのに始められなかった(選んでいる文字が無い・変換し直せない)ときは false
bool apply(HajimeEngine *self, uint32_t display) {
    auto *engine = IBUS_ENGINE(self);
    // 入力中の予測を確定した直後に戻すとき，入力位置の前の文字を消してから入力中の文字にする
    const uint32_t replaced = hajime_bridge_replaced_length(bridge);
    if (replaced > 0 && (engine->client_capabilities & IBUS_CAP_SURROUNDING_TEXT) != 0) {
        // エンジンは UTF-16 で数えるので，文字の数にする(絵文字などは UTF-16 では 2 つで 1 文字)
        const auto preceding = precedingText(self, replaced);
        const uint32_t characters = hajime_bridge_replaced_characters(bridge, preceding ? preceding->c_str() : nullptr);
        ibus_engine_delete_surrounding_text(engine, -static_cast<gint>(characters), characters);
    }
    const char *commit = hajime_bridge_commit(bridge);
    if (commit != nullptr && commit[0] != '\0') {
        ibus_engine_commit_text(engine, ibus_text_new_from_string(commit));
    }
    if (hajime_bridge_has_preedit(bridge) != 0) {
        std::string whole;
        struct Span {
            guint begin;
            guint end;
            uint32_t style;
        };
        std::vector<Span> spans;
        guint position = 0;
        const size_t count = hajime_bridge_preedit_count(bridge);
        for (size_t index = 0; index < count; ++index) {
            uint32_t style = HAJIME_STYLE_READING;
            const char *text = hajime_bridge_preedit_text(bridge, index, &style);
            if (text == nullptr) {
                continue;
            }
            const guint length = static_cast<guint>(g_utf8_strlen(text, -1));
            spans.push_back(Span{position, position + length, style});
            position += length;
            whole += text;
        }
        IBusText *preedit = ibus_text_new_from_string(whole.c_str());
        for (const Span &span : spans) {
            // 変換の見直しで割れた所は二重の下線にして，ほかの区間と見分ける
            ibus_text_append_attribute(preedit, IBUS_ATTR_TYPE_UNDERLINE, span.style == HAJIME_STYLE_DISPUTED ? IBUS_ATTR_UNDERLINE_DOUBLE : IBUS_ATTR_UNDERLINE_SINGLE,
                                       span.begin, static_cast<gint>(span.end));
            if (span.style == HAJIME_STYLE_AGREED) {
                ibus_text_append_attribute(preedit, IBUS_ATTR_TYPE_FOREGROUND, AGREED_FOREGROUND, span.begin, static_cast<gint>(span.end));
            }
            if (span.style == HAJIME_STYLE_FOCUSED) {
                ibus_text_append_attribute(preedit, IBUS_ATTR_TYPE_BACKGROUND, FOCUSED_BACKGROUND, span.begin, static_cast<gint>(span.end));
                ibus_text_append_attribute(preedit, IBUS_ATTR_TYPE_FOREGROUND, FOCUSED_FOREGROUND, span.begin, static_cast<gint>(span.end));
            }
        }
        // カーソルの位置は字の数で渡す(ブリッジはバイト数で返す)
        const size_t bytes = std::min(hajime_bridge_preedit_cursor(bridge), whole.size());
        const glong cursor = g_utf8_pointer_to_offset(whole.c_str(), whole.c_str() + bytes);
        self->followsCursor = hajime_bridge_follows_cursor(bridge) != 0;
        // 入力先から外れたときは，出ている入力中の文字を IBus が確定する(IBUS_ENGINE_PREEDIT_COMMIT)
        ibus_engine_update_preedit_text_with_mode(engine, preedit, static_cast<guint>(cursor), whole.empty() ? FALSE : TRUE, IBUS_ENGINE_PREEDIT_COMMIT);
    }
    // 返事が遅れて受け取ったことにしたキーを，エンジンが使わなかった．アプリに送り直す(Windows と同じ)．
    // キーはもう離されていることがあるので，離したことも続けて知らせる(押したままとみなしてくり返さないように)
    HajimeNativeKey unused{};
    if (hajime_bridge_unused_key(bridge, &unused) != 0) {
        ibus_engine_forward_key_event(engine, unused.symbol, unused.code, unused.state);
        ibus_engine_forward_key_event(engine, unused.symbol, unused.code, unused.state | IBUS_RELEASE_MASK);
    }
    // エンジンの準備を待っているあいだは，溜めたキー(入力中の文字)の近くに，待っていることを出す
    const gboolean preparing = hajime_bridge_is_preparing(bridge, display) != 0 ? TRUE : FALSE;
    if (preparing != self->showsPreparing) {
        self->showsPreparing = preparing;
        ibus_engine_update_auxiliary_text(engine, ibus_text_new_from_static_string(preparing != FALSE ? HAJIME_PREPARING_NOTE : ""), preparing);
    }
    updateModeProperty(self, display);
    // 再変換と単語の登録は，入力先で選んでいる文字を読んでエンジンに渡す
    const uint32_t reconversion = hajime_bridge_reconversion_length(bridge);
    const uint32_t registration = hajime_bridge_registration_length(bridge);
    const uint32_t wake = hajime_bridge_wake_after(bridge);
    if (registration > 0) {
        // 選んでいる文字が無ければ，空の欄で開く(Windows と同じ)
        hajime_bridge_register_word(bridge, selectedText(self, registration).c_str());
    }
    if (reconversion > 0) {
        const std::string selected = selectedText(self, reconversion);
        if (!selected.empty()) {
            // 選んだ文字の前の文字は，読みを決める手がかりにする(3 のあとの「月」)
            const Field field(self, hajime_bridge_preceding_text_length(bridge, display), anchorFor(self, display));
            hajime_bridge_reconvert(bridge, display, selected.c_str(), &field.context);
            apply(self, display);
            // 返事が遅れているときも，あとで変換を出すので，始めたものとみなす(キーをアプリに渡さない)
            return hajime_bridge_is_busy(bridge, display) != 0;
        }
    }
    if (display == HAJIME_DISPLAY_WINDOW) {
        reportCaret(self, display);
    }
    if (display == HAJIME_DISPLAY_POPUP) {
        presentShell();
    }
    cancelWake(self);
    if (wake != 0) {
        self->wakeSource = g_timeout_add(wake, onWake, self);
    }
    return reconversion == 0;
}

void resetAnchors(HajimeEngine *self) {
    self->start->reset();
    self->sentAnchor->reset();
    self->sentComposition->reset();
    self->followsCursor = FALSE;
}

// 左右の Alt なら，単独で押した修飾キーとしての種類．ほかのキーなら HAJIME_KEY_CHARACTER(hajime_bridge_solo_key)
uint32_t soloKind(guint keyval) {
    switch (keyval) {
    case IBUS_KEY_Alt_L:
        return HAJIME_KEY_LEFT_ALT;
    case IBUS_KEY_Alt_R:
        return HAJIME_KEY_RIGHT_ALT;
    default:
        return HAJIME_KEY_CHARACTER;
    }
}

gboolean processKeyEvent(IBusEngine *engine, guint keyval, guint keycode, guint state) {
    auto *self = reinterpret_cast<HajimeEngine *>(engine);
    // 送り直したキー(apply)が戻ってきたら，もう一度は受け取らない
    if (bridge == nullptr || (state & IBUS_FORWARD_MASK) != 0) {
        return FALSE;
    }
    // IBus はキーの時刻を知らせないので，届いた時刻を使う
    const auto time = static_cast<uint32_t>(g_get_monotonic_time() / 1000);
    const uint32_t display = displayOf(self);
    auto code = keyCode(keyval, keycode);
    // 切り替えなどのキーに割り当てた Alt を単独で押したか．Alt はアプリにこれまでどおり渡す
    {
        const bool combined = (state & (IBUS_SHIFT_MASK | IBUS_CONTROL_MASK | IBUS_SUPER_MASK | IBUS_MOD4_MASK)) != 0;
        const uint32_t solo = combined ? static_cast<uint32_t>(HAJIME_KEY_CHARACTER) : soloKind(keyval);
        const Field field(self, 0, anchorFor(self, display));
        if (hajime_bridge_solo_key(bridge, display, solo, (state & IBUS_RELEASE_MASK) != 0 ? 1 : 0, time, &field.context) != 0) {
            apply(self, display);
        }
    }
    if ((state & IBUS_RELEASE_MASK) != 0) {
        const auto released = code.value_or(KeyCode{HAJIME_KEY_CHARACTER, {}});
        const Field field(self, 0, anchorFor(self, display));
        if (hajime_bridge_key_released(bridge, display, released.kind, released.text.empty() ? nullptr : released.text.c_str(), keycode, time,
                                       &field.context) != 0) {
            apply(self, display);
        }
        return FALSE;
    }
    // 設定の「キー配列」(US・Dvorak・Colemak)を選んでいれば，OS の配列ではなくキーの位置から文字を決める(Windows と同じ表)．
    // Ctrl・Alt を押したショートカットは OS の配列のままにする
    if ((state & (IBUS_CONTROL_MASK | IBUS_MOD1_MASK | IBUS_SUPER_MASK | IBUS_MOD4_MASK)) == 0) {
        const uint32_t character =
            hajime_bridge_layout_character(bridge, display, keycode, (state & IBUS_SHIFT_MASK) != 0 ? 1 : 0, (state & IBUS_LOCK_MASK) != 0 ? 1 : 0);
        if (character != 0) {
            code = KeyCode{HAJIME_KEY_CHARACTER, utf8(character)};
        }
    }
    if (!code) {
        return FALSE;
    }
    // Super を押したショートカットはアプリに渡す(エンジンに送る形には Super が無く，ふつうの文字として打ってしまう)．
    // 組み立てている途中なら，確定してから渡す(macOS の Command と同じ)
    if ((state & (IBUS_SUPER_MASK | IBUS_MOD4_MASK)) != 0) {
        if (hajime_bridge_is_busy(bridge, display) != 0) {
            hajime_bridge_deactivate(bridge, display);
            apply(self, display);
            resetAnchors(self);
        }
        return FALSE;
    }
    // 組み立てていないときは今の入力位置を使う．組み立てている途中は，組み立てを始めたときの位置(入力中の文字の頭)を使う
    if (hajime_bridge_is_composing(bridge, display) == 0 || !*self->start) {
        *self->start = self->cursor;
        self->followsCursor = FALSE;
        if (display == HAJIME_DISPLAY_POPUP) {
            beginShell();
        }
    }
    const Field field(self, hajime_bridge_preceding_text_length(bridge, display), anchorFor(self, display));
    const HajimeNativeKey native{keyval, keycode, state};
    const int handled = hajime_bridge_key(bridge, display, code->kind, code->text.empty() ? nullptr : code->text.c_str(), code->number,
                                          modifiers(state), code->keypad ? 1 : 0, keycode, time, &native, &field.context);
    // 再変換を始められなければ，キーをアプリに渡す(Ctrl+Shift+R などをアプリで使えるように．Windows・macOS と同じ)
    const bool applied = apply(self, display);
    return handled != 0 && applied ? TRUE : FALSE;
}

// 入力先になった
void enter(HajimeEngine *self) {
    if (bridge == nullptr) {
        return;
    }
    self->focused = TRUE;
    focusedEngine = self;
    const uint32_t display = displayOf(self);
    resetAnchors(self);
    *self->start = self->cursor;
    const Field field(self, 0, anchorFor(self, display));
    hajime_bridge_activate(bridge, display, &field.context);
    apply(self, display);
    registerProperties(self, display);
}

// 入力先になった(アプリの名前の知らせなし．古い IBus と，IBus がこのエンジンのシグナルを確かめ終える前の最初の 1 度)
void focusIn(IBusEngine *engine) {
    auto *self = reinterpret_cast<HajimeEngine *>(engine);
    self->application->clear();
    self->window->clear();
    enter(self);
    IBUS_ENGINE_CLASS(hajime_engine_parent_class)->focus_in(engine);
}

// IBus が知らせる入力先の名前(「gtk3-im:gedit」のように，つなぎ方とアプリの名前を : でつないだもの)から，アプリの名前を取り出す．
// アプリの名前が無いもの(「xim」「gnome-shell」など，: が無い)は空にする
std::string applicationOf(const gchar *client) {
    if (client == nullptr) {
        return {};
    }
    const std::string_view name(client);
    const size_t separator = name.find(':');
    if (separator == std::string_view::npos) {
        return {};
    }
    return std::string(name.substr(separator + 1));
}

// 入力先になった(IBus 1.5.27 から．入力先のアプリの名前が付く)．アプリごとの辞書と入力モードの記憶に使う．
// IBus は，エンジンがこのシグナルを持つかを起動のあとに 1 度だけ確かめる．確かめ終える前の最初の 1 度は，名前の無い focusIn で届く
void focusInId(IBusEngine *engine, const gchar *path, const gchar *client, gpointer) {
    auto *self = reinterpret_cast<HajimeEngine *>(engine);
    *self->application = applicationOf(client);
    *self->window = path != nullptr ? path : "";
    enter(self);
}

// 入力先から外れたか，組み立てをやめる．出ている入力中の文字は IBus が確定するので，ここでは確定を送らない．
// keepsFocus なら同じ入力欄のままで，まだ出ていなかったキーは，続けて組み立て直す
void finish(HajimeEngine *self, bool keepsFocus = false) {
    if (bridge == nullptr) {
        return;
    }
    auto *engine = IBUS_ENGINE(self);
    cancelWake(self);
    const uint32_t display = displayOf(self);
    hajime_bridge_abandon(bridge, display, keepsFocus ? 1 : 0);
    if (focusedEngine == self) {
        focusedEngine = nullptr;
        // エンジンの消す指示を待たずに消す
        hideShell();
    }
    resetAnchors(self);
    ibus_engine_hide_preedit_text(engine);
    ibus_engine_hide_lookup_table(engine);
    ibus_engine_hide_auxiliary_text(engine);
    self->showsPreparing = FALSE;
}

void focusOut(IBusEngine *engine) {
    reinterpret_cast<HajimeEngine *>(engine)->focused = FALSE;
    finish(reinterpret_cast<HajimeEngine *>(engine));
    IBUS_ENGINE_CLASS(hajime_engine_parent_class)->focus_out(engine);
}

void focusOutId(IBusEngine *engine, const gchar *, gpointer) {
    reinterpret_cast<HajimeEngine *>(engine)->focused = FALSE;
    finish(reinterpret_cast<HajimeEngine *>(engine));
}

// 入力先のアプリの名前を知らせてもらうシグナル(has-focus-id・focus-in-id・focus-out-id)が，動いている IBus にあるか．
// ビルドする IBus(Ubuntu 22.04 の 1.5.26)のヘッダーには無いので，名前で探す
bool hasFocusId() {
    auto *klass = static_cast<GObjectClass *>(g_type_class_ref(IBUS_TYPE_ENGINE));
    const bool found = g_object_class_find_property(klass, "has-focus-id") != nullptr &&
                       g_signal_lookup("focus-in-id", IBUS_TYPE_ENGINE) != 0 &&
                       g_signal_lookup("focus-out-id", IBUS_TYPE_ENGINE) != 0;
    g_type_class_unref(klass);
    return found;
}

// エンジンを作る(IBus が入力欄ごとに頼む)．アプリの名前を知らせてもらえる IBus なら，そう頼んで作る．
// そうでなければ nullptr を返して，IBus の決まりの作り方(名前の知らせなし)に任せる
IBusEngine *createEngine(IBusFactory *factory, const gchar *name, gpointer) {
    static guint count = 0;
    if (g_strcmp0(name, ENGINE_NAME) != 0 || !hasFocusId()) {
        return nullptr;
    }
    count += 1;
    g_autofree gchar *path = g_strdup_printf("/org/freedesktop/IBus/Engine/%u", count);
    auto *engine = static_cast<IBusEngine *>(
        g_object_new(hajime_engine_get_type(), "engine-name", name, "object-path", path, "connection",
                     ibus_service_get_connection(IBUS_SERVICE(factory)), "has-focus-id", TRUE, nullptr));
    g_signal_connect(engine, "focus-in-id", G_CALLBACK(focusInId), nullptr);
    g_signal_connect(engine, "focus-out-id", G_CALLBACK(focusOutId), nullptr);
    return engine;
}

void reset(IBusEngine *engine) {
    auto *self = reinterpret_cast<HajimeEngine *>(engine);
    finish(self, self->focused != FALSE);
    // 入力欄が組み立てをやめさせただけで，入力先はこの欄のまま(LibreOffice は，入力先になったあとにも reset を呼ぶ)．入力先になった
    // 知らせはもう来ないので，ここで戻す．戻さないと，候補ウィンドウが入力中の文字の頭にそろわず，押した候補も入らない
    if (bridge != nullptr && self->focused != FALSE) {
        focusedEngine = self;
        *self->start = self->cursor;
        // 送り直したキーの結果を受け取りに来る予約をする
        apply(self, displayOf(self));
    }
    IBUS_ENGINE_CLASS(hajime_engine_parent_class)->reset(engine);
}

void disable(IBusEngine *engine) {
    finish(reinterpret_cast<HajimeEngine *>(engine));
    IBUS_ENGINE_CLASS(hajime_engine_parent_class)->disable(engine);
}

void setCursorLocation(IBusEngine *engine, gint x, gint y, gint width, gint height) {
    auto *self = reinterpret_cast<HajimeEngine *>(engine);
    self->cursor = HajimeRect{x, y, std::max(width, 1), std::max(height, 1)};
    if (bridge != nullptr) {
        const uint32_t display = displayOf(self);
        if (display == HAJIME_DISPLAY_WINDOW) {
            reportCaret(self, display);
        }
    }
    IBUS_ENGINE_CLASS(hajime_engine_parent_class)->set_cursor_location(engine, x, y, width, height);
}

// 文字を伏せて見せる欄の印(IBUS_INPUT_HINT_HIDDEN_TEXT)．IBus 1.5.34 からで，ビルドする IBus のヘッダーには無い．
// GNOME の Wayland は，PIN の欄の種類を知らせず，この印だけを付ける
constexpr guint HIDDEN_TEXT_HINT = 1u << 12;
// 打った内容を覚えてほしくない欄の印(IBUS_INPUT_HINT_PRIVATE．IBus 1.5.26 から)
constexpr guint PRIVATE_HINT = 1u << 11;

// パスワードなどの欄では，キーをそのままアプリに渡す．前の文字列も読まない
void setContentType(IBusEngine *engine, guint purpose, guint hints) {
    auto *self = reinterpret_cast<HajimeEngine *>(engine);
    self->secure = purpose == IBUS_INPUT_PURPOSE_PASSWORD || purpose == IBUS_INPUT_PURPOSE_PIN || (hints & HIDDEN_TEXT_HINT) != 0;
    self->isPrivate = (hints & PRIVATE_HINT) != 0;
}

// IBus の候補の一覧で候補を押した．エンジンは次の wake で，キーで選んだのと同じに処理する
void candidateClicked(IBusEngine *engine, guint index, guint, guint) {
    auto *self = reinterpret_cast<HajimeEngine *>(engine);
    if (bridge == nullptr || hajime_bridge_choose(bridge, index) == 0) {
        return;
    }
    const Field field(self, 0, std::nullopt);
    hajime_bridge_wake(bridge, HAJIME_DISPLAY_CLIENT, &field.context);
    apply(self, HAJIME_DISPLAY_CLIENT);
}

void propertyActivate(IBusEngine *engine, const gchar *name, guint) {
    auto *self = reinterpret_cast<HajimeEngine *>(engine);
    if (bridge == nullptr || name == nullptr) {
        return;
    }
    const uint32_t display = displayOf(self);
    const std::string_view property(name);
    if (property == MODE_PROPERTY) {
        // 入力モードの表示を押すと，日本語と英数を切り替える
        hajime_bridge_set_mode(bridge, display, hajime_bridge_is_direct(bridge, display) != 0 ? 0 : 1);
        apply(self, display);
        return;
    }
    const std::string_view prefix(MENU_ITEM_PREFIX);
    if (property.substr(0, prefix.size()) != prefix) {
        return;
    }
    const uint32_t id = static_cast<uint32_t>(std::strtoul(name + prefix.size(), nullptr, 10));
    if (id == 0 || std::find(self->menuIds->begin(), self->menuIds->end(), id) == self->menuIds->end()) {
        return;
    }
    if (!*self->start) {
        *self->start = self->cursor;
    }
    // 単語の登録に渡す，入力先で選んでいる文字(無ければ，語を入れずに登録の画面を開く)
    const std::string selected = selectedText(self, MAXIMUM_REGISTRATION_LENGTH);
    // 入力位置の前の文字は，「再変換」で，確定した直後なら確定する前の変換に戻すのに使う
    const Field field(self, hajime_bridge_preceding_text_length(bridge, display), anchorFor(self, display));
    hajime_bridge_menu_select(bridge, display, id, selected.empty() ? nullptr : selected.c_str(), &field.context);
    apply(self, display);
    // 「ライブ変換」の印を付け直す
    registerProperties(self, display);
}

// ブリッジが，IBus の候補の一覧に出す候補が変わったと知らせた
gboolean onPanel(gint, GIOCondition, gpointer data) {
    auto *self = static_cast<HajimeEngine *>(data);
    const uint32_t display = displayOf(self);
    if (display == HAJIME_DISPLAY_POPUP) {
        // 入力欄ごとのエンジンがそれぞれこの知らせを受ける．入力先のエンジンだけが出す
        if (self->focused) {
            presentShell();
        } else {
            // 知らせを読み捨てる(読まないと，入力先が無いあいだ，この知らせが届き続ける)．中身はブリッジが覚えている
            hajime_bridge_load_panel(bridge);
        }
    } else if (display == HAJIME_DISPLAY_CLIENT && self->focused) {
        showPanel(self);
    } else {
        hajime_bridge_load_panel(bridge);
    }
    return G_SOURCE_CONTINUE;
}

#ifdef HAJIME_SHELL_POPUP
// GNOME Shell の拡張で，画像の (x, y)(論理ピクセル)を押した．候補に当たっていれば，エンジンがキーで選んだのと同じに処理する
void pressedInShell(double x, double y) {
    HajimeEngine *self = focusedEngine;
    if (self == nullptr || displayOf(self) != HAJIME_DISPLAY_POPUP || hajime_bridge_popup_choose(bridge, x, y) == 0) {
        return;
    }
    const Field field(self, 0, std::nullopt);
    hajime_bridge_wake(bridge, HAJIME_DISPLAY_POPUP, &field.context);
    apply(self, HAJIME_DISPLAY_POPUP);
}

// 入力先のアプリが変わったと，GNOME Shell の拡張が知らせた．入力先になった知らせ(IBus)より遅れて届いたときのために，もう一度知らせる
void applicationChanged() {
    HajimeEngine *self = focusedEngine;
    if (self == nullptr || self->focused == FALSE || !self->application->empty() || applicationName(self).empty()) {
        return;
    }
    const uint32_t display = displayOf(self);
    if (hajime_bridge_is_composing(bridge, display) != 0) {
        return;
    }
    const Field field(self, 0, anchorFor(self, display));
    hajime_bridge_activate(bridge, display, &field.context);
    apply(self, display);
}

constexpr const char *INTERFACE_SCHEMA = "org.gnome.desktop.interface";
constexpr const char *ACCESSIBILITY_SCHEMA = "org.gnome.desktop.a11y.interface";
constexpr const char *READER_SCHEMA = "org.gnome.desktop.a11y.applications";

// schema が入っていて key を持つなら，その設定を開く．無ければ nullptr(g_settings_new は，無い schema で止まる)
GSettings *settingsWith(const char *schema, const char *key) {
    GSettingsSchemaSource *source = g_settings_schema_source_get_default();
    if (source == nullptr) {
        return nullptr;
    }
    g_autoptr(GSettingsSchema) found = g_settings_schema_source_lookup(source, schema, TRUE);
    if (found == nullptr || !g_settings_schema_has_key(found, key)) {
        return nullptr;
    }
    return g_settings_new(schema);
}

GSettings *interfaceSettings = nullptr;
GSettings *accessibilitySettings = nullptr;
GSettings *readerSettings = nullptr;

// スクリーンリーダーを使う設定か(GNOME の screen-reader-enabled)
bool screenReader() {
    return readerSettings != nullptr && g_settings_get_boolean(readerSettings, "screen-reader-enabled") != FALSE;
}

// デスクトップの外観(ダーク，コントラストを上げる設定)を，画像を描く層に伝える
void applyAppearance() {
    bool dark = false;
    bool contrast = false;
    if (interfaceSettings != nullptr) {
        g_autofree gchar *scheme = g_settings_get_string(interfaceSettings, "color-scheme");
        dark = g_strcmp0(scheme, "prefer-dark") == 0;
    }
    if (accessibilitySettings != nullptr) {
        contrast = g_settings_get_boolean(accessibilitySettings, "high-contrast") != FALSE;
    }
    hajime_bridge_popup_set_appearance(bridge, dark ? 1 : 0, contrast ? 1 : 0, 0, 0);
    hajime_bridge_popup_set_reduce_motion(
        bridge, interfaceSettings != nullptr && g_settings_get_boolean(interfaceSettings, "enable-animations") == FALSE ? 1 : 0);
    if (focusedEngine != nullptr && shellShown) {
        presentShell();
    }
}

// GNOME Shell 45 以降の作りの拡張と，42〜44 の作りの拡張．GNOME Shell は自分の版に合うほうだけを動かすので，両方を有効にする
constexpr const char *EXTENSION_UUIDS[] = {"hajime-ime@haji.men", "hajime-ime-legacy@haji.men"};
// 拡張を有効にしたことを覚えるファイル(利用者が無効にしたあとで，また有効にしないため)．利用者ごとの状態の置き場所からの道
constexpr const char *EXTENSION_MARKER = "haji.men/IME/gnome-shell-extension-enabled";

// GNOME Shell が拡張を有効にした返事．有効にできたら(入れた直後で GNOME Shell がまだ拡張を知らないときは，できない)覚える
void extensionEnabled(GObject *source, GAsyncResult *result, gpointer) {
    g_autoptr(GVariant) reply = g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, nullptr);
    gboolean enabled = FALSE;
    if (reply == nullptr || !g_variant_is_of_type(reply, G_VARIANT_TYPE("(b)"))) {
        return;
    }
    g_variant_get(reply, "(b)", &enabled);
    if (enabled == FALSE) {
        return;
    }
    g_autofree gchar *marker = g_build_filename(g_get_user_state_dir(), EXTENSION_MARKER, nullptr);
    g_autofree gchar *folder = g_path_get_dirname(marker);
    if (g_mkdir_with_parents(folder, 0700) == 0) {
        g_file_set_contents(marker, "", 0, nullptr);
    }
}

// GNOME の Wayland で初めて使うときに，候補ウィンドウを出す GNOME Shell の拡張を有効にする(1 度だけ．利用者があとで無効にしたら，
// そのままにする)．GNOME でなければ，返事が無いだけで何も起きない
void enableExtensionOnce() {
    if (!waylandSession()) {
        return;
    }
    g_autofree gchar *marker = g_build_filename(g_get_user_state_dir(), EXTENSION_MARKER, nullptr);
    if (g_file_test(marker, G_FILE_TEST_EXISTS)) {
        return;
    }
    g_autoptr(GDBusConnection) session = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, nullptr);
    if (session == nullptr) {
        return;
    }
    for (const char *uuid : EXTENSION_UUIDS) {
        g_dbus_connection_call(session, "org.gnome.Shell", "/org/gnome/Shell", "org.gnome.Shell.Extensions", "EnableExtension",
                               g_variant_new("(s)", uuid), G_VARIANT_TYPE("(b)"), G_DBUS_CALL_FLAGS_NO_AUTO_START, -1, nullptr,
                               extensionEnabled, nullptr);
    }
}

void watchAppearance() {
    interfaceSettings = settingsWith(INTERFACE_SCHEMA, "color-scheme");
    accessibilitySettings = settingsWith(ACCESSIBILITY_SCHEMA, "high-contrast");
    readerSettings = settingsWith(READER_SCHEMA, "screen-reader-enabled");
    if (interfaceSettings != nullptr) {
        g_signal_connect(interfaceSettings, "changed::color-scheme", G_CALLBACK(+[](GSettings *, gchar *, gpointer) { applyAppearance(); }), nullptr);
        g_signal_connect(interfaceSettings, "changed::enable-animations", G_CALLBACK(+[](GSettings *, gchar *, gpointer) { applyAppearance(); }), nullptr);
    }
    if (accessibilitySettings != nullptr) {
        g_signal_connect(accessibilitySettings, "changed::high-contrast", G_CALLBACK(+[](GSettings *, gchar *, gpointer) { applyAppearance(); }), nullptr);
    }
    applyAppearance();
}
#endif

void finalize(GObject *object) {
    auto *self = reinterpret_cast<HajimeEngine *>(object);
    cancelWake(self);
    if (focusedEngine == self) {
        focusedEngine = nullptr;
    }
    if (self->panelSource != 0) {
        g_source_remove(self->panelSource);
    }
    delete self->start;
    delete self->sentAnchor;
    delete self->sentComposition;
    delete self->menuIds;
    delete self->application;
    delete self->window;
    G_OBJECT_CLASS(hajime_engine_parent_class)->finalize(object);
}

} // namespace

static void hajime_engine_class_init(HajimeEngineClass *klass) {
    G_OBJECT_CLASS(klass)->finalize = finalize;
    auto *engine = IBUS_ENGINE_CLASS(klass);
    engine->process_key_event = processKeyEvent;
    engine->focus_in = focusIn;
    engine->focus_out = focusOut;
    engine->reset = reset;
    engine->disable = disable;
    engine->set_cursor_location = setCursorLocation;
    engine->set_content_type = setContentType;
    engine->candidate_clicked = candidateClicked;
    engine->property_activate = propertyActivate;
}

static void hajime_engine_init(HajimeEngine *self) {
    self->start = new std::optional<HajimeRect>();
    self->sentAnchor = new std::optional<HajimeRect>();
    self->sentComposition = new std::optional<HajimeRect>();
    self->menuIds = new std::vector<uint32_t>();
    self->application = new std::string();
    self->window = new std::string();
    self->cursor = HajimeRect{0, 0, 1, 1};
    self->followsCursor = FALSE;
    self->secure = FALSE;
    self->isPrivate = FALSE;
    self->focused = FALSE;
    self->shownDirect = -1;
    self->showsPreparing = FALSE;
    self->wakeSource = 0;
    self->panelSource = 0;
    if (bridge != nullptr) {
        const int fd = hajime_bridge_notify_fd(bridge);
        if (fd >= 0) {
            self->panelSource = g_unix_fd_add(fd, G_IO_IN, onPanel, self);
        }
    }
}

int main(int argc, char **argv) {
    ibus_init();
    IBusBus *bus = ibus_bus_new();
    if (!ibus_bus_is_connected(bus)) {
        g_printerr("Hajime IME: IBus につながりません\n");
        return 1;
    }
    bridge = hajime_bridge_new(HAJIME_ENGINE_PATH);
    if (bridge == nullptr) {
        g_printerr("Hajime IME: エンジンへの橋渡しを作れません\n");
        return 1;
    }
#ifdef HAJIME_SHELL_POPUP
    watchAppearance();
    shell = new hajime::ShellPopup(pressedInShell, applicationChanged);
    enableExtensionOnce();
#endif
    g_signal_connect(bus, "disconnected", G_CALLBACK(ibus_quit), nullptr);
    IBusFactory *factory = ibus_factory_new(ibus_bus_get_connection(bus));
    ibus_factory_add_engine(factory, ENGINE_NAME, hajime_engine_get_type());
    g_signal_connect(factory, "create-engine", G_CALLBACK(createEngine), nullptr);
    // IBus が起動したとき(--ibus)は名前を取るだけでよい．手で起動したとき(試すとき)は，エンジンの説明も IBus に登録する
    const bool startedByIBus = argc > 1 && std::string_view(argv[1]) == "--ibus";
    if (startedByIBus) {
        ibus_bus_request_name(bus, COMPONENT_NAME, 0);
    } else {
        IBusComponent *component =
            ibus_component_new(COMPONENT_NAME, "Hajime IME", "0", "MIT", "Hajime IME", "https://haji.men/", "", "hajime-ime");
        ibus_component_add_engine(component, ibus_engine_desc_new(ENGINE_NAME, "Hajime IME", "Hajime IME", "ja", "MIT", "Hajime IME", "hajime-ime", "default"));
        ibus_bus_register_component(bus, component);
    }
    ibus_main();
    hajime_bridge_free(bridge);
    return 0;
}
