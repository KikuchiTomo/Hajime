// llama.cpp の差分(tools/llama/patches/0001-barrier-sleep.patch)の耐久の試し．スレッドの待ち合わせで，眠ったまま起きないことが無いかを見る．
//
// 1 要素の足し算を 1,000 段並べた計算(1 段ごとに待ち合わせ 1 回)を，build_llama で作ったライブラリで繰り返し，答えも毎回確かめる．
// 30 秒進まなければ「止まった」として，終わりの値 3 で終わる．答えが違えば 1．どちらも無ければ 0．
//
// 使い方: barrier_stress <ライブラリの場所> <スレッド> <秒> <使い回す(0)か，毎回作り直す(1)か>
//         barrier_stress hog <秒>   CPU を使い続ける(取り合う相手)
#include "ggml-alloc.h"
#include "ggml-backend.h"
#include "ggml-cpu.h"
#include "ggml.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifdef _WIN32
#include <process.h>
#include <windows.h>
#define SLEEP_ONE_SECOND() Sleep(1000)
#else
#include <pthread.h>
#include <unistd.h>
#define SLEEP_ONE_SECOND() sleep(1)
#endif

enum { STEPS = 1000, STALL_SECONDS = 30 };
static volatile long finished = 0;

static void watch(void) {
    long last = -1;
    int same = 0;
    for (;;) {
        SLEEP_ONE_SECOND();
        same = finished == last ? same + 1 : 0;
        last = finished;
        if (same >= STALL_SECONDS) {
            printf("止まった: %ld 回の計算のあと\n", last);
            fflush(stdout);
            _Exit(3);
        }
    }
}
#ifdef _WIN32
static unsigned __stdcall watch_thread(void *unused) { (void)unused; watch(); return 0; }
#else
static void *watch_thread(void *unused) { (void)unused; watch(); return NULL; }
#endif

int main(int count, char **arguments) {
    if (count == 3 && strcmp(arguments[1], "hog") == 0) {
        volatile unsigned long spins = 0;
        for (time_t end = time(NULL) + atoi(arguments[2]); time(NULL) < end;) spins++;
        return 0;
    }
    if (count != 5) return 2;
    const int threads = atoi(arguments[2]), seconds = atoi(arguments[3]), renews = atoi(arguments[4]);
    ggml_backend_load_all_from_path(arguments[1]);
    ggml_backend_dev_t device = ggml_backend_dev_by_type(GGML_BACKEND_DEVICE_TYPE_CPU);
    if (device == NULL) { printf("CPU のライブラリを読めません: %s\n", arguments[1]); return 2; }
    ggml_backend_t backend = ggml_backend_dev_init(device, NULL);
    ggml_backend_reg_t reg = ggml_backend_dev_backend_reg(device);
    ggml_backend_set_n_threads_t set_threads = (ggml_backend_set_n_threads_t)ggml_backend_reg_get_proc_address(reg, "ggml_backend_set_n_threads");
    set_threads(backend, threads);
    if (!renews) {
        struct ggml_threadpool *(*new_pool)(struct ggml_threadpool_params *) =
            (struct ggml_threadpool *(*)(struct ggml_threadpool_params *))ggml_backend_reg_get_proc_address(reg, "ggml_threadpool_new");
        void (*set_pool)(ggml_backend_t, ggml_threadpool_t) =
            (void (*)(ggml_backend_t, ggml_threadpool_t))ggml_backend_reg_get_proc_address(reg, "ggml_backend_cpu_set_threadpool");
        struct ggml_threadpool_params parameters = ggml_threadpool_params_default(threads);
        set_pool(backend, new_pool(&parameters));
    }

    struct ggml_init_params memory = { ggml_tensor_overhead() * (STEPS + 16) + ggml_graph_overhead_custom(STEPS + 16, false), NULL, true };
    struct ggml_context *context = ggml_init(memory);
    struct ggml_tensor *start = ggml_new_tensor_1d(context, GGML_TYPE_F32, 1), *step = ggml_new_tensor_1d(context, GGML_TYPE_F32, 1), *sum = start;
    for (int i = 0; i < STEPS; i++) sum = ggml_add(context, sum, step);
    struct ggml_cgraph *graph = ggml_new_graph_custom(context, STEPS + 16, false);
    ggml_build_forward_expand(graph, sum);
    ggml_backend_alloc_ctx_tensors(context, backend);

#ifdef _WIN32
    _beginthreadex(NULL, 0, watch_thread, NULL, 0, NULL);
#else
    pthread_t watcher;
    pthread_create(&watcher, NULL, watch_thread, NULL);
#endif
    long wrong = 0;
    for (time_t end = time(NULL) + seconds; time(NULL) < end;) {
        // 2: ときどき休み，スレッドの数を変え，持ち主ごと捨てて作り直す(眠っているスレッドの片づけと，休みのあとの起こし方を見る)
        if (renews == 2) {
            const int chance = rand() % 100;
            if (chance < 5) {
#ifdef _WIN32
                Sleep(rand() % 4);
#else
                usleep((rand() % 4) * 1000);
#endif
            } else if (chance < 8) {
                set_threads(backend, 1 + rand() % threads);
            } else if (chance < 11) {
                ggml_backend_free(backend);
                backend = ggml_backend_dev_init(device, NULL);
                set_threads(backend, 1 + rand() % threads);
            }
        }
        const float one = 1, two = 2;
        float answer = 0;
        ggml_backend_tensor_set(start, &one, 0, sizeof(one));
        ggml_backend_tensor_set(step, &two, 0, sizeof(two));
        if (ggml_backend_graph_compute(backend, graph) != GGML_STATUS_SUCCESS) wrong++;
        ggml_backend_tensor_get(sum, &answer, 0, sizeof(answer));
        if (answer != 1 + 2 * STEPS) wrong++;
        finished++;
    }
    printf("スレッド %d %s: 計算 %ld 回，待ち合わせ 約 %.1f 万回，誤り %ld\n", threads, renews == 2 ? "変えながら" : renews ? "持ち主の組" : "渡した組", finished,
           (double)finished * STEPS / 1e4, wrong);
    fflush(stdout);
    _Exit(wrong != 0);
}
