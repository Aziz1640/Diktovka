#define UNICODE
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0A00
#endif

#include <windows.h>
#include <mmsystem.h>
#include <shellapi.h>
#include <stdint.h>
#include <stdlib.h>
#include <wchar.h>
#ifdef DIKTOVKA_UPDATES
#include <winsparkle.h>
#include "update-channel.h"
#endif

char *diktovka_transcribe_with_punctuation(const char *directory, const int16_t *pcm, size_t count,
                                         unsigned language, unsigned simplify_punctuation);
void diktovka_free(char *text);

static const wchar_t window_class[] = L"TinyASR.Diktovka.Tray";
static const wchar_t registry_key[] = L"Software\\TinyASR\\Diktovka";
static const wchar_t *languages[] = {
    L"O‘zbekcha (lotin)", L"O‘zbekcha (kirill)", L"Русский", L"English",
    L"O‘zbekcha (yangi lotin)"
};

enum {
    MSG_TRAY = WM_APP + 1, MSG_BEGIN, MSG_END, MSG_TRANSCRIPT,
    ID_LANGUAGE = 100, ID_COPY = 200, ID_QUIT, ID_STATUS, ID_UPDATE, ID_PUNCTUATION,
    SAMPLE_RATE = 16000, MAX_SAMPLES = SAMPLE_RATE * 300
};

typedef struct {
    int16_t *audio;
    size_t count;
    HWND target;
    DWORD language;
    DWORD simplify_punctuation;
} Job;

static HWND tray_window;
static HHOOK shortcut_hook;
static HICON app_icon;
static NOTIFYICONDATAW tray_icon;
static UINT taskbar_created;
static HWAVEIN microphone;
static WAVEHDR buffer;
static Job *recording;
static BOOL pressed, processing;
static DWORD language, simplify_punctuation;
static char model_directory[4 * MAX_PATH];
static wchar_t *last_text;

#ifdef DIKTOVKA_UPDATES
static BOOL updater_ready;
static volatile LONG dictation_busy;

static int __cdecl can_shut_down_for_update(void) {
    return InterlockedCompareExchange(&dictation_busy, 0, 0) == 0;
}

static void __cdecl shut_down_for_update(void) {
    PostMessageW(tray_window, WM_CLOSE, 0, 0);
}

static BOOL start_updater(void) {
    if (!win_sparkle_set_eddsa_public_key(DIKTOVKA_UPDATE_KEY))
        return FALSE;
    win_sparkle_set_appcast_url(DIKTOVKA_UPDATE_FEED);
    win_sparkle_set_registry_path("Software\\TinyASR\\Diktovka\\WinSparkle");
    win_sparkle_set_can_shutdown_callback(can_shut_down_for_update);
    win_sparkle_set_shutdown_request_callback(shut_down_for_update);
    win_sparkle_init();
    return TRUE;
}
#endif

static void set_status(const wchar_t *message, LPCWSTR icon) {
    tray_icon.hIcon = icon == IDI_APPLICATION && app_icon ? app_icon : LoadIconW(NULL, icon);
    swprintf(tray_icon.szTip, ARRAYSIZE(tray_icon.szTip), L"Diktovka · %ls", message);
    Shell_NotifyIconW(NIM_MODIFY, &tray_icon);
}

static BOOL password_focused(HWND target) {
    GUITHREADINFO info = { .cbSize = sizeof(info) };
    if (!GetGUIThreadInfo(GetWindowThreadProcessId(target, NULL), &info) || !info.hwndFocus)
        return FALSE;
    wchar_t name[64];
    if (!GetClassNameW(info.hwndFocus, name, ARRAYSIZE(name)))
        return FALSE;
    BOOL edit = _wcsicmp(name, L"Edit") == 0 || _wcsnicmp(name, L"RichEdit", 8) == 0;
    return edit && (GetWindowLongPtrW(info.hwndFocus, GWL_STYLE) & ES_PASSWORD) != 0;
}

static BOOL insert_text(const wchar_t *text, HWND target) {
    if (GetForegroundWindow() != target || password_focused(target))
        return FALSE;
    size_t length = wcslen(text);
    if (length == 0 || length > 32000)
        return FALSE;
    UINT count = (UINT)(2 * length);
    INPUT *events = calloc(count, sizeof(*events));
    if (!events)
        return FALSE;
    for (size_t index = 0; index < length; ++index) {
        INPUT *down = &events[2 * index];
        down->type = INPUT_KEYBOARD;
        down->ki.wScan = text[index];
        down->ki.dwFlags = KEYEVENTF_UNICODE;
        events[2 * index + 1] = *down;
        events[2 * index + 1].ki.dwFlags |= KEYEVENTF_KEYUP;
    }
    BOOL sent = GetForegroundWindow() == target && SendInput(count, events, sizeof(*events)) == count;
    free(events);
    return sent;
}

