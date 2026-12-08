#include <windows.h>
#ifndef WM_DPICHANGED
#define WM_DPICHANGED 0x02E0
#endif
#include <wincodec.h>
#include <dwmapi.h>
#include <objbase.h>
#include <shellapi.h>
#include <wrl.h>
#include "WebView2.h"
#include "WebView2EnvironmentOptions.h"

#include "resource.h"
#include "adblock.hpp"
#include "updater.hpp"
#include "web_scripts.hpp"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>
#include <vector>

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace {

constexpr UINT WM_APP_UPDATE_READY = WM_APP + 1;
constexpr UINT WM_APP_APPLY_UPDATE_RESTART = WM_APP + 2;
constexpr UINT WM_APP_MANUAL_CHECK_DONE = WM_APP + 3;
constexpr UINT_PTR kErrorRetryTimerId = 101;
constexpr UINT_PTR kUpdateInitialTimerId = 102;
constexpr UINT_PTR kUpdatePeriodicTimerId = 103;
constexpr UINT_PTR kSplashTimeoutTimerId = 104;
constexpr UINT kSplashTimeoutMs = 3500u;
constexpr uint64_t kCrashWindowMs = 30000ULL;
constexpr int kMaxWebViewCrashRecoveries = 3;
constexpr int kRetryButtonId = 201;
constexpr const wchar_t* kWindowClassName = L"CineJoyMainWindowClass";
constexpr const wchar_t* kPopupClassName = L"CineJoyPopupWindowClass";
constexpr const wchar_t* kErrorOverlayClassName = L"CineJoyErrorOverlayClass";
constexpr const wchar_t* kSplashClassName = L"CineJoySplashClass";
constexpr const wchar_t* kHomeUrl = L"https://cinejoy.pk";

UINT getWindowDpiSafe(HWND hwnd) {
    static auto pGetDpiForWindow = reinterpret_cast<UINT(WINAPI*)(HWND)>(
        GetProcAddress(GetModuleHandleW(L"user32.dll"), "GetDpiForWindow")
    );
    if (pGetDpiForWindow && hwnd) {
        UINT dpi = pGetDpiForWindow(hwnd);
        if (dpi > 0) {
            return dpi;
        }
    }
    return 96u;
}

int getSystemMetricForDpiSafe(int index, UINT dpi) {
    static auto pGetSystemMetricsForDpi = reinterpret_cast<int(WINAPI*)(int, UINT)>(
        GetProcAddress(GetModuleHandleW(L"user32.dll"), "GetSystemMetricsForDpi")
    );
    if (pGetSystemMetricsForDpi) {
        return pGetSystemMetricsForDpi(index, dpi);
    }
    return GetSystemMetrics(index);
}

HICON loadAppIconForSize(HINSTANCE hInst, int cx, int cy) {
    static HMODULE hComCtl = LoadLibraryW(L"comctl32.dll");
    static auto pLoadIconWithScaleDown = hComCtl
        ? reinterpret_cast<HRESULT(WINAPI*)(HINSTANCE, PCWSTR, int, int, HICON*)>(
            GetProcAddress(hComCtl, "LoadIconWithScaleDown")
        )
        : nullptr;
    if (pLoadIconWithScaleDown) {
        HICON hIcon = nullptr;
        if (SUCCEEDED(pLoadIconWithScaleDown(hInst, MAKEINTRESOURCEW(IDI_APP_ICON), cx, cy, &hIcon)) && hIcon) {
            return hIcon;
        }
    }
    return reinterpret_cast<HICON>(LoadImageW(hInst, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, cx, cy, LR_DEFAULTCOLOR));
}

void applyDarkTitlebar(HWND hwnd) {
    BOOL useDark = TRUE;
    constexpr DWORD kDwmwaUseImmersiveDarkMode = 20;
    constexpr DWORD kDwmwaUseImmersiveDarkModeLegacy = 19;
    constexpr DWORD kDwmwaBorderColor = 34;
    constexpr DWORD kDwmwaCaptionColor = 35;
    if (FAILED(DwmSetWindowAttribute(hwnd, kDwmwaUseImmersiveDarkMode, &useDark, sizeof(useDark)))) {
        DwmSetWindowAttribute(hwnd, kDwmwaUseImmersiveDarkModeLegacy, &useDark, sizeof(useDark));
    }
    COLORREF darkCaption = RGB(5, 5, 5);
    COLORREF darkBorder = RGB(38, 38, 42);
    DwmSetWindowAttribute(hwnd, kDwmwaCaptionColor, &darkCaption, sizeof(darkCaption));
    DwmSetWindowAttribute(hwnd, kDwmwaBorderColor, &darkBorder, sizeof(darkBorder));
}

bool decodeSplashLogoPng(HINSTANCE hInst, HBITMAP& outBitmap, int& outWidth, int& outHeight) {
    HRSRC hRes = FindResourceW(hInst, MAKEINTRESOURCEW(IDR_SPLASH_LOGO), RT_RCDATA);
    if (!hRes) return false;
    DWORD resSize = SizeofResource(hInst, hRes);
    HGLOBAL hLoaded = LoadResource(hInst, hRes);
    if (!hLoaded || resSize == 0) return false;
    const void* resBytes = LockResource(hLoaded);
    if (!resBytes) return false;

    ComPtr<IWICImagingFactory> factory;
    if (FAILED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) || !factory) {
        return false;
    }
    ComPtr<IWICStream> stream;
    if (FAILED(factory->CreateStream(&stream)) || !stream) {
        return false;
    }
    if (FAILED(stream->InitializeFromMemory(static_cast<BYTE*>(const_cast<void*>(resBytes)), resSize))) {
        return false;
    }
    ComPtr<IWICBitmapDecoder> decoder;
    if (FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnLoad, &decoder)) || !decoder) {
        return false;
    }
    ComPtr<IWICBitmapFrameDecode> frame;
    if (FAILED(decoder->GetFrame(0, &frame)) || !frame) {
        return false;
    }
    ComPtr<IWICBitmapSource> pbgraSource;
    if (FAILED(WICConvertBitmapSource(GUID_WICPixelFormat32bppPBGRA, frame.Get(), &pbgraSource)) || !pbgraSource) {
        return false;
    }
    UINT w = 0;
    UINT h = 0;
    if (FAILED(pbgraSource->GetSize(&w, &h)) || w == 0 || h == 0 || w > 2048 || h > 2048) {
        return false;
    }

    BITMAPINFO bmi{};
    bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bmi.bmiHeader.biWidth = static_cast<LONG>(w);
    bmi.bmiHeader.biHeight = -static_cast<LONG>(h);
    bmi.bmiHeader.biPlanes = 1;
    bmi.bmiHeader.biBitCount = 32;
    bmi.bmiHeader.biCompression = BI_RGB;

    void* dibBits = nullptr;
    HDC screenDc = GetDC(nullptr);
    HBITMAP hBmp = CreateDIBSection(screenDc, &bmi, DIB_RGB_COLORS, &dibBits, nullptr, 0);
    ReleaseDC(nullptr, screenDc);
    if (!hBmp || !dibBits) {
        if (hBmp) DeleteObject(hBmp);
        return false;
    }
    UINT stride = w * 4u;
    UINT bufSize = stride * h;
    if (FAILED(pbgraSource->CopyPixels(nullptr, stride, bufSize, static_cast<BYTE*>(dibBits)))) {
        DeleteObject(hBmp);
        return false;
    }

    outBitmap = hBmp;
    outWidth = static_cast<int>(w);
    outHeight = static_cast<int>(h);
    return true;
}

struct PopupWindowState {
    HWND hwnd = nullptr;
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> webview;
    EventRegistrationToken navStartingToken{};
    EventRegistrationToken frameNavStartingToken{};
    EventRegistrationToken permissionRequestedToken{};
    EventRegistrationToken newWindowToken{};
    EventRegistrationToken windowCloseToken{};
    EventRegistrationToken processFailedToken{};
};

struct AppState {
    HWND hwnd = nullptr;
    HWND splashHwnd = nullptr;
    HWND errorOverlayHwnd = nullptr;
    HWND errorTitleHwnd = nullptr;
    HWND errorMessageHwnd = nullptr;
    HWND errorStatusHwnd = nullptr;
    HWND errorRetryBtnHwnd = nullptr;
    HBRUSH darkBrush = nullptr;
    HBRUSH accentBrush = nullptr;
    HFONT titleFont = nullptr;
    HFONT bodyFont = nullptr;
    HICON classBigIcon = nullptr;
    HICON classSmallIcon = nullptr;
    HICON hBigIcon = nullptr;
    HICON hSmallIcon = nullptr;
    HBITMAP splashBitmap = nullptr;
    int splashImgW = 0;
    int splashImgH = 0;
    bool splashDismissed = false;
    bool isBorderlessFullscreen = false;
    bool isWindowMinimized = false;
    bool isWebViewSuspended = false;
    bool needsWebViewRecreation = false;
    WINDOWPLACEMENT savedPlacement{sizeof(WINDOWPLACEMENT)};
    ComPtr<ICoreWebView2Environment> env;
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> webview;
    EventRegistrationToken navStartingToken{};
    EventRegistrationToken frameNavStartingToken{};
    EventRegistrationToken permissionRequestedToken{};
    EventRegistrationToken fullScreenToken{};
    EventRegistrationToken newWindowToken{};
    EventRegistrationToken navCompletedToken{};
    EventRegistrationToken webMessageToken{};
    EventRegistrationToken processFailedToken{};
    EventRegistrationToken accelKeyToken{};
    std::mutex updateMutex;
    std::optional<cinejoy::win_updater::StagedUpdate> stagedUpdate;
    std::string dismissedBannerVersion;
    std::string persistedDismissedDownloadVersion;
    bool deferredApplyArmed = false;
    bool launchedUpdater = false;
    bool autoUpdateEnabled = true;
    bool isRestartingForUpdate = false;
    bool updateWorkerRunning = false;
    bool manualCheckPending = false;
    uint64_t lastManualUpdateCheckMs = 0;
    std::vector<HWND> openPopups;
    cinejoy::win_updater::UpdateCancelContext updateCancel;
    std::thread updateThread;
    int failedNavAttempts = 0;
    int crashRecoveryCount = 0;
    uint64_t crashWindowStartMs = 0;
    uint64_t webViewGeneration = 0;
    std::wstring lastFailedUrl = kHomeUrl;
};

