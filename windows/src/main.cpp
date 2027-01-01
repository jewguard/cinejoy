// GuruStream for Windows: a native WebView2 shell around https://gurustreams.vercel.app/.
// The site is rendered exactly as the browser would render it. This file only adds ad blocking,
// popup blocking, navigation rules, fullscreen handling and an update check.

#ifndef UNICODE
#define UNICODE
#endif
#ifndef _UNICODE
#define _UNICODE
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include <windows.h>
#include <objbase.h>
#include <shellapi.h>
#include <wrl.h>
#include <WebView2.h>

#include <cwchar>
#include <memory>
#include <string>
#include <thread>

#include "adblock.hpp"
#include "release_core.hpp"
#include "resource.h"
#include "updater.hpp"
#include "web_guard.hpp"

#ifndef GURUSTREAM_VERSION
#define GURUSTREAM_VERSION "1.0.0"
#endif

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace {

constexpr wchar_t kWindowClass[] = L"GuruStreamMainWindow";
constexpr wchar_t kTitle[] = L"GuruStream";
constexpr wchar_t kHomeUrl[] = L"https://gurustreams.vercel.app/";
constexpr wchar_t kOfflinePage[] =
    L"<!doctype html><html><head><meta charset='utf-8'><style>"
    L"html,body{margin:0;height:100%;background:#000;color:#fff;font-family:Segoe UI,sans-serif}"
    L"body{display:flex;align-items:center;justify-content:center;text-align:center}"
    L"p{margin:0 0 16px;font-size:16px}a{color:#95ff50;font-size:18px;text-decoration:none;"
    L"border:1px solid #95ff50;border-radius:8px;padding:10px 18px}"
    L"</style></head><body><div><p>Can't reach GuruStream right now.</p>"
    L"<a href='https://gurustreams.vercel.app/'>Try again</a></div></body></html>";
constexpr UINT WM_APP_UPDATE_AVAILABLE = WM_APP + 1;

struct AppState {
    HWND hwnd = nullptr;
    ComPtr<ICoreWebView2Environment> env;
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> webview;
    bool fullscreen = false;
    bool offlineShown = false;
    LONG_PTR savedStyle = 0;
    WINDOWPLACEMENT savedPlacement{sizeof(WINDOWPLACEMENT)};
};

AppState gApp;

std::wstring toWide(const std::string& text) {
    if (text.empty()) {
        return {};
    }
    int size = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
    std::wstring out(static_cast<size_t>(size), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), size);
    return out;
}

std::string toUtf8(LPCWSTR text) {
    if (!text) {
        return {};
    }
    int length = static_cast<int>(wcslen(text));
    if (length == 0) {
        return {};
    }
    int size = WideCharToMultiByte(CP_UTF8, 0, text, length, nullptr, 0, nullptr, nullptr);
    std::string out(static_cast<size_t>(size), '\0');
    WideCharToMultiByte(CP_UTF8, 0, text, length, out.data(), size, nullptr, nullptr);
    return out;
}

void ShowError(const wchar_t* message) {
    MessageBoxW(gApp.hwnd, message, kTitle, MB_OK | MB_ICONERROR);
}

void ApplyBounds() {
    if (!gApp.controller || !gApp.hwnd) {
        return;
    }
    RECT bounds{};
    GetClientRect(gApp.hwnd, &bounds);
    gApp.controller->put_Bounds(bounds);
}

// Fullscreen for HTML5 video: the window covers its monitor without a frame.
void SetFullscreen(bool enable) {
    if (enable == gApp.fullscreen || !gApp.hwnd) {
        return;
    }
    HWND hwnd = gApp.hwnd;
    if (enable) {
        gApp.savedStyle = GetWindowLongPtrW(hwnd, GWL_STYLE);
        GetWindowPlacement(hwnd, &gApp.savedPlacement);
        MONITORINFO info{sizeof(MONITORINFO)};
        if (GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &info)) {
            SetWindowLongPtrW(hwnd, GWL_STYLE, (gApp.savedStyle & ~static_cast<LONG_PTR>(WS_OVERLAPPEDWINDOW)) | WS_POPUP);
            SetWindowPos(hwnd, HWND_TOP, info.rcMonitor.left, info.rcMonitor.top,
                         info.rcMonitor.right - info.rcMonitor.left, info.rcMonitor.bottom - info.rcMonitor.top,
                         SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
        }
    } else {
        SetWindowLongPtrW(hwnd, GWL_STYLE, gApp.savedStyle);
        SetWindowPlacement(hwnd, &gApp.savedPlacement);
        SetWindowPos(hwnd, nullptr, 0, 0, 0, 0,
                     SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_FRAMECHANGED);
    }
    gApp.fullscreen = enable;
}

