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

// 終わるように頼む合図と，エンジンが動いているあいだ持つ印．どちらもサインインしている利用者のセッションの中だけの名前
#define HAJIME_EXIT_EVENT L"Local\\haji.men.IME.engine-exit"
#define HAJIME_ALIVE_MUTEX L"Local\\haji.men.IME.engine-alive"

bool hajime_exit_request_wait(void) {
    // 印は，このスレッドが持ったままプロセスが終わると「捨てられた」状態になり，頼んだ側の待ちが終わる
    HANDLE alive = CreateMutexW(NULL, TRUE, HAJIME_ALIVE_MUTEX);
    HANDLE request = CreateEventW(NULL, FALSE, FALSE, HAJIME_EXIT_EVENT);
    if (alive == NULL || request == NULL) return false;
    // 前のエンジンに向けた合図が残っていれば捨てる
    ResetEvent(request);
    return WaitForSingleObject(request, INFINITE) == WAIT_OBJECT_0;
}

uint32_t hajime_exit_request_send(uint32_t milliseconds) {
    HANDLE request = OpenEventW(EVENT_MODIFY_STATE, FALSE, HAJIME_EXIT_EVENT);
    if (request == NULL) return HAJIME_EXIT_NOT_RUNNING;
    HANDLE alive = OpenMutexW(SYNCHRONIZE, FALSE, HAJIME_ALIVE_MUTEX);
    uint32_t result = HAJIME_EXIT_NOT_RUNNING;
    if (alive != NULL) {
        SetEvent(request);
        DWORD waited = WaitForSingleObject(alive, milliseconds);
        result = waited == WAIT_ABANDONED || waited == WAIT_OBJECT_0 ? HAJIME_EXIT_DONE : HAJIME_EXIT_TIMED_OUT;
        if (result == HAJIME_EXIT_DONE) ReleaseMutex(alive);
        CloseHandle(alive);
    }
    CloseHandle(request);
    return result;
}

void hajime_exit_now(void) {
    TerminateProcess(GetCurrentProcess(), 0);
}

#else

bool hajime_exit_request_wait(void) {
    return false;
}

uint32_t hajime_exit_request_send(uint32_t milliseconds) {
    (void)milliseconds;
    return HAJIME_EXIT_NOT_RUNNING;
}

void hajime_exit_now(void) {}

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

#endif