static void copy_last_text(void) {
    if (!last_text)
        return;
    SIZE_T bytes = (wcslen(last_text) + 1) * sizeof(wchar_t);
    HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, bytes);
    if (!memory)
        return;
    void *data = GlobalLock(memory);
    if (data) {
        CopyMemory(data, last_text, bytes);
        GlobalUnlock(memory);
        if (OpenClipboard(tray_window)) {
            if (EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, memory))
                memory = NULL;
            CloseClipboard();
        }
    }
    if (memory)
        GlobalFree(memory);
    else
        set_status(L"Matn nusxalandi", IDI_APPLICATION);
}

static void store_language(DWORD selected) {
    language = selected;
    RegSetKeyValueW(HKEY_CURRENT_USER, registry_key, L"Language", REG_DWORD, &language, sizeof(language));
}

static void show_menu(void) {
    HMENU menu = CreatePopupMenu();
    HMENU variants = CreatePopupMenu();
    if (!menu || !variants) {
        if (menu) DestroyMenu(menu);
        if (variants) DestroyMenu(variants);
        return;
    }
    AppendMenuW(menu, MF_STRING | MF_GRAYED, ID_STATUS, tray_icon.szTip);
    AppendMenuW(menu, MF_SEPARATOR, 0, NULL);
    // Group the Uzbek choices without changing the IDs in existing preferences.
    const DWORD language_order[] = {0, 4, 1, 2, 3};
    for (size_t item = 0; item < ARRAYSIZE(language_order); ++item) {
        DWORD index = language_order[item];
        AppendMenuW(variants, MF_STRING | (index == language ? MF_CHECKED : 0), ID_LANGUAGE + index, languages[index]);
    }
    AppendMenuW(menu, MF_POPUP, (UINT_PTR)variants, L"Nutq tili");
    AppendMenuW(menu, MF_STRING | (simplify_punctuation ? MF_CHECKED : 0), ID_PUNCTUATION,
                L"Vergul va yakuniy nuqtani olib tashlash");
    AppendMenuW(menu, MF_STRING | (last_text ? 0 : MF_GRAYED), ID_COPY, L"Oxirgi matnni nusxalash");
#ifdef DIKTOVKA_UPDATES
    if (updater_ready)
        AppendMenuW(menu, MF_STRING | (recording || processing ? MF_GRAYED : 0),
                    ID_UPDATE, L"Yangilanishlarni tekshirish…");
#endif
    AppendMenuW(menu, MF_SEPARATOR, 0, NULL);
    AppendMenuW(menu, MF_STRING, ID_QUIT, L"Diktovkani yopish");

    POINT cursor;
    GetCursorPos(&cursor);
    SetForegroundWindow(tray_window);
    UINT action = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY,
                                cursor.x, cursor.y, 0, tray_window, NULL);
    DestroyMenu(menu);
    PostMessageW(tray_window, WM_NULL, 0, 0);
    if (action >= ID_LANGUAGE && action < ID_LANGUAGE + ARRAYSIZE(languages))
        store_language(action - ID_LANGUAGE);
    else if (action == ID_PUNCTUATION) {
        simplify_punctuation = !simplify_punctuation;
        RegSetKeyValueW(HKEY_CURRENT_USER, registry_key, L"SimplifyPunctuation", REG_DWORD,
                        &simplify_punctuation, sizeof(simplify_punctuation));
    }
    else if (action == ID_COPY)
        copy_last_text();
#ifdef DIKTOVKA_UPDATES
    else if (action == ID_UPDATE && updater_ready && !recording && !processing)
        win_sparkle_check_update_with_ui();
#endif
    else if (action == ID_QUIT)
        PostMessageW(tray_window, WM_CLOSE, 0, 0);
}

static void release_microphone(void) {
    if (!microphone)
        return;
    waveInReset(microphone);
    if (buffer.dwFlags & WHDR_PREPARED)
        waveInUnprepareHeader(microphone, &buffer, sizeof(buffer));
    waveInClose(microphone);
    microphone = NULL;
}

static void free_job(Job *job) {
    if (job) {
        free(job->audio);
        free(job);
    }
}

