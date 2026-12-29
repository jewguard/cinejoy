#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#ifndef WM_DPICHANGED
#define WM_DPICHANGED 0x02E0
#endif
#include <wincodec.h>
#include <dwmapi.h>
#include <objbase.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <wrl.h>
#include "WebView2.h"
#include "WebView2EnvironmentOptions.h"

#include "resource.h"
#include "adblock.hpp"
#include "updater.hpp"
#include "web_scripts.hpp"
#include "window_modes.hpp"
#include "startup_policy.hpp"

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
constexpr UINT WM_APP_RECREATE_WEBVIEW = WM_APP + 4;
constexpr UINT WM_APP_CONFIRM_APPLY_UPDATE = WM_APP + 5;
constexpr UINT WM_APP_CONFIRM_AUTO_UPDATE = WM_APP + 6;
constexpr UINT WM_APP_ADDRESS_CHANGED = WM_APP + 7;
using cinejoy::startup::kErrorRetryTimerId;
using cinejoy::startup::kUpdateInitialTimerId;
using cinejoy::startup::kUpdatePeriodicTimerId;
using cinejoy::startup::kSplashTimeoutTimerId;
using cinejoy::startup::kBlankWatchdogTimerId;
using cinejoy::startup::kNetworkReturnTimerId;
using cinejoy::startup::kDownloadNoteTimerId;
constexpr UINT kDownloadNoteMs = 8000u;
constexpr UINT kBlankWatchdogDelayMs = 12000u;
constexpr uint64_t kCrashWindowMs = 30000ULL;
constexpr int kMaxWebViewCrashRecoveries = 3;
constexpr int kMaxNavAutoRetries = 5;
constexpr size_t kMaxOpenPopups = 3;
constexpr int kRetryButtonId = 201;
constexpr int kHomeButtonId = 202;
constexpr int kPromptEditId = 301;
constexpr int kPromptOkId = 302;
constexpr int kPromptCancelId = 303;
constexpr const wchar_t* kWindowClassName = L"CineJoyMainWindowClass";
constexpr const wchar_t* kPopupClassName = L"CineJoyPopupWindowClass";
constexpr const wchar_t* kErrorOverlayClassName = L"CineJoyErrorOverlayClass";
constexpr const wchar_t* kSplashClassName = L"CineJoySplashClass";
constexpr const wchar_t* kPromptClassName = L"CineJoyPromptClass";
constexpr const wchar_t* kHomeUrl = L"https://cinejoy.pk";
constexpr const wchar_t* kBlankPageScript =
    L"(function(){try{if(!document.body)return \"ready\";"
    L"function isCj(el){return !!(el&&typeof el.id===\"string\"&&el.id.indexOf(\"cinejoy-\")===0);}"
    L"function hasTxt(n){if(!n)return false;if(n.nodeType===3)return !!(n.nodeValue&&n.nodeValue.replace(/^\\s+|\\s+$/g,\"\"));"
    L"if(n.nodeType!==1)return false;var tg=n.tagName?String(n.tagName).toUpperCase():\"\";"
    L"if(tg===\"SCRIPT\"||tg===\"STYLE\"||tg===\"NOSCRIPT\"||tg===\"TEMPLATE\"||isCj(n))return false;"
    L"var hc=false;try{hc=!!(n.querySelector&&n.querySelector('[id^=\"cinejoy-\"]'));}catch(e){hc=true;}"
    L"if(!hc){var ot=typeof n.innerText===\"string\"?n.innerText.replace(/^\\s+|\\s+$/g,\"\"):\"\";return !!ot;}"
    L"var ks=n.childNodes;for(var i=0;i<ks.length;i++){if(hasTxt(ks[i]))return true;}return false;}"
    L"if(hasTxt(document.body))return \"ready\";"
    L"var ms=document.querySelectorAll(\"video, iframe, canvas, img, svg\");"
    L"for(var j=0;j<ms.length;j++){var c=ms[j],ic=false;while(c&&c!==document.documentElement){"
    L"if(isCj(c)){ic=true;break;}c=c.parentElement;}if(!ic)return \"ready\";}"
    L"return \"blank\";}catch(e){return \"ready\";}})()";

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
    EventRegistrationToken webResourceRequestedToken{};
    EventRegistrationToken permissionRequestedToken{};
    EventRegistrationToken scriptDialogToken{};
    EventRegistrationToken navCompletedToken{};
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
    HWND errorHomeBtnHwnd = nullptr;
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
    bool splashTimedOut = false;
    bool pageCommitted = false;
    bool errorFromNetwork = false;
    bool slowNoticeShown = false;
    HANDLE addressChangeHandle = nullptr;
    bool initFailureHandled = false;
    bool isBorderlessFullscreen = false;
    bool pendingExitFullscreen = false;
    bool isPipMode = false;
    WINDOWPLACEMENT prePipPlacement{sizeof(WINDOWPLACEMENT)};
    DWORD prePipStyle = 0;
    DWORD prePipExStyle = 0;
    bool isWindowMinimized = false;
    bool isWebViewSuspended = false;
    bool needsWebViewRecreation = false;
    bool pendingNavRetryOnRestore = false;
    bool errorRetryArmed = false;
    bool updateTimersPaused = false;
    bool initialUpdateCheckTriggered = false;
    WINDOWPLACEMENT savedPlacement{sizeof(WINDOWPLACEMENT)};
    ComPtr<ICoreWebView2Environment> env;
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> webview;
    EventRegistrationToken navStartingToken{};
    EventRegistrationToken frameNavStartingToken{};
    EventRegistrationToken webResourceRequestedToken{};
    EventRegistrationToken permissionRequestedToken{};
    EventRegistrationToken scriptDialogToken{};
    EventRegistrationToken fullScreenToken{};
    EventRegistrationToken newWindowToken{};
    EventRegistrationToken navCompletedToken{};
    EventRegistrationToken webMessageToken{};
    EventRegistrationToken processFailedToken{};
    EventRegistrationToken accelKeyToken{};
    EventRegistrationToken sourceChangedToken{};
    EventRegistrationToken contentLoadingToken{};
    EventRegistrationToken domContentLoadedToken{};
    EventRegistrationToken downloadNoteToken{};
    std::string currentBridgeToken;
    std::string currentMainFrameSource;
    uint64_t lastNativeUserInputTickMs = 0;
    bool isConfirmDialogOpen = false;
    cinejoy::updater::UpdateSource lastUpdateSource = cinejoy::updater::UpdateSource::None;
    std::string lastLatestVersion;
    uint64_t lastUpdateCheckedAtMs = 0ULL;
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
    std::thread pruneThread;
    bool envCreateInFlight = false;
    std::optional<HRESULT> pendingEnvInitErrorHr;
    int failedNavAttempts = 0;
    int crashRecoveryCount = 0;
    std::wstring reopenUrl;
    uint64_t crashWindowStartMs = 0;
    uint64_t webViewGeneration = 0;
    uint64_t blankWatchdogGeneration = 0;
    std::wstring blankReloadAttemptedUrl;
    std::wstring lastFailedUrl = kHomeUrl;
};

std::shared_ptr<AppState> gState;

void startWebView2Environment();
void initWebView2(HWND hwnd);
void teardownMainWebView();
void triggerBackgroundUpdateCheck(HWND hwnd);
void triggerManualUpdateCheck(HWND hwnd);
void dismissSplash();
void cancelBlankWatchdog();
void scheduleBlankWatchdog(HWND hwnd, const std::wstring& expectedUrl);

void handleWebView2InitFailure(HWND hwnd, HRESULT hr) {
    if (!gState || gState->initFailureHandled || gState->updateCancel.shuttingDown.load()) {
        return;
    }
    gState->initFailureHandled = true;
    dismissSplash();
    if (hwnd && IsWindow(hwnd)) {
        const bool missingRuntime = (hr == HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND));
        const wchar_t* msg = missingRuntime
            ? L"CineJoy requires the Microsoft Edge WebView2 Runtime.\n\nOpen the official Microsoft download page now?"
            : L"CineJoy could not start the embedded web engine. Open the Microsoft Edge WebView2 download page?";
        int choice = MessageBoxW(
            hwnd,
            msg,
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
        DestroyWindow(hwnd);
    } else {
        PostQuitMessage(1);
    }
}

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
        HFONT oldTitle = gState->titleFont;
        gState->titleFont = newTitle;
        if (gState->errorTitleHwnd) SendMessageW(gState->errorTitleHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newTitle), TRUE);
        if (oldTitle) DeleteObject(oldTitle);
    }
    if (newBody) {
        HFONT oldBody = gState->bodyFont;
        gState->bodyFont = newBody;
        if (gState->errorMessageHwnd) SendMessageW(gState->errorMessageHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newBody), TRUE);
        if (gState->errorStatusHwnd) SendMessageW(gState->errorStatusHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newBody), TRUE);
        if (gState->errorRetryBtnHwnd) SendMessageW(gState->errorRetryBtnHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newBody), TRUE);
        if (gState->errorHomeBtnHwnd) SendMessageW(gState->errorHomeBtnHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(newBody), TRUE);
        if (oldBody) DeleteObject(oldBody);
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
        bool homeOffered = gState->errorHomeBtnHwnd &&
            cinejoy::startup::offersHome(cinejoy::win_updater::wideToUtf8(gState->lastFailedUrl));
        int left = homeOffered ? w / 2 - btnW - dip(6) : (w - btnW) / 2;
        SetWindowPos(gState->errorRetryBtnHwnd, nullptr, left, cy + dip(32), btnW, btnH, SWP_NOZORDER);
        if (gState->errorHomeBtnHwnd) {
            SetWindowPos(gState->errorHomeBtnHwnd, nullptr, w / 2 + dip(6), cy + dip(32), btnW, btnH, SWP_NOZORDER);
            ShowWindow(gState->errorHomeBtnHwnd, homeOffered ? SW_SHOWNA : SW_HIDE);
        }
    }
}

void positionSplashOverlay(HWND mainHwnd) {
    if (!gState || !gState->splashHwnd || !mainHwnd) return;
    RECT clientRc{};
    GetClientRect(mainHwnd, &clientRc);
    POINT pt{clientRc.left, clientRc.top};
    ClientToScreen(mainHwnd, &pt);
    int w = std::max(1, static_cast<int>(clientRc.right - clientRc.left));
    int h = std::max(1, static_cast<int>(clientRc.bottom - clientRc.top));
    SetWindowPos(
        gState->splashHwnd,
        HWND_TOP,
        pt.x,
        pt.y,
        w,
        h,
        SWP_NOACTIVATE
    );
    InvalidateRect(gState->splashHwnd, nullptr, TRUE);
}

void resizeWebView() {
    if (!gState || !gState->hwnd) return;
    RECT bounds{};
    GetClientRect(gState->hwnd, &bounds);
    positionSplashOverlay(gState->hwnd);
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
    gState->errorRetryArmed = false;
    gState->failedNavAttempts = 0;
    gState->pendingNavRetryOnRestore = false;
    gState->errorFromNetwork = false;
    gState->slowNoticeShown = false;
    HWND focused = GetFocus();
    bool retryHadFocus = focused && (focused == gState->errorRetryBtnHwnd || focused == gState->errorHomeBtnHwnd);
    if (gState->errorOverlayHwnd) {
        ShowWindow(gState->errorOverlayHwnd, SW_HIDE);
    }
    if (gState->controller && !gState->isWindowMinimized) {
        gState->controller->put_IsVisible(TRUE);
        if (retryHadFocus) {
            gState->controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
        }
    }
}

void focusMainContent() {
    if (!gState || !gState->hwnd) return;
    if (gState->errorOverlayHwnd && IsWindowVisible(gState->errorOverlayHwnd) && gState->errorRetryBtnHwnd) {
        SetFocus(gState->errorRetryBtnHwnd);
        return;
    }
    if (gState->controller && !gState->isWindowMinimized) {
        gState->controller->MoveFocus(COREWEBVIEW2_MOVE_FOCUS_REASON_PROGRAMMATIC);
    }
}

