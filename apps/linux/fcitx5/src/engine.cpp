#include "engine.h"

#ifdef HAJIME_PORTAL_APPEARANCE
#include "dbus_public.h"
#endif

#include <algorithm>
#include <ctime>
#include <optional>
#include <string_view>
#include <utility>

#include <fcitx-utils/key.h>
#include <fcitx-utils/keysym.h>
#include <fcitx-utils/log.h>
#include <fcitx-utils/utf8.h>
#include <fcitx/candidatelist.h>
#include <fcitx/inputpanel.h>
#include <fcitx/statusarea.h>
#include <fcitx/surroundingtext.h>
#include <fcitx/text.h>
#include <fcitx/userinterface.h>
#include <fcitx/userinterfacemanager.h>

#ifndef HAJIME_ENGINE_PATH
#error "HAJIME_ENGINE_PATH(エンジンの実行ファイルの場所)を CMake で渡してください"
#endif

namespace hajime {
namespace {

struct KeyCode {
    uint32_t kind;
    std::string text;
    uint32_t number = 0;
    bool keypad = false;
};

bool isKeypad(fcitx::KeySym sym) { return (sym >= FcitxKey_KP_Space && sym <= FcitxKey_KP_9) || sym == FcitxKey_KP_Equal; }

// JIS 配列の ¥ キーのキーの番号(evdev の KEY_YEN に X11 の 8 を足したもの)．このキーは，日本語の配列では「\」の字を出す
constexpr int JIS_YEN_KEYCODE = 132;

// Fcitx 5 のキーを，エンジンのキー(hajime_bridge.h の HajimeKeyKind)にする．エンジンが扱わないキー(修飾キーだけなど)は nullopt
std::optional<KeyCode> keyCode(const fcitx::Key &key) {
    const fcitx::KeySym sym = key.sym();
    // ¥ キーは，出す字(\)ではなくキーの位置で見分ける(R-04．「ろ」のキーも「\」を出すため)．
    // Shift+¥ の | は，配列の文字のまま使う(Windows・macOS と同じ)
    if (key.code() == JIS_YEN_KEYCODE && (sym == FcitxKey_backslash || sym == FcitxKey_yen)) {
        return KeyCode{HAJIME_KEY_YEN, {}};
    }
    switch (sym) {
    case FcitxKey_space:
    case FcitxKey_KP_Space:
        return KeyCode{HAJIME_KEY_SPACE, {}};
    case FcitxKey_Return:
        return KeyCode{HAJIME_KEY_ENTER, {}};
    case FcitxKey_KP_Enter:
        // テンキーの Enter で計算する設定のために，テンキーのキーとして渡す
        return KeyCode{HAJIME_KEY_ENTER, {}, 0, true};
    case FcitxKey_BackSpace:
        return KeyCode{HAJIME_KEY_BACKSPACE, {}};
    case FcitxKey_Delete:
    case FcitxKey_KP_Delete:
        return KeyCode{HAJIME_KEY_DELETE, {}};
    case FcitxKey_Escape:
        return KeyCode{HAJIME_KEY_ESCAPE, {}};
    case FcitxKey_Tab:
    case FcitxKey_ISO_Left_Tab:
        return KeyCode{HAJIME_KEY_TAB, {}};
    case FcitxKey_Up:
    case FcitxKey_KP_Up:
        return KeyCode{HAJIME_KEY_UP, {}};
    case FcitxKey_Down:
    case FcitxKey_KP_Down:
        return KeyCode{HAJIME_KEY_DOWN, {}};
    case FcitxKey_Left:
    case FcitxKey_KP_Left:
        return KeyCode{HAJIME_KEY_LEFT, {}};
    case FcitxKey_Right:
    case FcitxKey_KP_Right:
        return KeyCode{HAJIME_KEY_RIGHT, {}};
    case FcitxKey_Home:
    case FcitxKey_KP_Home:
        return KeyCode{HAJIME_KEY_HOME, {}};
    case FcitxKey_End:
    case FcitxKey_KP_End:
        return KeyCode{HAJIME_KEY_END, {}};
    case FcitxKey_Page_Up:
    case FcitxKey_KP_Page_Up:
        return KeyCode{HAJIME_KEY_PAGE_UP, {}};
    case FcitxKey_Page_Down:
    case FcitxKey_KP_Page_Down:
        return KeyCode{HAJIME_KEY_PAGE_DOWN, {}};
    case FcitxKey_Eisu_toggle:
    case FcitxKey_Eisu_Shift:
        return KeyCode{HAJIME_KEY_EISU, {}};
    case FcitxKey_Hiragana_Katakana:
    case FcitxKey_Hiragana:
    case FcitxKey_Katakana:
        return KeyCode{HAJIME_KEY_KANA, {}};
    case FcitxKey_yen:
        return KeyCode{HAJIME_KEY_YEN, {}};
    case FcitxKey_Zenkaku_Hankaku:
    case FcitxKey_Zenkaku:
    case FcitxKey_Hankaku:
        return KeyCode{HAJIME_KEY_HANKAKU_ZENKAKU, {}};
    case FcitxKey_Henkan_Mode:
        return KeyCode{HAJIME_KEY_HENKAN, {}};
    case FcitxKey_Muhenkan:
        return KeyCode{HAJIME_KEY_MUHENKAN, {}};
    case FcitxKey_Caps_Lock:
        return KeyCode{HAJIME_KEY_CAPS_LOCK, {}};
    default:
        break;
    }
    if (sym >= FcitxKey_F1 && sym <= FcitxKey_F24) {
        return KeyCode{HAJIME_KEY_FUNCTION, {}, static_cast<uint32_t>(sym - FcitxKey_F1 + 1)};
    }
    std::string text = fcitx::Key::keySymToUTF8(sym);
    if (text.empty()) {
        return std::nullopt;
    }
    return KeyCode{HAJIME_KEY_CHARACTER, std::move(text), 0, isKeypad(sym)};
}

// 左右の Alt なら，単独で押した修飾キーとしての種類．ほかのキーなら HAJIME_KEY_CHARACTER(hajime_bridge_solo_key)
uint32_t soloKind(fcitx::KeySym sym) {
    switch (sym) {
    case FcitxKey_Alt_L:
        return HAJIME_KEY_LEFT_ALT;
    case FcitxKey_Alt_R:
        return HAJIME_KEY_RIGHT_ALT;
    default:
        return HAJIME_KEY_CHARACTER;
    }
}

uint32_t modifiers(const fcitx::Key &key) {
    uint32_t result = 0;
    const auto states = key.states();
    if (states.test(fcitx::KeyState::CapsLock)) {
        result |= HAJIME_MODIFIER_CAPS_LOCK;
    }
    if (states.test(fcitx::KeyState::Shift)) {
        result |= HAJIME_MODIFIER_SHIFT;
    }
    if (states.test(fcitx::KeyState::Ctrl)) {
        result |= HAJIME_MODIFIER_CONTROL;
    }
    if (states.test(fcitx::KeyState::Alt)) {
        result |= HAJIME_MODIFIER_ALT;
    }
    return result;
}

// パスワードなどの欄か．キーをそのままアプリに渡し，前の文字列も読まない
bool isSecure(fcitx::InputContext *inputContext) { return inputContext->capabilityFlags().test(fcitx::CapabilityFlag::Password); }

// 打った内容を覚えてほしくない欄か(ブラウザーのシークレットウィンドウなど)．変換はするが，学習しない
bool isPrivate(fcitx::InputContext *inputContext) { return inputContext->capabilityFlags().test(fcitx::CapabilityFlag::Sensitive); }

HajimeRect toRect(const fcitx::Rect &rect) {
    return HajimeRect{rect.left(), rect.top(), std::max(rect.width(), 1), std::max(rect.height(), 1)};
}

bool sameRect(const std::optional<HajimeRect> &left, const HajimeRect &right) {
    return left && left->x == right.x && left->y == right.y && left->width == right.width && left->height == right.height;
}

// 入力位置の前の文字(最後の length 字)．欄の先頭では空，読めない欄・パスワードなどの欄では nullopt
std::optional<std::string> precedingText(fcitx::InputContext *inputContext, uint32_t length) {
    if (length == 0 || isSecure(inputContext) || !inputContext->capabilityFlags().test(fcitx::CapabilityFlag::SurroundingText)) {
        return std::nullopt;
    }
    const auto &surrounding = inputContext->surroundingText();
    if (!surrounding.isValid()) {
        return std::nullopt;
    }
    const std::string &text = surrounding.text();
    // 選んでいる範囲があれば，その頭までを前の文字とする
    const size_t end = std::min<size_t>(std::min(surrounding.cursor(), surrounding.anchor()), fcitx::utf8::length(text));
    const size_t start = end > length ? end - length : 0;
    const auto from = fcitx::utf8::nextNChar(text.begin(), start);
    const auto to = fcitx::utf8::nextNChar(text.begin(), end);
    return std::string(from, to);
}

// 入力先で選んでいる文字(最大 maximum 字)．選んでいない・読めない・長すぎるなら空
std::string selectedText(fcitx::InputContext *inputContext, uint32_t maximum) {
    if (isSecure(inputContext) || !inputContext->capabilityFlags().test(fcitx::CapabilityFlag::SurroundingText)) {
        return {};
    }
    const auto &surrounding = inputContext->surroundingText();
    if (!surrounding.isValid()) {
        return {};
    }
    std::string selected = surrounding.selectedText();
    if (selected.empty() || fcitx::utf8::length(selected) > maximum) {
        return {};
    }
    return selected;
}

// 入力先を見分ける値(入力先ごとに Fcitx 5 が作る番号)．Wayland の KDE では，ウィンドウごとに違う
std::string windowOf(const fcitx::InputContext *inputContext) {
    std::string result;
    for (const uint8_t byte : inputContext->uuid()) {
        constexpr char digits[] = "0123456789abcdef";
        result += digits[byte >> 4];
        result += digits[byte & 15];
    }
    return result;
}

// エンジンに渡す入力欄のようす．文字列と入力位置は，この値が生きているあいだ有効
struct Field {
    std::string program;
    std::string window;
    std::optional<std::string> preceding;
    std::optional<HajimeRect> caret;
    HajimeContext context{};