void WireWebView(ICoreWebView2* webview) {
    EventRegistrationToken token{};

    // Popups are cancelled silently.
    webview->add_NewWindowRequested(
        Callback<ICoreWebView2NewWindowRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
                return args->put_Handled(TRUE);
            }).Get(),
        &token);

    // Top-level navigation is limited to the site and embed hosts. Everything else is cancelled.
    webview->add_NavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
                LPWSTR uri = nullptr;
                if (FAILED(args->get_Uri(&uri)) || !uri) {
                    return S_OK;
                }
                std::string url = toUtf8(uri);
                CoTaskMemFree(uri);
                if (!gurustream::adblock::isAllowedTopLevel(url)) {
                    args->put_Cancel(TRUE);
                }
                return S_OK;
            }).Get(),
        &token);

    // Embed iframes load unless they are on the ad or tracker list.
    webview->add_FrameNavigationStarting(
        Callback<ICoreWebView2NavigationStartingEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NavigationStartingEventArgs* args) -> HRESULT {
                LPWSTR uri = nullptr;
                if (FAILED(args->get_Uri(&uri)) || !uri) {
                    return S_OK;
                }
                std::string url = toUtf8(uri);
                CoTaskMemFree(uri);
                if (gurustream::adblock::isBlockedUrl(url)) {
                    args->put_Cancel(TRUE);
                }
                return S_OK;
            }).Get(),
        &token);

    // Network-level ad and tracker blocking for every request in every frame.
    webview->AddWebResourceRequestedFilter(L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);
    webview->add_WebResourceRequested(
        Callback<ICoreWebView2WebResourceRequestedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
                ComPtr<ICoreWebView2WebResourceRequest> request;
                if (FAILED(args->get_Request(&request)) || !request) {
                    return S_OK;
                }
                LPWSTR uri = nullptr;
                if (FAILED(request->get_Uri(&uri)) || !uri) {
                    return S_OK;
                }
                std::string url = toUtf8(uri);
                CoTaskMemFree(uri);
                if (gApp.env && gurustream::adblock::isBlockedUrl(url)) {
                    ComPtr<ICoreWebView2WebResourceResponse> response;
                    if (SUCCEEDED(gApp.env->CreateWebResourceResponse(nullptr, 204, L"No Content", L"", &response))) {
                        args->put_Response(response.Get());
                    }
                }
                return S_OK;
            }).Get(),
        &token);

    webview->add_ContainsFullScreenElementChanged(
        Callback<ICoreWebView2ContainsFullScreenElementChangedEventHandler>(
            [](ICoreWebView2* sender, IUnknown*) -> HRESULT {
                BOOL full = FALSE;
                if (SUCCEEDED(sender->get_ContainsFullScreenElement(&full))) {
                    SetFullscreen(full != FALSE);
                }
                return S_OK;
            }).Get(),
        &token);

    webview->add_NavigationCompleted(
        Callback<ICoreWebView2NavigationCompletedEventHandler>(
            [](ICoreWebView2*, ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
                BOOL ok = FALSE;
                args->get_IsSuccess(&ok);
                if (ok) {
                    gApp.offlineShown = false;
                } else if (!gApp.offlineShown && gApp.webview) {
                    gApp.offlineShown = true;
                    gApp.webview->NavigateToString(kOfflinePage);
                }
                return S_OK;
            }).Get(),
        &token);

    // Injected before any page script runs. Only blocks window.open and empty click-jacking overlays.
    webview->AddScriptToExecuteOnDocumentCreated(gurustream::kGuardScript, nullptr);
}

void StartUpdateCheck(HWND hwnd) {
    std::thread([hwnd]() {
        auto release = gurustream::updater::checkForUpdate(GURUSTREAM_VERSION);
        if (release) {
            PostMessageW(hwnd, WM_APP_UPDATE_AVAILABLE, 0, reinterpret_cast<LPARAM>(new gurustream::updater::Release(*release)));
        }
    }).detach();
}

