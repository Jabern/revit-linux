#define _WIN32_WINNT 0x0600
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <wchar.h>

/* webview-watch — runs inside the Revit Wine prefix and emits a line for every
 * visible WebView2 backing surface ("Intermediate D3D Window") to a log file
 * that revit-webview-watchd.py consumes and attaches to its host window.
 *
 *   webview-watch.exe once        -> one sweep, print to stdout (diagnostic)
 *   webview-watch.exe [logfile]   -> sweep every 300 ms, append events
 *
 * Build: x86_64-w64-mingw32-gcc -O2 -s -municode -o webview-watch.exe webview-watch.c
 *
 * Emitted line:  attach <surf_whole> <top_whole> <x> <y> <w> <h>
 * (x,y,w,h in virtual-screen pixels; whole ids are X11 window ids)
 */
typedef struct { HWND hwnd; char line[176]; } SEEN;

static SEEN g_seen[1024];
static int g_nseen;
static HANDLE g_out;
static int g_once;
static int g_tick;

static int find_seen(HWND h)
{
    int i;
    for (i = 0; i < g_nseen; i++) if (g_seen[i].hwnd == h) return i;
    return -1;
}

static BOOL CALLBACK sweep(HWND h, LPARAM lp)
{
    WCHAR cls[64];
    RECT r;
    LONG w, ht;
    HWND top;
    ULONG_PTR sw, tw;
    char line[176];
    int i;

    if (!GetClassNameW(h, cls, 64)) return TRUE;
    if (wcscmp(cls, L"Intermediate D3D Window") != 0) return TRUE;
    if (!IsWindowVisible(h)) return TRUE;

    if (!GetWindowRect(h, &r)) return TRUE;
    w = r.right - r.left; ht = r.bottom - r.top;
    if (w <= 1 || ht <= 1) return TRUE;

    top = GetAncestor(h, GA_ROOT);
    if (!top || top == h) return TRUE;

    sw = (ULONG_PTR)GetPropW(h, L"__wine_x11_whole_window");
    tw = (ULONG_PTR)GetPropW(top, L"__wine_x11_whole_window");
    if (!sw || !tw) return TRUE;

    snprintf(line, sizeof line, "attach %llx %llx %ld %ld %ld %ld",
             (unsigned long long)sw, (unsigned long long)tw,
             (long)r.left, (long)r.top, (long)w, (long)ht);

    i = find_seen(h);
    if (i >= 0) {
        if (!strcmp(g_seen[i].line, line)) return TRUE;
        strncpy(g_seen[i].line, line, 175);
        g_seen[i].line[175] = 0;
    } else if (g_nseen < 1024) {
        g_seen[g_nseen].hwnd = h;
        strncpy(g_seen[g_nseen].line, line, 175);
        g_seen[g_nseen].line[175] = 0;
        g_nseen++;
    }

    if (g_once) {
        printf("%s\n", line);
    } else {
        DWORD wr;
        char buf[192];
        int n = snprintf(buf, sizeof buf, "%s\r\n", line);
        WriteFile(g_out, buf, n, &wr, NULL);
        FlushFileBuffers(g_out);
    }
    return TRUE;
}

static void do_sweep(void)
{
    /* re-emit everything about every ~6 s so the daemon can self-heal */
    if (++g_tick >= 20) { g_tick = 0; g_nseen = 0; }
    EnumChildWindows(GetDesktopWindow(), sweep, 0);
}

int wmain(int argc, wchar_t **argv)
{
    WCHAR path[MAX_PATH];
    MSG msg;

    if (argc > 1 && !wcscmp(argv[1], L"once")) {
        g_once = 1;
        EnumChildWindows(GetDesktopWindow(), sweep, 0);
        return 0;
    }

    if (argc > 1) wcsncpy(path, argv[1], MAX_PATH - 1);
    else wcscpy(path, L"webview-events.log");  /* in the current directory */

    g_out = CreateFileW(path, FILE_APPEND_DATA, FILE_SHARE_READ | FILE_SHARE_WRITE,
                        NULL, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
    if (g_out == INVALID_HANDLE_VALUE) { printf("cannot open event log\n"); return 2; }

    do_sweep();
    SetTimer(NULL, 0, 300, NULL);
    while (GetMessageW(&msg, NULL, 0, 0) > 0) {
        if (msg.message == WM_TIMER) do_sweep();
        else { TranslateMessage(&msg); DispatchMessageW(&msg); }
    }
    return 0;
}
