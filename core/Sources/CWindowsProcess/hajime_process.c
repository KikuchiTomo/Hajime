#include "hajime_process.h"

#include <stddef.h>

#ifdef _WIN32
#include <windows.h>

// hajime_process は，子プロセスのハンドルそのもの
hajime_process *hajime_process_start(const uint16_t *application, uint16_t *line, uint32_t *code) {
    STARTUPINFOW startup = {0};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION information = {0};
    // bInheritHandles を FALSE にする．CREATE_NO_WINDOW は，コンソールのプログラム(tar)の黒いウィンドウを出さない(ウィンドウのあるプログラムには効かない)
    if (!CreateProcessW((LPCWSTR)application, (LPWSTR)line, NULL, NULL, FALSE, CREATE_NO_WINDOW, NULL, NULL, &startup, &information)) {
        *code = GetLastError();
        return NULL;
    }
    *code = ERROR_SUCCESS;
    CloseHandle(information.hThread);
    return (hajime_process *)information.hProcess;
}

uint32_t hajime_process_wait(hajime_process *process) {
    DWORD status = 0;
    if (WaitForSingleObject((HANDLE)process, INFINITE) != WAIT_OBJECT_0 || !GetExitCodeProcess((HANDLE)process, &status)) return UINT32_MAX;
    return status;
}

void hajime_process_terminate(hajime_process *process) {
    TerminateProcess((HANDLE)process, 1);
}

bool hajime_process_allow_foreground(hajime_process *process) {
    DWORD identifier = GetProcessId((HANDLE)process);
    return identifier != 0 && AllowSetForegroundWindow(identifier);
}

void hajime_process_release(hajime_process *process) {
    CloseHandle((HANDLE)process);
}

bool hajime_heap_return(void) {
    // 小さい確保のためにヒープがためた空き(LFH)を，まとめて手放せる形にする．NULL は，このプロセスのすべてのヒープ(Windows 8.1 以降)
    HEAP_OPTIMIZE_RESOURCES_INFORMATION information = {0};
    information.Version = HEAP_OPTIMIZE_RESOURCES_CURRENT_VERSION;
    BOOL optimized = HeapSetInformation(NULL, HeapOptimizeResources, &information, sizeof(information));
    // 隣り合う空きをつなぎ，空いたページを OS に返す．malloc(UCRT)は既定のヒープを使う
    SIZE_T largest = HeapCompact(GetProcessHeap(), 0);
    return optimized || largest != 0;
}

#else

hajime_process *hajime_process_start(const uint16_t *application, uint16_t *line, uint32_t *code) {
    (void)application;
    (void)line;
    *code = UINT32_MAX;
    return NULL;
}

uint32_t hajime_process_wait(hajime_process *process) {
    (void)process;
    return UINT32_MAX;
}

void hajime_process_terminate(hajime_process *process) {
    (void)process;
}

bool hajime_process_allow_foreground(hajime_process *process) {
    (void)process;
    return false;
}

void hajime_process_release(hajime_process *process) {
    (void)process;
}

bool hajime_heap_return(void) {
    return false;
}

#endif