void showErrorOverlay(const std::wstring& failedUrl, const std::wstring& message = L"", bool allowAutoRetry = true, bool fromNetwork = false) {
    if (!gState || !gState->hwnd) return;
    dismissSplash();
    gState->errorFromNetwork = fromNetwork;
    gState->slowNoticeShown = false;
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
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_PUSHBUTTON,
            0,
            0,
            140,
            40,
            gState->errorOverlayHwnd,
            reinterpret_cast<HMENU>(static_cast<INT_PTR>(kRetryButtonId)),
            GetModuleHandleW(nullptr),
            nullptr
        );
        gState->errorHomeBtnHwnd = CreateWindowExW(
            0,
            L"BUTTON",
            L"Go Home",
            WS_CHILD | WS_TABSTOP | BS_PUSHBUTTON,
            0,
            0,
            140,
            40,
            gState->errorOverlayHwnd,
            reinterpret_cast<HMENU>(static_cast<INT_PTR>(kHomeButtonId)),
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
    gState->errorRetryArmed = false;
    bool withinRetryCap = gState->failedNavAttempts < kMaxNavAutoRetries;
    if (allowAutoRetry && withinRetryCap && !gState->needsWebViewRecreation) {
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
        if (gState->isWindowMinimized) {
            gState->pendingNavRetryOnRestore = true;
        } else {
            gState->pendingNavRetryOnRestore = false;
            SetTimer(gState->hwnd, kErrorRetryTimerId, static_cast<UINT>(delaySec * 1000), nullptr);
            gState->errorRetryArmed = true;
        }
    } else {
        gState->pendingNavRetryOnRestore = false;
        SetWindowTextW(gState->errorStatusHwnd, L"Press Retry Now to reload");
        if (gState->controller) {
            gState->controller->put_IsVisible(FALSE);
        }
        layoutErrorOverlay(gState->hwnd);
        ShowWindow(gState->errorOverlayHwnd, SW_SHOW);
        if (GetActiveWindow() == gState->hwnd) {
            SetFocus(gState->errorRetryBtnHwnd);
        }
    }
}

void setPictureInPictureMode(HWND hwnd, bool enable);
void updateWindowTitle();

void leavePageFullscreen() {
    if (!gState || !gState->webview) return;
    BOOL containsFs = FALSE;
    if (SUCCEEDED(gState->webview->get_ContainsFullScreenElement(&containsFs)) && containsFs) {
        gState->webview->ExecuteScript(
            L"if (document.fullscreenElement && typeof document.exitFullscreen === 'function') { try { document.exitFullscreen(); } catch (e) {} }",
            nullptr
        );
    }
}

void handleSplashTimeout() {
    if (!gState || !gState->hwnd || gState->splashDismissed) return;
    bool errorVisible = gState->errorOverlayHwnd && IsWindowVisible(gState->errorOverlayHwnd);
    if (!cinejoy::startup::keepSplash(gState->pageCommitted, errorVisible)) {
        dismissSplash();
        return;
    }
    if (!gState->splashTimedOut) {
        gState->splashTimedOut = true;
        SetTimer(
            gState->hwnd,
            kSplashTimeoutTimerId,
            cinejoy::startup::kSlowLoadMs - cinejoy::startup::kSplashTimeoutMs,
            nullptr
        );
        if (gState->splashHwnd) {
            InvalidateRect(gState->splashHwnd, nullptr, FALSE);
        }
        return;
    }
    std::wstring target = gState->lastFailedUrl;
    showErrorOverlay(target, cinejoy::startup::kSlowMessage, false, true);
    gState->slowNoticeShown = true;
}

void handlePageCommitted() {
    if (!gState) return;
    gState->pageCommitted = true;
    if (gState->splashTimedOut) {
        dismissSplash();
    }
    if (gState->slowNoticeShown) {
        hideErrorOverlay();
    }
}

VOID NETIOAPI_API_ onAddressChanged(PVOID context, PMIB_UNICASTIPADDRESS_ROW, MIB_NOTIFICATION_TYPE type) {
    if (type == MibAddInstance || type == MibParameterNotification) {
        PostMessageW(static_cast<HWND>(context), WM_APP_ADDRESS_CHANGED, 0, 0);
    }
}

void startAddressWatch(HWND hwnd) {
    if (!gState || gState->addressChangeHandle) return;
    HANDLE handle = nullptr;
    if (NotifyUnicastIpAddressChange(AF_UNSPEC, onAddressChanged, hwnd, FALSE, &handle) == NO_ERROR) {
        gState->addressChangeHandle = handle;
    }
}

void stopAddressWatch() {
    if (!gState || !gState->addressChangeHandle) return;
    CancelMibChangeNotify2(gState->addressChangeHandle);
    gState->addressChangeHandle = nullptr;
}

void setBorderlessFullscreen(HWND hwnd, bool enable) {
    if (!gState) return;
    if (IsIconic(hwnd)) {
        if (!enable && gState->isBorderlessFullscreen) {
            gState->pendingExitFullscreen = true;
        }
        return;
    }
    if (gState->isBorderlessFullscreen == enable) return;
    if (enable && gState->isPipMode) {
        setPictureInPictureMode(hwnd, false);
    }
    DWORD style = static_cast<DWORD>(GetWindowLongW(hwnd, GWL_STYLE));
    if (enable) {
        MONITORINFO mi{sizeof(MONITORINFO)};
        if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mi)) {
            return;
        }
        GetWindowPlacement(hwnd, &gState->savedPlacement);
        SetWindowLongW(hwnd, GWL_STYLE, (style & ~(WS_OVERLAPPEDWINDOW | WS_MAXIMIZE)) | WS_POPUP | WS_VISIBLE);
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
        gState->pendingExitFullscreen = false;
    } else {
        SetWindowLongW(hwnd, GWL_STYLE, cinejoy::window_modes::windowedStyle(style));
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
        gState->pendingExitFullscreen = false;
        leavePageFullscreen();
    }
    resizeWebView();
}

void hideDownloadNote() {
    if (!gState) return;
    if (gState->hwnd) {
        KillTimer(gState->hwnd, kDownloadNoteTimerId);
    }
#ifdef __ICoreWebView2_9_INTERFACE_DEFINED__
    ComPtr<ICoreWebView2_9> webview9;
    if (gState->webview && SUCCEEDED(gState->webview.As(&webview9)) && webview9) {
        webview9->CloseDefaultDownloadDialog();
    }
#endif
}

