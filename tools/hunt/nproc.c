// コンテナの cpuset や --cpus を Foundation の activeProcessorCount が見ないため，
// 変換のプログラム(hajime-playground，hajime-engine-host，テストの実行ファイル)にだけ
// CPU の数を HAJIME_FAKE_NPROC と見せる．ビルドの道具(swift，clang，cargo)には影響させない．
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
extern char *program_invocation_short_name;
long sysconf(int name) {
    static long (*real)(int);
    if (!real) real = dlsym(RTLD_NEXT, "sysconf");
    if (name == _SC_NPROCESSORS_ONLN || name == _SC_NPROCESSORS_CONF) {
        const char *v = getenv("HAJIME_FAKE_NPROC");
        const char *p = program_invocation_short_name;
        if (v && p && (strncmp(p, "hajime", 6) == 0 || strncmp(p, "Hajime", 6) == 0 || strncmp(p, "playground", 10) == 0))
            return atol(v);
    }
    return real(name);
}
