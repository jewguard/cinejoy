#pragma once

// Checks GitHub Releases for a newer GuruStream build. Uses WinHTTP with the system proxy settings.
// The update is never installed silently: the user is offered the download page.

#include <windows.h>
#include <winhttp.h>

#include <optional>
#include <string>

#include "release_core.hpp"

#pragma comment(lib, "winhttp.lib")

namespace gurustream::updater {

inline std::optional<std::string> fetchLatestReleaseJson() {
    constexpr DWORD kMaxBytes = 2 * 1024 * 1024;
    std::optional<std::string> body;

    HINTERNET session = WinHttpOpen(L"GuruStream-Windows/1.0", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                                    WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
    if (!session) {
        return std::nullopt;
    }
    WinHttpSetTimeouts(session, 10000, 10000, 10000, 10000);

    HINTERNET connection = WinHttpConnect(session, L"api.github.com", INTERNET_DEFAULT_HTTPS_PORT, 0);
    HINTERNET request = nullptr;
    if (connection) {
        request = WinHttpOpenRequest(connection, L"GET", L"/repos/Antisocialdude/GuruStreamm/releases/latest",
                                     nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
    }

    if (request &&
        WinHttpAddRequestHeaders(request, L"Accept: application/vnd.github+json\r\nUser-Agent: GuruStream-Windows\r\n",
                                 static_cast<DWORD>(-1), WINHTTP_ADDREQ_FLAG_ADD) &&
        WinHttpSendRequest(request, WINHTTP_NO_ADDITIONAL_HEADERS, 0, nullptr, 0, 0, 0) &&
        WinHttpReceiveResponse(request, nullptr)) {
        DWORD status = 0;
        DWORD statusSize = sizeof(status);
        if (WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER, WINHTTP_HEADER_NAME_BY_INDEX,
                                &status, &statusSize, WINHTTP_NO_HEADER_INDEX) &&
            status == 200) {
            std::string data;
            DWORD available = 0;
            while (WinHttpQueryDataAvailable(request, &available) && available > 0) {
                if (data.size() + available > kMaxBytes) {
                    data.clear();
                    break;
                }
                size_t old = data.size();
                data.resize(old + available);
                DWORD read = 0;
                if (!WinHttpReadData(request, data.data() + old, available, &read)) {
                    data.clear();
                    break;
                }
                data.resize(old + read);
            }
            if (!data.empty()) {
                body = std::move(data);
            }
        }
    }

    if (request) WinHttpCloseHandle(request);
    if (connection) WinHttpCloseHandle(connection);
    WinHttpCloseHandle(session);
    return body;
}

inline std::optional<Release> checkForUpdate(const std::string& currentVersion) {
    auto json = fetchLatestReleaseJson();
    if (!json) {
        return std::nullopt;
    }
    auto release = parseLatestRelease(*json);
    if (!release || !isNewerVersion(release->tag, currentVersion)) {
        return std::nullopt;
    }
    return release;
}

}  // namespace gurustream::updater