void setPictureInPictureMode(HWND hwnd, bool enable) {
    if (!gState || !hwnd || !IsWindow(hwnd) || IsIconic(hwnd)) return;
    if (gState->isPipMode == enable) return;
    if (enable) {
        hideDownloadNote();
        bool fromFullscreen = gState->isBorderlessFullscreen;
        gState->prePipPlacement.length = sizeof(WINDOWPLACEMENT);
        gState->prePipStyle = static_cast<DWORD>(GetWindowLongW(hwnd, GWL_STYLE));
        if (fromFullscreen) {
            gState->prePipPlacement = gState->savedPlacement;
            gState->prePipStyle = cinejoy::window_modes::windowedStyle(gState->prePipStyle);
            gState->isBorderlessFullscreen = false;
            gState->pendingExitFullscreen = false;
        } else {
            GetWindowPlacement(hwnd, &gState->prePipPlacement);
        }
        gState->prePipExStyle = static_cast<DWORD>(GetWindowLongW(hwnd, GWL_EXSTYLE));
        gState->isPipMode = true;
        DWORD pipStyle = cinejoy::window_modes::pipWindowStyle(gState->prePipStyle);
        DWORD pipExStyle = (gState->prePipExStyle | WS_EX_TOPMOST | WS_EX_TOOLWINDOW);
        SetWindowLongW(hwnd, GWL_STYLE, pipStyle);
        SetWindowLongW(hwnd, GWL_EXSTYLE, pipExStyle);
        MONITORINFO mi{sizeof(MONITORINFO)};
        RECT workArea{0, 0, 1280, 720};
        if (GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi)) {
            workArea = mi.rcWork;
        }
        UINT dpi = getWindowDpiSafe(hwnd);
        SIZE pipSize = cinejoy::window_modes::outerSize(
            MulDiv(480, static_cast<int>(dpi), 96),
            MulDiv(270, static_cast<int>(dpi), 96),
            pipStyle,
            pipExStyle,
            dpi
        );
        int pipW = static_cast<int>(pipSize.cx);
        int pipH = static_cast<int>(pipSize.cy);
        int margin = MulDiv(24, static_cast<int>(dpi), 96);
        int pipX = std::max(workArea.left, workArea.right - pipW - margin);
        int pipY = std::max(workArea.top, workArea.bottom - pipH - margin);
        SetWindowPos(hwnd, HWND_TOPMOST, pipX, pipY, pipW, pipH, SWP_FRAMECHANGED | SWP_SHOWWINDOW);
        if (fromFullscreen) {
            leavePageFullscreen();
        }
        if (gState->webview) {
            gState->webview->ExecuteScript(
                L"if (window.__cinejoySetPipActive) { window.__cinejoySetPipActive(true); }",
                nullptr
            );
        }
    } else {
        gState->isPipMode = false;
        SetWindowLongW(hwnd, GWL_STYLE, gState->prePipStyle);
        SetWindowLongW(hwnd, GWL_EXSTYLE, gState->prePipExStyle);
        SetWindowPlacement(hwnd, &gState->prePipPlacement);
        SetWindowPos(
            hwnd,
            HWND_NOTOPMOST,
            0,
            0,
            0,
            0,
            SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED | SWP_SHOWWINDOW
        );
        if (gState->webview) {
            gState->webview->ExecuteScript(
                L"if (window.__cinejoySetPipActive) { window.__cinejoySetPipActive(false); }",
                nullptr
            );
        }
    }
    resizeWebView();
    updateWindowTitle();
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
    } else if (gState->isPipMode) {
        SetWindowTextW(gState->hwnd, L"CineJoy - Esc to go back");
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
    cinejoy::updater::UpdateSource src = cinejoy::updater::UpdateSource::None;
    std::string latestVer;
    uint64_t checkedMs = 0ULL;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        autoEnabled = gState->autoUpdateEnabled;
        src = gState->lastUpdateSource;
        latestVer = gState->lastLatestVersion;
        checkedMs = gState->lastUpdateCheckedAtMs;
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
    const wchar_t* script = autoEnabled
        ? L"if (window.__cinejoySyncNativeAutoUpdate) { window.__cinejoySyncNativeAutoUpdate(true); }"
        : L"if (window.__cinejoySyncNativeAutoUpdate) { window.__cinejoySyncNativeAutoUpdate(false); }";
    gState->webview->ExecuteScript(script, nullptr);
    std::string stateJson = cinejoy::updater::buildSyncUpdateStateJson(
        autoEnabled,
        CINEJOY_VERSION,
        latestVer,
        src,
        checkedMs
    );
    std::wstring stateScript = L"if (window.__cinejoySyncUpdateState) { window.__cinejoySyncUpdateState(";
    stateScript += cinejoy::win_updater::utf8ToWide(stateJson);
    stateScript += L"); }";
    gState->webview->ExecuteScript(stateScript.c_str(), nullptr);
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

std::string generateBridgeTokenHex() {
    unsigned char bytes[32] = {};
    if (BCryptGenRandom(nullptr, bytes, static_cast<ULONG>(sizeof(bytes)), BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) {
        return {};
    }
    static constexpr char kHex[] = "0123456789abcdef";
    std::string out;
    out.reserve(64);
    for (unsigned char b : bytes) {
        out.push_back(kHex[(b >> 4) & 0x0F]);
        out.push_back(kHex[b & 0x0F]);
    }
    return out;
}

void pushBridgeTokenToWeb() {
    if (!gState || !gState->webview || gState->updateCancel.shuttingDown.load()) {
        return;
    }
    if (gState->currentBridgeToken.size() != 64 || !isCurrentWebViewCineJoyOrigin()) {
        return;
    }
    std::wstring script = L"if (window.__cinejoySetBridgeToken) { window.__cinejoySetBridgeToken(\"";
    script += cinejoy::win_updater::utf8ToWide(gState->currentBridgeToken);
    script += L"\"); }";
    gState->webview->ExecuteScript(script.c_str(), nullptr);
}

void resetWebApplyState() {
    if (!gState || !gState->webview || gState->updateCancel.shuttingDown.load() || !isCurrentWebViewCineJoyOrigin()) {
        return;
    }
    gState->webview->ExecuteScript(
        L"if (window.__cinejoyResetApplyState) { window.__cinejoyResetApplyState(); }",
        nullptr
    );
}

bool hasRecentNativeUserInput(HWND hwnd) {
    if (!gState) {
        return false;
    }
    uint64_t nowMs = GetTickCount64();
    if (cinejoy::updater::BridgeAuthValidator::isRecentUserGesture(gState->lastNativeUserInputTickMs, nowMs)) {
        return true;
    }
    if (!hwnd || !IsWindow(hwnd) || GetForegroundWindow() != hwnd) {
        return false;
    }
    LASTINPUTINFO lii{};
    lii.cbSize = sizeof(lii);
    if (!GetLastInputInfo(&lii)) {
        return false;
    }
    DWORD elapsedMs = GetTickCount() - lii.dwTime;
    return elapsedMs <= 2500u;
}

void executeConfirmedApplyUpdate(HWND hwnd) {
    if (!gState) {
        return;
    }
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
    if (postRestart && hwnd && IsWindow(hwnd)) {
        updateWindowTitle();
        PostMessageW(hwnd, WM_APP_APPLY_UPDATE_RESTART, 0, 0);
    } else if (isDownloadMode && !releaseUrl.empty() &&
               cinejoy::updater::isAllowedReleasePageUrl(cinejoy::win_updater::wideToUtf8(releaseUrl))) {
        ShellExecuteW(hwnd, L"open", releaseUrl.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
    }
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

    auto parsedOpt = cinejoy::updater::parseJson(rawJson);
    if (!parsedOpt || !parsedOpt->isObject()) {
        return;
    }
    const auto* tokenField = parsedOpt->getField("token");
    auto providedToken = tokenField ? tokenField->asString() : std::nullopt;
    std::string topSource = gState->currentMainFrameSource;
    if (topSource.empty()) {
        topSource = senderUrlUtf8;
    }
    if (!cinejoy::updater::BridgeAuthValidator::validateBridgeMessage(
            providedToken ? std::string_view(*providedToken) : std::string_view{},
            gState->currentBridgeToken,
            topSource,
            senderUrlUtf8)) {
        return;
    }
    const auto* typeField = parsedOpt->getField("type");
    auto msgType = typeField ? typeField->asString() : std::nullopt;
    if (!msgType) {
        return;
    }
    if (*msgType == "contentReady") {
        cancelBlankWatchdog();
        gState->blankReloadAttemptedUrl.clear();
        dismissSplash();
        syncNativeAutoUpdateStateToWeb();
        pushUpdateBannerIfReady();
    } else if (*msgType == "routeChanged") {
        cancelBlankWatchdog();
        pushUpdateBannerIfReady();
        if (gState->isPipMode) {
            const auto* urlField = parsedOpt->getField("url");
            auto urlStr = urlField ? urlField->asString() : std::nullopt;
            const std::string& checkUrl = urlStr ? *urlStr : gState->currentMainFrameSource;
            if (checkUrl.find("/watch/") == std::string::npos) {
                setPictureInPictureMode(gState->hwnd, false);
            }
        }
    } else if (*msgType == "checkForUpdatesNow") {
        triggerManualUpdateCheck(gState->hwnd);
    } else if (*msgType == "openBetaSite") {
        if (hasRecentNativeUserInput(gState->hwnd)) {
            ShellExecuteW(gState->hwnd, L"open", cinejoy::updater::kBetaSiteUrl, nullptr, nullptr, SW_SHOWNORMAL);
        }
    } else if (*msgType == "applyUpdateNow") {
        if (!hasRecentNativeUserInput(gState->hwnd)) {
            resetWebApplyState();
            return;
        }
        bool busy = false;
        {
            std::lock_guard<std::mutex> lock(gState->updateMutex);
            busy = gState->isConfirmDialogOpen || gState->isRestartingForUpdate;
        }
        if (busy || !gState->hwnd || !IsWindow(gState->hwnd)) {
            resetWebApplyState();
            return;
        }
        PostMessageW(gState->hwnd, WM_APP_CONFIRM_APPLY_UPDATE, 0, 0);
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
        if (!enabledVal.has_value()) {
            return;
        }
        if (!hasRecentNativeUserInput(gState->hwnd)) {
            syncNativeAutoUpdateStateToWeb();
            return;
        }
        bool busy = false;
        {
            std::lock_guard<std::mutex> lock(gState->updateMutex);
            busy = gState->isConfirmDialogOpen;
        }
        if (busy || !gState->hwnd || !IsWindow(gState->hwnd)) {
            syncNativeAutoUpdateStateToWeb();
            return;
        }
        PostMessageW(gState->hwnd, WM_APP_CONFIRM_AUTO_UPDATE, *enabledVal ? 1 : 0, 0);
    } else if (*msgType == "toggleFullscreen") {
        setBorderlessFullscreen(gState->hwnd, !gState->isBorderlessFullscreen);
    } else if (*msgType == "exitNativeFullscreen") {
        setBorderlessFullscreen(gState->hwnd, false);
    } else if (*msgType == "enterPictureInPicture") {
        if (hasRecentNativeUserInput(gState->hwnd) &&
            gState->currentMainFrameSource.find("/watch/") != std::string::npos) {
            setPictureInPictureMode(gState->hwnd, true);
        }
    } else if (*msgType == "exitPictureInPicture") {
        setPictureInPictureMode(gState->hwnd, false);
    } else if (*msgType == "togglePictureInPicture") {
        if (gState->isPipMode) {
            setPictureInPictureMode(gState->hwnd, false);
        } else if (hasRecentNativeUserInput(gState->hwnd) &&
                   gState->currentMainFrameSource.find("/watch/") != std::string::npos) {
            setPictureInPictureMode(gState->hwnd, true);
        }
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
    cancelBlankWatchdog();
    gState->webViewGeneration++;
    gState->isWebViewSuspended = false;
    gState->envCreateInFlight = false;
    gState->pendingEnvInitErrorHr.reset();
    if (gState->webview) {
        gState->webview->remove_NavigationStarting(gState->navStartingToken);
        gState->webview->remove_FrameNavigationStarting(gState->frameNavStartingToken);
        gState->webview->remove_WebResourceRequested(gState->webResourceRequestedToken);
        gState->webview->remove_PermissionRequested(gState->permissionRequestedToken);
        gState->webview->remove_ScriptDialogOpening(gState->scriptDialogToken);
        gState->webview->remove_ContainsFullScreenElementChanged(gState->fullScreenToken);
        gState->webview->remove_NewWindowRequested(gState->newWindowToken);
        gState->webview->remove_NavigationCompleted(gState->navCompletedToken);
        gState->webview->remove_WebMessageReceived(gState->webMessageToken);
        gState->webview->remove_ProcessFailed(gState->processFailedToken);
        gState->webview->remove_SourceChanged(gState->sourceChangedToken);
        gState->webview->remove_ContentLoading(gState->contentLoadingToken);
#ifdef __ICoreWebView2_2_INTERFACE_DEFINED__
        ComPtr<ICoreWebView2_2> webview2;
        if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&webview2))) && webview2) {
            webview2->remove_DOMContentLoaded(gState->domContentLoadedToken);
        }
#endif
#ifdef __ICoreWebView2_9_INTERFACE_DEFINED__
        ComPtr<ICoreWebView2_9> webview9;
        if (SUCCEEDED(gState->webview.As(&webview9)) && webview9) {
            webview9->remove_IsDefaultDownloadDialogOpenChanged(gState->downloadNoteToken);
        }
#endif
        gState->webview.Reset();
    }
    gState->currentBridgeToken.clear();
    gState->currentMainFrameSource.clear();
    if (gState->controller) {
        gState->controller->remove_AcceleratorKeyPressed(gState->accelKeyToken);
        gState->controller->Close();
        gState->controller.Reset();
    }
    gState->env.Reset();
}

void cancelBlankWatchdog() {
    if (!gState) return;
    if (gState->hwnd) {
        KillTimer(gState->hwnd, kBlankWatchdogTimerId);
    }
    gState->blankWatchdogGeneration++;
}

void scheduleBlankWatchdog(HWND hwnd, const std::wstring& expectedUrl) {
    cancelBlankWatchdog();
    if (!gState || !IsWindow(hwnd) || gState->isWindowMinimized) return;
    if (expectedUrl.empty() || expectedUrl == L"about:blank" || expectedUrl.find(L"/watch/") != std::wstring::npos) {
        return;
    }
    if (!cinejoy::adblock::isCineJoyHttpsUrl(cinejoy::win_updater::wideToUtf8(expectedUrl))) {
        return;
    }
    if (gState->errorOverlayHwnd && IsWindowVisible(gState->errorOverlayHwnd)) {
        return;
    }
    SetTimer(hwnd, kBlankWatchdogTimerId, kBlankWatchdogDelayMs, nullptr);
}