std::shared_ptr<AppState> gState;

void initWebView2(HWND hwnd);
void teardownMainWebView();
void triggerBackgroundUpdateCheck(HWND hwnd);
void triggerManualUpdateCheck(HWND hwnd);

void updateUiFontsForDpi(HWND hwnd) {
    if (!gState) return;
    UINT dpi = getWindowDpiSafe(hwnd);
    auto scalePx = [dpi](int pt) {
        return -MulDiv(pt, static_cast<int>(dpi), 72);
    };
    HFONT newTitle = CreateFontW(scalePx(18), 0, 0, 0, FW_BOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    HFONT newBody = CreateFontW(scalePx(11), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY,
        DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    if (newTitle) {
        if (gState->titleFont) DeleteObject(gState->titleFont);
        gState->titleFont = newTitle;
        if (gState->errorTitleHwnd) SendMessageW(gState->errorTitleHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newTitle), TRUE);
    }
    if (newBody) {
        if (gState->bodyFont) DeleteObject(gState->bodyFont);
        gState->bodyFont = newBody;
        if (gState->errorMessageHwnd) SendMessageW(gState->errorMessageHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newBody), TRUE);
        if (gState->errorStatusHwnd) SendMessageW(gState->errorStatusHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newBody), TRUE);
        if (gState->errorRetryBtnHwnd) SendMessageW(gState->errorRetryBtnHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newBody), TRUE);
    }
}

void updateWindowIconsForDpi(HWND hwnd, UINT dpi) {
    if (!gState || !hwnd) return;
    HINSTANCE hInst = GetModuleHandleW(nullptr);
    int bigCx = getSystemMetricForDpiSafe(SM_CXICON, dpi);
    int bigCy = getSystemMetricForDpiSafe(SM_CYICON, dpi);
    int smCx = getSystemMetricForDpiSafe(SM_CXSMICON, dpi);
    int smCy = getSystemMetricForDpiSafe(SM_CYSMICON, dpi);
    HICON newBig = loadAppIconForSize(hInst, bigCx, bigCy);
    HICON newSmall = loadAppIconForSize(hInst, smCx, smCy);
    if (newBig) {
        SendMessageW(hwnd, WM_SETICON, ICON_BIG, reinterpret_cast<LPARAM>(newBig));
        if (gState->hBigIcon) DestroyIcon(gState->hBigIcon);
        gState->hBigIcon = newBig;
    }
    if (newSmall) {
        SendMessageW(hwnd, WM_SETICON, ICON_SMALL, reinterpret_cast<LPARAM>(newSmall));
        if (gState->hSmallIcon) DestroyIcon(gState->hSmallIcon);
        gState->hSmallIcon = newSmall;
    }
}

void layoutErrorOverlay(HWND hwnd) {
    if (!gState || !gState->errorOverlayHwnd) {
        return;
    }
    RECT rc{};
    GetClientRect(hwnd, &rc);
    int w = rc.right - rc.left;
    int h = rc.bottom - rc.top;
    UINT dpi = getWindowDpiSafe(hwnd);
    auto dip = [dpi](int v) {
        return MulDiv(v, static_cast<int>(dpi), 96);
    };
    int marginX = dip(40);
    int contentW = std::max(dip(200), w - (marginX * 2));
    SetWindowPos(gState->errorOverlayHwnd, HWND_TOP, 0, 0, w, h, SWP_NOACTIVATE);
    int cy = h / 2;
    if (gState->errorTitleHwnd) {
        SetWindowPos(gState->errorTitleHwnd, nullptr, marginX, cy - dip(86), contentW, dip(34), SWP_NOZORDER);
    }
    if (gState->errorMessageHwnd) {
        SetWindowPos(gState->errorMessageHwnd, nullptr, marginX, cy - dip(46), contentW, dip(40), SWP_NOZORDER);
    }
    if (gState->errorStatusHwnd) {
        SetWindowPos(gState->errorStatusHwnd, nullptr, marginX, cy - dip(2), contentW, dip(26), SWP_NOZORDER);
    }
    if (gState->errorRetryBtnHwnd) {
        int btnW = dip(140);
        int btnH = dip(40);
        SetWindowPos(gState->errorRetryBtnHwnd, nullptr, (w - btnW) / 2, cy + dip(32), btnW, btnH, SWP_NOZORDER);
    }
}

void resizeWebView() {
    if (!gState || !gState->hwnd) return;
    RECT bounds{};
    GetClientRect(gState->hwnd, &bounds);
    if (gState->splashHwnd) {
        SetWindowPos(
            gState->splashHwnd,
            HWND_TOP,
            0,
            0,
            bounds.right - bounds.left,
            bounds.bottom - bounds.top,
            SWP_NOACTIVATE
        );
        InvalidateRect(gState->splashHwnd, nullptr, TRUE);
    }
    if (gState->controller) {
        gState->controller->put_Bounds(bounds);
    }
    layoutErrorOverlay(gState->hwnd);
}

void dismissSplash() {
    if (!gState || gState->splashDismissed) return;
    gState->splashDismissed = true;
    if (gState->hwnd) {
        KillTimer(gState->hwnd, kSplashTimeoutTimerId);
    }
    if (gState->splashHwnd) {
        DestroyWindow(gState->splashHwnd);
        gState->splashHwnd = nullptr;
    }
    if (gState->splashBitmap) {
        DeleteObject(gState->splashBitmap);
        gState->splashBitmap = nullptr;
    }
    bool errorVisible = gState->errorOverlayHwnd && IsWindowVisible(gState->errorOverlayHwnd);
    if (gState->controller && !errorVisible && !gState->isWindowMinimized) {
        gState->controller->put_IsVisible(TRUE);
    }
    resizeWebView();
}

void hideErrorOverlay() {
    if (!gState || !gState->hwnd) return;
    KillTimer(gState->hwnd, kErrorRetryTimerId);
    gState->failedNavAttempts = 0;
    if (gState->errorOverlayHwnd) {
        ShowWindow(gState->errorOverlayHwnd, SW_HIDE);
    }
    if (gState->controller && gState->splashDismissed && !gState->isWindowMinimized) {
        gState->controller->put_IsVisible(TRUE);
    }
}

void showErrorOverlay(const std::wstring& failedUrl, const std::wstring& message = L"", bool allowAutoRetry = true) {
    if (!gState || !gState->hwnd) return;
    dismissSplash();
    std::string failedUtf8 = cinejoy::win_updater::wideToUtf8(failedUrl);
    gState->lastFailedUrl = cinejoy::adblock::isCineJoyHttpsUrl(failedUtf8) ? failedUrl : kHomeUrl;

    if (!gState->errorOverlayHwnd) {
        RECT rc{};
        GetClientRect(gState->hwnd, &rc);
        gState->errorOverlayHwnd = CreateWindowExW(
            0,
            kErrorOverlayClassName,
            L"",
            WS_CHILD | WS_CLIPSIBLINGS,
            0,
            0,
            rc.right - rc.left,
            rc.bottom - rc.top,
            gState->hwnd,
            nullptr,
            GetModuleHandleW(nullptr),
            nullptr
        );
        gState->errorTitleHwnd = CreateWindowExW(
            0,
            L"STATIC",
            L"CineJoy Connection Issue",
            WS_CHILD | WS_VISIBLE | SS_CENTER,
            0,
            0,
            300,
            34,
            gState->errorOverlayHwnd,
            nullptr,
            GetModuleHandleW(nullptr),
            nullptr
        );
        gState->errorMessageHwnd = CreateWindowExW(
            0,
            L"STATIC",
            L"Network unavailable",
            WS_CHILD | WS_VISIBLE | SS_CENTER,
            0,
            0,
            300,
            40,
            gState->errorOverlayHwnd,
            nullptr,
            GetModuleHandleW(nullptr),
            nullptr
        );
        gState->errorStatusHwnd = CreateWindowExW(
            0,
            L"STATIC",
            L"Retrying automatically...",
            WS_CHILD | WS_VISIBLE | SS_CENTER,
            0,
            0,
            300,
            26,
            gState->errorOverlayHwnd,
            nullptr,
            GetModuleHandleW(nullptr),
            nullptr
        );
        gState->errorRetryBtnHwnd = CreateWindowExW(
            0,
            L"BUTTON",
            L"Retry Now",
            WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
            0,
            0,
            140,
            40,
            gState->errorOverlayHwnd,
            reinterpret_cast<HMENU>(static_cast<INT_PTR>(kRetryButtonId)),
            GetModuleHandleW(nullptr),
            nullptr
        );
        updateUiFontsForDpi(gState->hwnd);
    }

    if (gState->errorMessageHwnd) {
        std::wstring conciseMsg = message.empty() ? L"Network unavailable" : message;
        if (conciseMsg.size() > 160) {
            conciseMsg.resize(157);
            conciseMsg += L"...";
        }
        SetWindowTextW(gState->errorMessageHwnd, conciseMsg.c_str());
    }

    KillTimer(gState->hwnd, kErrorRetryTimerId);
    if (allowAutoRetry && !gState->needsWebViewRecreation) {
        int shift = std::min(gState->failedNavAttempts, 2);
        int delaySec = std::min(3 * (1 << shift), 12);
        gState->failedNavAttempts++;
        std::wstring statusText = L"Retrying in " + std::to_wstring(delaySec) + L"s...";
        SetWindowTextW(gState->errorStatusHwnd, statusText.c_str());

        if (gState->controller) {
            gState->controller->put_IsVisible(FALSE);
        }
        layoutErrorOverlay(gState->hwnd);
        ShowWindow(gState->errorOverlayHwnd, SW_SHOW);
        SetTimer(gState->hwnd, kErrorRetryTimerId, static_cast<UINT>(delaySec * 1000), nullptr);
    } else {
        SetWindowTextW(gState->errorStatusHwnd, L"Press Retry Now to reload");
        if (gState->controller) {
            gState->controller->put_IsVisible(FALSE);
        }
        layoutErrorOverlay(gState->hwnd);
        ShowWindow(gState->errorOverlayHwnd, SW_SHOW);
    }
}

