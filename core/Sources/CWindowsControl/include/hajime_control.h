// コマンド(hajime-ime．R-40)が Windows で使う API の薄いラッパー．Windows のほかでは何もせず，使えないと答える
#ifndef HAJIME_CONTROL_H
#define HAJIME_CONTROL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 前に出ているウィンドウの入力先で，日本語入力のオンとオフを切り替えるよう頼む．OS がその入力先の TSF の開閉の状態に写し，
/// 読み込まれている Hajime IME の DLL がエンジンに知らせる．頼めなければ false(変わったかは，エンジンに尋ねて確かめる)
bool hajime_control_select_mode(bool japanese, uint32_t milliseconds);

/// 標準出力(error が true なら標準エラー)がコンソールなら，text(UTF-16)を書いて true を返す．コンソールでなければ何もせず false
bool hajime_control_write_console(bool error, const uint16_t *text, size_t count);

/// process_id のプロセスがサンドボックス(AppContainer)の中で動いているか．分からないときも true(頼みを受けない側に倒す)
bool hajime_control_is_sandboxed(uint32_t process_id);

#ifdef __cplusplus
}
#endif

#endif
