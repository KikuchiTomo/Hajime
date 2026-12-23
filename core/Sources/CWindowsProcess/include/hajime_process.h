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

/// hajime_exit_request_send の答え
enum {
    /// 頼んだエンジンが，書き出しを終えて終わった
    HAJIME_EXIT_DONE = 0,
    /// 時間のうちに終わらなかった(強制で終わらせてよい)
    HAJIME_EXIT_TIMED_OUT = 1,
    /// エンジンが動いていないか，頼みを受けない古い版だった
    HAJIME_EXIT_NOT_RUNNING = 2,
};

/// 終わるように頼まれるまで，呼んだスレッドで待つ．頼まれたら true．待てなければ false．
/// エンジンのプロセスに 1 つだけ作るスレッドで呼び，そのスレッドはプロセスが終わるまで残す
bool hajime_exit_request_wait(void);

/// 動いているエンジンに終わるように頼み，終わるまで milliseconds だけ待つ
uint32_t hajime_exit_request_send(uint32_t milliseconds);

/// 静的な変数の片づけや DLL の終わりの処理を通らずに，このプロセスをすぐ終える
void hajime_exit_now(void);

#ifdef __cplusplus
}
#endif

#endif
