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

}
