#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <string>

namespace cinejoy::startup {

inline constexpr uint32_t kSplashTimeoutMs = 3500;
inline constexpr uint32_t kSlowLoadMs = 20000;
inline constexpr uint32_t kNetworkReturnDelayMs = 1200;
inline constexpr const wchar_t* kSlowMessage = L"Still connecting. Your connection looks slow.";

inline constexpr uintptr_t kErrorRetryTimerId = 101;
inline constexpr uintptr_t kUpdateInitialTimerId = 102;
inline constexpr uintptr_t kUpdatePeriodicTimerId = 103;
inline constexpr uintptr_t kSplashTimeoutTimerId = 104;
inline constexpr uintptr_t kBlankWatchdogTimerId = 105;
inline constexpr uintptr_t kNetworkReturnTimerId = 106;
inline constexpr uintptr_t kDownloadNoteTimerId = 107;

inline constexpr std::array<uintptr_t, 7> kTimerIds = {
    kErrorRetryTimerId,
    kUpdateInitialTimerId,
    kUpdatePeriodicTimerId,
    kSplashTimeoutTimerId,
    kBlankWatchdogTimerId,
    kNetworkReturnTimerId,
    kDownloadNoteTimerId
};

constexpr bool timerIdsAreUnique() {
    for (size_t i = 0; i < kTimerIds.size(); ++i) {
        for (size_t j = i + 1; j < kTimerIds.size(); ++j) {
            if (kTimerIds[i] == kTimerIds[j]) {
                return false;
            }
        }
    }
    return true;
}

static_assert(timerIdsAreUnique());

constexpr bool keepSplash(bool pageCommitted, bool errorVisible) {
    return !pageCommitted && !errorVisible;
}

inline std::string pageAfterCrash(const std::string& page, bool ours, int crashes) {
    return ours && crashes <= 1 ? page : std::string();
}

inline bool offersHome(const std::string& failedUrl) {
    size_t scheme = failedUrl.find("://");
    size_t start = failedUrl.find('/', scheme == std::string::npos ? 0 : scheme + 3);
    if (start == std::string::npos) {
        return false;
    }
    size_t first = failedUrl.find_first_not_of('/', start);
    return first != std::string::npos && failedUrl[first] != '?' && failedUrl[first] != '#';
}

constexpr bool retryOnNetworkReturn(bool errorVisible, bool errorFromNetwork, bool minimized) {
    return errorVisible && errorFromNetwork && !minimized;
}

}