void checkBlankPageTimer(HWND hwnd) {
    if (!gState || !gState->webview || !IsWindow(hwnd) || gState->isWindowMinimized) return;
    if (gState->errorOverlayHwnd && IsWindowVisible(gState->errorOverlayHwnd)) return;
    LPWSTR rawSrc = nullptr;
    if (FAILED(gState->webview->get_Source(&rawSrc)) || rawSrc == nullptr) return;
    std::wstring currentUrl(rawSrc);
    CoTaskMemFree(rawSrc);
    if (currentUrl.empty() || currentUrl == L"about:blank" || currentUrl.find(L"/watch/") != std::wstring::npos) {
        return;
    }
    if (!cinejoy::adblock::isCineJoyHttpsUrl(cinejoy::win_updater::wideToUtf8(currentUrl))) {
        return;
    }
    const uint64_t expectedGen = gState->blankWatchdogGeneration;
    const uint64_t expectedWebGen = gState->webViewGeneration;
    auto stateRef = gState;
    gState->webview->ExecuteScript(
        kBlankPageScript,
        Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
            [stateRef, hwnd, currentUrl, expectedGen, expectedWebGen](HRESULT hr, LPCWSTR resultJson) -> HRESULT {
                if (FAILED(hr) || resultJson == nullptr || !stateRef || stateRef->updateCancel.shuttingDown.load()) {
                    return S_OK;
                }
                if (expectedGen != stateRef->blankWatchdogGeneration || expectedWebGen != stateRef->webViewGeneration) {
                    return S_OK;
                }
                if (!stateRef->webview || !IsWindow(hwnd) || stateRef->isWindowMinimized) {
                    return S_OK;
                }
                if (std::wstring_view(resultJson) != L"\"blank\"") {
                    if (stateRef->blankReloadAttemptedUrl == currentUrl) {
                        stateRef->blankReloadAttemptedUrl.clear();
                    }
                    return S_OK;
                }
                LPWSTR latestRaw = nullptr;
                std::wstring latestUrl;
                if (SUCCEEDED(stateRef->webview->get_Source(&latestRaw)) && latestRaw != nullptr) {
                    latestUrl = latestRaw;
                    CoTaskMemFree(latestRaw);
                }
                if (latestUrl != currentUrl || latestUrl.find(L"/watch/") != std::wstring::npos) {
                    return S_OK;
                }
                if (stateRef->blankReloadAttemptedUrl == currentUrl) {
                    showErrorOverlay(currentUrl, L"This page did not finish loading.", false);
                    return S_OK;
                }
                stateRef->blankReloadAttemptedUrl = currentUrl;
                stateRef->webview->CallDevToolsProtocolMethod(L"Network.clearBrowserCache", L"{}", nullptr);
                stateRef->webview->ExecuteScript(
                    L"(function(){try{if(window.caches&&caches.keys){caches.keys().then(function(n){for(var i=0;i<n.length;i++)caches.delete(n[i]);});}if(navigator.serviceWorker&&navigator.serviceWorker.getRegistrations){navigator.serviceWorker.getRegistrations().then(function(r){for(var j=0;j<r.length;j++)r[j].unregister();});}}catch(e){}})()",
                    Callback<ICoreWebView2ExecuteScriptCompletedHandler>(
                        [stateRef, expectedWebGen](HRESULT, LPCWSTR) -> HRESULT {
                            if (stateRef && expectedWebGen == stateRef->webViewGeneration && stateRef->webview) {
                                stateRef->webview->Reload();
                            }
                            return S_OK;
                        }
                    ).Get()
                );
                return S_OK;
            }
        ).Get()
    );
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
            if (gState && gState->splashTimedOut) {
                int noticeTop = logoTop + targetLogoH + gap + barH + gap;
                RECT noticeRc{0, noticeTop, w, h};
                HGDIOBJ prevFont = gState->bodyFont ? SelectObject(hdc, gState->bodyFont) : nullptr;
                SetBkMode(hdc, TRANSPARENT);
                SetTextColor(hdc, RGB(184, 184, 184));
                DrawTextW(hdc, cinejoy::startup::kSlowMessage, -1, &noticeRc, DT_CENTER | DT_TOP | DT_WORDBREAK | DT_NOPREFIX);
                if (prevFont) {
                    SelectObject(hdc, prevFont);
                }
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
                    popup->webview->remove_WebResourceRequested(popup->webResourceRequestedToken);
                    popup->webview->remove_PermissionRequested(popup->permissionRequestedToken);
                    popup->webview->remove_ScriptDialogOpening(popup->scriptDialogToken);
                    popup->webview->remove_NavigationCompleted(popup->navCompletedToken);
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

struct PromptDialogState {
    HWND editHwnd = nullptr;
    std::wstring result;
    bool accepted = false;
    bool finished = false;
};

LRESULT CALLBACK promptWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    auto* st = reinterpret_cast<PromptDialogState*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    switch (msg) {
        case WM_COMMAND:
            if (LOWORD(wParam) == kPromptOkId && st) {
                int len = st->editHwnd ? GetWindowTextLengthW(st->editHwnd) : 0;
                if (len > 0 && st->editHwnd) {
                    st->result.resize(static_cast<size_t>(len) + 1);
                    int got = GetWindowTextW(st->editHwnd, st->result.data(), len + 1);
                    st->result.resize(got >= 0 ? static_cast<size_t>(got) : 0);
                }
                st->accepted = true;
                st->finished = true;
                DestroyWindow(hwnd);
                return 0;
            }
            if (LOWORD(wParam) == kPromptCancelId && st) {
                st->accepted = false;
                st->finished = true;
                DestroyWindow(hwnd);
                return 0;
            }
            break;
        case WM_CLOSE:
            if (st) {
                st->accepted = false;
                st->finished = true;
            }
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            if (st) {
                st->finished = true;
            }
            break;
        default:
            break;
    }
    return DefWindowProcW(hwnd, msg, wParam, lParam);
}

