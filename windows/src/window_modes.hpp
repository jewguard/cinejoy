#pragma once

#include <windows.h>

namespace cinejoy::window_modes {

inline DWORD windowedStyle(DWORD fullscreen) {
    return (fullscreen & ~WS_POPUP) | WS_OVERLAPPEDWINDOW | WS_VISIBLE;
}

inline DWORD pipWindowStyle(DWORD before) {
    return (before & ~(WS_MINIMIZEBOX | WS_MAXIMIZEBOX | WS_MAXIMIZE | WS_MINIMIZE)) |
           WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME | WS_VISIBLE;
}

inline SIZE outerSize(int clientWidth, int clientHeight, DWORD style, DWORD exStyle, UINT dpi) {
    using AdjustForDpi = BOOL(WINAPI*)(LPRECT, DWORD, BOOL, DWORD, UINT);
    static auto adjustForDpi = reinterpret_cast<AdjustForDpi>(
        GetProcAddress(GetModuleHandleW(L"user32.dll"), "AdjustWindowRectExForDpi")
    );
    RECT rect{0, 0, clientWidth, clientHeight};
    BOOL ok = adjustForDpi
        ? adjustForDpi(&rect, style, FALSE, exStyle, dpi)
        : AdjustWindowRectEx(&rect, style, FALSE, exStyle);
    if (!ok) {
        return SIZE{clientWidth, clientHeight};
    }
    return SIZE{rect.right - rect.left, rect.bottom - rect.top};
}

inline bool coverMonitor(HWND hwnd, UINT flags = 0) {
    MONITORINFO mi{sizeof(MONITORINFO)};
    if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mi)) {
        return false;
    }
    const RECT& area = mi.rcMonitor;
    return SetWindowPos(hwnd, HWND_TOP, area.left, area.top, area.right - area.left, area.bottom - area.top, SWP_NOOWNERZORDER | flags) != FALSE;
}

inline bool closeLeavesPip(bool pipActive, WPARAM command) {
    return pipActive && (command & 0xFFF0) == SC_CLOSE;
}

}
