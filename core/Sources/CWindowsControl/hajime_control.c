#include "hajime_control.h"

#ifdef _WIN32
#include <windows.h>
#include <imm.h>

// imm.h に無い，IME のウィンドウへの頼みの種類(WM_IME_CONTROL の wParam)
#define HAJIME_IMC_SETOPENSTATUS 0x0006
// 一度にコンソールへ渡す字数(WriteConsoleW が一度に受け取れる大きさに限りがある)
#define HAJIME_CONSOLE_UNITS 4096

bool hajime_control_select_mode(bool japanese, uint32_t milliseconds) {
    HWND window = GetForegroundWindow();
    if (window == NULL) return false;
    // 入力欄が別のスレッドのウィンドウにあるアプリでは，前に出ているウィンドウではなく，フォーカスのあるウィンドウに頼む
    GUITHREADINFO information = {0};
    information.cbSize = sizeof(information);
    if (GetGUIThreadInfo(GetWindowThreadProcessId(window, NULL), &information) && information.hwndFocus != NULL) window = information.hwndFocus;
    HWND receiver = ImmGetDefaultIMEWnd(window);
    if (receiver == NULL) return false;
    DWORD_PTR result = 0;
    // 応えないアプリを待ち続けない
    return SendMessageTimeoutW(receiver, WM_IME_CONTROL, HAJIME_IMC_SETOPENSTATUS, japanese ? 1 : 0, SMTO_ABORTIFHUNG, milliseconds, &result) != 0;
}

bool hajime_control_write_console(bool error, const uint16_t *text, size_t count) {
    HANDLE console = GetStdHandle(error ? STD_ERROR_HANDLE : STD_OUTPUT_HANDLE);
    DWORD mode = 0;
    if (console == NULL || console == INVALID_HANDLE_VALUE || !GetConsoleMode(console, &mode)) return false;
    while (count > 0) {
        DWORD written = 0;
        DWORD part = count < HAJIME_CONSOLE_UNITS ? (DWORD)count : HAJIME_CONSOLE_UNITS;
        if (!WriteConsoleW(console, text, part, &written, NULL) || written == 0) break;
        text += written;
        count -= written;
    }
    return true;
}

bool hajime_control_is_sandboxed(uint32_t process_id) {
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
    if (process == NULL) return true;
    bool sandboxed = true;
    HANDLE token = NULL;
    if (OpenProcessToken(process, TOKEN_QUERY, &token)) {
        DWORD inside = 0;
        DWORD size = 0;
        if (GetTokenInformation(token, TokenIsAppContainer, &inside, sizeof(inside), &size)) sandboxed = inside != 0;
        CloseHandle(token);
    }
    CloseHandle(process);
    return sandboxed;
}

#else

bool hajime_control_select_mode(bool japanese, uint32_t milliseconds) {
    (void)japanese;
    (void)milliseconds;
    return false;
}

bool hajime_control_write_console(bool error, const uint16_t *text, size_t count) {
    (void)error;
    (void)text;
    (void)count;
    return false;
}

bool hajime_control_is_sandboxed(uint32_t process_id) {
    (void)process_id;
    return true;
}

#endif