bool showHostPromptDialog(
    HWND owner,
    const std::wstring& title,
    const std::wstring& prompt,
    const std::wstring& defaultValue,
    std::wstring& outValue
) {
    UINT dpi = getWindowDpiSafe(owner);
    auto dip = [dpi](int v) { return MulDiv(v, static_cast<int>(dpi), 96); };
    int dlgW = dip(380);
    int dlgH = dip(170);
    RECT ownerRc{};
    if (owner && GetWindowRect(owner, &ownerRc)) {
    } else {
        SystemParametersInfoW(SPI_GETWORKAREA, 0, &ownerRc, 0);
    }
    int x = ownerRc.left + std::max(0, static_cast<int>((ownerRc.right - ownerRc.left - dlgW) / 2));
    int y = ownerRc.top + std::max(0, static_cast<int>((ownerRc.bottom - ownerRc.top - dlgH) / 2));

    PromptDialogState st{};
    HWND dlg = CreateWindowExW(
        WS_EX_DLGMODALFRAME,
        kPromptClassName,
        title.c_str(),
        WS_POPUP | WS_CAPTION | WS_SYSMENU | WS_VISIBLE,
        x, y, dlgW, dlgH,
        owner,
        nullptr,
        GetModuleHandleW(nullptr),
        nullptr
    );
    if (!dlg) return false;
    applyDarkTitlebar(dlg);
    SetWindowLongPtrW(dlg, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(&st));

    HFONT font = (gState && gState->bodyFont) ? gState->bodyFont : reinterpret_cast<HFONT>(GetStockObject(DEFAULT_GUI_FONT));
    HWND lbl = CreateWindowExW(0, L"STATIC", prompt.c_str(), WS_CHILD | WS_VISIBLE,
        dip(16), dip(14), dlgW - dip(44), dip(36), dlg, nullptr, GetModuleHandleW(nullptr), nullptr);
    st.editHwnd = CreateWindowExW(WS_EX_CLIENTEDGE, L"EDIT", defaultValue.c_str(),
        WS_CHILD | WS_VISIBLE | ES_AUTOHSCROLL | WS_TABSTOP,
        dip(16), dip(54), dlgW - dip(44), dip(26), dlg, reinterpret_cast<HMENU>(static_cast<INT_PTR>(kPromptEditId)),
        GetModuleHandleW(nullptr), nullptr);
    HWND okBtn = CreateWindowExW(0, L"BUTTON", L"OK", WS_CHILD | WS_VISIBLE | BS_DEFPUSHBUTTON | WS_TABSTOP,
        dlgW - dip(184), dlgH - dip(78), dip(76), dip(28), dlg, reinterpret_cast<HMENU>(static_cast<INT_PTR>(kPromptOkId)),
        GetModuleHandleW(nullptr), nullptr);
    HWND cancelBtn = CreateWindowExW(0, L"BUTTON", L"Cancel", WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON | WS_TABSTOP,
        dlgW - dip(100), dlgH - dip(78), dip(76), dip(28), dlg, reinterpret_cast<HMENU>(static_cast<INT_PTR>(kPromptCancelId)),
        GetModuleHandleW(nullptr), nullptr);
    SendMessageW(lbl, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);
    SendMessageW(st.editHwnd, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);
    SendMessageW(okBtn, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);
    SendMessageW(cancelBtn, WM_SETFONT, reinterpret_cast<WPARAM>(font), TRUE);

    if (owner) EnableWindow(owner, FALSE);
    SetFocus(st.editHwnd);
    MSG msg{};
    bool quitSeen = false;
    while (!st.finished && IsWindow(dlg)) {
        BOOL got = GetMessageW(&msg, nullptr, 0, 0);
        if (got <= 0) {
            quitSeen = (got == 0);
            break;
        }
        if (msg.message == WM_KEYDOWN && msg.wParam == VK_ESCAPE) {
            SendMessageW(dlg, WM_CLOSE, 0, 0);
            continue;
        }
        if (msg.message == WM_KEYDOWN && msg.wParam == VK_RETURN) {
            int pressed = GetFocus() == cancelBtn ? kPromptCancelId : kPromptOkId;
            SendMessageW(dlg, WM_COMMAND, MAKEWPARAM(pressed, BN_CLICKED), 0);
            continue;
        }
        if (msg.message == WM_KEYDOWN && msg.wParam == VK_TAB && (msg.hwnd == dlg || IsChild(dlg, msg.hwnd)) && IsDialogMessageW(dlg, &msg)) {
            continue;
        }
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    if (IsWindow(dlg)) {
        SetWindowLongPtrW(dlg, GWLP_USERDATA, 0);
        DestroyWindow(dlg);
    }
    if (owner && IsWindow(owner)) {
        EnableWindow(owner, TRUE);
        SetForegroundWindow(owner);
    }
    if (quitSeen) {
        PostQuitMessage(static_cast<int>(msg.wParam));
    }
    if (st.accepted) {
        outValue = st.result;
    }
    return st.accepted;
}

std::wstring extractDialogHostTitle(LPCWSTR rawUri) {
    if (rawUri != nullptr && *rawUri != L'\0') {
        cinejoy::adblock::ParsedUrlParts parts;
        if (cinejoy::adblock::parseUrlParts(cinejoy::win_updater::wideToUtf8(rawUri), parts) && !parts.host.empty()) {
            return cinejoy::win_updater::utf8ToWide(parts.host);
        }
    }
    return L"External page";
}

void attachAdblockAndNavPolicies(
    HWND hostHwnd,
    ICoreWebView2Environment* env,
    ICoreWebView2* wv,
    bool isPopup,
    EventRegistrationToken& outNavToken,
    EventRegistrationToken& outFrameNavToken,
    EventRegistrationToken& outWebResourceToken,
    EventRegistrationToken& outPermissionToken,
    EventRegistrationToken& outScriptDialogToken,
    EventRegistrationToken* outNewWindowToken = nullptr
) {
    ComPtr<ICoreWebView2Settings> settings;
    if (SUCCEEDED(wv->get_Settings(&settings)) && settings) {
        settings->put_IsScriptEnabled(TRUE);
        settings->put_IsWebMessageEnabled(isPopup ? FALSE : TRUE);
        settings->put_AreDefaultScriptDialogsEnabled(FALSE);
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
#ifdef __ICoreWebView2Settings8_INTERFACE_DEFINED__
        ComPtr<ICoreWebView2Settings8> settings8;
        if (SUCCEEDED(settings->QueryInterface(IID_PPV_ARGS(&settings8))) && settings8) {
            settings8->put_IsReputationCheckingRequired(FALSE);
        }
#endif
    }

#ifdef __ICoreWebView2_13_INTERFACE_DEFINED__
    ComPtr<ICoreWebView2_13> wv13;
    if (SUCCEEDED(wv->QueryInterface(IID_PPV_ARGS(&wv13))) && wv13) {
        ComPtr<ICoreWebView2Profile> profile;
        if (SUCCEEDED(wv13->get_Profile(&profile)) && profile) {
#ifdef __ICoreWebView2Profile3_INTERFACE_DEFINED__
            ComPtr<ICoreWebView2Profile3> profile3;
            if (SUCCEEDED(profile.As(&profile3)) && profile3) {
                profile3->put_PreferredTrackingPreventionLevel(COREWEBVIEW2_TRACKING_PREVENTION_LEVEL_BALANCED);
            }
#endif
        }
    }
#endif

    wv->AddWebResourceRequestedFilter(L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT);
    for (const std::string& pattern : cinejoy::adblock::resourceFilterPatterns()) {
        wv->AddWebResourceRequestedFilter(
            cinejoy::win_updater::utf8ToWide(pattern).c_str(),
            COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL
        );
    }
    ComPtr<ICoreWebView2Environment> envRef(env);
    wv->add_WebResourceRequested(
        Callback<ICoreWebView2WebResourceRequestedEventHandler>(
            [envRef](ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
                if (!args || !envRef) {
                    return S_OK;
                }
                ComPtr<ICoreWebView2WebResourceRequest> req;
                if (FAILED(args->get_Request(&req)) || !req) {
                    return S_OK;
                }
                LPWSTR rawUri = nullptr;
                if (FAILED(req->get_Uri(&rawUri)) || rawUri == nullptr) {
                    return S_OK;
                }
                std::string uriUtf8 = cinejoy::win_updater::wideToUtf8(rawUri);
                CoTaskMemFree(rawUri);

                bool shouldBlock = cinejoy::adblock::isBlockedUrl(uriUtf8);
                if (!shouldBlock) {
                    COREWEBVIEW2_WEB_RESOURCE_CONTEXT ctx = COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL;
                    if (SUCCEEDED(args->get_ResourceContext(&ctx)) && ctx == COREWEBVIEW2_WEB_RESOURCE_CONTEXT_DOCUMENT) {
                        ComPtr<ICoreWebView2HttpRequestHeaders> hdrs;
                        if (SUCCEEDED(req->get_Headers(&hdrs)) && hdrs) {
                            LPWSTR rawDest = nullptr;
                            if (SUCCEEDED(hdrs->GetHeader(L"Sec-Fetch-Dest", &rawDest)) && rawDest != nullptr) {
                                std::string dest = cinejoy::adblock::toLowerAscii(cinejoy::win_updater::wideToUtf8(rawDest));
                                CoTaskMemFree(rawDest);
                                if ((dest == "iframe" || dest == "frame" || dest == "fencedframe") &&
                                    !cinejoy::adblock::isAllowedNavigationUrl(uriUtf8, false)) {
                                    shouldBlock = true;
                                }
                            }
                        }
                    }
                }
                if (shouldBlock) {
                    ComPtr<IStream> emptyStream;
                    emptyStream.Attach(SHCreateMemStream(nullptr, 0));
                    ComPtr<ICoreWebView2WebResourceResponse> resp;
                    if (SUCCEEDED(envRef->CreateWebResourceResponse(
                            emptyStream.Get(),
                            403,
                            L"Forbidden",
                            L"Content-Type: text/plain; charset=utf-8",
                            &resp)) && resp) {
                        args->put_Response(resp.Get());
                    }
                }
                return S_OK;
            }
        ).Get(),
        &outWebResourceToken
    );

    wv->add_NavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [isPopup](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
                LPWSTR rawUri = nullptr;
                if (FAILED(args->get_Uri(&rawUri)) || rawUri == nullptr) {
                    args->put_Cancel(TRUE);
                    return S_OK;
                }
                std::string uriUtf8 = cinejoy::win_updater::wideToUtf8(rawUri);
                CoTaskMemFree(rawUri);
                BOOL isUserInitiated = FALSE;
                if (!isPopup && cinejoy::adblock::isContactMail(uriUtf8) &&
                    SUCCEEDED(args->get_IsUserInitiated(&isUserInitiated)) && isUserInitiated) {
                    ShellExecuteW(gState ? gState->hwnd : nullptr, L"open", L"mailto:contact@cinejoy.pk", nullptr, nullptr, SW_SHOWNORMAL);
                }
                if (!cinejoy::adblock::isAllowedNavigationUrl(uriUtf8, true)) {
                    args->put_Cancel(TRUE);
                } else if (!isPopup) {
                    cancelBlankWatchdog();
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
                    bool allowedOrigin = false;
                    LPWSTR rawUri = nullptr;
                    if (SUCCEEDED(args->get_Uri(&rawUri)) && rawUri != nullptr) {
                        allowedOrigin = cinejoy::adblock::isAllowedNavigationUrl(
                            cinejoy::win_updater::wideToUtf8(rawUri),
                            false
                        );
                        CoTaskMemFree(rawUri);
                    }
                    if (allowedOrigin && SUCCEEDED(args->get_PermissionKind(&kind)) &&
                        kind == COREWEBVIEW2_PERMISSION_KIND_AUTOPLAY) {
                        args->put_State(COREWEBVIEW2_PERMISSION_STATE_ALLOW);
                    } else {
                        args->put_State(COREWEBVIEW2_PERMISSION_STATE_DENY);
                    }
                }
                return S_OK;
            }
        ).Get(),
        &outPermissionToken
    );

    wv->add_ScriptDialogOpening(
        Callback<ICoreWebView2ScriptDialogOpeningEventHandler>(
            [hostHwnd](ICoreWebView2*, ICoreWebView2ScriptDialogOpeningEventArgs* args) -> HRESULT {
                if (!args) return S_OK;
                LPWSTR rawUri = nullptr;
                std::wstring title = L"Page";
                if (SUCCEEDED(args->get_Uri(&rawUri)) && rawUri != nullptr) {
                    title = extractDialogHostTitle(rawUri);
                    CoTaskMemFree(rawUri);
                }
                COREWEBVIEW2_SCRIPT_DIALOG_KIND kind = COREWEBVIEW2_SCRIPT_DIALOG_KIND_ALERT;
                args->get_Kind(&kind);
                LPWSTR rawMsg = nullptr;
                std::wstring message;
                if (SUCCEEDED(args->get_Message(&rawMsg)) && rawMsg != nullptr) {
                    message = rawMsg;
                    CoTaskMemFree(rawMsg);
                }
                if (message.size() > 600u) {
                    message.resize(597u);
                    message += L"...";
                }
                if (kind == COREWEBVIEW2_SCRIPT_DIALOG_KIND_PROMPT) {
                    LPWSTR rawDef = nullptr;
                    std::wstring defVal;
                    if (SUCCEEDED(args->get_DefaultText(&rawDef)) && rawDef != nullptr) {
                        defVal = rawDef;
                        CoTaskMemFree(rawDef);
                    }
                    std::wstring typed;
                    if (showHostPromptDialog(hostHwnd, title, message, defVal, typed)) {
                        args->put_ResultText(typed.c_str());
                        args->Accept();
                    }
                } else if (kind == COREWEBVIEW2_SCRIPT_DIALOG_KIND_CONFIRM ||
                           kind == COREWEBVIEW2_SCRIPT_DIALOG_KIND_BEFOREUNLOAD) {
                    int choice = MessageBoxW(hostHwnd, message.c_str(), title.c_str(), MB_OKCANCEL | MB_ICONQUESTION);
                    if (choice == IDOK) {
                        args->Accept();
                    }
                } else {
                    MessageBoxW(hostHwnd, message.c_str(), title.c_str(), MB_OK | MB_ICONINFORMATION);
                    args->Accept();
                }
                return S_OK;
            }
        ).Get(),
        &outScriptDialogToken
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
    BOOL isUserInitiated = FALSE;
    if (FAILED(args->get_IsUserInitiated(&isUserInitiated)) || !isUserInitiated) {
        args->put_Handled(TRUE);
        return;
    }
    if (gState->openPopups.size() >= kMaxOpenPopups) {
        args->put_Handled(TRUE);
        return;
    }
    std::wstring initialTitle = L"CineJoy";
    LPWSTR rawUri = nullptr;
    if (SUCCEEDED(args->get_Uri(&rawUri)) && rawUri != nullptr) {
        std::string uriUtf8 = cinejoy::win_updater::wideToUtf8(rawUri);
        CoTaskMemFree(rawUri);
        std::string videoPage = cinejoy::adblock::youTubeVideoPage(uriUtf8);
        if (!videoPage.empty()) {
            args->put_Handled(TRUE);
            ShellExecuteW(gState->hwnd, L"open", cinejoy::win_updater::utf8ToWide(videoPage).c_str(), nullptr, nullptr, SW_SHOWNORMAL);
            return;
        }
        if (uriUtf8.empty() || !cinejoy::adblock::isAllowedNavigationUrl(uriUtf8, true)) {
            args->put_Handled(TRUE);
            return;
        }
        cinejoy::adblock::ParsedUrlParts parts;
        if (cinejoy::adblock::parseUrlParts(uriUtf8, parts) && !parts.host.empty()) {
            initialTitle = cinejoy::win_updater::utf8ToWide(parts.host);
        }
    } else {
        args->put_Handled(TRUE);
        return;
    }

    ComPtr<ICoreWebView2Deferral> deferral;
    if (FAILED(args->GetDeferral(&deferral)) || !deferral) {
        args->put_Handled(TRUE);
        return;
    }

    UINT dpi = getWindowDpiSafe(gState->hwnd);
    int popW = MulDiv(540, static_cast<int>(dpi), 96);
    int popH = MulDiv(660, static_cast<int>(dpi), 96);

    HWND popupHwnd = CreateWindowExW(
        0,
        kPopupClassName,
        initialTitle.c_str(),
        WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        popW,
        popH,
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
    ShowWindow(popupHwnd, SW_SHOW);

    auto* popupState = new PopupWindowState();
    popupState->hwnd = popupHwnd;
    SetWindowLongPtrW(popupHwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(popupState));
    gState->openPopups.push_back(popupHwnd);

    ComPtr<ICoreWebView2NewWindowRequestedEventArgs> argsRef(args);
    HRESULT ctrlInitHr = gState->env->CreateCoreWebView2Controller(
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
                    popupHwnd,
                    gState->env.Get(),
                    livePopup->webview.Get(),
                    true,
                    livePopup->navStartingToken,
                    livePopup->frameNavStartingToken,
                    livePopup->webResourceRequestedToken,
                    livePopup->permissionRequestedToken,
                    livePopup->scriptDialogToken,
                    &livePopup->newWindowToken
                );

                livePopup->webview->add_NavigationCompleted(
                    Callback<ICoreWebView2NavigationCompletedEventHandler>(
                        [popupHwnd](ICoreWebView2* sender, ICoreWebView2NavigationCompletedEventArgs*) -> HRESULT {
                            if (IsWindow(popupHwnd) && sender) {
                                LPWSTR src = nullptr;
                                if (SUCCEEDED(sender->get_Source(&src)) && src != nullptr) {
                                    std::wstring host = extractDialogHostTitle(src);
                                    CoTaskMemFree(src);
                                    SetWindowTextW(popupHwnd, host.c_str());
                                }
                            }
                            return S_OK;
                        }
                    ).Get(),
                    &livePopup->navCompletedToken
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
    if (FAILED(ctrlInitHr)) {
        args->put_Handled(TRUE);
        deferral->Complete();
        DestroyWindow(popupHwnd);
    }
}

void handleMainProcessFailed(HWND hwnd, ICoreWebView2ProcessFailedEventArgs* args) {
    if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd)) {
        return;
    }
    COREWEBVIEW2_PROCESS_FAILED_KIND kind = COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED;
    if (args) {
        args->get_ProcessFailedKind(&kind);
    }

    switch (kind) {
        case COREWEBVIEW2_PROCESS_FAILED_KIND_GPU_PROCESS_EXITED:
        case COREWEBVIEW2_PROCESS_FAILED_KIND_UTILITY_PROCESS_EXITED:
        case COREWEBVIEW2_PROCESS_FAILED_KIND_PPAPI_PLUGIN_PROCESS_EXITED:
        case COREWEBVIEW2_PROCESS_FAILED_KIND_PPAPI_BROKER_PROCESS_EXITED:
        case COREWEBVIEW2_PROCESS_FAILED_KIND_SANDBOX_HELPER_PROCESS_EXITED:
        case COREWEBVIEW2_PROCESS_FAILED_KIND_FRAME_RENDER_PROCESS_EXITED:
            return;
        case COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED:
        case COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_EXITED:
        case COREWEBVIEW2_PROCESS_FAILED_KIND_RENDER_PROCESS_UNRESPONSIVE:
        default:
            break;
    }

    uint64_t now = GetTickCount64();
    if (now - gState->crashWindowStartMs > kCrashWindowMs) {
        gState->crashWindowStartMs = now;
        gState->crashRecoveryCount = 0;
    }
    gState->crashRecoveryCount++;

    closeAllOpenPopups();

    if (gState->crashRecoveryCount > kMaxWebViewCrashRecoveries) {
        gState->needsWebViewRecreation = true;
        showErrorOverlay(kHomeUrl, L"The page stopped several times.", false);
        return;
    }

    if (kind == COREWEBVIEW2_PROCESS_FAILED_KIND_BROWSER_PROCESS_EXITED) {
        const std::string page = gState->currentMainFrameSource;
        gState->reopenUrl = cinejoy::win_updater::utf8ToWide(cinejoy::startup::pageAfterCrash(
            page, cinejoy::adblock::isCineJoyHttpsUrl(page), gState->crashRecoveryCount));
        PostMessageW(hwnd, WM_APP_RECREATE_WEBVIEW, 0, 0);
    } else {
        PostMessageW(hwnd, WM_APP_RECREATE_WEBVIEW, 1, 0);
    }
}

