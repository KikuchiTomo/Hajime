// Windows で子プロセスを起動するための薄いラッパー．開いているファイルを子に引き継がせない(ChildProcess)．
// Windows のほかでは何もせず，使えないと答える
#ifndef HAJIME_PROCESS_H
#define HAJIME_PROCESS_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// 起動した子プロセス．中身は C の側だけが知る
typedef struct hajime_process hajime_process;

/// application(実行ファイル)を line(コマンドの行)で起動する．どちらも終わりに 0 を置いた UTF-16．line は書き換えられることがある．
/// 起動できなければ NULL を返し，code に Win32 のエラーの番号を入れる
hajime_process *hajime_process_start(const uint16_t *application, uint16_t *line, uint32_t *code);

/// 終わるまで待ち，終わりの値を返す．分からなければ UINT32_MAX
uint32_t hajime_process_wait(hajime_process *process);

/// 終わらせる(終わったかは待たない)
void hajime_process_terminate(hajime_process *process);

/// 子プロセスが前に出ることを許す(AllowSetForegroundWindow)．呼ぶプロセス自身が前に出る許しを持っているときだけ効く
/// (入力先のアプリが許したエンジンが，設定の画面を起動して許す)．許せたら true
bool hajime_process_allow_foreground(hajime_process *process);

/// 子プロセスはそのままにして，process を放す
void hajime_process_release(hajime_process *process);

/// このプロセスのヒープの空きを OS に返す．Windows のほかでは何もせず false．返しているあいだは，ほかのスレッドの確保が短く待つことがある
bool hajime_heap_return(void);

#ifdef __cplusplus
}
#endif

#endif
