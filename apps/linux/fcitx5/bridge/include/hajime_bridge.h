/* Fcitx 5 のアドオンから呼ぶブリッジ(Rust の hajime-fcitx5-bridge)の関数．
 * 文字列はすべて UTF-8．ブリッジが返す文字列は，次に同じブリッジの関数を呼ぶまで有効．
 * どの関数も 1 本のスレッド(Fcitx 5 のイベントループ)から呼ぶ */
#ifndef HAJIME_BRIDGE_H
#define HAJIME_BRIDGE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct HajimeBridge HajimeBridge;

/* キーの種類．Rust の ffi.rs と同じ順 */
enum HajimeKeyKind {
    HAJIME_KEY_CHARACTER = 0,
    HAJIME_KEY_SPACE,
    HAJIME_KEY_ENTER,
    HAJIME_KEY_BACKSPACE,
    HAJIME_KEY_DELETE,
    HAJIME_KEY_ESCAPE,
    HAJIME_KEY_TAB,
    HAJIME_KEY_UP,
    HAJIME_KEY_DOWN,
    HAJIME_KEY_LEFT,
    HAJIME_KEY_RIGHT,
    HAJIME_KEY_HOME,
    HAJIME_KEY_END,
    HAJIME_KEY_PAGE_UP,
    HAJIME_KEY_PAGE_DOWN,
    HAJIME_KEY_EISU,
    HAJIME_KEY_KANA,
    HAJIME_KEY_YEN,
    HAJIME_KEY_FUNCTION,
    HAJIME_KEY_HANKAKU_ZENKAKU,
    HAJIME_KEY_HENKAN,
    HAJIME_KEY_MUHENKAN,
    /* 単独で押した左右の Alt(hajime_bridge_solo_key にだけ渡す) */
    HAJIME_KEY_LEFT_ALT,
    HAJIME_KEY_RIGHT_ALT,
    /* CapsLock．切り替えなどのキーに割り当てたときだけ，エンジンが受け取る(Shift などを押したものは，アプリに渡す) */
    HAJIME_KEY_CAPS_LOCK,
};

enum HajimeModifier {
    HAJIME_MODIFIER_SHIFT = 1,
    HAJIME_MODIFIER_CONTROL = 2,
    HAJIME_MODIFIER_ALT = 4,
    /* 大文字のロックがかかっている．CapsLock を割り当てているときは，エンジンが英字をロックの影響を除いて読む */
    HAJIME_MODIFIER_CAPS_LOCK = 8,
};

/* 入力中の文字の見た目 */
enum HajimeStyle {
    HAJIME_STYLE_READING = 0,
    HAJIME_STYLE_CONVERTED,
    HAJIME_STYLE_FOCUSED,
    HAJIME_STYLE_CORRECTION,
    /* 変換の見直しで結果が分かれた所．打ち間違いを直した所と見分けられない入力メソッドは，CORRECTION と同じにする */
    HAJIME_STYLE_DISPUTED,
    /* 変換の見直しで別の候補を出しているあいだの，結果がそろった所．字の色を指定できない入力メソッドは，CONVERTED と同じにする */
    HAJIME_STYLE_AGREED,
};

/* 候補をどこに出すセッションか．Rust の session.rs の Display と同じ値 */
enum HajimeDisplay {
    /* 候補ウィンドウ(hajime-candidate-ui)．入力位置を画面の上の位置で知らせられる入力欄(X11) */
    HAJIME_DISPLAY_WINDOW = 0,
    /* Fcitx 5 の候補の一覧．候補のウィンドウを入力位置に置けない入力欄(Wayland) */
    HAJIME_DISPLAY_CLIENT = 1,
    /* アドオンが候補ウィンドウと同じ画像を描く，入力位置のウィンドウ．Wayland の入力メソッドのインターフェース(zwp_input_method_v2)を使える入力欄 */
    HAJIME_DISPLAY_POPUP = 2,
};