void OnControllerCreated(HRESULT result, ICoreWebView2Controller* controller) {
    if (FAILED(result) || !controller) {
        ShowError(L"GuruStream could not start its web view. Install the Microsoft Edge WebView2 Runtime and restart the app.");
        return;
    }
    gApp.controller = controller;
    controller->get_CoreWebView2(&gApp.webview);
    if (!gApp.webview) {
        ShowError(L"GuruStream could not open the web view.");
        return;
    }

    ComPtr<ICoreWebView2Controller2> controller2;
    if (SUCCEEDED(controller->QueryInterface(IID_PPV_ARGS(&controller2)))) {
        COREWEBVIEW2_COLOR black{255, 0, 0, 0};
        controller2->put_DefaultBackgroundColor(black);
    }

    ComPtr<ICoreWebView2Settings> settings;
    if (SUCCEEDED(gApp.webview->get_Settings(&settings)) && settings) {
        settings->put_IsScriptEnabled(TRUE);
        settings->put_AreDefaultScriptDialogsEnabled(TRUE);
        settings->put_IsWebMessageEnabled(FALSE);
        settings->put_AreDevToolsEnabled(FALSE);
        settings->put_IsStatusBarEnabled(FALSE);
        settings->put_IsZoomControlEnabled(FALSE);
    }

    ApplyBounds();
    WireWebView(gApp.webview.Get());
    gApp.webview->Navigate(kHomeUrl);
    StartUpdateCheck(gApp.hwnd);
}

void StartWebView() {
    wchar_t localAppData[MAX_PATH]{};
    GetEnvironmentVariableW(L"LOCALAPPDATA", localAppData, MAX_PATH);
    std::wstring dataDir = std::wstring(localAppData) + L"\\GuruStream\\WebView2";

    HRESULT hr = CreateCoreWebView2EnvironmentWithOptions(
        nullptr, dataDir.c_str(), nullptr,
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [](HRESULT result, ICoreWebView2Environment* env) -> HRESULT {
                if (FAILED(result) || !env) {
                    ShowError(L"Microsoft Edge WebView2 Runtime is missing. Install it from microsoft.com and restart GuruStream.");
                    return S_OK;
                }
                gApp.env = env;
                return env->CreateCoreWebView2Controller(
                    gApp.hwnd,
                    Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
                        [](HRESULT r, ICoreWebView2Controller* c) -> HRESULT {
                            OnControllerCreated(r, c);
                            return S_OK;
                        }).Get());
            }).Get());
    if (FAILED(hr)) {
        ShowError(L"Microsoft Edge WebView2 Runtime is missing. Install it from microsoft.com and restart GuruStream.");
    }
}

LRESULT CALLBACK WndProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    switch (message) {
    case WM_SIZE:
        ApplyBounds();
        return 0;
    case WM_APP_UPDATE_AVAILABLE: {
        std::unique_ptr<gurustream::updater::Release> release(
            reinterpret_cast<gurustream::updater::Release*>(lParam));
        std::wstring text = L"GuruStream " + toWide(release->tag) +
                            L" is available. Open the download page now?";
        if (MessageBoxW(hwnd, text.c_str(), kTitle, MB_YESNO | MB_ICONINFORMATION) == IDYES) {
            ShellExecuteW(hwnd, L"open", toWide(release->assetUrl).c_str(), nullptr, nullptr, SW_SHOWNORMAL);
        }
        return 0;
    }
    case WM_DESTROY:
        if (gApp.controller) {
            gApp.controller->Close();
        }
        gApp.controller.Reset();
        gApp.webview.Reset();
        gApp.env.Reset();
        PostQuitMessage(0);
        return 0;
    default:
        return DefWindowProcW(hwnd, message, wParam, lParam);
    }
}

}  // namespace

int APIENTRY wWinMain(HINSTANCE instance, HINSTANCE, LPWSTR, int showCommand) {
    HRESULT com = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

    WNDCLASSEXW windowClass{sizeof(WNDCLASSEXW)};
    windowClass.lpfnWndProc = WndProc;
    windowClass.hInstance = instance;
    windowClass.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(IDI_APP_ICON));
    windowClass.hIconSm = windowClass.hIcon;
    windowClass.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    windowClass.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
    windowClass.lpszClassName = kWindowClass;
    if (!RegisterClassExW(&windowClass)) {
        return 1;
    }

    gApp.hwnd = CreateWindowExW(0, kWindowClass, kTitle, WS_OVERLAPPEDWINDOW,
                                CW_USEDEFAULT, CW_USEDEFAULT, 1280, 800,
                                nullptr, nullptr, instance, nullptr);
    if (!gApp.hwnd) {
        return 1;
    }
    ShowWindow(gApp.hwnd, showCommand);
    UpdateWindow(gApp.hwnd);

    StartWebView();

    MSG message{};
    while (GetMessageW(&message, nullptr, 0, 0) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }

    if (SUCCEEDED(com)) {
        CoUninitialize();
    }
    return 0;
}