void attachWebView2Controller(HWND hwnd, ICoreWebView2Environment* env, uint64_t expectedGen) {
    if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd) || env == nullptr ||
        expectedGen != gState->webViewGeneration) {
        return;
    }
    HRESULT ctrlSyncHr = env->CreateCoreWebView2Controller(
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
                    handleWebView2InitFailure(hwnd, ctrlHr);
                    return ctrlHr;
                }
                gState->controller = controller;
                controller->get_CoreWebView2(&gState->webview);
                if (!gState->webview) {
                    controller->Close();
                    gState->controller.Reset();
                    handleWebView2InitFailure(hwnd, E_FAIL);
                    return E_FAIL;
                }

                ComPtr<ICoreWebView2Controller2> controller2;
                if (SUCCEEDED(controller->QueryInterface(IID_PPV_ARGS(&controller2)))) {
                    COREWEBVIEW2_COLOR bg{255, 5, 5, 5};
                    controller2->put_DefaultBackgroundColor(bg);
                }

                controller->put_IsVisible(!gState->isWindowMinimized ? TRUE : FALSE);
                attachAdblockAndNavPolicies(
                    hwnd,
                    gState->env.Get(),
                    gState->webview.Get(),
                    false,
                    gState->navStartingToken,
                    gState->frameNavStartingToken,
                    gState->webResourceRequestedToken,
                    gState->permissionRequestedToken,
                    gState->scriptDialogToken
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
                        [hwnd](ICoreWebView2* sender, ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
                            if (!args || !sender) {
                                return S_OK;
                            }
                            BOOL isSuccess = FALSE;
                            args->get_IsSuccess(&isSuccess);
                            INT httpStatus = 0;
#ifdef __ICoreWebView2NavigationCompletedEventArgs2_INTERFACE_DEFINED__
                            ComPtr<ICoreWebView2NavigationCompletedEventArgs2> args2;
                            if (SUCCEEDED(args->QueryInterface(IID_PPV_ARGS(&args2))) && args2) {
                                args2->get_HttpStatusCode(&httpStatus);
                            }
#endif
                            std::wstring navUrl = kHomeUrl;
                            LPWSTR rawSrc = nullptr;
                            if (SUCCEEDED(sender->get_Source(&rawSrc)) && rawSrc != nullptr) {
                                navUrl = rawSrc;
                                CoTaskMemFree(rawSrc);
                            }
                            std::string navUrlUtf8 = cinejoy::win_updater::wideToUtf8(navUrl);
                            if (gState) {
                                gState->currentMainFrameSource = navUrlUtf8;
                                if (gState->isPipMode && navUrlUtf8.find("/watch/") == std::string::npos) {
                                    setPictureInPictureMode(hwnd, false);
                                }
                            }
                            if (isSuccess) {
                                if (!cinejoy::adblock::isCineJoyHttpsUrl(navUrlUtf8)) {
                                    if (gState) {
                                        gState->currentBridgeToken.clear();
                                    }
                                    dismissSplash();
                                } else if (gState) {
                                    gState->currentBridgeToken = generateBridgeTokenHex();
                                }
                                hideErrorOverlay();
                                pushBridgeTokenToWeb();
                                syncNativeAutoUpdateStateToWeb();
                                if (gState && gState->webview) {
                                    gState->webview->ExecuteScript(
                                        gState->isPipMode
                                            ? L"if (window.__cinejoySetPipActive) { window.__cinejoySetPipActive(true); }"
                                            : L"if (window.__cinejoySetPipActive) { window.__cinejoySetPipActive(false); }",
                                        nullptr
                                    );
                                }
                                pushUpdateBannerIfReady();
                                scheduleBlankWatchdog(hwnd, navUrl);
                                return S_OK;
                            }
                            cancelBlankWatchdog();
                            if ((httpStatus >= 400 && httpStatus < 500) || httpStatus == 503) {
                                dismissSplash();
                                hideErrorOverlay();
                                return S_OK;
                            }
                            COREWEBVIEW2_WEB_ERROR_STATUS errStatus{};
                            args->get_WebErrorStatus(&errStatus);
                            if (errStatus == COREWEBVIEW2_WEB_ERROR_STATUS_OPERATION_CANCELED) {
                                return S_OK;
                            }
                            showErrorOverlay(navUrl, L"Unable to reach CineJoy. Check your connection.", true, true);
                            return S_OK;
                        }
                    ).Get(),
                    &gState->navCompletedToken
                );

                gState->webview->add_SourceChanged(
                    Callback<ICoreWebView2SourceChangedEventHandler>(
                        [](ICoreWebView2* sender, ICoreWebView2SourceChangedEventArgs*) -> HRESULT {
                            if (!gState || !sender) return S_OK;
                            LPWSTR rawSrc = nullptr;
                            if (SUCCEEDED(sender->get_Source(&rawSrc)) && rawSrc != nullptr) {
                                gState->currentMainFrameSource = cinejoy::win_updater::wideToUtf8(rawSrc);
                                CoTaskMemFree(rawSrc);
                            }
                            pushBridgeTokenToWeb();
                            return S_OK;
                        }
                    ).Get(),
                    &gState->sourceChangedToken
                );

                gState->webview->add_ContentLoading(
                    Callback<ICoreWebView2ContentLoadingEventHandler>(
                        [](ICoreWebView2*, ICoreWebView2ContentLoadingEventArgs* args) -> HRESULT {
                            BOOL isErrorPage = TRUE;
                            if (args && SUCCEEDED(args->get_IsErrorPage(&isErrorPage)) && !isErrorPage) {
                                handlePageCommitted();
                            }
                            return S_OK;
                        }
                    ).Get(),
                    &gState->contentLoadingToken
                );

#ifdef __ICoreWebView2_2_INTERFACE_DEFINED__
                {
                    ComPtr<ICoreWebView2_2> webview2;
                    if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&webview2))) && webview2) {
                        webview2->add_DOMContentLoaded(
                            Callback<ICoreWebView2DOMContentLoadedEventHandler>(
                                [](ICoreWebView2* sender, ICoreWebView2DOMContentLoadedEventArgs*) -> HRESULT {
                                    if (!gState || !sender) return S_OK;
                                    LPWSTR rawSrc = nullptr;
                                    if (SUCCEEDED(sender->get_Source(&rawSrc)) && rawSrc != nullptr) {
                                        std::string srcUtf8 = cinejoy::win_updater::wideToUtf8(rawSrc);
                                        CoTaskMemFree(rawSrc);
                                        gState->currentMainFrameSource = srcUtf8;
                                        if (cinejoy::adblock::isCineJoyHttpsUrl(srcUtf8) && gState->currentBridgeToken.empty()) {
                                            gState->currentBridgeToken = generateBridgeTokenHex();
                                        }
                                    }
                                    pushBridgeTokenToWeb();
                                    return S_OK;
                                }
                            ).Get(),
                            &gState->domContentLoadedToken
                        );
                    }
                }
#endif

#ifdef __ICoreWebView2_9_INTERFACE_DEFINED__
                {
                    ComPtr<ICoreWebView2_9> webview9;
                    if (SUCCEEDED(gState->webview.As(&webview9)) && webview9) {
                        webview9->add_IsDefaultDownloadDialogOpenChanged(
                            Callback<ICoreWebView2IsDefaultDownloadDialogOpenChangedEventHandler>(
                                [hwnd](ICoreWebView2*, IUnknown*) -> HRESULT {
                                    ComPtr<ICoreWebView2_9> shown;
                                    BOOL isOpen = FALSE;
                                    if (gState && gState->webview && SUCCEEDED(gState->webview.As(&shown)) && shown &&
                                        SUCCEEDED(shown->get_IsDefaultDownloadDialogOpen(&isOpen)) && isOpen) {
                                        SetTimer(hwnd, kDownloadNoteTimerId, kDownloadNoteMs, nullptr);
                                    }
                                    return S_OK;
                                }
                            ).Get(),
                            &gState->downloadNoteToken
                        );
                    }
                }
#endif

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
                            COREWEBVIEW2_PHYSICAL_KEY_STATUS keyStatus{};
                            args->get_KeyEventKind(&kind);
                            args->get_VirtualKey(&vkey);
                            args->get_PhysicalKeyStatus(&keyStatus);
                            if ((kind == COREWEBVIEW2_KEY_EVENT_KIND_KEY_DOWN ||
                                 kind == COREWEBVIEW2_KEY_EVENT_KIND_SYSTEM_KEY_DOWN) &&
                                gState) {
                                gState->lastNativeUserInputTickMs = GetTickCount64();
                                if (vkey == VK_F11 && !keyStatus.WasKeyDown) {
                                    setBorderlessFullscreen(hwnd, !gState->isBorderlessFullscreen);
                                    args->put_Handled(TRUE);
                                } else if (vkey == VK_ESCAPE && !keyStatus.WasKeyDown && gState->isPipMode) {
                                    setPictureInPictureMode(hwnd, false);
                                    args->put_Handled(TRUE);
                                }
                            }
                            return S_OK;
                        }
                    ).Get(),
                    &gState->accelKeyToken
                );

                resizeWebView();
                const std::wstring firstUrl = gState->reopenUrl.empty() ? std::wstring(kHomeUrl) : gState->reopenUrl;
                gState->reopenUrl.clear();
                gState->webview->Navigate(firstUrl.c_str());
                return S_OK;
            }
        ).Get()
    );
    if (FAILED(ctrlSyncHr)) {
        handleWebView2InitFailure(hwnd, ctrlSyncHr);
    }
}

void startWebView2Environment() {
    if (!gState || gState->updateCancel.shuttingDown.load()) {
        return;
    }
    const uint64_t expectedGen = gState->webViewGeneration;
    gState->envCreateInFlight = true;
    gState->pendingEnvInitErrorHr.reset();
    gState->env.Reset();

    std::wstring cinejoyDir = cinejoy::win_updater::getLocalAppDataCineJoyDir();
    std::wstring profileDir = cinejoyDir.empty() ? std::wstring() : (cinejoyDir + L"\\WebView2");
    auto envOptions = Microsoft::WRL::Make<CoreWebView2EnvironmentOptions>();
    if (envOptions) {
        envOptions->put_AllowSingleSignOnUsingOSPrimaryAccount(FALSE);
        envOptions->put_AdditionalBrowserArguments(
            L"--autoplay-policy=no-user-gesture-required "
            L"--disable-background-networking "
            L"--disable-component-update "
            L"--disable-domain-reliability "
            L"--disable-sync "
            L"--renderer-process-limit=2 "
            L"--disk-cache-size=134217728 "
            L"--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection,msEdgeShopping,AutofillServerCommunication,InterestFeedContentSuggestions,OptimizationHints,Translate,MediaRouter,LiveCaption"
        );
    }

    HRESULT hr = CreateCoreWebView2EnvironmentWithOptions(
        nullptr,
        profileDir.empty() ? nullptr : profileDir.c_str(),
        envOptions.Get(),
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [expectedGen](HRESULT envHr, ICoreWebView2Environment* env) -> HRESULT {
                if (!gState || gState->updateCancel.shuttingDown.load() ||
                    expectedGen != gState->webViewGeneration) {
                    return S_OK;
                }
                gState->envCreateInFlight = false;
                if (FAILED(envHr) || env == nullptr) {
                    if (gState->hwnd && IsWindow(gState->hwnd)) {
                        handleWebView2InitFailure(gState->hwnd, envHr);
                    } else {
                        gState->pendingEnvInitErrorHr = envHr;
                    }
                    return envHr;
                }
                gState->env = env;
                if (gState->hwnd && IsWindow(gState->hwnd)) {
                    attachWebView2Controller(gState->hwnd, env, expectedGen);
                }
                return S_OK;
            }
        ).Get()
    );
    if (FAILED(hr)) {
        if (gState && expectedGen == gState->webViewGeneration) {
            gState->envCreateInFlight = false;
            if (gState->hwnd && IsWindow(gState->hwnd)) {
                handleWebView2InitFailure(gState->hwnd, hr);
            } else {
                gState->pendingEnvInitErrorHr = hr;
            }
        }
    }
}

