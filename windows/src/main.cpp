#include <windows.h>
#include <dwmapi.h>
#include <objbase.h>
#include <shellapi.h>
#include <wrl.h>
#include "WebView2.h"

#include "adblock.hpp"
#include "updater.hpp"
#include "web_scripts.hpp"

#include <algorithm>
#include <atomic>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;

namespace {

constexpr UINT WM_APP_UPDATE_READY = WM_APP + 1;
constexpr UINT_PTR kErrorRetryTimerId = 101;
constexpr UINT_PTR kUpdateInitialTimerId = 102;
constexpr UINT_PTR kUpdatePeriodicTimerId = 103;
constexpr int kRetryButtonId = 201;
constexpr const wchar_t* kWindowClassName = L"CineJoyMainWindowClass";
constexpr const wchar_t* kPopupClassName = L"CineJoyPopupWindowClass";
constexpr const wchar_t* kErrorOverlayClassName = L"CineJoyErrorOverlayClass";
constexpr const wchar_t* kHomeUrl = L"https://cinejoy.pk";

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

struct PopupWindowState {
    HWND hwnd = nullptr;
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> webview;
};

struct AppState {
    HWND hwnd = nullptr;
    HWND errorOverlayHwnd = nullptr;
    HWND errorTitleHwnd = nullptr;
    HWND errorStatusHwnd = nullptr;
    HWND errorRetryBtnHwnd = nullptr;
    bool isBorderlessFullscreen = false;
    WINDOWPLACEMENT savedPlacement{sizeof(WINDOWPLACEMENT)};
    ComPtr<ICoreWebView2Environment> env;
    ComPtr<ICoreWebView2Controller> controller;
    ComPtr<ICoreWebView2> webview;
    std::mutex updateMutex;
    std::optional<cinejoy::win_updater::StagedUpdate> stagedUpdate;
    std::string dismissedBannerVersion;
    bool deferredApplyArmed = false;
    bool launchedUpdater = false;
    std::atomic<bool> shuttingDown{false};
    std::atomic<bool> updateCheckInFlight{false};
    std::atomic<HINTERNET> activeUpdateSession{nullptr};
    std::thread updateThread;
    int failedNavAttempts = 0;
    std::wstring lastFailedUrl = kHomeUrl;
};

std::shared_ptr<AppState> gState;

void layoutErrorOverlay(HWND hwnd) {
    if (!gState || !gState->errorOverlayHwnd) {
        return;
    }
    RECT rc{};
    GetClientRect(hwnd, &rc);
    int w = rc.right - rc.left;
    int h = rc.bottom - rc.top;
    SetWindowPos(gState->errorOverlayHwnd, HWND_TOP, 0, 0, w, h, SWP_NOACTIVATE);
    int cy = h / 2;
    if (gState->errorTitleHwnd) {
        SetWindowPos(gState->errorTitleHwnd, nullptr, 40, cy - 64, std::max(200, w - 80), 34, SWP_NOZORDER);
    }
    if (gState->errorStatusHwnd) {
        SetWindowPos(gState->errorStatusHwnd, nullptr, 40, cy - 22, std::max(200, w - 80), 26, SWP_NOZORDER);
    }
    if (gState->errorRetryBtnHwnd) {
        int btnW = 140;
        int btnH = 40;
        SetWindowPos(gState->errorRetryBtnHwnd, nullptr, (w - btnW) / 2, cy + 18, btnW, btnH, SWP_NOZORDER);
    }
}

void resizeWebView() {
    if (!gState) return;
    if (gState->controller && gState->hwnd) {
        RECT bounds{};
        GetClientRect(gState->hwnd, &bounds);
        gState->controller->put_Bounds(bounds);
    }
    if (gState->hwnd) {
        layoutErrorOverlay(gState->hwnd);
    }
}

void hideErrorOverlay() {
    if (!gState || !gState->hwnd) return;
    KillTimer(gState->hwnd, kErrorRetryTimerId);
    gState->failedNavAttempts = 0;
    if (gState->errorOverlayHwnd) {
        ShowWindow(gState->errorOverlayHwnd, SW_HIDE);
    }
    if (gState->controller) {
        gState->controller->put_IsVisible(TRUE);
    }
}

void showErrorOverlay(const std::wstring& failedUrl) {
    if (!gState || !gState->hwnd) return;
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
    }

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
}