void setBorderlessFullscreen(HWND hwnd, bool enable) {
    if (!gState || gState->isBorderlessFullscreen == enable || IsIconic(hwnd)) return;
    DWORD style = static_cast<DWORD>(GetWindowLongW(hwnd, GWL_STYLE));
    if (enable) {
        MONITORINFO mi{sizeof(MONITORINFO)};
        if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mi)) {
            return;
        }
        GetWindowPlacement(hwnd, &gState->savedPlacement);
        SetWindowLongW(hwnd, GWL_STYLE, (style & ~WS_OVERLAPPEDWINDOW) | WS_POPUP | WS_VISIBLE);
        SetWindowPos(
            hwnd,
            HWND_TOP,
            mi.rcMonitor.left,
            mi.rcMonitor.top,
            mi.rcMonitor.right - mi.rcMonitor.left,
            mi.rcMonitor.bottom - mi.rcMonitor.top,
            SWP_NOOWNERZORDER | SWP_FRAMECHANGED
        );
        gState->isBorderlessFullscreen = true;
    } else {
        SetWindowLongW(hwnd, GWL_STYLE, (style & ~WS_POPUP) | WS_OVERLAPPEDWINDOW | WS_VISIBLE);
        SetWindowPlacement(hwnd, &gState->savedPlacement);
        SetWindowPos(
            hwnd,
            nullptr,
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED
        );
        gState->isBorderlessFullscreen = false;
        if (gState->webview) {
            BOOL containsFs = FALSE;
            if (SUCCEEDED(gState->webview->get_ContainsFullScreenElement(&containsFs)) && containsFs) {
                gState->webview->ExecuteScript(
                    L"if (document.fullscreenElement && typeof document.exitFullscreen === 'function') { try { document.exitFullscreen(); } catch (e) {} }",
                    nullptr
                );
            }
        }
    }
    resizeWebView();
}

void updateWindowTitle() {
    if (!gState || !gState->hwnd || !IsWindow(gState->hwnd)) {
        return;
    }
    bool restarting = false;
    bool autoEnabled = true;
    std::string readyVer;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        restarting = gState->isRestartingForUpdate;
        autoEnabled = gState->autoUpdateEnabled;
        if (!restarting && autoEnabled && gState->stagedUpdate.has_value()) {
            const std::string& effectiveDismissed = gState->stagedUpdate->canApplyInPlace
                ? gState->dismissedBannerVersion
                : (gState->dismissedBannerVersion == gState->stagedUpdate->version
                    ? gState->dismissedBannerVersion
                    : gState->persistedDismissedDownloadVersion);
            if (cinejoy::updater::shouldShowUpdateBanner(
                    gState->stagedUpdate->version,
                    effectiveDismissed)) {
                readyVer = gState->stagedUpdate->version;
            }
        }
    }
    if (restarting) {
        SetWindowTextW(gState->hwnd, L"CineJoy - Updating...");
    } else if (!readyVer.empty()) {
        std::wstring title = L"CineJoy - Update v" + cinejoy::win_updater::utf8ToWide(readyVer) + L" Ready";
        SetWindowTextW(gState->hwnd, title.c_str());
    } else {
        SetWindowTextW(gState->hwnd, L"CineJoy");
    }
}

void closeAllOpenPopups() {
    if (!gState) return;
    std::vector<HWND> popups = std::move(gState->openPopups);
    gState->openPopups.clear();
    for (HWND popupHwnd : popups) {
        if (popupHwnd && IsWindow(popupHwnd)) {
            DestroyWindow(popupHwnd);
        }
    }
}

void syncNativeAutoUpdateStateToWeb() {
    if (!gState || !gState->webview || gState->updateCancel.shuttingDown.load()) {
        return;
    }
    bool autoEnabled = true;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        autoEnabled = gState->autoUpdateEnabled;
    }
    if (autoEnabled) {
        return;
    }
    LPWSTR rawSrc = nullptr;
    if (FAILED(gState->webview->get_Source(&rawSrc)) || rawSrc == nullptr) {
        return;
    }
    std::string srcUtf8 = cinejoy::win_updater::wideToUtf8(rawSrc);
    CoTaskMemFree(rawSrc);
    if (!cinejoy::adblock::isCineJoyHttpsUrl(srcUtf8)) {
        return;
    }
    gState->webview->ExecuteScript(
        L"if (window.__cinejoySyncNativeAutoUpdate) { window.__cinejoySyncNativeAutoUpdate(false); }",
        nullptr
    );
}

bool isCurrentWebViewCineJoyOrigin() {
    if (!gState || !gState->webview || gState->updateCancel.shuttingDown.load()) {
        return false;
    }
    LPWSTR rawSrc = nullptr;
    if (FAILED(gState->webview->get_Source(&rawSrc)) || rawSrc == nullptr) {
        return false;
    }
    std::string srcUtf8 = cinejoy::win_updater::wideToUtf8(rawSrc);
    CoTaskMemFree(rawSrc);
    return cinejoy::adblock::isCineJoyHttpsUrl(srcUtf8);
}

void pushManualUpdateCheckResult(const std::string& resultJson) {
    if (resultJson.empty() || !isCurrentWebViewCineJoyOrigin()) {
        return;
    }
    std::wstring script = L"if (window.__cinejoyUpdateCheckResult) { window.__cinejoyUpdateCheckResult(";
    script += cinejoy::win_updater::utf8ToWide(resultJson);
    script += L"); }";
    gState->webview->ExecuteScript(script.c_str(), nullptr);
}

void pushUpdateBannerIfReady() {
    if (!gState || !gState->webview || gState->updateCancel.shuttingDown.load()) {
        return;
    }
    updateWindowTitle();
    LPWSTR rawSrc = nullptr;
    if (FAILED(gState->webview->get_Source(&rawSrc)) || rawSrc == nullptr) {
        return;
    }
    std::string srcUtf8 = cinejoy::win_updater::wideToUtf8(rawSrc);
    CoTaskMemFree(rawSrc);
    if (!cinejoy::adblock::isCineJoyHttpsUrl(srcUtf8)) {
        return;
    }

    std::string bannerJson;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (!gState->autoUpdateEnabled || gState->isRestartingForUpdate || !gState->stagedUpdate.has_value()) {
            return;
        }
        const std::string& effectiveDismissed = gState->stagedUpdate->canApplyInPlace
            ? gState->dismissedBannerVersion
            : (gState->dismissedBannerVersion == gState->stagedUpdate->version
                ? gState->dismissedBannerVersion
                : gState->persistedDismissedDownloadVersion);
        if (!cinejoy::updater::shouldShowUpdateBanner(
                gState->stagedUpdate->version,
                effectiveDismissed)) {
            return;
        }
        bannerJson = gState->stagedUpdate->bannerJson;
    }
    std::wstring script = L"if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(" +
        cinejoy::win_updater::utf8ToWide(bannerJson) + L"); }";
    gState->webview->ExecuteScript(script.c_str(), nullptr);
}

void handleWebMessage(const std::string& senderUrlUtf8, const std::string& rawJson) {
    if (!gState || !gState->webview || gState->updateCancel.shuttingDown.load()) {
        return;
    }
    if (rawJson.size() > 8192u) {
        return;
    }
    if (!cinejoy::adblock::isCineJoyHttpsUrl(senderUrlUtf8)) {
        return;
    }

    auto parsedOpt = cinejoy::updater::parseJson(rawJson);
    if (!parsedOpt || !parsedOpt->isObject()) {
        return;
    }
    const auto* typeField = parsedOpt->getField("type");
    auto msgType = typeField ? typeField->asString() : std::nullopt;
    if (!msgType) {
        return;
    }
    if (*msgType == "contentReady") {
        dismissSplash();
        syncNativeAutoUpdateStateToWeb();
        pushUpdateBannerIfReady();
    } else if (*msgType == "routeChanged") {
        pushUpdateBannerIfReady();
    } else if (*msgType == "checkForUpdatesNow") {
        triggerManualUpdateCheck(gState->hwnd);
    } else if (*msgType == "applyUpdateNow") {
        bool postRestart = false;
        bool isDownloadMode = false;
        std::wstring releaseUrl;
        {
            std::lock_guard<std::mutex> lock(gState->updateMutex);
            if (!gState->isRestartingForUpdate && gState->stagedUpdate.has_value()) {
                releaseUrl = gState->stagedUpdate->releaseUrl;
                if (gState->stagedUpdate->canApplyInPlace) {
                    if (!gState->launchedUpdater &&
                        !gState->stagedUpdate->stagedExePath.empty() &&
                        !gState->stagedUpdate->expectedSha256.empty()) {
                        gState->isRestartingForUpdate = true;
                        postRestart = true;
                    }
                } else {
                    isDownloadMode = true;
                }
            }
        }
        if (postRestart && gState->hwnd && IsWindow(gState->hwnd)) {
            updateWindowTitle();
            PostMessageW(gState->hwnd, WM_APP_APPLY_UPDATE_RESTART, 0, 0);
        } else if (isDownloadMode && !releaseUrl.empty() &&
                   cinejoy::updater::isAllowedReleasePageUrl(cinejoy::win_updater::wideToUtf8(releaseUrl))) {
            ShellExecuteW(gState->hwnd, L"open", releaseUrl.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
        }
    } else if (*msgType == "dismissUpdateBanner") {
        std::string dismissedDownloadVer;
        {
            std::lock_guard<std::mutex> lock(gState->updateMutex);
            if (gState->stagedUpdate.has_value()) {
                gState->dismissedBannerVersion = gState->stagedUpdate->version;
                if (gState->stagedUpdate->canApplyInPlace) {
                    gState->deferredApplyArmed = gState->autoUpdateEnabled;
                } else {
                    gState->persistedDismissedDownloadVersion = gState->stagedUpdate->version;
                    dismissedDownloadVer = gState->stagedUpdate->version;
                }
            }
        }
        if (!dismissedDownloadVer.empty()) {
            cinejoy::win_updater::writeDismissedDownloadVersion(
                cinejoy::win_updater::getUpdatesRootDir(),
                dismissedDownloadVer
            );
        }
        updateWindowTitle();
    } else if (*msgType == "setAutoUpdateEnabled") {
        const auto* enabledField = parsedOpt->getField("enabled");
        auto enabledVal = enabledField ? enabledField->asBool() : std::nullopt;
        if (enabledVal.has_value()) {
            bool enabled = *enabledVal;
            {
                std::lock_guard<std::mutex> lock(gState->updateMutex);
                gState->autoUpdateEnabled = enabled;
                if (!enabled) {
                    gState->deferredApplyArmed = false;
                }
            }
            cinejoy::win_updater::writeAutoUpdateEnabled(
                cinejoy::win_updater::getUpdatesRootDir(),
                enabled
            );
            updateWindowTitle();
            if (enabled) {
                bool hasStaged = false;
                {
                    std::lock_guard<std::mutex> lock(gState->updateMutex);
                    hasStaged = gState->stagedUpdate.has_value();
                }
                if (hasStaged) {
                    pushUpdateBannerIfReady();
                } else if (gState->hwnd && IsWindow(gState->hwnd)) {
                    triggerBackgroundUpdateCheck(gState->hwnd);
                }
            }
        }
    } else if (*msgType == "toggleFullscreen") {
        setBorderlessFullscreen(gState->hwnd, !gState->isBorderlessFullscreen);
    }
}

void triggerDeferredUpdateIfArmed() {
    if (!gState) return;
    std::wstring stagedPath;
    std::string expectedSha256;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (gState->autoUpdateEnabled && gState->deferredApplyArmed && gState->stagedUpdate.has_value() &&
            gState->stagedUpdate->canApplyInPlace && !gState->launchedUpdater &&
            !gState->stagedUpdate->expectedSha256.empty()) {
            stagedPath = gState->stagedUpdate->stagedExePath;
            expectedSha256 = gState->stagedUpdate->expectedSha256;
            gState->launchedUpdater = true;
        }
    }
    if (!stagedPath.empty() && !expectedSha256.empty()) {
        cinejoy::win_updater::launchStagedUpdater(stagedPath, expectedSha256, false);
    }
}