/* 画面の上の長方形(画面のピクセル) */
typedef struct HajimeRect {
    int32_t x;
    int32_t y;
    int32_t width;
    int32_t height;
} HajimeRect;

/* 入力欄のようす．文字列は NULL でもよい */
typedef struct HajimeContext {
    /* 入力先のアプリの名前 */
    const char *application_id;
    /* パスワードなどの欄なら 1 */
    int secure;
    /* 打った内容を覚えてほしくない欄(ブラウザーのシークレットウィンドウなど)なら 1．変換はするが，学習しない */
    int is_private;
    /* 入力位置の前の文字(読めなければ NULL)．長さは hajime_bridge_preceding_text_length まで */
    const char *preceding_text;
    /* 入力位置の画面の上の位置(分からなければ NULL) */
    const HajimeRect *caret;
    /* 入力先のウィンドウを見分ける値(分からなければ NULL)．同じかどうかだけを比べる */
    const char *window_id;
} HajimeContext;

/* 枠組みから受けたままのキー．エンジンがあとから使わないと答えたときに，アプリに送り直すのに使う(ブリッジは中身を見ない) */
typedef struct HajimeNativeKey {
    /* キーの記号(keysym)・キーの番号・修飾キーの状態 */
    uint32_t symbol;
    uint32_t code;
    uint32_t state;
} HajimeNativeKey;

/* engine_path はエンジンの実行ファイル(NULL なら起こさない)．つなげなくても作れる(あとでつなぐ)．失敗すれば NULL */
HajimeBridge *hajime_bridge_new(const char *engine_path);
void hajime_bridge_free(HajimeBridge *bridge);

/* 候補ウィンドウ(hajime-candidate-ui)が動いていれば 1．動いていなければ，どの入力欄でも HAJIME_DISPLAY_CLIENT を使う */
int hajime_bridge_window_available(HajimeBridge *bridge);

/* Fcitx 5 の候補の一覧に出す候補が変わると読めるようになる記述子．読めたら hajime_bridge_load_panel を呼ぶ */
int hajime_bridge_notify_fd(HajimeBridge *bridge);

/* キーを送る．受け取ったら 1(アプリに渡さない)．text は HAJIME_KEY_CHARACTER のときの文字，number は HAJIME_KEY_FUNCTION の番号．
   scan はキーの位置(evdev のキーコード．分からなければ 0)．かな入力で，キーの位置からかなを決めるのに使う．
   time はキーを受けた時刻(ミリ秒．分からなければ 0)．親指シフト入力で，同時に打ったかを決めるのに使う．
   native は受けたままのキー(NULL でもよい)．受け取ったあとでエンジンが使わないと答えたら，hajime_bridge_unused_key で返す */
int hajime_bridge_key(HajimeBridge *bridge, uint32_t display, uint32_t kind, const char *text, uint32_t number, uint32_t modifiers,
                      int keypad, uint32_t scan, uint32_t time, const HajimeNativeKey *native, const HajimeContext *context);
/* キーを離した．押し続けて OS がくり返したキーを見分けるのに使い，エンジンが頼んでいれば(親指シフト入力)知らせる．
   1 を返したら，結果を hajime_bridge_key と同じに読む．キーはアプリにこれまでどおり渡す */
int hajime_bridge_key_released(HajimeBridge *bridge, uint32_t display, uint32_t kind, const char *text, uint32_t scan, uint32_t time,
                               const HajimeContext *context);
/* すべてのキーの押下と離上で，hajime_bridge_key などより先に呼ぶ．左右の Alt を単独で押して離したかを見分ける．
   kind は HAJIME_KEY_LEFT_ALT・HAJIME_KEY_RIGHT_ALT か，ほかのキーなら HAJIME_KEY_CHARACTER．
   1 を返したら，切り替えなどのキーとして働いたので，結果を hajime_bridge_key と同じに読む．キーはアプリにこれまでどおり渡す */