void setBorderlessFullscreen(HWND hwnd, bool enable) {
    if (!gState || gState->isBorderlessFullscreen == enable) return;
    DWORD style = static_cast<DWORD>(GetWindowLongW(hwnd, GWL_STYLE));
    if (enable) {
        GetWindowPlacement(hwnd, &gState->savedPlacement);
        MONITORINFO mi{sizeof(MONITORINFO)};
        if (GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTOPRIMARY), &mi)) {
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
        }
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

void pushUpdateBannerIfReady() {
    if (!gState || !gState->webview || gState->shuttingDown.load()) {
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

    std::string bannerJson;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (!gState->stagedUpdate.has_value()) {
            return;
        }
        if (!cinejoy::updater::shouldShowUpdateBanner(
                gState->stagedUpdate->version,
                gState->dismissedBannerVersion)) {
            return;
        }
        bannerJson = gState->stagedUpdate->bannerJson;
    }
    std::wstring script = L"if (window.__cinejoyShowUpdateBanner) { window.__cinejoyShowUpdateBanner(" +
        cinejoy::win_updater::utf8ToWide(bannerJson) + L"); }";
    gState->webview->ExecuteScript(script.c_str(), nullptr);
}

void handleWebMessage(const std::string& senderUrlUtf8, const std::string& rawJson) {
    if (!gState || !gState->webview || gState->shuttingDown.load()) {
        return;
    }
    if (!cinejoy::adblock::isCineJoyHttpsUrl(senderUrlUtf8)) {
        return;
    }

    auto msgType = cinejoy::updater::extractJsonStringField(rawJson, "type");
    if (!msgType) {
        return;
    }
    if (*msgType == "routeChanged") {
        pushUpdateBannerIfReady();
    } else if (*msgType == "applyUpdateNow") {
        bool shouldLaunch = false;
        bool isDownloadMode = false;
        std::wstring stagedPath;
        std::wstring releaseUrl;
        {
            std::lock_guard<std::mutex> lock(gState->updateMutex);
            if (gState->stagedUpdate.has_value()) {
                releaseUrl = gState->stagedUpdate->releaseUrl;
                if (gState->stagedUpdate->canApplyInPlace) {
                    if (!gState->launchedUpdater && !gState->stagedUpdate->stagedExePath.empty()) {
                        stagedPath = gState->stagedUpdate->stagedExePath;
                        gState->launchedUpdater = true;
                        shouldLaunch = true;
                    }
                } else {
                    isDownloadMode = true;
                }
            }
        }
        if (shouldLaunch) {
            if (cinejoy::win_updater::launchStagedUpdater(stagedPath, true)) {
                DestroyWindow(gState->hwnd);
            } else {
                {
                    std::lock_guard<std::mutex> lock(gState->updateMutex);
                    gState->launchedUpdater = false;
                }
                if (!releaseUrl.empty()) {
                    ShellExecuteW(gState->hwnd, L"open", releaseUrl.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
                }
            }
        } else if (isDownloadMode && !releaseUrl.empty()) {
            ShellExecuteW(gState->hwnd, L"open", releaseUrl.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
        }
    } else if (*msgType == "dismissUpdateBanner") {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (gState->stagedUpdate.has_value()) {
            gState->dismissedBannerVersion = gState->stagedUpdate->version;
            if (gState->stagedUpdate->canApplyInPlace) {
                gState->deferredApplyArmed = true;
            }
        }
    } else if (*msgType == "toggleFullscreen") {
        setBorderlessFullscreen(gState->hwnd, !gState->isBorderlessFullscreen);
    }
}

void triggerDeferredUpdateIfArmed() {
    if (!gState) return;
    std::wstring stagedPath;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (gState->deferredApplyArmed && gState->stagedUpdate.has_value() &&
            gState->stagedUpdate->canApplyInPlace && !gState->launchedUpdater) {
            stagedPath = gState->stagedUpdate->stagedExePath;
            gState->launchedUpdater = true;
        }
    }
    if (!stagedPath.empty()) {
        cinejoy::win_updater::launchStagedUpdater(stagedPath, false);
    }
}

void stopUpdateThreadSafely() {
    if (!gState) return;
    gState->shuttingDown.store(true);
    HINTERNET hSess = gState->activeUpdateSession.exchange(nullptr);
    if (hSess != nullptr) {
        WinHttpCloseHandle(hSess);
    }
    if (gState->updateThread.joinable()) {
        gState->updateThread.join();
    }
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
        case WM_NCDESTROY:
            if (popup) {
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

void attachAdblockAndNavPolicies(ICoreWebView2* wv, ICoreWebView2Environment* env, bool isPopup) {
    ComPtr<ICoreWebView2Settings> settings;
    if (SUCCEEDED(wv->get_Settings(&settings)) && settings) {
        settings->put_IsScriptEnabled(TRUE);
        settings->put_IsWebMessageEnabled(isPopup ? FALSE : TRUE);
        settings->put_AreDefaultScriptDialogsEnabled(TRUE);
        settings->put_IsStatusBarEnabled(FALSE);
        settings->put_IsZoomControlEnabled(FALSE);
        settings->put_AreDevToolsEnabled(FALSE);
    }

    wv->AddWebResourceRequestedFilter(L"*", COREWEBVIEW2_WEB_RESOURCE_CONTEXT_ALL);

    EventRegistrationToken token{};
    ComPtr<ICoreWebView2Environment> envRef(env);
    wv->add_WebResourceRequested(
        Callback<ICoreWebView2WebResourceRequestedEventHandler>(
            [envRef](ICoreWebView2*, ICoreWebView2WebResourceRequestedEventArgs* args) -> HRESULT {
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
                if (cinejoy::adblock::isBlockedUrl(uriUtf8) && envRef) {
                    ComPtr<ICoreWebView2WebResourceResponse> emptyResp;
                    if (SUCCEEDED(envRef->CreateWebResourceResponse(nullptr, 200, L"OK", L"Content-Type: text/plain", &emptyResp))) {
                        args->put_Response(emptyResp.Get());
                    }
                }
                return S_OK;
            }
        ).Get(),
        &token
    );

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
        &token
    );

    if (isPopup) {
        wv->add_NewWindowRequested(
            Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
                    args->put_Handled(TRUE);
                    return S_OK;
                }
            ).Get(),
            &token
        );
    }
}