void stopUpdateThreadSafely() {
    if (!gState) return;
    gState->updateCancel.cancelAndShutdown();
    if (gState->updateThread.joinable()) {
        gState->updateThread.join();
    }
    gState->updateCancel.closeSessionAfterJoin();
}

void teardownMainWebView() {
    if (!gState) return;
    gState->webViewGeneration++;
    gState->isWebViewSuspended = false;
    if (gState->webview) {
        gState->webview->remove_NavigationStarting(gState->navStartingToken);
        gState->webview->remove_FrameNavigationStarting(gState->frameNavStartingToken);
        gState->webview->remove_PermissionRequested(gState->permissionRequestedToken);
        gState->webview->remove_ContainsFullScreenElementChanged(gState->fullScreenToken);
        gState->webview->remove_NewWindowRequested(gState->newWindowToken);
        gState->webview->remove_NavigationCompleted(gState->navCompletedToken);
        gState->webview->remove_WebMessageReceived(gState->webMessageToken);
        gState->webview->remove_ProcessFailed(gState->processFailedToken);
        gState->webview.Reset();
    }
    if (gState->controller) {
        gState->controller->remove_AcceleratorKeyPressed(gState->accelKeyToken);
        gState->controller->Close();
        gState->controller.Reset();
    }
    gState->env.Reset();
}

LRESULT CALLBACK splashWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_ERASEBKGND:
            return 1;
        case WM_PAINT: {
            PAINTSTRUCT ps{};
            HDC hdc = BeginPaint(hwnd, &ps);
            RECT rc{};
            GetClientRect(hwnd, &rc);
            HBRUSH bg = (gState && gState->darkBrush) ? gState->darkBrush : reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
            FillRect(hdc, &rc, bg);

            int w = rc.right - rc.left;
            int h = rc.bottom - rc.top;
            UINT dpi = getWindowDpiSafe(hwnd);
            double scale = static_cast<double>(dpi) / 96.0;
            int targetLogoH = std::max(64, static_cast<int>(std::lround(136.0 * scale)));
            int barW = std::max(48, static_cast<int>(std::lround(96.0 * scale)));
            int barH = std::max(2, static_cast<int>(std::lround(3.0 * scale)));
            int gap = std::max(10, static_cast<int>(std::lround(18.0 * scale)));

            int logoTop = (h - targetLogoH - gap - barH) / 2;
            if (gState && gState->splashBitmap && gState->splashImgW > 0 && gState->splashImgH > 0) {
                int targetLogoW = std::max(1, static_cast<int>(std::lround(static_cast<double>(targetLogoH) * gState->splashImgW / gState->splashImgH)));
                int logoLeft = (w - targetLogoW) / 2;
                HDC memDc = CreateCompatibleDC(hdc);
                if (memDc) {
                    HGDIOBJ prevObj = SelectObject(memDc, gState->splashBitmap);
                    BLENDFUNCTION bf{};
                    bf.BlendOp = AC_SRC_OVER;
                    bf.SourceConstantAlpha = 255;
                    bf.AlphaFormat = AC_SRC_ALPHA;
                    AlphaBlend(hdc, logoLeft, logoTop, targetLogoW, targetLogoH, memDc, 0, 0, gState->splashImgW, gState->splashImgH, bf);
                    SelectObject(memDc, prevObj);
                    DeleteDC(memDc);
                }
            }
            if (gState && gState->accentBrush) {
                RECT barRc{
                    (w - barW) / 2,
                    logoTop + targetLogoH + gap,
                    (w + barW) / 2,
                    logoTop + targetLogoH + gap + barH
                };
                FillRect(hdc, &barRc, gState->accentBrush);
            }
            EndPaint(hwnd, &ps);
            return 0;
        }
        default:
            break;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

LRESULT CALLBACK popupWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    auto* popup = reinterpret_cast<PopupWindowState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    switch (msg) {
        case WM_SIZE:
            if (popup && popup->controller) {
                RECT rc{};
                GetClientRect(hwnd, &rc);
                popup->controller->put_Bounds(rc);
            }
            return 0;
        case WM_MOVE:
        case WM_MOVING:
            if (popup && popup->controller) {
                popup->controller->NotifyParentWindowPositionChanged();
            }
            return 0;
        case WM_NCDESTROY:
            if (gState) {
                for (auto it = gState->openPopups.begin(); it != gState->openPopups.end(); ++it) {
                    if (*it == hwnd) {
                        gState->openPopups.erase(it);
                        break;
                    }
                }
            }
            if (popup) {
                if (popup->webview) {
                    popup->webview->remove_NavigationStarting(popup->navStartingToken);
                    popup->webview->remove_FrameNavigationStarting(popup->frameNavStartingToken);
                    popup->webview->remove_PermissionRequested(popup->permissionRequestedToken);
                    popup->webview->remove_NewWindowRequested(popup->newWindowToken);
                    popup->webview->remove_WindowCloseRequested(popup->windowCloseToken);
                    popup->webview->remove_ProcessFailed(popup->processFailedToken);
                }
                if (popup->controller) {
                    popup->controller->Close();
                }
                popup->webview.Reset();
                popup->controller.Reset();
                SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
                delete popup;
            }
            return 0;
        default:
            break;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

void attachAdblockAndNavPolicies(
    ICoreWebView2* wv,
    bool isPopup,
    EventRegistrationToken& outNavToken,
    EventRegistrationToken& outFrameNavToken,
    EventRegistrationToken& outPermissionToken,
    EventRegistrationToken* outNewWindowToken = nullptr
) {
    ComPtr<ICoreWebView2Settings> settings;
    if (SUCCEEDED(wv->get_Settings(&settings)) && settings) {
        settings->put_IsScriptEnabled(TRUE);
        settings->put_IsWebMessageEnabled(isPopup ? FALSE : TRUE);
        settings->put_AreDefaultScriptDialogsEnabled(TRUE);
        settings->put_IsStatusBarEnabled(FALSE);
        settings->put_IsZoomControlEnabled(FALSE);
        settings->put_AreDevToolsEnabled(FALSE);

        ComPtr<ICoreWebView2Settings4> settings4;
        if (SUCCEEDED(settings->QueryInterface(IID_PPV_ARGS(&settings4))) && settings4) {
            settings4->put_AreBrowserAcceleratorKeysEnabled(TRUE);
            settings4->put_IsGeneralAutofillEnabled(FALSE);
            settings4->put_IsPasswordAutosaveEnabled(FALSE);
        }
        ComPtr<ICoreWebView2Settings5> settings5;
        if (SUCCEEDED(settings->QueryInterface(IID_PPV_ARGS(&settings5))) && settings5) {
            settings5->put_IsPinchZoomEnabled(FALSE);
        }
        ComPtr<ICoreWebView2Settings6> settings6;
        if (SUCCEEDED(settings->QueryInterface(IID_PPV_ARGS(&settings6))) && settings6) {
            settings6->put_IsSwipeNavigationEnabled(FALSE);
        }
    }

    wv->add_NavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
                LPWSTR rawUri = nullptr;
                if (FAILED(args->get_Uri(&rawUri)) || rawUri == nullptr) {
                    args->put_Cancel(TRUE);
                    return S_OK;
                }
                std::string uriUtf8 = cinejoy::win_updater::wideToUtf8(rawUri);
                CoTaskMemFree(rawUri);
                if (!cinejoy::adblock::isAllowedNavigationUrl(uriUtf8, true)) {
                    args->put_Cancel(TRUE);
                }
                return S_OK;
            }
        ).Get(),
        &outNavToken
    );

    wv->add_FrameNavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
                LPWSTR rawUri = nullptr;
                if (FAILED(args->get_Uri(&rawUri)) || rawUri == nullptr) {
                    args->put_Cancel(TRUE);
                    return S_OK;
                }
                std::string uriUtf8 = cinejoy::win_updater::wideToUtf8(rawUri);
                CoTaskMemFree(rawUri);
                if (!cinejoy::adblock::isAllowedNavigationUrl(uriUtf8, false)) {
                    args->put_Cancel(TRUE);
                }
                return S_OK;
            }
        ).Get(),
        &outFrameNavToken
    );

    wv->add_PermissionRequested(
        Callback<ICoreWebView2PermissionRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2PermissionRequestedEventArgs* args) -> HRESULT {
                COREWEBVIEW2_PERMISSION_KIND kind = COREWEBVIEW2_PERMISSION_KIND_UNKNOWN_PERMISSION;
                if (args) {
                    if (SUCCEEDED(args->get_PermissionKind(&kind))) {
                        switch (kind) {
                            case COREWEBVIEW2_PERMISSION_KIND_AUTOPLAY:
                                args->put_State(COREWEBVIEW2_PERMISSION_STATE_ALLOW);
                                break;
                            case COREWEBVIEW2_PERMISSION_KIND_MICROPHONE:
                            case COREWEBVIEW2_PERMISSION_KIND_CAMERA:
                            case COREWEBVIEW2_PERMISSION_KIND_GEOLOCATION:
                            case COREWEBVIEW2_PERMISSION_KIND_NOTIFICATIONS:
                            case COREWEBVIEW2_PERMISSION_KIND_CLIPBOARD_READ:
                            default:
                                args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
                                break;
                        }
                    } else {
                        args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
                    }
                }
                return S_OK;
            }
        ).Get(),
        &outPermissionToken
    );

    if (isPopup && outNewWindowToken != nullptr) {
        wv->add_NewWindowRequested(
            Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
                    args->put_Handled(TRUE);
                    return S_OK;
                }
            ).Get(),
            outNewWindowToken
        );
    }
}