void initWebView2(HWND hwnd) {
    if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd)) {
        return;
    }
    if (gState->pendingEnvInitErrorHr.has_value()) {
        HRESULT errHr = *gState->pendingEnvInitErrorHr;
        gState->pendingEnvInitErrorHr.reset();
        handleWebView2InitFailure(hwnd, errHr);
        return;
    }
    if (gState->env) {
        attachWebView2Controller(hwnd, gState->env.Get(), gState->webViewGeneration);
        return;
    }
    if (!gState->envCreateInFlight) {
        startWebView2Environment();
    }
}

void spawnDnsPrewarmThread() {
    std::thread([]() {
        WSADATA wsaData{};
        if (WSAStartup(MAKEWORD(2, 2), &wsaData) != 0) {
            return;
        }
        static constexpr const char* kPrewarmHosts[] = {
            "cinejoy.pk",
            "api.themoviedb.org",
            "lists2.wing.st",
            "server2.wing.st",
            "image.tmdb.org",
            "fonts.gstatic.com",
            "api2.wing.st",
            "subs2.wing.st",
            "imdb2.wing.st",
            "recaps.wing.st",
            "trailers.wing.st",
            "api.introdb.app",
            "api.theintrodb.org",
            "erebus.cursed.st",
            "nebula.bright67.online"
        };
        constexpr size_t kHostCount = sizeof(kPrewarmHosts) / sizeof(kPrewarmHosts[0]);
        std::atomic<size_t> nextIndex{0};
        std::vector<std::thread> workers;
        workers.reserve(4);
        for (int i = 0; i < 4; ++i) {
            workers.emplace_back([&nextIndex]() {
                struct addrinfo hints{};
                hints.ai_family = AF_UNSPEC;
                hints.ai_socktype = SOCK_STREAM;
                for (;;) {
                    const size_t idx = nextIndex.fetch_add(1);
                    if (idx >= kHostCount) {
                        break;
                    }
                    struct addrinfo* res = nullptr;
                    (void)getaddrinfo(kPrewarmHosts[idx], "443", &hints, &res);
                    if (res != nullptr) {
                        freeaddrinfo(res);
                    }
                }
            });
        }
        for (auto& w : workers) {
            if (w.joinable()) {
                w.join();
            }
        }
        WSACleanup();
    }).detach();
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

bool handleErrorOverlayKey(MSG& msg) {
    if (msg.message != WM_KEYDOWN || !gState || !gState->errorOverlayHwnd ||
        !IsWindowVisible(gState->errorOverlayHwnd) || !IsChild(gState->errorOverlayHwnd, msg.hwnd)) {
        return false;
    }
    if (msg.wParam == VK_RETURN) {
        bool stillHeld = (msg.lParam & (1LL << 30)) != 0;
        if (!stillHeld) {
            SendMessageW(msg.hwnd, BM_CLICK, 0, 0);
        }
        return true;
    }
    return msg.wParam == VK_TAB && IsDialogMessageW(gState->errorOverlayHwnd, &msg);
}

void spawnUpdateCheckWorker(HWND hwnd, bool manualMode, std::thread&& prevThread, std::string&& alreadyStagedVersion) {
    if (prevThread.joinable()) {
        prevThread.join();
    }
    auto stateRef = gState;
    gState->updateThread = std::thread([stateRef, hwnd, manualMode, alreadyStagedVersion = std::move(alreadyStagedVersion)]() {
        if (!manualMode) {
            SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);
        }

        auto onDownloading = [stateRef, hwnd](const std::string& ver) {
            if (!stateRef || stateRef->updateCancel.shuttingDown.load() || !IsWindow(hwnd)) {
                return;
            }
            bool wantManual = false;
            {
                std::lock_guard<std::mutex> lock(stateRef->updateMutex);
                wantManual = stateRef->manualCheckPending;
            }
            if (!wantManual) {
                return;
            }
            std::string progJson = cinejoy::updater::buildUpdateCheckResultJson(
                cinejoy::updater::UpdateCheckStatus::Downloading,
                "Downloading update v" + ver + "..."
            );
            auto* heapJson = new std::string(std::move(progJson));
            if (!PostMessageW(hwnd, WM_APP_MANUAL_CHECK_DONE, 0, reinterpret_cast<LPARAM>(heapJson))) {
                delete heapJson;
            }
        };

        auto outcome = cinejoy::win_updater::checkAndStageLatestDetailed(
            CINEJOY_VERSION,
            alreadyStagedVersion,
            &stateRef->updateCancel,
            manualMode,
            onDownloading
        );

        bool wantManual = manualMode;
        bool withdrawn = false;
        std::string resultJson;
        {
            std::lock_guard<std::mutex> lock(stateRef->updateMutex);
            wantManual = wantManual || stateRef->manualCheckPending;
            stateRef->manualCheckPending = false;
            stateRef->updateWorkerRunning = false;

            if (!stateRef->updateCancel.shuttingDown.load()) {
                stateRef->lastUpdateSource = outcome.source;
                if (!outcome.latestVersion.empty()) {
                    stateRef->lastLatestVersion = outcome.latestVersion;
                }
                if (outcome.lastCheckedAtMs > 0ULL) {
                    stateRef->lastUpdateCheckedAtMs = outcome.lastCheckedAtMs;
                }
                const bool wasReady = stateRef->stagedUpdate.has_value();
                resultJson = cinejoy::win_updater::takeCheckOutcome(
                    std::move(outcome),
                    CINEJOY_VERSION,
                    stateRef->lastLatestVersion,
                    wantManual,
                    stateRef->stagedUpdate,
                    stateRef->deferredApplyArmed,
                    stateRef->dismissedBannerVersion,
                    stateRef->persistedDismissedDownloadVersion
                );
                withdrawn = wasReady && !stateRef->stagedUpdate.has_value();
            }
        }

        if (!stateRef->updateCancel.shuttingDown.load() && IsWindow(hwnd)) {
            PostMessageW(hwnd, WM_APP_UPDATE_READY, withdrawn ? 1 : 0, 0);
            if (!resultJson.empty()) {
                auto* heapJson = new std::string(std::move(resultJson));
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
            gState->persistedDismissedDownloadVersion.clear();
            gState->dismissedBannerVersion.clear();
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
    cinejoy::win_updater::clearDismissedDownloadVersion(cinejoy::win_updater::getUpdatesRootDir());
    spawnUpdateCheckWorker(hwnd, true, std::move(prevThread), std::move(alreadyStagedVersion));
}

void handleMinimizeTrim() {
    if (!gState || gState->isWindowMinimized) return;
    gState->isWindowMinimized = true;
    cancelBlankWatchdog();
    if (gState->hwnd && IsWindow(gState->hwnd)) {
        KillTimer(gState->hwnd, kErrorRetryTimerId);
        if (gState->errorRetryArmed) {
            gState->errorRetryArmed = false;
            gState->pendingNavRetryOnRestore = true;
        }
        KillTimer(gState->hwnd, kUpdateInitialTimerId);
        KillTimer(gState->hwnd, kUpdatePeriodicTimerId);
        gState->updateTimersPaused = true;
    }
    if (gState->splashHwnd) {
        ShowWindow(gState->splashHwnd, SW_HIDE);
    }
    if (gState->controller) {
        gState->controller->put_IsVisible(FALSE);
    }
    if (!gState->webview) return;

#ifdef __ICoreWebView2_19_INTERFACE_DEFINED__
    ComPtr<ICoreWebView2_19> wv19;
    if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&wv19))) && wv19) {
        wv19->put_MemoryUsageTargetLevel(COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_LOW);
    }
#endif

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
    }
}

void handleRestoreFromMinimize() {
    if (!gState) return;
    bool wasMinimized = gState->isWindowMinimized;
    gState->isWindowMinimized = false;
    if (wasMinimized) {
        if (gState->splashHwnd) {
            ShowWindow(gState->splashHwnd, SW_SHOWNOACTIVATE);
            positionSplashOverlay(gState->hwnd);
        }
        if (gState->updateTimersPaused && gState->hwnd && IsWindow(gState->hwnd)) {
            gState->updateTimersPaused = false;
            if (!gState->initialUpdateCheckTriggered) {
                SetTimer(gState->hwnd, kUpdateInitialTimerId, cinejoy::updater::kUpdateInitialCheckDelayMs, nullptr);
            } else {
                uint32_t dueMs = cinejoy::updater::updateCheckDelayAfterRestoreMs(gState->lastUpdateCheckedAtMs, cinejoy::win_updater::currentEpochMs());
                if (dueMs < cinejoy::updater::kUpdateCheckIntervalMs) {
                    SetTimer(gState->hwnd, kUpdateInitialTimerId, dueMs, nullptr);
                }
            }
            SetTimer(gState->hwnd, kUpdatePeriodicTimerId, cinejoy::updater::kUpdateCheckIntervalMs, nullptr);
        }
        if (gState->pendingExitFullscreen) {
            gState->pendingExitFullscreen = false;
            setBorderlessFullscreen(gState->hwnd, false);
        }
        if (gState->webview) {
            if (gState->isWebViewSuspended) {
                ComPtr<ICoreWebView2_3> wv3;
                if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&wv3))) && wv3) {
                    wv3->Resume();
                }
                gState->isWebViewSuspended = false;
            }
#ifdef __ICoreWebView2_19_INTERFACE_DEFINED__
            ComPtr<ICoreWebView2_19> wv19;
            if (SUCCEEDED(gState->webview->QueryInterface(IID_PPV_ARGS(&wv19))) && wv19) {
                wv19->put_MemoryUsageTargetLevel(COREWEBVIEW2_MEMORY_USAGE_TARGET_LEVEL_NORMAL);
            }
#endif
        }
        bool errorVisible = gState->errorOverlayHwnd && IsWindowVisible(gState->errorOverlayHwnd);
        if (gState->controller && !errorVisible) {
            gState->controller->put_IsVisible(TRUE);
        }
        if (gState->pendingNavRetryOnRestore && gState->hwnd && IsWindow(gState->hwnd)) {
            gState->pendingNavRetryOnRestore = false;
            SetTimer(gState->hwnd, kErrorRetryTimerId, 1500u, nullptr);
            gState->errorRetryArmed = true;
        }
    }
    resizeWebView();
}