int hajime_bridge_solo_key(HajimeBridge *bridge, uint32_t display, uint32_t kind, int released, uint32_t time, const HajimeContext *context);
/* hajime_bridge_wake_after の時間が過ぎたら呼ぶ(裏で求めた変換・訂正や，遅れた返事を受け取る) */
void hajime_bridge_wake(HajimeBridge *bridge, uint32_t display, const HajimeContext *context);
/* 入力先になった */
void hajime_bridge_activate(HajimeBridge *bridge, uint32_t display, const HajimeContext *context);
/* エンジンの準備を待って，打ったキーを溜めているか(HAJIME_PREPARING_NOTE を入力位置の近くに出す) */
int hajime_bridge_is_preparing(HajimeBridge *bridge, uint32_t display);
#define HAJIME_PREPARING_NOTE "変換の準備をしています…"
/* 入力先から外れた．結果(確定する文字など)は key と同じに読む */
void hajime_bridge_deactivate(HajimeBridge *bridge, uint32_t display);
/* 入力欄の側が，画面に出ていた文字をもう確定して組み立てを終えた(IBus)．エンジンの確定は使わない(使うと二重に入る)．
 * keeps_focus が 1 なら同じ入力欄のままで，まだ画面に出ていなかったキーは，新しい組み立てとして送り直す(結果は key と同じに読む) */
void hajime_bridge_abandon(HajimeBridge *bridge, uint32_t display, int keeps_focus);
/* 入力モードを変える(direct が 1 なら英数) */
void hajime_bridge_set_mode(HajimeBridge *bridge, uint32_t display, int direct);
/* 入力先で選んでいる文字を再変換する(hajime_bridge_reconversion_length が 0 でないときに，選んでいる文字を渡す) */
void hajime_bridge_reconvert(HajimeBridge *bridge, uint32_t display, const char *text, const HajimeContext *context);
/* 入力メニューの「手書き入力」「絵文字と記号」 */
void hajime_bridge_open_handwriting(HajimeBridge *bridge, uint32_t display, const HajimeContext *context);
void hajime_bridge_open_palette(HajimeBridge *bridge, uint32_t display, const HajimeContext *context);
/* 候補のウィンドウを置く基準(rect)と，入力中の文字全体の位置(composition．分からなければ NULL)を知らせる */
void hajime_bridge_caret(HajimeBridge *bridge, uint32_t display, const HajimeRect *rect, const HajimeRect *composition);
/* 入力メニューの項目を今の設定に合わせて作り直し，項目の数を返す(Windows の入力メニューと同じ項目) */
size_t hajime_bridge_load_menu(HajimeBridge *bridge);
/* 項目の番号(0 なら区切りの線)・名前・印を付け外しする項目か・印が付いているか */
uint32_t hajime_bridge_menu_id(HajimeBridge *bridge, size_t index);
const char *hajime_bridge_menu_label(HajimeBridge *bridge, size_t index);
int hajime_bridge_menu_checkable(HajimeBridge *bridge, size_t index);
int hajime_bridge_menu_checked(HajimeBridge *bridge, size_t index);
/* 選んだ項目(番号)を行う．selected は入力先で選んでいる文字(無ければ NULL．単語の登録に使う)．結果は key と同じに読む */
void hajime_bridge_menu_select(HajimeBridge *bridge, uint32_t display, uint32_t id, const char *selected, const HajimeContext *context);
/* 設定の「キー配列」で，キーの位置(scan．US 配列の位置．X11 のキーの番号 − 8)から打つ文字の符号位置．OS の配列のまま打つときは 0 */
uint32_t hajime_bridge_layout_character(HajimeBridge *bridge, uint32_t display, uint32_t scan, int shift, int caps_lock);
/* 入力先で選んでいる文字を単語の登録に渡す(hajime_bridge_registration_length が 0 でないとき．入力メニューからも呼ぶ) */
void hajime_bridge_register_word(HajimeBridge *bridge, const char *text);
/* Fcitx 5 の候補の一覧で押した候補(取り込んだ一覧の位置)を知らせる．知らせられたら 1．続けて hajime_bridge_wake を呼ぶと選ばれる */
int hajime_bridge_choose(HajimeBridge *bridge, size_t index);