void createScopedPopupWindow(ICoreWebView2NewWindowRequestedEventArgs* args) {
    if (!gState || !gState->env || gState->updateCancel.shuttingDown.load()) {
        args->put_Handled(TRUE);
        return;
    }
    LPWSTR rawUri = nullptr;
    if (SUCCEEDED(args->get_Uri(&rawUri)) && rawUri != nullptr) {
        std::string uriUtf8 = cinejoy::win_updater::wideToUtf8(rawUri);
        CoTaskMemFree(rawUri);
        if (!uriUtf8.empty() && !cinejoy::adblock::isAllowedNavigationUrl(uriUtf8, true)) {
            args->put_Handled(TRUE);
            return;
        }
    }

    ComPtr<ICoreWebView2Deferral> deferral;
    if (FAILED(args->GetDeferral(&deferral)) || !deferral) {
        args->put_Handled(TRUE);
        return;
    }

    HWND popupHwnd = CreateWindowExW(
        0,
        kPopupClassName,
        L"CineJoy",
        WS_OVERLAPPEDWINDOW | WS_VISIBLE,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        540,
        660,
        gState->hwnd,
        nullptr,
        GetModuleHandleW(nullptr),
        nullptr
    );
    if (!popupHwnd) {
        args->put_Handled(TRUE);
        deferral->Complete();
        return;
    }
    applyDarkTitlebar(popupHwnd);

    auto* popupState = new PopupWindowState();
    popupState->hwnd = popupHwnd;
    SetWindowLongPtrW(popupHwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(popupState));
    gState->openPopups.push_back(popupHwnd);

    ComPtr<ICoreWebView2NewWindowRequestedEventArgs> argsRef(args);
    gState->env->CreateCoreWebView2Controller(
        popupHwnd,
        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [popupHwnd, argsRef, deferral](HRESULT hr, ICoreWebView2Controller* ctrl) -> HRESULT {
                if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(popupHwnd)) {
                    if (ctrl != nullptr) {
                        ctrl->Close();
                    }
                    argsRef->put_Handled(TRUE);
                    deferral->Complete();
                    return S_OK;
                }
                auto* livePopup = reinterpret_cast<PopupWindowState*>(GetWindowLongPtrW(popupHwnd, GWLP_USERDATA));
                if (livePopup == nullptr) {
                    if (ctrl != nullptr) {
                        ctrl->Close();
                    }
                    argsRef->put_Handled(TRUE);
                    deferral->Complete();
                    return S_OK;
                }
                if (FAILED(hr) || ctrl == nullptr || !gState->env) {
                    if (ctrl != nullptr) {
                        ctrl->Close();
                    }
                    argsRef->put_Handled(TRUE);
                    deferral->Complete();
                    DestroyWindow(popupHwnd);
                    return hr;
                }
                livePopup->controller = ctrl;
                ctrl->get_CoreWebView2(&livePopup->webview);
                if (!livePopup->webview) {
                    ctrl->Close();
                    argsRef->put_Handled(TRUE);
                    deferral->Complete();
                    DestroyWindow(popupHwnd);
                    return E_FAIL;
                }
                RECT rc{};
                GetClientRect(popupHwnd, &rc);
                ctrl->put_Bounds(rc);
                attachAdblockAndNavPolicies(
                    livePopup->webview.Get(),
                    true,
                    livePopup->navStartingToken,
                    livePopup->frameNavStartingToken,
                    livePopup->permissionRequestedToken,
                    &livePopup->newWindowToken
                );

                livePopup->webview->add_WindowCloseRequested(
                    Callback<ICoreWebView2WindowCloseRequestedEventHandler>(
                        [popupHwnd](ICoreWebView2*, IUnknown*) -> HRESULT {
                            if (IsWindow(popupHwnd)) {
                                DestroyWindow(popupHwnd);
                            }
                            return S_OK;
                        }
                    ).Get(),
                    &livePopup->windowCloseToken
                );

                livePopup->webview->add_ProcessFailed(
                    Callback<ICoreWebView2ProcessFailedEventHandler>(
                        [popupHwnd](ICoreWebView2*, ICoreWebView2ProcessFailedEventArgs*) -> HRESULT {
                            if (IsWindow(popupHwnd)) {
                                DestroyWindow(popupHwnd);
                            }
                            return S_OK;
                        }
                    ).Get(),
                    &livePopup->processFailedToken
                );

                argsRef->put_NewWindow(livePopup->webview.Get());
                argsRef->put_Handled(TRUE);
                deferral->Complete();
                return S_OK;
            }
        ).Get()
    );
}

void handleMainProcessFailed(HWND hwnd, ICoreWebView2ProcessFailedEventArgs* args) {
    if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd)) {
        return;
    }
    COREWEBVIEW2_PROCESS_FAILED_KIND kind = COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED;
    if (args) {
        args->get_ProcessFailedKind(&kind);
    }

    uint64_t now = GetTickCount64();
    if (now - gState->crashWindowStartMs > kCrashWindowMs) {
        gState->crashWindowStartMs = now;
        gState->crashRecoveryCount = 0;
    }
    gState->crashRecoveryCount++;

    if (gState->crashRecoveryCount > kMaxWebViewCrashRecoveries) {
        gState->needsWebViewRecreation = true;
        showErrorOverlay(kHomeUrl, L"The renderer stopped repeatedly. Press Retry Now to reload.", false);
        return;
    }

    if (kind == COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED) {
        teardownMainWebView();
        initWebView2(hwnd);
        return;
    }

    if (gState->webview) {
        gState->webview->Reload();
    }
}