void retryNavigationNow(HWND hwnd) {
    if (!gState) return;
    KillTimer(hwnd, kErrorRetryTimerId);
    gState->errorRetryArmed = false;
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
        case WM_SETFOCUS:
            if (gState && hwnd == gState->hwnd) {
                focusMainContent();
            }
            return 0;
        case WM_GETMINMAXINFO: {
            auto* mmi = reinterpret_cast<MINMAXINFO*>(lParam);
            if (mmi != nullptr) {
                UINT dpi = getWindowDpiSafe(hwnd);
                int minW = (gState && gState->isPipMode) ? 320 : 800;
                int minH = (gState && gState->isPipMode) ? 180 : 500;
                mmi->ptMinTrackSize.x = MulDiv(minW, static_cast<int>(dpi), 96);
                mmi->ptMinTrackSize.y = MulDiv(minH, static_cast<int>(dpi), 96);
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
            positionSplashOverlay(hwnd);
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
            if (LOWORD(wParam) == kHomeButtonId && gState) {
                gState->lastFailedUrl = kHomeUrl;
                SetFocus(gState->errorRetryBtnHwnd);
                layoutErrorOverlay(hwnd);
                retryNavigationNow(hwnd);
                return 0;
            }
            break;
        case WM_TIMER:
            if (wParam == kErrorRetryTimerId) {
                KillTimer(hwnd, kErrorRetryTimerId);
                if (gState) gState->errorRetryArmed = false;
                if (!gState || (!gState->needsWebViewRecreation && !gState->isWindowMinimized)) {
                    retryNavigationNow(hwnd);
                }
                return 0;
            }
            if (wParam == kSplashTimeoutTimerId) {
                handleSplashTimeout();
                return 0;
            }
            if (wParam == kNetworkReturnTimerId) {
                KillTimer(hwnd, kNetworkReturnTimerId);
                bool errorVisible = gState && gState->errorOverlayHwnd && IsWindowVisible(gState->errorOverlayHwnd);
                if (gState && !gState->needsWebViewRecreation &&
                    cinejoy::startup::retryOnNetworkReturn(errorVisible, gState->errorFromNetwork, gState->isWindowMinimized)) {
                    gState->failedNavAttempts = 0;
                    retryNavigationNow(hwnd);
                }
                return 0;
            }
            if (wParam == kDownloadNoteTimerId) {
                hideDownloadNote();
                return 0;
            }
            if (wParam == kBlankWatchdogTimerId) {
                KillTimer(hwnd, kBlankWatchdogTimerId);
                checkBlankPageTimer(hwnd);
                return 0;
            }
            if (wParam == kUpdateInitialTimerId) {
                KillTimer(hwnd, kUpdateInitialTimerId);
                if (gState) {
                    gState->initialUpdateCheckTriggered = true;
                }
                triggerBackgroundUpdateCheck(hwnd);
                return 0;
            }
            if (wParam == kUpdatePeriodicTimerId) {
                triggerBackgroundUpdateCheck(hwnd);
                return 0;
            }
            break;
        case WM_LBUTTONDOWN:
        case WM_RBUTTONDOWN:
            if (gState) {
                gState->lastNativeUserInputTickMs = GetTickCount64();
            }
            break;
        case WM_KEYDOWN:
            if (gState) {
                gState->lastNativeUserInputTickMs = GetTickCount64();
            }
            if (wParam == VK_F11 && gState && ((lParam & (1LL << 30)) == 0)) {
                setBorderlessFullscreen(hwnd, !gState->isBorderlessFullscreen);
                return 0;
            }
            if (wParam == VK_ESCAPE && gState && gState->isPipMode) {
                setPictureInPictureMode(hwnd, false);
                return 0;
            }
            if (wParam == VK_ESCAPE && gState && gState->isBorderlessFullscreen) {
                setBorderlessFullscreen(hwnd, false);
                return 0;
            }
            break;
        case WM_APP_ADDRESS_CHANGED:
            if (gState && gState->errorFromNetwork) {
                SetTimer(hwnd, kNetworkReturnTimerId, cinejoy::startup::kNetworkReturnDelayMs, nullptr);
            }
            return 0;
        case WM_APP_RECREATE_WEBVIEW:
            if (gState && !gState->updateCancel.shuttingDown.load() && IsWindow(hwnd)) {
                if (wParam == 1 && gState->webview) {
                    gState->webview->Reload();
                } else {
                    teardownMainWebView();
                    initWebView2(hwnd);
                }
            }
            return 0;
        case WM_APP_CONFIRM_APPLY_UPDATE: {
            if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd)) {
                return 0;
            }
            bool busy = false;
            {
                std::lock_guard<std::mutex> lock(gState->updateMutex);
                busy = gState->isConfirmDialogOpen || gState->isRestartingForUpdate;
                if (!busy) {
                    gState->isConfirmDialogOpen = true;
                }
            }
            if (busy) {
                resetWebApplyState();
                return 0;
            }
            int choice = MessageBoxW(
                hwnd,
                L"Restart CineJoy to install the available update?",
                L"Install Update",
                MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2
            );
            {
                std::lock_guard<std::mutex> lock(gState->updateMutex);
                gState->isConfirmDialogOpen = false;
            }
            if (choice == IDYES) {
                executeConfirmedApplyUpdate(hwnd);
            } else {
                resetWebApplyState();
            }
            return 0;
        }
        case WM_APP_CONFIRM_AUTO_UPDATE: {
            if (!gState || gState->updateCancel.shuttingDown.load() || !IsWindow(hwnd)) {
                return 0;
            }
            bool busy = false;
            {
                std::lock_guard<std::mutex> lock(gState->updateMutex);
                busy = gState->isConfirmDialogOpen;
                if (!busy) {
                    gState->isConfirmDialogOpen = true;
                }
            }
            if (busy) {
                syncNativeAutoUpdateStateToWeb();
                return 0;
            }
            bool enabled = (wParam != 0);
            int choice = MessageBoxW(
                hwnd,
                enabled
                    ? L"Allow CineJoy to check for and download app updates automatically?"
                    : L"Turn off automatic app update checks and downloads?",
                enabled ? L"Enable Auto-Update?" : L"Disable Auto-Update?",
                MB_YESNO | MB_ICONQUESTION | MB_DEFBUTTON2
            );
            {
                std::lock_guard<std::mutex> lock(gState->updateMutex);
                gState->isConfirmDialogOpen = false;
            }
            if (choice == IDYES) {
                bool hasBanner = false;
                {
                    std::lock_guard<std::mutex> lock(gState->updateMutex);
                    gState->autoUpdateEnabled = enabled;
                    if (!enabled) {
                        gState->deferredApplyArmed = false;
                    } else if (gState->stagedUpdate.has_value()) {
                        hasBanner = true;
                        if (gState->stagedUpdate->canApplyInPlace &&
                            !gState->dismissedBannerVersion.empty()) {
                            gState->deferredApplyArmed = true;
                        }
                    }
                }
                cinejoy::win_updater::writeAutoUpdateEnabled(
                    cinejoy::win_updater::getUpdatesRootDir(),
                    enabled
                );
                updateWindowTitle();
                if (enabled) {
                    if (hasBanner) {
                        pushUpdateBannerIfReady();
                    } else {
                        triggerBackgroundUpdateCheck(hwnd);
                    }
                }
            } else {
                syncNativeAutoUpdateStateToWeb();
            }
            return 0;
        }
        case WM_APP_UPDATE_READY:
            syncNativeAutoUpdateStateToWeb();
            if (wParam == 1 && isCurrentWebViewCineJoyOrigin()) {
                gState->webview->ExecuteScript(L"if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(null); }", nullptr);
            }
            pushUpdateBannerIfReady();
            return 0;
        case WM_APP_MANUAL_CHECK_DONE: {
            std::unique_ptr<std::string> jsonPtr(reinterpret_cast<std::string*>(lParam));
            syncNativeAutoUpdateStateToWeb();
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
        case WM_SYSCOMMAND:
            if (gState && hwnd == gState->hwnd && cinejoy::window_modes::closeLeavesPip(gState->isPipMode, wParam)) {
                setPictureInPictureMode(hwnd, false);
                return 0;
            }
            break;
        case WM_CLOSE:
            if (gState && gState->isPipMode) {
                setPictureInPictureMode(hwnd, false);
            }
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            cancelBlankWatchdog();
            KillTimer(hwnd, kErrorRetryTimerId);
            KillTimer(hwnd, kSplashTimeoutTimerId);
            KillTimer(hwnd, kUpdateInitialTimerId);
            KillTimer(hwnd, kUpdatePeriodicTimerId);
            KillTimer(hwnd, kNetworkReturnTimerId);
            stopAddressWatch();
            stopUpdateThreadSafely();
            triggerDeferredUpdateIfArmed();
            closeAllOpenPopups();
            teardownMainWebView();
            if (gState && gState->splashHwnd) {
                DestroyWindow(gState->splashHwnd);
                gState->splashHwnd = nullptr;
            }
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

    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    gState = std::make_shared<AppState>();
    spawnDnsPrewarmThread();
    startWebView2Environment();
    gState->pruneThread = std::thread([]() {
        cinejoy::win_updater::pruneLeftoverUpdateArtifacts(CINEJOY_VERSION);
    });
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

    WNDCLASSEXW promptWc{};
    promptWc.cbSize = sizeof(promptWc);
    promptWc.lpfnWndProc = promptWndProc;
    promptWc.hInstance = hInstance;
    promptWc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    promptWc.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
    promptWc.lpszClassName = kPromptClassName;
    RegisterClassExW(&promptWc);

    MONITORINFO mi{sizeof(MONITORINFO)};
    auto scaleDpi = [initialDpi](int px) {
        return MulDiv(px, static_cast<int>(initialDpi), 96);
    };
    int x = scaleDpi(80);
    int y = scaleDpi(60);
    int w = scaleDpi(1280);
    int h = scaleDpi(800);
    if (GetMonitorInfoW(monitor, &mi)) {
        int workW = mi.rcWork.right - mi.rcWork.left;
        int workH = mi.rcWork.bottom - mi.rcWork.top;
        w = std::min(scaleDpi(1280), std::max(scaleDpi(800), workW - scaleDpi(40)));
        h = std::min(scaleDpi(800), std::max(scaleDpi(500), workH - scaleDpi(40)));
        x = mi.rcWork.left + (workW - w) / 2;
        y = mi.rcWork.top + (workH - h) / 2;
    }

    HWND hwnd = CreateWindowExW(
        0,
        kWindowClassName,
        L"CineJoy",
        WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN,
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
        gState->updateCancel.shuttingDown.store(true);
        gState->webViewGeneration++;
        if (gState->pruneThread.joinable()) gState->pruneThread.join();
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

    gState->hwnd = hwnd;
    initWebView2(hwnd);

    applyDarkTitlebar(hwnd);
    updateWindowIconsForDpi(hwnd, getWindowDpiSafe(hwnd));
    gState->savedPlacement.rcNormalPosition = RECT{x, y, x + w, y + h};
    gState->savedPlacement.showCmd = SW_SHOWNORMAL;

    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);

    RECT splashRc{};
    GetClientRect(hwnd, &splashRc);
    POINT splashPt{splashRc.left, splashRc.top};
    ClientToScreen(hwnd, &splashPt);
    gState->splashHwnd = CreateWindowExW(
        WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
        kSplashClassName,
        L"",
        WS_POPUP,
        splashPt.x,
        splashPt.y,
        std::max(1, static_cast<int>(splashRc.right - splashRc.left)),
        std::max(1, static_cast<int>(splashRc.bottom - splashRc.top)),
        hwnd,
        nullptr,
        hInstance,
        nullptr
    );
    if (gState->splashHwnd) {
        SetLayeredWindowAttributes(gState->splashHwnd, 0, 255, LWA_ALPHA);
        ShowWindow(gState->splashHwnd, SW_SHOWNOACTIVATE);
        UpdateWindow(gState->splashHwnd);
    }

    startAddressWatch(hwnd);
    SetTimer(hwnd, kSplashTimeoutTimerId, cinejoy::startup::kSplashTimeoutMs, nullptr);
    SetTimer(hwnd, kUpdateInitialTimerId, cinejoy::updater::kUpdateInitialCheckDelayMs, nullptr);
    SetTimer(hwnd, kUpdatePeriodicTimerId, cinejoy::updater::kUpdateCheckIntervalMs, nullptr);

    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        if (handleErrorOverlayKey(msg)) {
            continue;
        }
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    if (gState && gState->pruneThread.joinable()) {
        gState->pruneThread.join();
    }
    stopUpdateThreadSafely();
    teardownMainWebView();
    UnregisterClassW(kPromptClassName, hInstance);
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