/* 直前の key・wake・activate・deactivate・set_mode・reconvert・open_* の結果 */
const char *hajime_bridge_commit(HajimeBridge *bridge);
/* 入力中の文字が変わっていれば 1(0 なら前のまま) */
int hajime_bridge_has_preedit(HajimeBridge *bridge);
size_t hajime_bridge_preedit_count(HajimeBridge *bridge);
const char *hajime_bridge_preedit_text(HajimeBridge *bridge, size_t index, uint32_t *style);
/* カーソルの位置(入力中の文字の頭からのバイト数) */
size_t hajime_bridge_preedit_cursor(HajimeBridge *bridge);
/* 1 なら，候補のウィンドウをカーソルの位置(選んでいる文節)にそろえる．0 なら入力中の文字の頭にそろえる */
int hajime_bridge_follows_cursor(HajimeBridge *bridge);
/* 入力中の文字を出す前に，入力位置の前から消す長さ(UTF-16)．0 なら消さない */
uint32_t hajime_bridge_replaced_length(HajimeBridge *bridge);
/* 上の長さを文字の数にしたもの．preceding は入力位置の前の文字(replaced_length 字まで．読めなければ NULL) */
uint32_t hajime_bridge_replaced_characters(HajimeBridge *bridge, const char *preceding);
/* 前に受け取ったキーを，エンジンが使わなかった．1 なら native に入れるので，確定と入力中の文字を反映したあとで，アプリに送り直す */
int hajime_bridge_unused_key(HajimeBridge *bridge, HajimeNativeKey *native);
/* 0 でなければ，入力先で選んでいる文字(この字数まで)の再変換・単語の登録を頼まれた */
uint32_t hajime_bridge_reconversion_length(HajimeBridge *bridge);
uint32_t hajime_bridge_registration_length(HajimeBridge *bridge);
/* 0 なら wake は要らない(ミリ秒) */
uint32_t hajime_bridge_wake_after(HajimeBridge *bridge);

/* セッションの今の状態 */
int hajime_bridge_is_composing(HajimeBridge *bridge, uint32_t display);
/* 組み立てているか，文字に関わる返事を待っていれば 1．このあいだは，候補の出し方が変わっても同じ display を使い続ける
   (セッションは display ごとにあり，途中で変えると入力中の文字が消える) */
int hajime_bridge_is_busy(HajimeBridge *bridge, uint32_t display);
int hajime_bridge_is_direct(HajimeBridge *bridge, uint32_t display);
/* エンジンが読みたい，入力位置の前の文字の数 */
uint32_t hajime_bridge_preceding_text_length(HajimeBridge *bridge, uint32_t display);

/* Fcitx 5 の候補の一覧に出す候補を取り込む．以下の関数は取り込んだ一覧を返す */
void hajime_bridge_load_panel(HajimeBridge *bridge);
size_t hajime_bridge_candidate_count(HajimeBridge *bridge);
const char *hajime_bridge_candidate(HajimeBridge *bridge, size_t index);
/* 候補の横に添える説明(無ければ空) */
const char *hajime_bridge_candidate_comment(HajimeBridge *bridge, size_t index);
/* 選んでいる候補の位置．無ければ -1 */
int32_t hajime_bridge_selected(HajimeBridge *bridge);
const char *hajime_bridge_note(HajimeBridge *bridge);
const char *hajime_bridge_hints(HajimeBridge *bridge);