void initWebView2(HWND hwnd) {
    if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd)) {
        return;
    }
    const uint64_t expectedGen = gState->webViewGeneration;
    std::wstring profileDir = cinejoy::win_updater::getLocalAppDataCineJoyDir() + L"\\WebView2";
    auto envOptions = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
    if (envOptions) {
        envOptions->put_AdditionalBrowserArguments(
            L"--autoplay-policy=no-user-gesture-required "
            L"--disable-background-networking "
            L"--disable-component-update "
            L"--disable-domain-reliability "
            L"--disable-sync "
            L"--renderer-process-limit=2 "
            L"--disk-cache-size=67108864 "
            L"--media-cache-size=33554432 "
            L"--disable-features=msWebOOUI,msPdfOOUI,OptimizationHints,Translate,MediaRouter"
        );
    }

    HRESULT hr = CreateCoreWebView2EnvironmentWithOptions(
        nullptr,
        profileDir.c_str(),
        envOptions.Get(),
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [hwnd, expectedGen](HRESULT envHr, ICoreWebView2Environment* env) -> HRESULT {
                if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd) ||
                    expectedGen != gState->webViewGeneration) {
                    return S_OK;
                }
                if (FAILED(envHr) || env == nullptr) {
                    dismissSplash();
                    int choice = MessageBoxW(
                        hwnd,
                        L"CineJoy requires the Microsoft Edge WebView2 Runtime.\n\nOpen the official Microsoft download page now?",
                        L"CineJoy - WebView2 Runtime Required",
                        MB_YESNO | MB_ICONINFORMATION
                    );
                    if (choice == IDYES) {
                        ShellExecuteW(
                            hwnd,
                            L"open",
                            L"https://developer.microsoft.com/en-us/microsoft-edge/webview2/",
                            nullptr,
                            nullptr,
                            SW_SHOWNORMAL
                        );
                    }
                    PostQuitMessage(1);
                    return envHr;
                }
                gState->env = env;
                return env->CreateCoreWebView2Controller(
                    hwnd,
                    Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                        [hwnd, expectedGen](HRESULT ctrlHr, ICoreWebView2Controller* controller) -> HRESULT {
                            if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd) ||
                                expectedGen != gState->webViewGeneration) {
                                if (controller != nullptr) {
                                    controller->Close();
                                }
                                return S_OK;
                            }
                            if (FAILED(ctrlHr) || controller == nullptr) {
                                if (controller != nullptr) {
                                    controller->Close();
                                }
                                PostQuitMessage(1);
                                return ctrlHr;
                            }
                            gState->controller = controller;
                            controller->get_CoreWebView2(&gState->webview);
                            if (!gState->webview) {
                                controller->Close();
                                gState->controller.Reset();
                                PostQuitMessage(1);
                                return E_FAIL;
                            }

                            ComPtr<ICoreWebView2Controller2> controller2;
                            if (SUCCEEDED(controller->QueryInterface(IID_PPV_ARGS(&controller2)))) {
                                COREWEBVIEW2_COLOR bg{255, 5, 5, 5};
                                controller2->put_DefaultBackgroundColor(bg);
                            }

                            controller->put_IsVisible(gState->splashDismissed && !gState->isWindowMinimized ? TRUE : FALSE);
                            attachAdblockAndNavPolicies(
                                gState->webview.Get(),
                                false,
                                gState->navStartingToken,
                                gState->frameNavStartingToken,
                                gState->permissionRequestedToken
                            );

                            const std::wstring docStartScript = cinejoy::scripts::buildDocumentStartScript();
                            gState->webview->AddScriptToExecuteOnDocumentCreated(
                                docStartScript.c_str(),
                                nullptr
                            );

                            gState->webview->add_ContainsFullScreenElementChanged(
                                Callback<ICoreWebView2ContainsFullScreenElementChangedEventHandler>(
                                    [hwnd](ICoreWebView2* sender, IUnknown*) -> HRESULT {
                                        BOOL containsFs = FALSE;
                                        if (sender && SUCCEEDED(sender->get_ContainsFullScreenElement(&containsFs))) {
                                            setBorderlessFullscreen(hwnd, containsFs == TRUE);
                                        }
                                        return S_OK;
                                    }
                                ).Get(),
                                &gState->fullScreenToken
                            );

                            gState->webview->add_NewWindowRequested(
                                Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                                    [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
                                        createScopedPopupWindow(args);
                                        return S_OK;
                                    }
                                ).Get(),
                                &gState->newWindowToken
                            );

                            gState->webview->add_NavigationCompleted(
                                Callback<ICoreWebView2NavigationCompletedEventHandler>(
                                    [](ICoreWebView2* sender, ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
                                        BOOL isSuccess = FALSE;
                                        args->get_IsSuccess(&isSuccess);
                                        if (isSuccess) {
                                            if (gState) {
                                                gState->crashRecoveryCount = 0;
                                                gState->crashWindowStartMs = 0;
                                            }
                                            dismissSplash();
                                            hideErrorOverlay();
                                            syncNativeAutoUpdateStateToWeb();
                                            pushUpdateBannerIfReady();
                                            return S_OK;
                                        }
                                        COREWEBVIEW2_WEB_ERROR_STATUS errStatus{};
                                        args->get_WebErrorStatus(&errStatus);
                                        if (errStatus == COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) {
                                            return S_OK;
                                        }
                                        std::wstring failedUrl = kHomeUrl;
                                        LPWSTR rawSrc = nullptr;
                                        if (SUCCEEDED(sender->get_Source(&rawSrc)) && rawSrc != nullptr) {
                                            failedUrl = rawSrc;
                                            CoTaskMemFree(rawSrc);
                                        }
                                        showErrorOverlay(failedUrl, L"Unable to reach CineJoy. Check your connection.");
                                        return S_OK;
                                    }
                                ).Get(),
                                &gState->navCompletedToken
                            );

                            gState->webview->add_WebMessageReceived(
                                Callback<ICoreWebView2WebMessageReceivedEventHandler>(
                                    [](ICoreWebView2*, ICoreWebView2WebMessageReceivedEventArgs* args) -> HRESULT {
                                        LPWSTR rawSrc = nullptr;
                                        if (FAILED(args->get_Source(&rawSrc)) || rawSrc == nullptr) {
                                            return S_OK;
                                        }
                                        std::string senderUrl = cinejoy::win_updater::wideToUtf8(rawSrc);
                                        CoTaskMemFree(rawSrc);

                                        LPWSTR rawMsg = nullptr;
                                        if (SUCCEEDED(args->TryGetWebMessageAsString(&rawMsg)) && rawMsg != nullptr) {
                                            std::string msgUtf8 = cinejoy::win_updater::wideToUtf8(rawMsg);
                                            CoTaskMemFree(rawMsg);
                                            handleWebMessage(senderUrl, msgUtf8);
                                        }
                                        return S_OK;
                                    }
                                ).Get(),
                                &gState->webMessageToken
                            );

                            gState->webview->add_ProcessFailed(
                                Callback<ICoreWebView2ProcessFailedEventHandler>(
                                    [hwnd](ICoreWebView2*, ICoreWebView2ProcessFailedEventArgs* args) -> HRESULT {
                                        handleMainProcessFailed(hwnd, args);
                                        return S_OK;
                                    }
                                ).Get(),
                                &gState->processFailedToken
                            );

                            controller->add_AcceleratorKeyPressed(
                                Callback<ICoreWebView2AcceleratorKeyPressedEventHandler>(
                                    [hwnd](ICoreWebView2Controller*, ICoreWebView2AcceleratorKeyPressedEventArgs* args) -> HRESULT {
                                        COREWEBVIEW2_KEY_EVENT_KIND kind{};
                                        UINT vkey = 0;
                                        args->get_KeyEventKind(&kind);
                                        args->get_VirtualKey(&vkey);
                                        if ((kind == COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN ||
                                             kind == COREWEBVIEW2_KEY_EVENT_KIND_SYSTEM_KEY_DOWN) &&
                                            gState) {
                                            if (vkey == VK_F11) {
                                                setBorderlessFullscreen(hwnd, !gState->isBorderlessFullscreen);
                                                args->put_Handled(TRUE);
                                            } else if (vkey == VK_ESCAPE && gState->isBorderlessFullscreen) {
                                                setBorderlessFullscreen(hwnd, false);
                                                args->put_Handled(TRUE);
                                            }
                                        }
                                        return S_OK;
                                    }
                                ).Get(),
                                &gState->accelKeyToken
                            );

                            resizeWebView();
                            gState->webview->Navigate(kHomeUrl);
                            return S_OK;
                        }
                    ).Get()
                );
            }
        ).Get()
    );
    if (FAILED(hr)) {
        dismissSplash();
        PostQuitMessage(1);
    }
}

LRESULT CALLBACK errorOverlayWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_CTLCOLORSTATIC: {
            HDC hdc = reinterpret_cast<HDC>(wParam);
            HWND ctrl = reinterpret_cast<HWND>(lParam);
            SetBkColor(hdc, RGB(5, 5, 5));
            if (gState && ctrl == gState->errorTitleHwnd) {
                SetTextColor(hdc, RGB(149, 255, 80));
            } else if (gState && ctrl == gState->errorMessageHwnd) {
                SetTextColor(hdc, RGB(205, 212, 220));
            } else {
                SetTextColor(hdc, RGB(150, 160, 172));
            }
            HBRUSH bg = (gState && gState->darkBrush) ? gState->darkBrush : reinterpret_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
            return reinterpret_cast<LRESULT>(bg);
        }
        case WM_COMMAND:
            if (HWND parent = GetParent(hwnd); parent != nullptr) {
                return SendMessageW(parent, WM_COMMAND, wParam, lParam);
            }
            break;
        default:
            break;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

void spawnUpdateCheckWorker(HWND hwnd, bool manualMode, std::thread&& prevThread, std::string&& alreadyStagedVersion) {
    if (prevThread.joinable()) {
        prevThread.join();
    }
    auto stateRef = gState;
    gState->updateThread = std::thread([stateRef, hwnd, manualMode, alreadyStagedVersion = std::move(alreadyStagedVersion)]() {
        SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);

        auto outcome = cinejoy::win_updater::checkAndStageLatestDetailed(
            CINEJOY_VERSION,
            alreadyStagedVersion,
            &stateRef->updateCancel,
            manualMode
        );

        bool postReady = false;
        bool wantManual = manualMode;
        std::string manualResultJson;
        {
            std::lock_guard<std::mutex> lock(stateRef->updateMutex);
            wantManual = wantManual || stateRef->manualCheckPending;
            stateRef->manualCheckPending = false;
            stateRef->updateWorkerRunning = false;

            if (!stateRef->updateCancel.shuttingDown.load()) {
                if (outcome.status == cinejoy::updater::UpdateCheckStatus::Available) {
                    if (outcome.staged.has_value()) {
                        stateRef->stagedUpdate = std::move(*outcome.staged);
                    }
                    if (stateRef->stagedUpdate.has_value()) {
                        postReady = true;
                        if (wantManual) {
                            if (stateRef->dismissedBannerVersion == stateRef->stagedUpdate->version) {
                                stateRef->dismissedBannerVersion.clear();
                            }
                            if (stateRef->persistedDismissedDownloadVersion == stateRef->stagedUpdate->version) {
                                stateRef->persistedDismissedDownloadVersion.clear();
                            }
                            manualResultJson = cinejoy::updater::buildUpdateCheckResultJson(
                                cinejoy::updater::UpdateCheckStatus::Available,
                                outcome.message.empty() ? "Update available." : outcome.message,
                                stateRef->stagedUpdate->bannerJson
                            );
                        }
                    } else if (wantManual) {
                        manualResultJson = cinejoy::updater::buildUpdateCheckResultJson(
                            cinejoy::updater::UpdateCheckStatus::Error,
                            "Unable to read update information."
                        );
                    }
                } else if (wantManual) {
                    if (outcome.status == cinejoy::updater::UpdateCheckStatus::UpToDate && stateRef->stagedUpdate.has_value()) {
                        if (stateRef->dismissedBannerVersion == stateRef->stagedUpdate->version) {
                            stateRef->dismissedBannerVersion.clear();
                        }
                        if (stateRef->persistedDismissedDownloadVersion == stateRef->stagedUpdate->version) {
                            stateRef->persistedDismissedDownloadVersion.clear();
                        }
                        postReady = true;
                        manualResultJson = cinejoy::updater::buildUpdateCheckResultJson(
                            cinejoy::updater::UpdateCheckStatus::Available,
                            "Update available.",
                            stateRef->stagedUpdate->bannerJson
                        );
                    } else {
                        manualResultJson = cinejoy::updater::buildUpdateCheckResultJson(
                            outcome.status,
                            outcome.message
                        );
                    }
                }
            }
        }

        if (!stateRef->updateCancel.shuttingDown.load() && IsWindow(hwnd)) {
            if (postReady) {
                PostMessageW(hwnd, WM_APP_UPDATE_READY, 0, 0);
            }
            if (wantManual && !manualResultJson.empty()) {
                auto* heapJson = new std::string(std::move(manualResultJson));
                if (!PostMessageW(hwnd, WM_APP_MANUAL_CHECK_DONE, 0, reinterpret_cast<LPARAM>(heapJson))) {
                    delete heapJson;
                }
            }
        }
    });
}