    Field(fcitx::InputContext *inputContext, uint32_t precedingLength, std::optional<HajimeRect> anchor)
        : program(inputContext->program()), window(windowOf(inputContext)), preceding(precedingText(inputContext, precedingLength)), caret(anchor) {
        context.application_id = program.c_str();
        context.window_id = window.c_str();
        context.secure = isSecure(inputContext) ? 1 : 0;
        context.is_private = isPrivate(inputContext) ? 1 : 0;
        context.preceding_text = preceding ? preceding->c_str() : nullptr;
        context.caret = caret ? &*caret : nullptr;
    }
    Field(const Field &) = delete;
    Field &operator=(const Field &) = delete;
};

fcitx::TextFormatFlags format(uint32_t style) {
    switch (style) {
    case HAJIME_STYLE_FOCUSED:
        return {fcitx::TextFormatFlag::Underline, fcitx::TextFormatFlag::HighLight};
    case HAJIME_STYLE_CORRECTION:
    // Fcitx 5 の書式には空きが無いので，割れた所も打ち間違いを直した所と同じにする
    case HAJIME_STYLE_DISPUTED:
        return {fcitx::TextFormatFlag::Underline, fcitx::TextFormatFlag::Bold};
    default:
        return fcitx::TextFormatFlag::Underline;
    }
}

// Fcitx 5 の候補の一覧の 1 行．押すと，エンジンがキーで選んだのと同じに処理する
class Candidate : public fcitx::CandidateWord {
public:
    Candidate(Engine *engine, size_t index, const std::string &text, const std::string &comment) : engine_(engine), index_(index) {
        fcitx::Text label(text);
        if (!comment.empty()) {
            label.append("  " + comment);
        }
        setText(std::move(label));
    }
    void select(fcitx::InputContext *inputContext) const override { engine_->choose(inputContext, index_); }

private:
    Engine *engine_;
    size_t index_;
};

// 入力メニューの「単語の登録…」で，入力先で選んでいる文字として読む字数の上限(これより長ければ，語を入れずに登録の画面を開く)
constexpr uint32_t MAXIMUM_REGISTRATION_LENGTH = 64;
// 入力メニューの項目の数の上限(Windows の入力メニューの項目と区切りの線)
constexpr size_t MAXIMUM_MENU_ITEMS = 12;
// Caps Lock が効いているか
bool capsLock(const fcitx::Key &key) { return key.states().test(fcitx::KeyState::CapsLock); }

uint64_t after(uint32_t milliseconds) {
    return fcitx::now(CLOCK_MONOTONIC) + static_cast<uint64_t>(milliseconds) * 1000;
}

} // namespace

Engine::Engine(fcitx::Instance *instance) : instance_(instance) {
    bridge_ = hajime_bridge_new(HAJIME_ENGINE_PATH);
    if (bridge_ == nullptr) {
        FCITX_ERROR() << "Hajime IME: エンジンへの橋渡しを作れません．キーはそのままアプリに渡します";
        return;
    }
    const int fd = hajime_bridge_notify_fd(bridge_);
    if (fd >= 0) {
        panelEvent_ = instance_->eventLoop().addIOEvent(
            fd, fcitx::IOEventFlag::In, [this](fcitx::EventSourceIO *, int, fcitx::IOEventFlags) {
                auto *inputContext = target_.get();
                if (inputContext != nullptr && targetDisplay_ == HAJIME_DISPLAY_CLIENT) {
                    showPanel(inputContext);
                } else if (inputContext != nullptr && targetDisplay_ == HAJIME_DISPLAY_POPUP) {
                    presentPopup(inputContext);
                } else {
                    hajime_bridge_load_panel(bridge_);
                    hidePopup();
                }
                return true;
            });
    }
#ifdef HAJIME_WAYLAND_POPUP
    popup_ = std::make_unique<WaylandPopup>(instance_, bridge_, [this](fcitx::InputContext *inputContext) { chosenInPopup(inputContext); });
#ifdef HAJIME_PORTAL_APPEARANCE
    if (auto *dbus = instance_->addonManager().addon("dbus", true)) {
        appearance_ = std::make_unique<PortalAppearance>(dbus->call<fcitx::IDBusModule::bus>(), [this](const DesktopAppearance &appearance) {
            hajime_bridge_popup_set_appearance(bridge_, appearance.dark ? 1 : 0, appearance.highContrast ? 1 : 0, 0, 0);
            hajime_bridge_popup_set_reduce_motion(bridge_, appearance.reduceMotion ? 1 : 0);
            // 出している画像を，新しい外観で描き直す
            auto *inputContext = target_.get();
            if (inputContext != nullptr && targetDisplay_ == HAJIME_DISPLAY_POPUP) {
                presentPopup(inputContext);
            }
        });
    }
#endif
#endif
    // 入力メニューの項目．Fcitx 5 には名前を付けて登録しておき，入力先に入るたびに今の設定に合わせて並べ直す
    for (size_t index = 0; index < MAXIMUM_MENU_ITEMS; ++index) {
        auto action = std::make_unique<fcitx::SimpleAction>();
        action->connect<fcitx::SimpleAction::Activated>([this, index](fcitx::InputContext *inputContext) {
            if (index < menuIds_.size() && inputContext != nullptr) {
                selectMenu(inputContext, menuIds_[index]);
            }
        });
        instance_->userInterfaceManager().registerAction("hajime-menu-" + std::to_string(index), action.get());
        menuActions_.push_back(std::move(action));
    }
    // アプリがカーソルの位置を知らせ直したら，候補のウィンドウを置く基準を知らせ直す(入力中の文字を書き換えたあと，位置はあとから届く)
    cursorEvent_ = instance_->watchEvent(fcitx::EventType::InputContextCursorRectChanged, fcitx::EventWatcherPhase::Default,
                                         [this](fcitx::Event &event) {
                                             auto *inputContext = static_cast<fcitx::InputContextEvent &>(event).inputContext();
                                             if (bridge_ != nullptr && inputContext == target_.get() && targetDisplay_ == HAJIME_DISPLAY_WINDOW) {
                                                 reportCaret(inputContext, targetDisplay_);
                                             }
                                         });
}

Engine::~Engine() {
    cursorEvent_.reset();
    panelEvent_.reset();
    wakeEvent_.reset();
#ifdef HAJIME_WAYLAND_POPUP
    // ウィンドウはブリッジの画像を使うので，ブリッジより先に片付ける
#ifdef HAJIME_PORTAL_APPEARANCE
    appearance_.reset();
#endif
    popup_.reset();
#endif
    hajime_bridge_free(bridge_);
}

// 候補ウィンドウは，画面の上の位置で入力位置を知らせる入力欄(X11．Wayland のセッションの XWayland のアプリを含む)でだけ使える．
// Wayland の入力欄はウィンドウの中の位置しか知らせないので，候補ウィンドウのプロセスはウィンドウを置けない．入力メソッドのインターフェース(zwp_input_method_v2)を
// 使える入力欄では，このアドオンが入力位置のウィンドウに候補ウィンドウと同じ画像を描く．使えない入力欄(そのインターフェースを持たないコンポジター，
// アプリの側で候補を描く GTK・Qt の入力モジュール)では，Fcitx 5 の候補の一覧に出す．
// 古い Fcitx 5(5.0 系)は X11 の入力欄の画面の種類を知らせないことがあるので，Wayland と分かるときだけ一覧にする．
// ClientSideInputPanel(アプリの側で候補を描ける)は，古い GTK の入力モジュールが X11 でも立てるので，Wayland の印には使わない
// 組み立てている途中で出し先が変わっても(候補ウィンドウが起動した・落ちた)，組み立てを終えるまでは同じ出し先を使う
uint32_t Engine::display(fcitx::InputContext *inputContext) {
    if (target_.get() == inputContext && hajime_bridge_is_busy(bridge_, targetDisplay_) != 0) {
        return targetDisplay_;
    }
    const auto flags = inputContext->capabilityFlags();
    const bool wayland = std::string_view(inputContext->display()).substr(0, 7) == "wayland" || flags.test(fcitx::CapabilityFlag::RelativeRect);
    if (wayland) {
        return popupAvailable(inputContext) ? HAJIME_DISPLAY_POPUP : HAJIME_DISPLAY_CLIENT;
    }
    return hajime_bridge_window_available(bridge_) != 0 ? HAJIME_DISPLAY_WINDOW : HAJIME_DISPLAY_CLIENT;
}

#ifdef HAJIME_WAYLAND_POPUP
bool Engine::popupAvailable(fcitx::InputContext *inputContext) { return popup_ && popup_->available(inputContext); }

void Engine::presentPopup(fcitx::InputContext *inputContext) {
    if (popup_) {
        popup_->present(inputContext);
        // Fcitx 5 はスクリーンリーダーの API を持たないので，読み上げは候補ウィンドウのプロセスに頼む
        hajime_bridge_popup_announce(bridge_);
    }
}

void Engine::hidePopup() {
    if (popup_) {
        popup_->hide();
    }
}
#else
// 入力位置のウィンドウを作れないビルド(Fcitx 5 の wayland のモジュールのヘッダーなどが無い)
bool Engine::popupAvailable(fcitx::InputContext *) { return false; }
void Engine::presentPopup(fcitx::InputContext *) {}
void Engine::hidePopup() {}
#endif

void Engine::chosenInPopup(fcitx::InputContext *inputContext) {
    if (bridge_ == nullptr) {
        return;
    }
    // エンジンは次の wake で，押した候補をキーで選んだのと同じに処理する
    target_ = inputContext->watch();
    targetDisplay_ = HAJIME_DISPLAY_POPUP;
    const Field field(inputContext, 0, std::nullopt);
    hajime_bridge_wake(bridge_, HAJIME_DISPLAY_POPUP, &field.context);
    apply(inputContext, HAJIME_DISPLAY_POPUP);
}

void Engine::keyEvent(const fcitx::InputMethodEntry &, fcitx::KeyEvent &keyEvent) {
    if (bridge_ == nullptr) {
        return;
    }
    const uint32_t scan = keyEvent.rawKey().code() > 8 ? static_cast<uint32_t>(keyEvent.rawKey().code() - 8) : 0;
    const auto time = static_cast<uint32_t>(keyEvent.time());
    auto *inputContext = keyEvent.inputContext();
    const uint32_t display = this->display(inputContext);
    // 切り替えなどのキーに割り当てた Alt を単独で押したか．Alt はアプリにこれまでどおり渡す
    const auto held = keyEvent.rawKey().states();
    const bool combined = held.test(fcitx::KeyState::Shift) || held.test(fcitx::KeyState::Ctrl) || held.test(fcitx::KeyState::Super);
    const uint32_t solo = combined ? static_cast<uint32_t>(HAJIME_KEY_CHARACTER) : soloKind(keyEvent.rawKey().sym());
    if (solo == HAJIME_KEY_CHARACTER || (target_.get() == inputContext && targetDisplay_ == display)) {
        const Field field(inputContext, 0, display == HAJIME_DISPLAY_WINDOW ? start_ : std::nullopt);
        if (hajime_bridge_solo_key(bridge_, display, solo, keyEvent.isRelease() ? 1 : 0, time, &field.context) != 0) {
            apply(inputContext, display);
        }
    }
    if (keyEvent.isRelease()) {
        if (target_.get() != inputContext || targetDisplay_ != display) {
            return;
        }
        const auto released = keyCode(keyEvent.key()).value_or(KeyCode{HAJIME_KEY_CHARACTER, {}});
        const Field field(inputContext, 0, display == HAJIME_DISPLAY_WINDOW ? start_ : std::nullopt);
        if (hajime_bridge_key_released(bridge_, display, released.kind, released.text.empty() ? nullptr : released.text.c_str(), scan, time,
                                       &field.context) != 0) {
            apply(inputContext, display);
        }
        return;
    }
    auto code = keyCode(keyEvent.rawKey().code() == JIS_YEN_KEYCODE ? keyEvent.rawKey() : keyEvent.key());
    // 設定の「キー配列」(US・Dvorak・Colemak)を選んでいれば，OS の配列ではなくキーの位置から文字を決める(Windows と同じ表)．
    // Ctrl・Alt を押したショートカットは OS の配列のままにする
    const auto &raw = keyEvent.rawKey();
    const auto states = raw.states();
    if (!states.test(fcitx::KeyState::Ctrl) && !states.test(fcitx::KeyState::Alt) && !states.test(fcitx::KeyState::Super) && raw.code() > 8) {
        const uint32_t character = hajime_bridge_layout_character(bridge_, display, static_cast<uint32_t>(raw.code() - 8),
                                                                 states.test(fcitx::KeyState::Shift) ? 1 : 0, capsLock(raw) ? 1 : 0);
        if (character != 0) {
            code = KeyCode{HAJIME_KEY_CHARACTER, fcitx::utf8::UCS4ToUTF8(character)};
        }
    }
    if (!code) {
        return;
    }
    // Super を押したショートカットはアプリに渡す(エンジンに送る形には Super が無く，ふつうの文字として打ってしまう)．
    // 組み立てている途中なら，確定してから渡す(macOS の Command と同じ)
    if (states.test(fcitx::KeyState::Super)) {
        if (target_.get() == inputContext && hajime_bridge_is_busy(bridge_, display) != 0) {
            finish(inputContext, false, true);
        }
        return;
    }
    if (target_.get() != inputContext || targetDisplay_ != display) {
        start_.reset();
        sentAnchor_.reset();
        sentComposition_.reset();
    }
    target_ = inputContext->watch();
    targetDisplay_ = display;
    // 組み立てていないときは今の入力位置を使う(前の組み立ての位置は，ほかの欄やほかのアプリのことがある)．
    // 組み立てている途中は，組み立てを始めたときの位置(入力中の文字の頭)を使う
    if (hajime_bridge_is_composing(bridge_, display) == 0 || !start_) {
        start_ = toRect(inputContext->cursorRect());
        followsCursor_ = false;
    }
    const Field field(inputContext, hajime_bridge_preceding_text_length(bridge_, display),
                      display == HAJIME_DISPLAY_WINDOW ? start_ : std::nullopt);
    const HajimeNativeKey native{static_cast<uint32_t>(raw.sym()), static_cast<uint32_t>(raw.code()), states.toInteger()};
    const int handled = hajime_bridge_key(bridge_, display, code->kind, code->text.empty() ? nullptr : code->text.c_str(), code->number,
                                          modifiers(keyEvent.rawKey()), code->keypad ? 1 : 0,
                                          scan, time, &native, &field.context);
    // 再変換を始められなければ，キーをアプリに渡す(Ctrl+Shift+R などをアプリで使えるように．Windows・macOS と同じ)
    const bool applied = apply(inputContext, display);
    if (handled != 0 && applied) {
        keyEvent.filterAndAccept();
    }
}

void Engine::activate(const fcitx::InputMethodEntry &, fcitx::InputContextEvent &event) {
    if (bridge_ == nullptr) {
        return;
    }
    auto *inputContext = event.inputContext();
    const uint32_t display = this->display(inputContext);
    target_ = inputContext->watch();
    targetDisplay_ = display;
    start_ = toRect(inputContext->cursorRect());
    followsCursor_ = false;
    sentAnchor_.reset();
    sentComposition_.reset();
    // エンジンは，アプリごとに決めたモード(除外設定)か，最後に使ったモードにそろえる
    const Field field(inputContext, 0, display == HAJIME_DISPLAY_WINDOW ? start_ : std::nullopt);
    hajime_bridge_activate(bridge_, display, &field.context);
    apply(inputContext, display);
    updateMenu(inputContext);
}

void Engine::updateMenu(fcitx::InputContext *inputContext) {
    auto &statusArea = inputContext->statusArea();
    statusArea.clearGroup(fcitx::StatusGroup::InputMethod);
    const size_t count = std::min(hajime_bridge_load_menu(bridge_), menuActions_.size());
    menuIds_.assign(count, 0);
    for (size_t index = 0; index < count; ++index) {
        auto &action = *menuActions_[index];
        const uint32_t id = hajime_bridge_menu_id(bridge_, index);
        const char *label = hajime_bridge_menu_label(bridge_, index);
        const bool checked = hajime_bridge_menu_checked(bridge_, index) != 0;
        menuIds_[index] = id;
        action.setSeparator(id == 0);
        action.setShortText(label != nullptr ? label : "");
        action.setCheckable(checked);
        action.setChecked(checked);
        statusArea.addAction(fcitx::StatusGroup::InputMethod, &action);
    }
}

void Engine::selectMenu(fcitx::InputContext *inputContext, uint32_t id) {
    if (bridge_ == nullptr || id == 0) {
        return;
    }
    const uint32_t display = this->display(inputContext);
    target_ = inputContext->watch();
    targetDisplay_ = display;
    // 単語の登録に渡す，入力先で選んでいる文字(無ければ，語を入れずに登録の画面を開く)
    const std::string selected = selectedText(inputContext, MAXIMUM_REGISTRATION_LENGTH);
    if (!start_) {
        start_ = toRect(inputContext->cursorRect());
    }
    // 入力位置の前の文字は，「再変換」で，確定した直後なら確定する前の変換に戻すのに使う
    const Field field(inputContext, hajime_bridge_preceding_text_length(bridge_, display),
                      display == HAJIME_DISPLAY_WINDOW ? start_ : std::nullopt);
    hajime_bridge_menu_select(bridge_, display, id, selected.empty() ? nullptr : selected.c_str(), &field.context);
    apply(inputContext, display);
    // 「ライブ変換」の印を付け直す
    updateMenu(inputContext);
}

void Engine::deactivate(const fcitx::InputMethodEntry &, fcitx::InputContextEvent &event) {
    auto *inputContext = event.inputContext();
    // フォーカスが外れたときは，アプリの中に出していた入力中の文字を，アプリ(ClientUnfocusCommit)か Fcitx 5 が確定する．
    // ここでも確定すると二重に入る．入力メソッドを切り替えたときは，誰も確定しないので，ここで確定する
    const bool committed = event.type() == fcitx::EventType::InputContextFocusOut &&
                           inputContext->capabilityFlags().test(fcitx::CapabilityFlag::Preedit);
    finish(inputContext, committed, false);
}

void Engine::reset(const fcitx::InputMethodEntry &, fcitx::InputContextEvent &event) {
    auto *inputContext = event.inputContext();
    // GTK と Qt のモジュール(ClientUnfocusCommit)は，欄を押したときなどに，出していた入力中の文字を自分で確定してから reset を送る
    const auto capabilities = inputContext->capabilityFlags();
    const bool committed =
        capabilities.test(fcitx::CapabilityFlag::Preedit) && capabilities.test(fcitx::CapabilityFlag::ClientUnfocusCommit);
    finish(inputContext, committed, inputContext->hasFocus());
}

std::string Engine::subModeLabelImpl(const fcitx::InputMethodEntry &, fcitx::InputContext &inputContext) {
    if (bridge_ == nullptr) {
        return {};
    }
    return hajime_bridge_is_direct(bridge_, display(&inputContext)) != 0 ? "A" : "あ";
}

// 入力先から外れたか，組み立てをやめる．組み立て中の文字の扱いをエンジンに任せ(確定するなら確定する)，候補を消す．
// committed なら，出していた文字はもう確定されているので，ここでは確定しない．keepsFocus なら同じ入力欄のままで，
// まだ出ていなかったキーは，続けて組み立て直す
void Engine::finish(fcitx::InputContext *inputContext, bool committed, bool keepsFocus) {
    if (bridge_ == nullptr) {
        return;
    }
    const uint32_t display = target_.get() == inputContext ? targetDisplay_ : this->display(inputContext);
    cancelWake();
    if (committed) {
        hajime_bridge_abandon(bridge_, display, keepsFocus ? 1 : 0);
    } else {
        hajime_bridge_deactivate(bridge_, display);
    }
    apply(inputContext, display);
    if (display == HAJIME_DISPLAY_POPUP) {
        // エンジンの消す指示を待たずに消す(入力欄から外れたあとは，入力メソッドのインターフェースがこの入力欄のものでなくなる)
        hidePopup();
    }
    start_.reset();
    sentAnchor_.reset();
    sentComposition_.reset();
    showsPreparing_ = false;
    inputContext->inputPanel().reset();
    inputContext->updateUserInterface(fcitx::UserInterfaceComponent::InputPanel);
}

bool Engine::apply(fcitx::InputContext *inputContext, uint32_t display) {
    // 入力中の予測を確定した直後に戻すとき，入力位置の前の文字を消してから入力中の文字にする
    const uint32_t replaced = hajime_bridge_replaced_length(bridge_);
    if (replaced > 0 && inputContext->capabilityFlags().test(fcitx::CapabilityFlag::SurroundingText)) {
        // エンジンは UTF-16 で数えるので，文字の数にする(絵文字などは UTF-16 では 2 つで 1 文字)
        const auto preceding = precedingText(inputContext, replaced);
        const uint32_t characters = hajime_bridge_replaced_characters(bridge_, preceding ? preceding->c_str() : nullptr);
        inputContext->deleteSurroundingText(-static_cast<int>(characters), characters);
    }
    const char *commit = hajime_bridge_commit(bridge_);
    if (commit != nullptr && commit[0] != '\0') {
        inputContext->commitString(commit);
    }
    if (hajime_bridge_has_preedit(bridge_) != 0) {
        fcitx::Text preedit;
        const size_t count = hajime_bridge_preedit_count(bridge_);
        for (size_t index = 0; index < count; ++index) {
            uint32_t style = HAJIME_STYLE_READING;
            const char *text = hajime_bridge_preedit_text(bridge_, index, &style);
            if (text != nullptr) {
                preedit.append(text, format(style));
            }
        }
        preedit.setCursor(static_cast<int>(hajime_bridge_preedit_cursor(bridge_)));
        followsCursor_ = hajime_bridge_follows_cursor(bridge_) != 0;
        auto &panel = inputContext->inputPanel();
        if (inputContext->capabilityFlags().test(fcitx::CapabilityFlag::Preedit)) {
            panel.setClientPreedit(preedit);
        } else {
            panel.setPreedit(preedit);
        }
        inputContext->updatePreedit();
        inputContext->updateUserInterface(fcitx::UserInterfaceComponent::InputPanel);
    }
    // 返事が遅れて受け取ったことにしたキーを，エンジンが使わなかった．アプリに送り直す(Windows と同じ)．
    // キーはもう離されていることがあるので，離したことも続けて知らせる(押したままとみなしてくり返さないように)
    HajimeNativeKey unused{};
    if (hajime_bridge_unused_key(bridge_, &unused) != 0) {
        const fcitx::Key key(static_cast<fcitx::KeySym>(unused.symbol), fcitx::KeyStates(unused.state), static_cast<int>(unused.code));
        inputContext->forwardKey(key, false);
        inputContext->forwardKey(key, true);
    }
    // エンジンの準備を待っているあいだは，溜めたキー(入力中の文字)の近くに，待っていることを出す
    const bool preparing = hajime_bridge_is_preparing(bridge_, display) != 0;
    if (preparing != showsPreparing_) {
        showsPreparing_ = preparing;
        inputContext->inputPanel().setAuxDown(fcitx::Text(preparing ? HAJIME_PREPARING_NOTE : ""));
        inputContext->updateUserInterface(fcitx::UserInterfaceComponent::InputPanel);
    }
    const int direct = hajime_bridge_is_direct(bridge_, display);
    if (direct != shownDirect_) {
        shownDirect_ = direct;
        inputContext->updateUserInterface(fcitx::UserInterfaceComponent::StatusArea);
    }
    // 再変換と単語の登録は，入力先で選んでいる文字を読んでエンジンに渡す
    const uint32_t reconversion = hajime_bridge_reconversion_length(bridge_);
    const uint32_t registration = hajime_bridge_registration_length(bridge_);
    const uint32_t wake = hajime_bridge_wake_after(bridge_);
    if (registration > 0) {
        // 選んでいる文字が無ければ，空の欄で開く(Windows と同じ)
        hajime_bridge_register_word(bridge_, selectedText(inputContext, registration).c_str());
    }
    if (reconversion > 0) {
        const std::string selected = selectedText(inputContext, reconversion);
        if (!selected.empty()) {
            // 選んだ文字の前の文字は，読みを決める手がかりにする(3 のあとの「月」)
            const Field field(inputContext, hajime_bridge_preceding_text_length(bridge_, display), display == HAJIME_DISPLAY_WINDOW ? start_ : std::nullopt);
            hajime_bridge_reconvert(bridge_, display, selected.c_str(), &field.context);
            apply(inputContext, display);
            // 返事が遅れているときも，あとで変換を出すので，始めたものとみなす(キーをアプリに渡さない)
            return hajime_bridge_is_busy(bridge_, display) != 0;
        }
    }
    if (display == HAJIME_DISPLAY_WINDOW) {
        reportCaret(inputContext, display);
    }
    if (wake == 0) {
        cancelWake();
    } else {
        scheduleWake(inputContext, display);
    }
    return reconversion == 0;
}

// 候補のウィンドウは，入力中の文字の頭(組み立てを始めたときの入力位置)にそろえる．変換して文節を選んでいるあいだは，
// カーソルを選んでいる文節に置いてあるので，アプリが知らせるカーソルの位置にそろえる．
// 入力中の文字全体の位置(予測のウィンドウを右に置く基準)は，頭から今のカーソルまで(同じ行のときだけ)
void Engine::reportCaret(fcitx::InputContext *inputContext, uint32_t display) {
    if (hajime_bridge_is_composing(bridge_, display) == 0 || !start_) {
        return;
    }
    const HajimeRect cursor = toRect(inputContext->cursorRect());
    const HajimeRect anchor = followsCursor_ ? cursor : *start_;
    std::optional<HajimeRect> composition;
    if (cursor.y == start_->y && cursor.x >= start_->x) {
        composition = HajimeRect{start_->x, start_->y, std::max(cursor.x - start_->x, 1), start_->height};
    }
    const bool sameComposition = composition ? sameRect(sentComposition_, *composition) : !sentComposition_;
    if (sameRect(sentAnchor_, anchor) && sameComposition) {
        return;
    }
    sentAnchor_ = anchor;
    sentComposition_ = composition;
    hajime_bridge_caret(bridge_, display, &anchor, composition ? &*composition : nullptr);
}

void Engine::choose(fcitx::InputContext *inputContext, size_t index) {
    if (bridge_ == nullptr || hajime_bridge_choose(bridge_, index) == 0) {
        return;
    }
    // エンジンは次の wake で，押した候補をキーで選んだのと同じに処理する
    const Field field(inputContext, 0, std::nullopt);
    hajime_bridge_wake(bridge_, HAJIME_DISPLAY_CLIENT, &field.context);
    apply(inputContext, HAJIME_DISPLAY_CLIENT);
}

void Engine::showPanel(fcitx::InputContext *inputContext) {
    hajime_bridge_load_panel(bridge_);
    auto &panel = inputContext->inputPanel();
    const size_t count = hajime_bridge_candidate_count(bridge_);
    const char *note = hajime_bridge_note(bridge_);
    panel.setAuxUp(fcitx::Text(note != nullptr ? note : ""));
    if (count == 0) {
        panel.setCandidateList(nullptr);
        panel.setAuxDown(fcitx::Text());
    } else {
        // エンジンが 1 ページ分の候補を送るので，すべてを 1 ページに出す
        auto list = std::make_unique<fcitx::CommonCandidateList>();
        list->setPageSize(static_cast<int>(count));
        list->setLayoutHint(fcitx::CandidateLayoutHint::Vertical);
        for (size_t index = 0; index < count; ++index) {
            const char *text = hajime_bridge_candidate(bridge_, index);
            const char *comment = hajime_bridge_candidate_comment(bridge_, index);
            list->append<Candidate>(this, index, text != nullptr ? text : "", comment != nullptr ? comment : "");
        }
        const int32_t selected = hajime_bridge_selected(bridge_);
        if (selected >= 0 && static_cast<size_t>(selected) < count) {
            list->setGlobalCursorIndex(selected);
        }
        panel.setCandidateList(std::move(list));
        const char *hints = hajime_bridge_hints(bridge_);
        panel.setAuxDown(fcitx::Text(hints != nullptr ? hints : ""));
    }
    inputContext->updateUserInterface(fcitx::UserInterfaceComponent::InputPanel);
}

// 予約した wake を取り消す．時計の事象は消さずに止めるだけにする(wake の処理の中から呼ばれることがあり，
// 動いている事象を消すと，その後の wake が届かなくなる．遅れた返事の反映も wake に頼っている)
void Engine::cancelWake() {
    if (wakeEvent_) {
        wakeEvent_->setEnabled(false);
    }
}

void Engine::scheduleWake(fcitx::InputContext *inputContext, uint32_t display) {
    const uint32_t milliseconds = hajime_bridge_wake_after(bridge_);
    target_ = inputContext->watch();
    targetDisplay_ = display;
    // 時計の事象は 1 つだけ作り，時刻を進めて使い回す
    if (wakeEvent_) {
        wakeEvent_->setTime(after(milliseconds));
        wakeEvent_->setOneShot();
        return;
    }
    wakeEvent_ = instance_->eventLoop().addTimeEvent(CLOCK_MONOTONIC, after(milliseconds), 0, [this](fcitx::EventSourceTime *source, uint64_t) {
        auto *inputContext = target_.get();
        if (inputContext == nullptr) {
            source->setEnabled(false);
            return true;
        }
        const uint32_t display = targetDisplay_;
        const Field field(inputContext, hajime_bridge_preceding_text_length(bridge_, display),
                          display == HAJIME_DISPLAY_WINDOW ? start_ : std::nullopt);
        hajime_bridge_wake(bridge_, display, &field.context);
        // apply が続きの wake を同じ事象に予約する．要らなければ止める
        source->setEnabled(false);
        apply(inputContext, display);
        return true;
    });
}

fcitx::AddonInstance *EngineFactory::create(fcitx::AddonManager *manager) { return new Engine(manager->instance()); }

} // namespace hajime

FCITX_ADDON_FACTORY(hajime::EngineFactory);