void createScopedPopupWindow(ICoreWebView2NewWindowRequestedEventArgs* args) {
    if (!gState || !gState->env) {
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

    ComPtr<ICoreWebView2NewWindowRequestedEventArgs> argsRef(args);
    gState->env->CreateCoreWebView2Controller(
        popupHwnd,
        Callback<ICoreWebView2CreateCoreWebView2ControllerCompletedHandler>(
            [popupHwnd, argsRef, deferral](HRESULT hr, ICoreWebView2Controller* ctrl) -> HRESULT {
                if (!IsWindow(popupHwnd)) {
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
                if (FAILED(hr) || ctrl == nullptr || !gState || !gState->env) {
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
                attachAdblockAndNavPolicies(livePopup->webview.Get(), gState->env.Get(), true);

                EventRegistrationToken closeToken{};
                livePopup->webview->add_WindowCloseRequested(
                    Callback<ICoreWebView2WindowCloseRequestedEventHandler>(
                        [popupHwnd](ICoreWebView2*, IUnknown*) -> HRESULT {
                            if (IsWindow(popupHwnd)) {
                                DestroyWindow(popupHwnd);
                            }
                            return S_OK;
                        }
                    ).Get(),
                    &closeToken
                );

                argsRef->put_NewWindow(livePopup->webview.Get());
                argsRef->put_Handled(TRUE);
                deferral->Complete();
                return S_OK;
            }
        ).Get()
    );
}

void initWebView2(HWND hwnd) {
    std::wstring profileDir = cinejoy::win_updater::getLocalAppDataCineJoyDir() + L"\\WebView2";
    HRESULT hr = CreateCoreWebView2EnvironmentWithOptions(
        nullptr,
        profileDir.c_str(),
        nullptr,
        Callback<ICoreWebView2CreateCoreWebView2EnvironmentCompletedHandler>(
            [hwnd](HRESULT envHr, ICoreWebView2Environment* env) -> HRESULT {
                if (FAILED(envHr) || env == nullptr || !gState) {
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
                        [hwnd](HRESULT ctrlHr, ICoreWebView2Controller* controller) -> HRESULT {
                            if (FAILED(ctrlHr) || controller == nullptr || !gState) {
                                PostQuitMessage(1);
                                return ctrlHr;
                            }
                            gState->controller = controller;
                            controller->get_CoreWebView2(&gState->webview);
                            if (!gState->webview) {
                                PostQuitMessage(1);
                                return E_FAIL;
                            }

                            ComPtr<ICoreWebView2Controller2> controller2;
                            if (SUCCEEDED(controller->QueryInterface(IID_PPV_ARGS(&controller2)))) {
                                COREWEBVIEW2_COLOR bg{255, 5, 5, 5};
                                controller2->put_DefaultBackgroundColor(bg);
                            }

                            attachAdblockAndNavPolicies(gState->webview.Get(), gState->env.Get(), false);

                            const std::wstring docStartScript = cinejoy::scripts::buildDocumentStartScript();
                            gState->webview->AddScriptToExecuteOnDocumentCreated(
                                docStartScript.c_str(),
                                nullptr
                            );

                            EventRegistrationToken token{};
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
                                &token
                            );

                            gState->webview->add_NewWindowRequested(
                                Callback<ICoreWebView2NewWindowRequestedEventHandler>(
                                    [](ICoreWebView2*, ICoreWebView2NewWindowRequestedEventArgs* args) -> HRESULT {
                                        createScopedPopupWindow(args);
                                        return S_OK;
                                    }
                                ).Get(),
                                &token
                            );

                            gState->webview->add_NavigationCompleted(
                                Callback<ICoreWebView2NavigationCompletedEventHandler>(
                                    [](ICoreWebView2* sender, ICoreWebView2NavigationCompletedEventArgs* args) -> HRESULT {
                                        BOOL isSuccess = FALSE;
                                        args->get_IsSuccess(&isSuccess);
                                        if (isSuccess) {
                                            hideErrorOverlay();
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
                                        showErrorOverlay(failedUrl);
                                        return S_OK;
                                    }
                                ).Get(),
                                &token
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
                                &token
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
                                &token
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
                SetTextColor(hdc, RGB(255, 214, 10));
            } else {
                SetTextColor(hdc, RGB(180, 190, 200));
            }
            static HBRUSH darkBrush = CreateSolidBrush(RGB(5, 5, 5));
            return reinterpret_cast<LRESULT>(darkBrush);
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

void triggerBackgroundUpdateCheck(HWND hwnd) {
    if (!gState || gState->shuttingDown.load()) {
        return;
    }
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (gState->launchedUpdater) {
            return;
        }
    }
    bool expected = false;
    if (!gState->updateCheckInFlight.compare_exchange_strong(expected, true)) {
        return;
    }
    if (gState->updateThread.joinable()) {
        gState->updateThread.join();
    }
    std::string alreadyStagedVersion;
    {
        std::lock_guard<std::mutex> lock(gState->updateMutex);
        if (gState->stagedUpdate.has_value()) {
            alreadyStagedVersion = gState->stagedUpdate->version;
        }
    }
    auto stateRef = gState;
    gState->updateThread = std::thread([stateRef, hwnd, alreadyStagedVersion]() {
        struct InFlightGuard {
            std::atomic<bool>& flag;
            ~InFlightGuard() { flag.store(false); }
        } guard{stateRef->updateCheckInFlight};

        auto staged = cinejoy::win_updater::checkAndStageLatest(
            CINEJOY_VERSION,
            alreadyStagedVersion,
            &stateRef->shuttingDown,
            &stateRef->activeUpdateSession
        );
        if (staged.has_value() && !stateRef->shuttingDown.load()) {
            {
                std::lock_guard<std::mutex> lock(stateRef->updateMutex);
                stateRef->stagedUpdate = std::move(*staged);
            }
            if (!stateRef->shuttingDown.load()) {
                PostMessageW(hwnd, WM_APP_UPDATE_READY, 0, 0);
            }
        }
    });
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
            resizeWebView();
            return 0;
        case WM_COMMAND:
            if (LOWORD(wParam) == kRetryButtonId && gState && gState->webview) {
                KillTimer(hwnd, kErrorRetryTimerId);
                gState->webview->Navigate(gState->lastFailedUrl.c_str());
                return 0;
            }
            break;
        case WM_TIMER:
            if (wParam == kErrorRetryTimerId && gState && gState->webview) {
                KillTimer(hwnd, kErrorRetryTimerId);
                gState->webview->Navigate(gState->lastFailedUrl.c_str());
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
        case WM_CLOSE:
            triggerDeferredUpdateIfArmed();
            DestroyWindow(hwnd);
            return 0;
        case WM_DESTROY:
            KillTimer(hwnd, kErrorRetryTimerId);
            KillTimer(hwnd, kUpdateInitialTimerId);
            KillTimer(hwnd, kUpdatePeriodicTimerId);
            triggerDeferredUpdateIfArmed();
            stopUpdateThreadSafely();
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

    WNDCLASSEXW wc{};
    wc.cbSize = sizeof(wc);
    wc.lpfnWndProc = wndProc;
    wc.hInstance = hInstance;
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    wc.hbrBackground = CreateSolidBrush(RGB(5, 5, 5));
    wc.lpszClassName = kWindowClassName;
    RegisterClassExW(&wc);

    WNDCLASSEXW popupWc{};
    popupWc.cbSize = sizeof(popupWc);
    popupWc.lpfnWndProc = popupWndProc;
    popupWc.hInstance = hInstance;
    popupWc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    popupWc.hbrBackground = CreateSolidBrush(RGB(5, 5, 5));
    popupWc.lpszClassName = kPopupClassName;
    RegisterClassExW(&popupWc);

    WNDCLASSEXW overlayWc{};
    overlayWc.cbSize = sizeof(overlayWc);
    overlayWc.lpfnWndProc = errorOverlayWndProc;
    overlayWc.hInstance = hInstance;
    overlayWc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    overlayWc.hbrBackground = CreateSolidBrush(RGB(5, 5, 5));
    overlayWc.lpszClassName = kErrorOverlayClassName;
    RegisterClassExW(&overlayWc);

    HMONITOR monitor = MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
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
        gState.reset();
        CoUninitialize();
        return 1;
    }

    applyDarkTitlebar(hwnd);
    gState->hwnd = hwnd;
    gState->savedPlacement.rcNormalPosition = RECT{x, y, x + w, y + h};
    gState->savedPlacement.showCmd = SW_SHOWNORMAL;

    ShowWindow(hwnd, SW_SHOW);
    UpdateWindow(hwnd);

    initWebView2(hwnd);

    SetTimer(hwnd, kUpdateInitialTimerId, cinejoy::updater::kUpdateInitialCheckDelayMs, nullptr);
    SetTimer(hwnd, kUpdatePeriodicTimerId, cinejoy::updater::kUpdateCheckIntervalMs, nullptr);

    MSG msg{};
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }

    stopUpdateThreadSafely();
    if (gState) {
        gState->webview.Reset();
        gState->controller.Reset();
        gState->env.Reset();
        gState.reset();
    }
    CoUninitialize();
    return static_cast<int>(msg.wParam);
}