void triggerBackgroundUpdateCheck(HWND hwnd) {
    if (!gState || gState->updateCancel.shuttingDown.load()) {
        return;
    }
    std::thread prevThread;
    std::string alreadyStagedVersion;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (!gState->autoUpdateEnabled || gState->isRestartingForUpdate || gState->launchedUpdater ||
            gState->updateWorkerRunning || gState->updateCancel.shuttingDown.load()) {
            return;
        }
        gState->updateWorkerRunning = true;
        prevThread = std::move(gState->updateThread);
        if (gState->stagedUpdate.has_value()) {
            alreadyStagedVersion = gState->stagedUpdate->version;
        }
    }
    spawnUpdateCheckWorker(hwnd, false, std::move(prevThread), std::move(alreadyStagedVersion));
}

void triggerManualUpdateCheck(HWND hwnd) {
    if (!gState || gState->updateCancel.shuttingDown.load()) {
        return;
    }
    uint64_t nowMs = GetTickCount64();
    std::thread prevThread;
    std::string alreadyStagedVersion;
    std::string immediateResultJson;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (gState->isRestartingForUpdate || gState->launchedUpdater) {
            immediateResultJson = cinejoy::updater::buildUpdateCheckResultJson(
                cinejoy::updater::UpdateCheckStatus::Error,
                "Update is already restarting."
            );
        } else if (gState->lastManualUpdateCheckMs > 0 &&
                   nowMs >= gState->lastManualUpdateCheckMs &&
                   (nowMs - gState->lastManualUpdateCheckMs) < cinejoy::updater::kManualUpdateCheckCooldownMs) {
            uint64_t remMs = cinejoy::updater::kManualUpdateCheckCooldownMs - (nowMs - gState->lastManualUpdateCheckMs);
            uint32_t retrySec = static_cast<uint32_t>((remMs + 999ULL) / 1000ULL);
            immediateResultJson = cinejoy::updater::buildUpdateCheckResultJson(
                cinejoy::updater::UpdateCheckStatus::RateLimited,
                "Please wait before checking again.",
                {},
                retrySec
            );
        } else if (gState->updateWorkerRunning) {
            gState->lastManualUpdateCheckMs = nowMs;
            gState->manualCheckPending = true;
            return;
        } else {
            gState->lastManualUpdateCheckMs = nowMs;
            gState->updateWorkerRunning = true;
            gState->manualCheckPending = true;
            prevThread = std::move(gState->updateThread);
            if (gState->stagedUpdate.has_value()) {
                alreadyStagedVersion = gState->stagedUpdate->version;
            }
        }
    }
    if (!immediateResultJson.empty()) {
        pushManualUpdateCheckResult(immediateResultJson);
        return;
    }
    spawnUpdateCheckWorker(hwnd, true, std::move(prevThread), std::move(alreadyStagedVersion));
}

void handleMinimizeTrim() {
    if (!gState || gState->isWindowMinimized) return;
    gState->isWindowMinimized = true;
    if (gState->controller) {
        gState->controller->put_IsVisible(FALSE);
    }
    if (!gState->webview) return;

    BOOL playingAudio = FALSE;
    ComPtr<ICoreWebView2_8> wv8;
    if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&wv8))) && wv8) {
        wv8->get_IsDocumentPlayingAudio(&playingAudio);
    }

    if (!playingAudio) {
        ComPtr<ICoreWebView2_3> wv3;
        if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&wv3))) && wv3) {
            auto stateRef = gState;
            const uint64_t expectedGen = gState->webViewGeneration;
            wv3->TrySuspend(
                Callback<ICoreWebView2TrySuspendCompletedHandler>(
                    [stateRef, wv3, expectedGen](HRESULT hr, BOOL isSuccessful) -> HRESULT {
                        if (SUCCEEDED(hr) && isSuccessful && stateRef &&
                            !stateRef->updateCancel.shuttingDown.load() &&
                            expectedGen == stateRef->webViewGeneration) {
                            if (stateRef->isWindowMinimized) {
                                stateRef->isWebViewSuspended = true;
                            } else {
                                wv3->Resume();
                                stateRef->isWebViewSuspended = false;
                            }
                        }
                        return S_OK;
                    }
                ).Get()
            );
        }
        SetProcessWorkingSetSize(GetCurrentProcess(), static_cast<SIZE_T>(-1), static_cast<SIZE_T>(-1));
    } else {
#ifdef __ICoreWebView2_19_INTERFACE_DEFINED__
        ComPtr<ICoreWebView2_19> wv19;
        if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&wv19))) && wv19) {
            wv19->put_MemoryUsageTargetLevel(COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_LOW);
        }
#endif
    }
}

void handleRestoreFromMinimize() {
    if (!gState) return;
    bool wasMinimized = gState->isWindowMinimized;
    gState->isWindowMinimized = false;
    if (wasMinimized && gState->webview) {
        if (gState->isWebViewSuspended) {
            ComPtr<ICoreWebView2_3> wv3;
            if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&wv3))) && wv3) {
                wv3->Resume();
            }
            gState->isWebViewSuspended = false;
        } else {
#ifdef __ICoreWebView2_19_INTERFACE_DEFINED__
            ComPtr<ICoreWebView2_19> wv19;
            if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&wv19))) && wv19) {
                wv19->put_MemoryUsageTargetLevel(COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_NORMAL);
            }
#endif
        }
    }
    bool errorVisible = gState->errorOverlayHwnd && IsWindowVisible(gState->errorOverlayHwnd);
    if (gState->controller && gState->splashDismissed && !errorVisible) {
        gState->controller->put_IsVisible(TRUE);
    }
    resizeWebView();
}

void retryNavigationNow(HWND hwnd) {
    if (!gState) return;
    KillTimer(hwnd, kErrorRetryTimerId);
    if (gState->errorStatusHwnd) {
        SetWindowTextW(gState->errorStatusHwnd, L"Retrying...");
    }
    if (gState->needsWebViewRecreation) {
        gState->needsWebViewRecreation = false;
        gState->crashRecoveryCount = 0;
        gState->crashWindowStartMs = 0;
        hideErrorOverlay();
        teardownMainWebView();
        initWebView2(hwnd);
        return;
    }
    if (gState->webview) {
        gState->webview->Navigate(gState->lastFailedUrl.c_str());
    }
}