/* 入力位置のウィンドウ(HAJIME_DISPLAY_POPUP)に貼る，候補ウィンドウと同じ画像．
 * 描く途中で失敗したら，ブリッジはこの機能を止める(hajime_bridge_popup_supported が 0 になる)．Fcitx 5 は落とさない */

/* hajime_bridge_popup_render の結果．Rust の popup.rs の Rendered と同じ値 */
enum HajimePopupResult {
    /* 出すものが無い(ウィンドウを隠す) */
    HAJIME_POPUP_HIDDEN = 0,
    /* 前に描いた画像と同じ(貼り直さない) */
    HAJIME_POPUP_UNCHANGED = 1,
    /* 描いた */
    HAJIME_POPUP_PICTURE = 2,
};

/* 描いた画像．画素は 1 つが 4 バイト(B・G・R・A．乗算済みのアルファ)で，Wayland の WL_SHM_FORMAT_ARGB8888 と同じ並び */
typedef struct HajimePicture {
    /* 次に hajime_bridge_popup_render を呼ぶまで有効 */
    const uint8_t *pixels;
    /* 画素の数．論理ピクセルの大きさに拡大率を掛けたもの(拡大率で割り切れる) */
    uint32_t width;
    uint32_t height;
    /* 1 行のバイト数 */
    uint32_t stride;
    /* 候補のウィンドウの本体(影と吹き出しを除いた部分)．論理ピクセル．押せる範囲にする */
    HajimeRect body;
} HajimePicture;

/* 入力位置のウィンドウに描けるなら 1(描く層を使える作りで，失敗していない) */
int hajime_bridge_popup_supported(HajimeBridge *bridge);
/* デスクトップの外観．accent は 0xRRGGBB(has_accent が 0 なら見ない) */
void hajime_bridge_popup_set_appearance(HajimeBridge *bridge, int dark, int high_contrast, int has_accent, uint32_t accent);
/* デスクトップのアニメーション効果がオフ(1)なら，ウィンドウの動き(一覧の大きさの変化・重ね変わり・フェード)を出さない */
void hajime_bridge_popup_set_reduce_motion(HajimeBridge *bridge, int reduce_motion);
/* 届いた候補の指示を取り込み，今の中身を scale 倍(画面の拡大率)の画素に描く．force が 1 なら前と同じ画像でも描く．
 * HAJIME_POPUP_PICTURE を返したときだけ picture に書く */
uint32_t hajime_bridge_popup_render(HajimeBridge *bridge, uint32_t scale, int force, HajimePicture *picture);
/* 次に hajime_bridge_popup_render を呼び直すまでの時間(ミリ秒)．ウィンドウが動いている途中なら 1 フレーム，モード表示なら消し始めるまで．
 * 0 なら要らない */
uint32_t hajime_bridge_popup_wake_after(HajimeBridge *bridge);
/* 今の中身をスクリーンリーダーに読み上げてもらう文(候補ウィンドウと同じ文)．前に返した文と同じか，読み上げるものが無ければ NULL．
 * 返した文字列は，次にこの関数を呼ぶまで有効．スクリーンリーダーを使う設定のときだけ呼ぶ */
const char *hajime_bridge_popup_announcement(HajimeBridge *bridge);
/* 今の中身を読み上げてもらう文があれば(前と変わっていれば)，エンジンを通して候補ウィンドウに読み上げてもらう．
 * 自分では読み上げの API を持たない作り(Fcitx 5 のアドオン)が，画像を出したあとに呼ぶ(hajime_bridge_popup_announcement とは併せて使わない) */
void hajime_bridge_popup_announce(HajimeBridge *bridge);
/* 最後に描いた画像の (x, y)(論理ピクセル)を押した．候補に当たってエンジンに知らせられたら 1．
 * エンジンは次の wake で，押した候補をキーで選んだのと同じに処理する */
int hajime_bridge_popup_choose(HajimeBridge *bridge, double x, double y);

#ifdef __cplusplus
}
#endif

#endif