static void begin_recording(HWND target) {
    if (recording || processing)
        return;
    if (target == NULL || target == tray_window || GetForegroundWindow() != target || password_focused(target)) {
        set_status(L"Matn maydonini tanlang", IDI_WARNING);
        return;
    }
    Job *job = calloc(1, sizeof(*job));
    if (job)
        job->audio = malloc(MAX_SAMPLES * sizeof(*job->audio));
    if (!job || !job->audio) {
        free_job(job);
        set_status(L"Yozuvni boshlash uchun xotira yetmadi", IDI_WARNING);
        return;
    }
    job->target = target;
    job->language = language;
    job->simplify_punctuation = simplify_punctuation;
    WAVEFORMATEX format = {
        .wFormatTag = WAVE_FORMAT_PCM, .nChannels = 1, .nSamplesPerSec = SAMPLE_RATE,
        .nAvgBytesPerSec = 2 * SAMPLE_RATE, .nBlockAlign = 2, .wBitsPerSample = 16
    };
    ZeroMemory(&buffer, sizeof(buffer));
    buffer.lpData = (LPSTR)job->audio;
    buffer.dwBufferLength = MAX_SAMPLES * sizeof(*job->audio);
#ifdef DIKTOVKA_UPDATES
    InterlockedExchange(&dictation_busy, 1);
#endif
    if (waveInOpen(&microphone, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL) != MMSYSERR_NOERROR)
        microphone = NULL;
    if (!microphone ||
        waveInPrepareHeader(microphone, &buffer, sizeof(buffer)) != MMSYSERR_NOERROR ||
        waveInAddBuffer(microphone, &buffer, sizeof(buffer)) != MMSYSERR_NOERROR ||
        waveInStart(microphone) != MMSYSERR_NOERROR) {
        release_microphone();
        free_job(job);
#ifdef DIKTOVKA_UPDATES
        InterlockedExchange(&dictation_busy, 0);
#endif
        set_status(L"Mikrofon ochilmadi. Ruxsatni tekshiring.", IDI_WARNING);
        return;
    }
    recording = job;
    set_status(L"Tinglayapti…", IDI_INFORMATION);
}

static DWORD WINAPI recognize_thread(LPVOID argument) {
    Job *job = argument;
    char *text = diktovka_transcribe_with_punctuation(model_directory, job->audio, job->count,
                                                     job->language, job->simplify_punctuation);
    HWND target = job->target;
    free_job(job);
    if (!PostMessageW(tray_window, MSG_TRANSCRIPT, (WPARAM)target, (LPARAM)text))
        diktovka_free(text);
    return 0;
}

static void end_recording(void) {
    if (!recording)
        return;
    release_microphone();
    Job *job = recording;
    recording = NULL;
    job->count = buffer.dwBytesRecorded / sizeof(*job->audio);
    HANDLE worker = CreateThread(NULL, 0, recognize_thread, job, 0, NULL);
    if (!worker) {
        free_job(job);
#ifdef DIKTOVKA_UPDATES
        InterlockedExchange(&dictation_busy, 0);
#endif
        set_status(L"Matnga aylantirib bo‘lmadi", IDI_WARNING);
        return;
    }
    CloseHandle(worker);
    processing = TRUE;
    set_status(L"Matnga aylantiryapti…", IDI_INFORMATION);
}

static void finish_transcription(HWND target, char *text) {
    processing = FALSE;
#ifdef DIKTOVKA_UPDATES
    InterlockedExchange(&dictation_busy, 0);
#endif
    if (!text) {
        set_status(L"TinyASR modeli yoki audio o‘qilmadi", IDI_WARNING);
    } else if (!*text) {
        set_status(L"Nutq aniqlanmadi", IDI_APPLICATION);
    } else {
        int units = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, NULL, 0);
        wchar_t *wide = units > 0 ? malloc((size_t)units * sizeof(*wide)) : NULL;
        if (wide && MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text, -1, wide, units)) {
            free(last_text);
            last_text = wide;
            if (insert_text(wide, target))
                set_status(L"Matn yuborildi", IDI_APPLICATION);
            else
                set_status(L"Matn tayyor. Menyudan nusxalang.", IDI_WARNING);
        } else {
            free(wide);
            set_status(L"Matnni o‘qib bo‘lmadi", IDI_WARNING);
        }
    }
    diktovka_free(text);
}

static LRESULT CALLBACK shortcut_callback(int code, WPARAM message, LPARAM parameter) {
    if (code == HC_ACTION) {
        const KBDLLHOOKSTRUCT *event = (const KBDLLHOOKSTRUCT *)parameter;
        if (event->vkCode == VK_F8 && !(event->flags & LLKHF_INJECTED)) {
            if (message == WM_KEYDOWN || message == WM_SYSKEYDOWN) {
                if (!pressed && !((GetAsyncKeyState(VK_CONTROL) | GetAsyncKeyState(VK_MENU) |
                                  GetAsyncKeyState(VK_SHIFT) | GetAsyncKeyState(VK_LWIN) |
                                  GetAsyncKeyState(VK_RWIN)) & 0x8000)) {
                    pressed = TRUE;
                    PostMessageW(tray_window, MSG_BEGIN, (WPARAM)GetForegroundWindow(), 0);
                }
                if (pressed)
                    return 1;
            } else if (pressed && (message == WM_KEYUP || message == WM_SYSKEYUP)) {
                pressed = FALSE;
                PostMessageW(tray_window, MSG_END, 0, 0);
                return 1;
            }
        }
    }
    return CallNextHookEx(NULL, code, message, parameter);
}