LRESULT CALLBACK wndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    switch (msg) {
        case WM_GETMINMAXINFO: {
            auto* mmi = reinterpret_cast<MINMAXINFO*>(lParam);
            if (mmi != nullptr) {
                mmi->ptMinTrackSize.x = 800;
                mmi->ptMinTrackSize.y = 500;
            }
            return 0;
        }
        case WM_SIZE:
            if (wParam == SIZE_MINIMIZED) {
                handleMinimizeTrim();
            } else if (wParam == SIZE_RESTORED || wParam == SIZE_MAXIMIZED) {
                handleRestoreFromMinimize();
            } else {
                resizeWebView();
            }
            return 0;
        case WM_MOVE:
        case WM_MOVING:
            if (gState && gState->controller) {
                gState->controller->NotifyParentWindowPositionChanged();
            }
            return 0;
        case WM_DPICHANGED: {
            UINT newDpi = HIWORD(wParam);
            updateWindowIconsForDpi(hwnd, newDpi);
            updateUiFontsForDpi(hwnd);
            const RECT* suggested = reinterpret_cast<const RECT*>(lParam);
            if (suggested && gState && !gState->isBorderlessFullscreen) {
                SetWindowPos(
                    hwnd,
                    nullptr,
                    suggested->left,
                    suggested->top,
                    suggested->right - suggested->left,
                    suggested->bottom - suggested->top,
                    SWP_NOZORDER | SWP_NOACTIVATE
                );
            }
            resizeWebView();
            return 0;
        }
        case WM_COMMAND:
            if (LOWORD(wParam) == kRetryButtonId) {
                retryNavigationNow(hwnd);
                return 0;
            }
            break;
        case WM_TIMER:
            if (wParam == kErrorRetryTimerId) {
                KillTimer(hwnd, kErrorRetryTimerId);
                if (!gState || !gState->needsWebViewRecreation) {
                    retryNavigationNow(hwnd);
                }
                return 0;
            }
            if (wParam == kSplashTimeoutTimerId) {
                dismissSplash();
                return 0;
            }
            if (wParam == kUpdateInitialTimerId) {
                KillTimer(hwnd, kUpdateInitialTimerId);
                triggerBackgroundUpdateCheck(hwnd);
                return 0;
            }
            if (wParam == kUpdatePeriodicTimerId) {
                triggerBackgroundUpdateCheck(hwnd);
                return 0;
            }
            break;
        case WM_KEYDOWN:
            if (wParam == VK_F11 && gState) {
                setBorderlessFullscreen(hwnd, !gState->isBorderlessFullscreen);
                return 0;
            }
            if (wParam == VK_ESCAPE && gState && gState->isBorderlessFullscreen) {
                setBorderlessFullscreen(hwnd, false);
                return 0;
            }
            break;
        case WM_APP_UPDATE_READY:
            pushUpdateBannerIfReady();
            return 0;
        case WM_APP_MANUAL_CHECK_DONE: {
            std::unique_ptr<std::string> jsonPtr(reinterpret_cast<std::string*>(lParam));
            if (jsonPtr) {
                pushManualUpdateCheckResult(*jsonPtr);
            }
            return 0;
        }
        case WM_APP_APPLY_UPDATE_RESTART: {
            if (!gState) return 0;
            bool shouldLaunch = false;
            std::wstring stagedPath;
            std::string expectedSha256;
            std::wstring releaseUrl;
            {
                std::lock_guard<std::mutex> lock(gState->updateMutex);
                if (gState->stagedUpdate.has_value() &&
                    gState->stagedUpdate->canApplyInPlace &&
                    !gState->launchedUpdater &&
                    !gState->stagedUpdate->stagedExePath.empty() &&
                    !gState->stagedUpdate->expectedSha256.empty()) {
                    stagedPath = gState->stagedUpdate->stagedExePath;
                    expectedSha256 = gState->stagedUpdate->expectedSha256;
                    releaseUrl = gState->stagedUpdate->releaseUrl;
                    gState->launchedUpdater = true;
                    shouldLaunch = true;
                } else {
                    gState->isRestartingForUpdate = false;
                }
            }
            if (shouldLaunch) {
                stopUpdateThreadSafely();
                if (cinejoy::win_updater::launchStagedUpdater(stagedPath, expectedSha256, true)) {
                    {
                        std::lock_guard<std::mutex> lock(gState->updateMutex);
                        gState->deferredApplyArmed = false;
                    }
                    ShowWindow(hwnd, SW_HIDE);
                    DestroyWindow(hwnd);
                    return 0;
                }
                {
                    std::lock_guard<std::mutex> lock(gState->updateMutex);
                    gState->updateCancel.shuttingDown.store(false);
                    gState->launchedUpdater = false;
                    gState->isRestartingForUpdate = false;
                }
                updateWindowTitle();
                if (!releaseUrl.empty() &&
                    cinejoy::updater::isAllowedReleasePageUrl(cinejoy::win_updater::wideToUtf8(releaseUrl))) {
                    ShellExecuteW(hwnd, L"open", releaseUrl.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
                }
            } else {
                updateWindowTitle();
            }
            return 0;
        }
        case WM_CLOSE:
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            KillTimer(hwnd, kErrorRetryTimerId);
            KillTimer(hwnd, kSplashTimeoutTimerId);
            KillTimer(hwnd, kUpdateInitialTimerId);
            KillTimer(hwnd, kUpdatePeriodicTimerId);
            stopUpdateThreadSafely();
            triggerDeferredUpdateIfArmed();
            closeAllOpenPopups();
            teardownMainWebView();
            if (gState && gState->splashBitmap) {
                DeleteObject(gState->splashBitmap);
                gState->splashBitmap = nullptr;
            }
            PostQuitMessage(0);
            return 0;
        default:
            break;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

}

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, PWSTR, int) {
    int argc = 0;
    LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (argv != nullptr) {
        bool isApplyMode = false;
        for (int i = 1; i < argc; i++) {
            if (std::wstring_view(argv[i]) == L"--apply-update") {
                isApplyMode = true;
                break;
            }
        }
        if (isApplyMode) {
            int code = cinejoy::win_updater::runApplyHelper(argc, argv);
            LocalFree(argv);
            return code;
        }
        LocalFree(argv);
    }

    cinejoy::win_updater::pruneLeftoverUpdateArtifacts(CINEJOY_VERSION);

    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    gState = std::make_shared<AppState>();
    gState->persistedDismissedDownloadVersion = cinejoy::win_updater::readDismissedDownloadVersion(
        cinejoy::win_updater::getUpdatesRootDir()
    );
    gState->autoUpdateEnabled = cinejoy::win_updater::readAutoUpdateEnabled(
        cinejoy::win_updater::getUpdatesRootDir()
    );
    gState->darkBrush = CreateSolidBrush(RGB(5, 5, 5));
    gState->accentBrush = CreateSolidBrush(RGB(149, 255, 80));

    UINT initialDpi = 96u;
    HMONITOR monitor = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
    static auto pGetDpiForSystem = reinterpret_cast<UINT(WINAPI*)(void)>(
        GetProcAddress(GetModuleHandleW(L"user32.dll"), "GetDpiForSystem")
    );
    if (pGetDpiForSystem) {
        UINT sysDpi = pGetDpiForSystem();
        if (sysDpi > 0) {
            initialDpi = sysDpi;
        }
    }

    gState->classBigIcon = loadAppIconForSize(
        hInstance,
        getSystemMetricForDpiSafe(SM_CXICON, initialDpi),
        getSystemMetricForDpiSafe(SM_CYICON, initialDpi)
    );
    gState->classSmallIcon = loadAppIconForSize(
        hInstance,
        getSystemMetricForDpiSafe(SM_CXSMICON, initialDpi),
        getSystemMetricForDpiSafe(SM_CYSMICON, initialDpi)
    );
    decodeSplashLogoPng(hInstance, gState->splashBitmap, gState->splashImgW, gState->splashImgH);

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = wndProc;
    wc.hInstance = hInstance;
    wc.hIcon = gState->classBigIcon;
    wc.hIconSm = gState->classSmallIcon;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = gState->darkBrush;
    wc.lpszClassName = kWindowClassName;
    RegisterClassExW(&wc);

    WNDCLASSEXW popupWc{};
    popupWc.cbSize = sizeof(popupWc);
    popupWc.lpfnWndProc = popupWndProc;
    popupWc.hInstance = hInstance;
    popupWc.hIcon = gState->classBigIcon;
    popupWc.hIconSm = gState->classSmallIcon;
    popupWc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    popupWc.hbrBackground = gState->darkBrush;
    popupWc.lpszClassName = kPopupClassName;
    RegisterClassExW(&popupWc);

    WNDCLASSEXW overlayWc{};
    overlayWc.cbSize = sizeof(overlayWc);
    overlayWc.lpfnWndProc = errorOverlayWndProc;
    overlayWc.hInstance = hInstance;
    overlayWc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    overlayWc.hbrBackground = gState->darkBrush;
    overlayWc.lpszClassName = kErrorOverlayClassName;
    RegisterClassExW(&overlayWc);

    WNDCLASSEXW splashWc{};
    splashWc.cbSize = sizeof(splashWc);
    splashWc.lpfnWndProc = splashWndProc;
    splashWc.hInstance = hInstance;
    splashWc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    splashWc.hbrBackground = gState->darkBrush;
    splashWc.lpszClassName = kSplashClassName;
    RegisterClassExW(&splashWc);

    MONITORINFO mi{sizeof(MONITORINFO)};
    int x = 80;
    int y = 60;
    int w = 1280;
    int h = 800;
    if (GetMonitorInfoW(monitor, &mi)) {
        int workW = mi.rcWork.right - mi.rcWork.left;
        int workH = mi.rcWork.bottom - mi.rcWork.top;
        w = std::min(1280, std::max(800, workW - 40));
        h = std::min(800, std::max(500, workH - 40));
        x = mi.rcWork.left + (workW - w) / 2;
        y = mi.rcWork.top + (workH - h) / 2;
    }

    HWND hwnd = CreateWindowExW(
        0,
        kWindowClassName,
        L"CineJoy",
        WS_OVERLAPPEDWINDOW | WS_VISIBLE,
        x,
        y,
        w,
        h,
        nullptr,
        nullptr,
        hInstance,
        nullptr
    );
    if (!hwnd) {
        if (gState->splashBitmap) DeleteObject(gState->splashBitmap);
        if (gState->hBigIcon) DestroyIcon(gState->hBigIcon);
        if (gState->hSmallIcon) DestroyIcon(gState->hSmallIcon);
        if (gState->classBigIcon) DestroyIcon(gState->classBigIcon);
        if (gState->classSmallIcon) DestroyIcon(gState->classSmallIcon);
        if (gState->accentBrush) DeleteObject(gState->accentBrush);
        if (gState->darkBrush) DeleteObject(gState->darkBrush);
        gState.reset();
        CoUninitialize();
        return 1;
    }

    applyDarkTitlebar(hwnd);
    updateWindowIconsForDpi(hwnd, getWindowDpiSafe(hwnd));
    gState->hwnd = hwnd;
    gState->savedPlacement.rcNormalPosition = RECT{x, y, x + w, y + h};
    gState->savedPlacement.showCmd = SW_SHOWNORMAL;

    RECT splashRc{};
    GetClientRect(hwnd, &splashRc);
    gState->splashHwnd = CreateWindowExW(
        0,
        kSplashClassName,
        L"",
        WS_CHILD | WS_VISIBLE | WS_CLIPSIBLINGS,
        0,
        0,
        splashRc.right - splashRc.left,
        splashRc.bottom - splashRc.top,
        hwnd,
        nullptr,
        hInstance,
        nullptr
    );

    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);

    SetTimer(hwnd, kSplashTimeoutTimerId, kSplashTimeoutMs, nullptr);
    initWebView2(hwnd);

    SetTimer(hwnd, kUpdateInitialTimerId, cinejoy::updater::kUpdateInitialCheckDelayMs, nullptr);
    SetTimer(hwnd, kUpdatePeriodicTimerId, cinejoy::updater::kUpdateCheckIntervalMs, nullptr);

    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    stopUpdateThreadSafely();
    teardownMainWebView();
    UnregisterClassW(kSplashClassName, hInstance);
    UnregisterClassW(kErrorOverlayClassName, hInstance);
    UnregisterClassW(kPopupClassName, hInstance);
    UnregisterClassW(kWindowClassName, hInstance);
    if (gState) {
        if (gState->splashBitmap) DeleteObject(gState->splashBitmap);
        if (gState->hBigIcon) DestroyIcon(gState->hBigIcon);
        if (gState->hSmallIcon) DestroyIcon(gState->hSmallIcon);
        if (gState->classBigIcon) DestroyIcon(gState->classBigIcon);
        if (gState->classSmallIcon) DestroyIcon(gState->classSmallIcon);
        if (gState->titleFont) DeleteObject(gState->titleFont);
        if (gState->bodyFont) DeleteObject(gState->bodyFont);
        if (gState->accentBrush) DeleteObject(gState->accentBrush);
        if (gState->darkBrush) DeleteObject(gState->darkBrush);
    }
    gState.reset();
    CoUninitialize();
    return static_cast<int>(msg.wParam);
}