static LRESULT CALLBACK window_proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message == taskbar_created && taskbar_created) {
        Shell_NotifyIconW(NIM_ADD, &tray_icon);
        return 0;
    }
    switch (message) {
        case MSG_TRAY:
            if (lparam == WM_RBUTTONUP || lparam == WM_LBUTTONUP)
                show_menu();
            return 0;
        case MSG_BEGIN:
            begin_recording((HWND)wparam);
            return 0;
        case MSG_END:
            end_recording();
            return 0;
        case MSG_TRANSCRIPT:
            finish_transcription((HWND)wparam, (char *)lparam);
            return 0;
        case WM_DESTROY:
            if (shortcut_hook)
                UnhookWindowsHookEx(shortcut_hook);
            release_microphone();
            free_job(recording);
            free(last_text);
            Shell_NotifyIconW(NIM_DELETE, &tray_icon);
            PostQuitMessage(0);
            return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
}

static BOOL find_models(void) {
    wchar_t executable[MAX_PATH];
    DWORD length = GetModuleFileNameW(NULL, executable, ARRAYSIZE(executable));
    if (!length || length >= ARRAYSIZE(executable))
        return FALSE;
    wchar_t *filename = wcsrchr(executable, L'\\');
    if (!filename || executable + ARRAYSIZE(executable) - filename < 8)
        return FALSE;
    wcscpy(filename + 1, L"models");
    return WideCharToMultiByte(CP_UTF8, 0, executable, -1, model_directory,
                               sizeof(model_directory), NULL, NULL) != 0;
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE previous, LPSTR arguments, int show) {
    (void)previous;
    (void)arguments;
    (void)show;
    HANDLE single_instance = CreateMutexW(NULL, FALSE, L"Local\\TinyASR.Diktovka");
    if (!single_instance)
        return 1;
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
        CloseHandle(single_instance);
        return 0;
    }

    if (!find_models()) {
        MessageBoxW(NULL, L"Modellar katalogi topilmadi.", L"Diktovka", MB_OK | MB_ICONERROR);
        CloseHandle(single_instance);
        return 1;
    }
    DWORD bytes = sizeof(language);
    if (RegGetValueW(HKEY_CURRENT_USER, registry_key, L"Language", RRF_RT_REG_DWORD, NULL, &language, &bytes) ||
        language >= ARRAYSIZE(languages))
        language = 0;
    bytes = sizeof(simplify_punctuation);
    if (RegGetValueW(HKEY_CURRENT_USER, registry_key, L"SimplifyPunctuation", RRF_RT_REG_DWORD,
                    NULL, &simplify_punctuation, &bytes))
        simplify_punctuation = 0;

    app_icon = LoadIconW(instance, MAKEINTRESOURCEW(101));
    WNDCLASSW class_info = {
        .lpfnWndProc = window_proc, .hInstance = instance,
        .lpszClassName = window_class, .hIcon = app_icon
    };
    RegisterClassW(&class_info);
    tray_window = CreateWindowExW(WS_EX_TOOLWINDOW, window_class, L"Diktovka", WS_OVERLAPPED,
                                  0, 0, 0, 0, NULL, NULL, instance, NULL);
    if (!tray_window) {
        CloseHandle(single_instance);
        return 1;
    }
    taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
    tray_icon.cbSize = sizeof(tray_icon);
    tray_icon.hWnd = tray_window;
    tray_icon.uID = 1;
    tray_icon.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    tray_icon.uCallbackMessage = MSG_TRAY;
    set_status(L"F8 ni bosib turib gapiring", IDI_APPLICATION);
    Shell_NotifyIconW(NIM_ADD, &tray_icon);

    shortcut_hook = SetWindowsHookExW(WH_KEYBOARD_LL, shortcut_callback, instance, 0);
    if (!shortcut_hook)
        set_status(L"F8 tugmasi ulanmagan", IDI_WARNING);

#ifdef DIKTOVKA_UPDATES
    updater_ready = start_updater();
#endif
    MSG message;
    BOOL result;
    while ((result = GetMessageW(&message, NULL, 0, 0)) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
#ifdef DIKTOVKA_UPDATES
    if (updater_ready)
        win_sparkle_cleanup();
#endif
    CloseHandle(single_instance);
    return result < 0 ? 1 : 0;
}
