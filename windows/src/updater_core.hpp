#pragma once

#include "adblock.hpp"
#include <array>
#include <cctype>
#include <cstddef>
#include <cstdint>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <tuple>
#include <unordered_map>
#include <variant>
#include <vector>

namespace cinejoy::updater {

inline constexpr uint32_t kUpdateInitialCheckDelayMs = 4500u;
inline constexpr uint32_t kUpdateCheckIntervalSeconds = 20u * 60u;
inline constexpr uint32_t kUpdateCheckIntervalMs = kUpdateCheckIntervalSeconds * 1000u;
inline constexpr uint32_t kManualUpdateCheckCooldownMs = 12000u;

inline uint32_t updateCheckDelayAfterRestoreMs(uint64_t lastCheckedAtMs, uint64_t nowMs) {
    if (lastCheckedAtMs == 0 || nowMs < lastCheckedAtMs || nowMs - lastCheckedAtMs >= kUpdateCheckIntervalMs) {
        return kUpdateInitialCheckDelayMs;
    }
    uint64_t left = kUpdateCheckIntervalMs - (nowMs - lastCheckedAtMs);
    return left < kUpdateInitialCheckDelayMs ? kUpdateInitialCheckDelayMs : static_cast<uint32_t>(left);
}

enum class UpdateCheckStatus {
    Available,
    Downloading,
    UpToDate,
    RateLimited,
    Offline,
    Error
};

inline const char* updateCheckStatusToString(UpdateCheckStatus st) {
    switch (st) {
        case UpdateCheckStatus::Available: return "available";
        case UpdateCheckStatus::Downloading: return "downloading";
        case UpdateCheckStatus::UpToDate: return "up_to_date";
        case UpdateCheckStatus::RateLimited: return "rate_limited";
        case UpdateCheckStatus::Offline: return "offline";
        case UpdateCheckStatus::Error:
        default:
            return "error";
    }
}

enum class UpdateSource {
    None,
    Github,
    Gitea,
    Offline
};

inline const char* updateSourceToString(UpdateSource src) {
    switch (src) {
        case UpdateSource::Github: return "github";
        case UpdateSource::Gitea: return "gitea";
        case UpdateSource::Offline: return "offline";
        case UpdateSource::None:
        default:
            return "";
    }
}

inline const char* updateSourceToLabel(UpdateSource src) {
    switch (src) {
        case UpdateSource::Github: return "GitHub";
        case UpdateSource::Gitea: return "Mirror (git.jewguard.dev)";
        case UpdateSource::Offline: return "Offline";
        case UpdateSource::None:
        default:
            return "Not checked yet";
    }
}

struct SemVer {
    int major = 0;
    int minor = 0;
    int patch = 0;
};

struct ChangelogSummary {
    std::vector<std::string> added;
    std::vector<std::string> fixed;
    std::vector<std::string> removed;
};

inline std::string trimWhitespace(std::string_view sv) {
    size_t start = 0;
    while (start < sv.size() && std::isspace(static_cast<unsigned char>(sv[start]))) {
        start++;
    }
    size_t end = sv.size();
    while (end > start && std::isspace(static_cast<unsigned char>(sv[end - 1]))) {
        end--;
    }
    return std::string(sv.substr(start, end - start));
}

inline std::string truncateUtf8(std::string_view input, size_t maxBytes) {
    if (input.size() <= maxBytes) {
        return std::string(input);
    }
    size_t end = maxBytes;
    while (end > 0 && (static_cast<unsigned char>(input[end]) & 0xC0u) == 0x80u) {
        end--;
    }
    return std::string(input.substr(0, end));
}

inline std::string normalizePathForComparison(std::string_view raw, bool caseInsensitive) {
    std::string out;
    out.reserve(raw.size());
    for (char ch : raw) {
        char norm = (ch == '\\') ? '/' : ch;
        if (caseInsensitive) {
            norm = static_cast<char>(std::tolower(static_cast<unsigned char>(norm)));
        }
        out.push_back(norm);
    }
    while (out.size() > 1 && out.back() == '/') {
        out.pop_back();
    }
    return out;
}

inline bool hasExeExtensionCaseInsensitive(std::string_view path) {
    if (path.size() < 4) {
        return false;
    }
    std::string tail = adblock::toLowerAscii(path.substr(path.size() - 4));
    return tail == ".exe";
}

inline bool isCanonicalChildPath(std::string_view childCanonical, std::string_view rootCanonical, bool caseInsensitive = true) {
    std::string root = normalizePathForComparison(rootCanonical, caseInsensitive);
    std::string child = normalizePathForComparison(childCanonical, caseInsensitive);
    if (root.empty() || child.size() <= root.size() + 1) {
        return false;
    }
    if (child.compare(0, root.size(), root) != 0) {
        return false;
    }
    return child[root.size()] == '/';
}

inline std::optional<SemVer> parseSemVer(std::string_view raw, bool requireVPrefix) {
    std::string s = trimWhitespace(raw);
    if (s.empty()) {
        return std::nullopt;
    }
    if (requireVPrefix) {
        if (s[0] != 'v') {
            return std::nullopt;
        }
        s.erase(0, 1);
    } else if (s[0] == 'v') {
        s.erase(0, 1);
    }
    int nums[3] = {0, 0, 0};
    size_t pos = 0;
    for (int part = 0; part < 3; part++) {
        auto dot = s.find('.', pos);
        if (part < 2 && dot == std::string::npos) {
            return std::nullopt;
        }
        if (part == 2 && dot != std::string::npos) {
            return std::nullopt;
        }
        std::string_view tok = (dot == std::string::npos)
            ? std::string_view(s).substr(pos)
            : std::string_view(s).substr(pos, dot - pos);
        if (tok.empty() || tok.size() > 9) {
            return std::nullopt;
        }
        int value = 0;
        for (char c : tok) {
            if (c < '0' || c > '9') {
                return std::nullopt;
            }
            value = value * 10 + (c - '0');
        }
        nums[part] = value;
        if (dot != std::string::npos) {
            pos = dot + 1;
        }
    }
    return SemVer{nums[0], nums[1], nums[2]};
}

inline bool isNewerVersion(std::string_view candidateTag, std::string_view currentVersion) {
    auto cand = parseSemVer(candidateTag, true);
    auto curr = parseSemVer(currentVersion, false);
    if (!cand || !curr) {
        return false;
    }
    return std::tie(cand->major, cand->minor, cand->patch) >
        std::tie(curr->major, curr->minor, curr->patch);
}

inline bool shouldStageUpdate(
    std::string_view candidateTag,
    std::string_view currentVersion,
    std::string_view alreadyStagedVersion
) {
    if (!isNewerVersion(candidateTag, currentVersion)) {
        return false;
    }
    if (!alreadyStagedVersion.empty() && !isNewerVersion(candidateTag, alreadyStagedVersion)) {
        return false;
    }
    return true;
}

inline bool shouldShowUpdateBanner(std::string_view stagedVersion, std::string_view dismissedVersion) {
    return !stagedVersion.empty() && stagedVersion != dismissedVersion;
}

inline bool hasUrlUserInfo(std::string_view rawUrl) {
    auto schemeEnd = rawUrl.find("://");
    if (schemeEnd == std::string_view::npos) {
        return false;
    }
    std::string_view rest = rawUrl.substr(schemeEnd + 3);
    auto authorityEnd = rest.find_first_of("/?#");
    std::string_view authority = (authorityEnd == std::string_view::npos) ? rest : rest.substr(0, authorityEnd);
    return authority.find('@') != std::string_view::npos;
}

inline bool containsDisallowedPercentEncoding(std::string_view raw);

inline bool hasCleanPathCharacters(std::string_view rawUrl) {
    if (rawUrl.empty()) {
        return false;
    }
    for (unsigned char uc : rawUrl) {
        if (uc <= 0x20u || uc == 0x7Fu || uc == '\\') {
            return false;
        }
    }
    if (rawUrl.find("..") != std::string_view::npos) {
        return false;
    }
    std::string lowerRaw = adblock::toLowerAscii(rawUrl);
    if (lowerRaw.find("%2e%2e") != std::string::npos ||
        lowerRaw.find("%2e.") != std::string::npos ||
        lowerRaw.find(".%2e") != std::string::npos ||
        lowerRaw.find("%5c") != std::string::npos ||
        containsDisallowedPercentEncoding(rawUrl)) {
        return false;
    }
    return true;
}

inline bool isAllowedGiteaDownloadUrl(std::string_view rawUrl) {
    if (!hasCleanPathCharacters(rawUrl)) {
        return false;
    }
    adblock::ParsedUrlParts parts;
    if (!adblock::parseUrlParts(rawUrl, parts)) {
        return false;
    }
    if (parts.scheme != "https" || parts.hasUserInfo || parts.host != "git.jewguard.dev") {
        return false;
    }
    if (parts.port != -1 && parts.port != 443) {
        return false;
    }
    std::string lowerPath = adblock::toLowerAscii(parts.path);
    return lowerPath.rfind("/admin/cinejoy/releases/download/", 0) == 0 ||
        lowerPath.rfind("/attachments/", 0) == 0;
}

inline bool isAllowedDownloadUrlForSource(std::string_view rawUrl, UpdateSource source) {
    if (source == UpdateSource::Gitea) {
        return isAllowedGiteaDownloadUrl(rawUrl);
    }
    adblock::ParsedUrlParts parts;
    if (!adblock::parseUrlParts(rawUrl, parts)) {
        return false;
    }
    if (parts.scheme != "https" || parts.hasUserInfo) {
        return false;
    }
    if (parts.port != -1 && parts.port != 443) {
        return false;
    }
    return parts.host == "github.com" ||
        parts.host == "objects.githubusercontent.com" ||
        parts.host == "release-assets.githubusercontent.com";
}

inline bool isAllowedDownloadUrl(std::string_view rawUrl) {
    return isAllowedDownloadUrlForSource(rawUrl, UpdateSource::Github) ||
        isAllowedGiteaDownloadUrl(rawUrl);
}

inline int hexDigitValue(char ch) {
    if (ch >= '0' && ch <= '9') return ch - '0';
    if (ch >= 'A' && ch <= 'F') return ch - 'A' + 10;
    if (ch >= 'a' && ch <= 'f') return ch - 'a' + 10;
    return -1;
}

inline bool containsDisallowedPercentEncoding(std::string_view raw) {
    for (size_t i = 0; i + 2 < raw.size(); i++) {
        if (raw[i] == '%') {
            int hi = hexDigitValue(raw[i + 1]);
            int lo = hexDigitValue(raw[i + 2]);
            if (hi >= 0 && lo >= 0) {
                int byte = (hi << 4) | lo;
                if (byte <= 0x20 || byte == 0x7F || byte == 0x5C) {
                    return true;
                }
            }
        }
    }
    return false;
}

inline bool isAllowedReleasePageUrl(std::string_view rawUrl) {
    if (!hasCleanPathCharacters(rawUrl)) {
        return false;
    }
    adblock::ParsedUrlParts parts;
    if (!adblock::parseUrlParts(rawUrl, parts)) {
        return false;
    }
    if (parts.scheme != "https" || parts.hasUserInfo) {
        return false;
    }
    if (parts.port != -1 && parts.port != 443) {
        return false;
    }
    if (parts.path.find("..") != std::string::npos) {
        return false;
    }
    if (parts.host == "github.com") {
        return rawUrl.rfind("https://github.com/jewguard/cinejoy/releases/", 0) == 0 &&
            parts.path.rfind("/jewguard/cinejoy/releases/", 0) == 0;
    }
    if (parts.host == "git.jewguard.dev") {
        return rawUrl.rfind("https://git.jewguard.dev/admin/cinejoy/releases/", 0) == 0 &&
            parts.path.rfind("/admin/cinejoy/releases/", 0) == 0;
    }
    return false;
}

inline std::optional<size_t> parseLeadingUriSchemeEnd(std::string_view input) {
    if (input.empty() || !std::isalpha(static_cast<unsigned char>(input[0]))) {
        return std::nullopt;
    }
    for (size_t i = 1; i < input.size(); i++) {
        unsigned char c = static_cast<unsigned char>(input[i]);
        if (input[i] == ':') {
            return i;
        }
        if (!(std::isalnum(c) || c == '+' || c == '-' || c == '.')) {
            return std::nullopt;
        }
    }
    return std::nullopt;
}

inline std::optional<std::string> resolveRedirectUrl(std::string_view baseUrl, std::string_view rawLocation) {
    std::string loc = trimWhitespace(rawLocation);
    if (loc.empty()) {
        return std::nullopt;
    }
    for (unsigned char uc : loc) {
        if (uc <= 0x20u || uc == 0x7Fu) {
            return std::nullopt;
        }
    }
    if (loc[0] == '\\' || (loc.size() >= 2 && loc[0] == '/' && loc[1] == '\\')) {
        return std::nullopt;
    }
    if (auto schemeEndPos = parseLeadingUriSchemeEnd(loc)) {
        std::string locScheme = adblock::toLowerAscii(std::string_view(loc).substr(0, *schemeEndPos));
        if (locScheme != "https") {
            return std::nullopt;
        }
        std::string_view rest = std::string_view(loc).substr(*schemeEndPos + 1);
        if (rest.rfind("//", 0) != 0) {
            return std::nullopt;
        }
        if (hasUrlUserInfo(loc)) {
            return std::nullopt;
        }
        return loc;
    }
    auto schemeEnd = baseUrl.find("://");
    if (schemeEnd == std::string_view::npos) {
        return std::nullopt;
    }
    std::string_view scheme = baseUrl.substr(0, schemeEnd);
    std::string_view afterScheme = baseUrl.substr(schemeEnd + 3);
    auto authorityEnd = afterScheme.find_first_of("/?#");
    std::string_view authority = (authorityEnd == std::string_view::npos)
        ? afterScheme
        : afterScheme.substr(0, authorityEnd);
    if (authority.empty()) {
        return std::nullopt;
    }
    if (loc.size() >= 2 && loc[0] == '/' && loc[1] == '/') {
        std::string resolved = adblock::toLowerAscii(scheme) + ":" + loc;
        if (hasUrlUserInfo(resolved)) {
            return std::nullopt;
        }
        return resolved;
    }
    std::string origin = adblock::toLowerAscii(scheme) + "://" + std::string(authority);
    if (loc[0] == '/') {
        return origin + loc;
    }
    if (loc[0] == '?') {
        auto queryPos = afterScheme.find('?');
        std::string_view pathPart = (authorityEnd == std::string_view::npos)
            ? std::string_view("/")
            : ((queryPos == std::string_view::npos)
                ? afterScheme.substr(authorityEnd)
                : afterScheme.substr(authorityEnd, queryPos - authorityEnd));
        if (pathPart.empty() || pathPart[0] != '/') {
            return origin + "/" + loc;
        }
        return origin + std::string(pathPart) + loc;
    }
    if (loc[0] == '#') {
        return std::nullopt;
    }
    std::string basePath = "/";
    if (authorityEnd != std::string_view::npos && afterScheme[authorityEnd] == '/') {
        auto qPos = afterScheme.find_first_of("?#", authorityEnd);
        basePath = std::string(
            qPos == std::string_view::npos
                ? afterScheme.substr(authorityEnd)
                : afterScheme.substr(authorityEnd, qPos - authorityEnd)
        );
    }
    auto lastSlash = basePath.rfind('/');
    std::string dirPath = (lastSlash == std::string::npos) ? "/" : basePath.substr(0, lastSlash + 1);
    return origin + dirPath + loc;
}

inline bool constantTimeEquals(std::string_view a, std::string_view b) {
    if (a.size() != b.size()) {
        return false;
    }
    unsigned char diff = 0;
    for (size_t i = 0; i < a.size(); i++) {
        diff |= static_cast<unsigned char>(a[i] ^ b[i]);
    }
    return diff == 0;
}

inline std::unordered_map<std::string, std::string> parseSha256Sums(std::string_view content) {
    std::unordered_map<std::string, std::string> out;
    std::istringstream iss{std::string(content)};
    std::string line;
    while (std::getline(iss, line)) {
        std::string trimmed = trimWhitespace(line);
        if (trimmed.size() < 66) {
            continue;
        }
        std::string hex = adblock::toLowerAscii(std::string_view(trimmed).substr(0, 64));
        bool validHex = true;
        for (char c : hex) {
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) {
                validHex = false;
                break;
            }
        }
        if (!validHex || !std::isspace(static_cast<unsigned char>(trimmed[64]))) {
            continue;
        }
        std::string fileToken = trimWhitespace(std::string_view(trimmed).substr(64));
        if (!fileToken.empty() && fileToken[0] == '*') {
            fileToken.erase(0, 1);
        }
        auto slash = fileToken.find_last_of("/\\");
        if (slash != std::string::npos) {
            fileToken = fileToken.substr(slash + 1);
        }
        if (!fileToken.empty()) {
            out[fileToken] = hex;
        }
    }
    return out;
}

inline ChangelogSummary parseShortChangelog(std::string_view markdown) {
    ChangelogSummary summary;
    std::istringstream iss{std::string(markdown)};
    std::string rawLine;
    std::string section;
    while (std::getline(iss, rawLine)) {
        std::string line = trimWhitespace(rawLine);
        if (line.empty()) {
            continue;
        }
        {
            std::string bare = adblock::toLowerAscii(line);
            if (!bare.empty() && bare.back() == ':') {
                bare = trimWhitespace(std::string_view(bare).substr(0, bare.size() - 1));
            }
            if (bare == "added" || bare == "fixed" || bare == "removed") {
                section = bare;
                continue;
            }
        }
        if (line.size() >= 3 && line[0] == '#' && line[1] == '#') {
            size_t idx = 0;
            while (idx < line.size() && line[idx] == '#') {
                idx++;
            }
            std::string heading = adblock::toLowerAscii(trimWhitespace(std::string_view(line).substr(idx)));
            if (heading.rfind("added", 0) == 0) {
                section = "added";
            } else if (heading.rfind("fixed", 0) == 0) {
                section = "fixed";
            } else if (heading.rfind("removed", 0) == 0) {
                section = "removed";
            } else {
                section.clear();
            }
            continue;
        }
        if (line.size() >= 2 && (line[0] == '-' || line[0] == '*') && line[1] == ' ') {
            std::string item = truncateUtf8(trimWhitespace(std::string_view(line).substr(2)), 90);
            if (item.empty()) {
                continue;
            }
            if (section == "added" && summary.added.size() < 3) {
                summary.added.push_back(item);
            } else if (section == "fixed" && summary.fixed.size() < 3) {
                summary.fixed.push_back(item);
            } else if (section == "removed" && summary.removed.size() < 3) {
                summary.removed.push_back(item);
            }
        }
    }
    return summary;
}

inline std::string escapeJsonString(std::string_view input) {
    std::string out;
    out.reserve(input.size() + 16);
    for (size_t i = 0; i < input.size(); i++) {
        unsigned char ch = static_cast<unsigned char>(input[i]);
        if (ch == 0xE2u && i + 2 < input.size() &&
            static_cast<unsigned char>(input[i + 1]) == 0x80u &&
            (static_cast<unsigned char>(input[i + 2]) == 0xA8u ||
             static_cast<unsigned char>(input[i + 2]) == 0xA9u)) {
            out += (static_cast<unsigned char>(input[i + 2]) == 0xA8u) ? "\\u2028" : "\\u2029";
            i += 2;
            continue;
        }
        switch (ch) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            case '<': out += "\\u003c"; break;
            case '>': out += "\\u003e"; break;
            case '&': out += "\\u0026"; break;
            default:
                if (ch < 0x20u || ch == 0x7Fu) {
                    out += ' ';
                } else {
                    out.push_back(static_cast<char>(ch));
                }
                break;
        }
    }
    return out;
}

inline std::string buildUpdateCheckResultJson(
    UpdateCheckStatus status,
    std::string_view message,
    std::string_view bannerJson = {},
    uint32_t retryAfterSeconds = 0u,
    UpdateSource source = UpdateSource::None,
    std::string_view currentVersion = {},
    std::string_view latestVersion = {},
    uint64_t lastCheckedAtMs = 0ULL
) {
    std::string out = "{\"status\":\"";
    out += updateCheckStatusToString(status);
    out += "\",\"message\":\"";
    out += escapeJsonString(message);
    out += "\",\"source\":\"";
    out += updateSourceToString(source);
    out += "\",\"sourceLabel\":\"";
    out += escapeJsonString(updateSourceToLabel(source));
    out += "\"";
    if (!currentVersion.empty()) {
        out += ",\"currentVersion\":\"";
        out += escapeJsonString(currentVersion);
        out += "\"";
    }
    if (!latestVersion.empty()) {
        out += ",\"latestVersion\":\"";
        out += escapeJsonString(latestVersion);
        out += "\"";
    }
    if (lastCheckedAtMs > 0ULL) {
        out += ",\"lastCheckedAtMs\":";
        out += std::to_string(lastCheckedAtMs);
    }
    if (retryAfterSeconds > 0u) {
        out += ",\"retryAfterSeconds\":";
        out += std::to_string(retryAfterSeconds);
    }
    if (!bannerJson.empty()) {
        out += ",\"banner\":";
        out += bannerJson;
    }
    out += "}";
    return out;
}

inline std::string buildSyncUpdateStateJson(
    bool autoUpdateEnabled,
    std::string_view currentVersion,
    std::string_view latestVersion,
    UpdateSource source,
    uint64_t lastCheckedAtMs
) {
    std::string out = "{\"autoUpdateEnabled\":";
    out += autoUpdateEnabled ? "true" : "false";
    out += ",\"currentVersion\":\"";
    out += escapeJsonString(currentVersion);
    out += "\"";
    if (!latestVersion.empty()) {
        out += ",\"latestVersion\":\"";
        out += escapeJsonString(latestVersion);
        out += "\"";
    } else {
        out += ",\"latestVersion\":null";
    }
    out += ",\"source\":\"";
    out += updateSourceToString(source);
    out += "\",\"sourceLabel\":\"";
    out += escapeJsonString(updateSourceToLabel(source));
    out += "\",\"lastCheckedAtMs\":";
    out += std::to_string(lastCheckedAtMs);
    out += "}";
    return out;
}

inline std::string buildBannerJson(
    std::string_view version,
    const ChangelogSummary& changelog,
    bool canApplyInPlace = true,
    UpdateSource source = UpdateSource::Github
) {
    auto appendArr = [](std::string& dst, const std::vector<std::string>& items) {
        dst.push_back('[');
        for (size_t i = 0; i < items.size(); i++) {
            if (i > 0) dst.push_back(',');
            dst.push_back('"');
            dst += escapeJsonString(items[i]);
            dst.push_back('"');
        }
        dst.push_back(']');
    };
    std::string json = "{\"version\":\"";
    json += escapeJsonString(version);
    json += "\",\"mode\":\"";
    json += canApplyInPlace ? "apply" : "download";
    json += "\",\"source\":\"";
    json += updateSourceToString(source);
    json += "\",\"sourceLabel\":\"";
    json += escapeJsonString(updateSourceToLabel(source));
    json += "\",\"added\":";
    appendArr(json, changelog.added);
    json += ",\"fixed\":";
    appendArr(json, changelog.fixed);
    json += ",\"removed\":";
    appendArr(json, changelog.removed);
    json.push_back('}');
    return json;
}

inline bool parseHex4(std::string_view s, size_t offset, uint32_t& outVal) {
    if (offset + 4 > s.size()) {
        return false;
    }
    uint32_t val = 0;
    for (size_t k = 0; k < 4; k++) {
        char c = s[offset + k];
        val <<= 4;
        if (c >= '0' && c <= '9') {
            val |= static_cast<uint32_t>(c - '0');
        } else if (c >= 'a' && c <= 'f') {
            val |= static_cast<uint32_t>(c - 'a' + 10);
        } else if (c >= 'A' && c <= 'F') {
            val |= static_cast<uint32_t>(c - 'A' + 10);
        } else {
            return false;
        }
    }
    outVal = val;
    return true;
}

inline void appendUtf8CodePoint(std::string& out, uint32_t cp) {
    if (cp <= 0x7F) {
        out.push_back(static_cast<char>(cp));
    } else if (cp <= 0x7FF) {
        out.push_back(static_cast<char>(0xC0 | ((cp >> 6) & 0x1F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0xFFFF) {
        out.push_back(static_cast<char>(0xE0 | ((cp >> 12) & 0x0F)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0x10FFFF) {
        out.push_back(static_cast<char>(0xF0 | ((cp >> 18) & 0x07)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
        out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
}

inline bool unescapeJsonStringAt(std::string_view json, size_t openQuotePos, std::string& out, size_t& nextPos) {
    if (openQuotePos >= json.size() || json[openQuotePos] != '"') {
        return false;
    }
    out.clear();
    size_t i = openQuotePos + 1;
    while (i < json.size()) {
        unsigned char uc = static_cast<unsigned char>(json[i]);
        char c = json[i++];
        if (c == '"') {
            nextPos = i;
            return true;
        }
        if (uc < 0x20u) {
            return false;
        }
        if (c == '\\') {
            if (i >= json.size()) {
                return false;
            }
            char esc = json[i++];
            switch (esc) {
                case '"': out.push_back('"'); break;
                case '\\': out.push_back('\\'); break;
                case '/': out.push_back('/'); break;
                case 'n': out.push_back('\n'); break;
                case 'r': out.push_back('\r'); break;
                case 't': out.push_back('\t'); break;
                case 'b': out.push_back('\b'); break;
                case 'f': out.push_back('\f'); break;
                case 'u': {
                    uint32_t cp = 0;
                    if (!parseHex4(json, i, cp)) {
                        return false;
                    }
                    i += 4;
                    if (cp >= 0xD800 && cp <= 0xDBFF) {
                        uint32_t low = 0;
                        if (i + 6 <= json.size() && json[i] == '\\' && json[i + 1] == 'u' &&
                            parseHex4(json, i + 2, low) && low >= 0xDC00 && low <= 0xDFFF) {
                            i += 6;
                            cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
                        } else {
                            cp = 0xFFFD;
                        }
                    } else if (cp >= 0xDC00 && cp <= 0xDFFF) {
                        cp = 0xFFFD;
                    }
                    appendUtf8CodePoint(out, cp);
                    break;
                }
                default:
                    return false;
            }
        } else {
            out.push_back(c);
        }
    }
    return false;
}

struct JsonValue;
struct JsonArray;
struct JsonObject;
struct JsonNumber {
    std::string raw;
};

struct JsonValue {
    using Storage = std::variant<
        std::nullptr_t,
        bool,
        JsonNumber,
        std::string,
        std::shared_ptr<JsonArray>,
        std::shared_ptr<JsonObject>
    >;
    Storage data{nullptr};

    bool isNull() const { return std::holds_alternative<std::nullptr_t>(data); }
    bool isBool() const { return std::holds_alternative<bool>(data); }
    bool isString() const { return std::holds_alternative<std::string>(data); }
    bool isArray() const { return std::holds_alternative<std::shared_ptr<JsonArray>>(data); }
    bool isObject() const { return std::holds_alternative<std::shared_ptr<JsonObject>>(data); }

    const JsonValue* getField(std::string_view key) const;

    std::optional<std::string> asString() const {
        if (auto* s = std::get_if<std::string>(&data)) {
            return *s;
        }
        return std::nullopt;
    }

    std::optional<bool> asBool() const {
        if (auto* b = std::get_if<bool>(&data)) {
            return *b;
        }
        return std::nullopt;
    }

    const std::vector<JsonValue>* asArray() const;
};

struct JsonArray {
    std::vector<JsonValue> items;
};

struct JsonObject {
    std::map<std::string, JsonValue, std::less<>> fields;
};

inline const JsonValue* JsonValue::getField(std::string_view key) const {
    if (auto* obj = std::get_if<std::shared_ptr<JsonObject>>(&data)) {
        if (*obj) {
            auto it = (*obj)->fields.find(key);
            if (it != (*obj)->fields.end()) {
                return &it->second;
            }
        }
    }
    return nullptr;
}

inline const std::vector<JsonValue>* JsonValue::asArray() const {
    if (auto* arr = std::get_if<std::shared_ptr<JsonArray>>(&data)) {
        if (*arr) {
            return &(*arr)->items;
        }
    }
    return nullptr;
}

namespace detail {

inline void skipJsonWs(std::string_view s, size_t& pos) {
    while (pos < s.size()) {
        char c = s[pos];
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') {
            pos++;
        } else {
            break;
        }
    }
}

inline bool parseJsonNumber(std::string_view s, size_t& pos, JsonValue& out) {
    size_t start = pos;
    if (pos < s.size() && s[pos] == '-') {
        pos++;
    }
    if (pos >= s.size()) {
        return false;
    }
    if (s[pos] == '0') {
        pos++;
    } else if (s[pos] >= '1' && s[pos] <= '9') {
        while (pos < s.size() && s[pos] >= '0' && s[pos] <= '9') {
            pos++;
        }
    } else {
        return false;
    }
    if (pos < s.size() && s[pos] == '.') {
        pos++;
        if (pos >= s.size() || s[pos] < '0' || s[pos] > '9') {
            return false;
        }
        while (pos < s.size() && s[pos] >= '0' && s[pos] <= '9') {
            pos++;
        }
    }
    if (pos < s.size() && (s[pos] == 'e' || s[pos] == 'E')) {
        pos++;
        if (pos < s.size() && (s[pos] == '+' || s[pos] == '-')) {
            pos++;
        }
        if (pos >= s.size() || s[pos] < '0' || s[pos] > '9') {
            return false;
        }
        while (pos < s.size() && s[pos] >= '0' && s[pos] <= '9') {
            pos++;
        }
    }
    out.data = JsonNumber{std::string(s.substr(start, pos - start))};
    return true;
}

inline bool parseJsonValue(std::string_view s, size_t& pos, int depth, JsonValue& out) {
    if (depth > 64) {
        return false;
    }
    skipJsonWs(s, pos);
    if (pos >= s.size()) {
        return false;
    }
    char c = s[pos];
    if (c == '"') {
        std::string str;
        if (!unescapeJsonStringAt(s, pos, str, pos)) {
            return false;
        }
        out.data = std::move(str);
        return true;
    }
    if (c == '{') {
        pos++;
        auto obj = std::make_shared<JsonObject>();
        skipJsonWs(s, pos);
        if (pos < s.size() && s[pos] == '}') {
            pos++;
            out.data = std::move(obj);
            return true;
        }
        while (pos < s.size()) {
            skipJsonWs(s, pos);
            if (pos >= s.size() || s[pos] != '"') {
                return false;
            }
            std::string key;
            if (!unescapeJsonStringAt(s, pos, key, pos)) {
                return false;
            }
            skipJsonWs(s, pos);
            if (pos >= s.size() || s[pos] != ':') {
                return false;
            }
            pos++;
            JsonValue val;
            if (!parseJsonValue(s, pos, depth + 1, val)) {
                return false;
            }
            obj->fields.insert_or_assign(std::move(key), std::move(val));
            skipJsonWs(s, pos);
            if (pos < s.size() && s[pos] == ',') {
                pos++;
                continue;
            }
            if (pos < s.size() && s[pos] == '}') {
                pos++;
                out.data = std::move(obj);
                return true;
            }
            return false;
        }
        return false;
    }
    if (c == '[') {
        pos++;
        auto arr = std::make_shared<JsonArray>();
        skipJsonWs(s, pos);
        if (pos < s.size() && s[pos] == ']') {
            pos++;
            out.data = std::move(arr);
            return true;
        }
        while (pos < s.size()) {
            JsonValue elem;
            if (!parseJsonValue(s, pos, depth + 1, elem)) {
                return false;
            }
            arr->items.push_back(std::move(elem));
            skipJsonWs(s, pos);
            if (pos < s.size() && s[pos] == ',') {
                pos++;
                continue;
            }
            if (pos < s.size() && s[pos] == ']') {
                pos++;
                out.data = std::move(arr);
                return true;
            }
            return false;
        }
        return false;
    }
    if (s.substr(pos, 4) == "true") {
        pos += 4;
        out.data = true;
        return true;
    }
    if (s.substr(pos, 5) == "false") {
        pos += 5;
        out.data = false;
        return true;
    }
    if (s.substr(pos, 4) == "null") {
        pos += 4;
        out.data = nullptr;
        return true;
    }
    return parseJsonNumber(s, pos, out);
}

}

inline std::optional<JsonValue> parseJson(std::string_view input) {
    size_t pos = 0;
    JsonValue root;
    if (!detail::parseJsonValue(input, pos, 0, root)) {
        return std::nullopt;
    }
    detail::skipJsonWs(input, pos);
    if (pos != input.size()) {
        return std::nullopt;
    }
    return root;
}

inline std::optional<std::string> extractJsonStringField(std::string_view json, std::string_view key) {
    auto root = parseJson(json);
    if (!root || !root->isObject()) {
        return std::nullopt;
    }
    const JsonValue* field = root->getField(key);
    if (!field) {
        return std::nullopt;
    }
    return field->asString();
}

inline std::optional<bool> extractJsonBoolField(std::string_view json, std::string_view key) {
    auto root = parseJson(json);
    if (!root || !root->isObject()) {
        return std::nullopt;
    }
    const JsonValue* field = root->getField(key);
    if (!field) {
        return std::nullopt;
    }
    return field->asBool();
}

struct ReleaseAssets {
    std::string binaryUrl;
    std::string checksumsUrl;
    std::string signatureUrl;
};

inline constexpr const char* kSumsSignatureAssetName = "SHA256SUMS.txt.sig";
inline constexpr const char* kSumsPublicKeyBase64 = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0qnnxw5BjhhHWoI4cPifM263s4VB90dzl+vx8mPC84igyhXqxt6mdsMmOyrTMW9aJbl94kwhZo2PE2bHusyLRw==";

inline std::optional<std::vector<uint8_t>> decodeBase64Strict(std::string_view input) {
    std::string_view text = input;
    while (!text.empty() && (text.back() == '\n' || text.back() == '\r' || text.back() == ' ' || text.back() == '\t')) {
        text.remove_suffix(1);
    }
    while (!text.empty() && (text.front() == '\n' || text.front() == '\r' || text.front() == ' ' || text.front() == '\t')) {
        text.remove_prefix(1);
    }
    if (text.empty() || text.size() % 4 != 0 || text.size() > 4096) {
        return std::nullopt;
    }
    size_t pad = 0;
    if (text.back() == '=') {
        pad = 1;
        if (text[text.size() - 2] == '=') {
            pad = 2;
        }
    }
    auto value = [](char c) -> int {
        if (c >= 'A' && c <= 'Z') return c - 'A';
        if (c >= 'a' && c <= 'z') return c - 'a' + 26;
        if (c >= '0' && c <= '9') return c - '0' + 52;
        if (c == '+') return 62;
        if (c == '/') return 63;
        return -1;
    };
    std::vector<uint8_t> out;
    out.reserve(text.size() / 4 * 3);
    for (size_t i = 0; i < text.size(); i += 4) {
        uint32_t chunk = 0;
        for (size_t j = 0; j < 4; ++j) {
            const size_t pos = i + j;
            const char c = text[pos];
            int v = 0;
            if (c == '=') {
                if (pos < text.size() - pad) {
                    return std::nullopt;
                }
            } else {
                v = value(c);
                if (v < 0) {
                    return std::nullopt;
                }
            }
            chunk = (chunk << 6) | static_cast<uint32_t>(v);
        }
        const bool last = (i + 4 == text.size());
        out.push_back(static_cast<uint8_t>((chunk >> 16) & 0xFFu));
        if (!last || pad < 2) {
            out.push_back(static_cast<uint8_t>((chunk >> 8) & 0xFFu));
        }
        if (!last || pad < 1) {
            out.push_back(static_cast<uint8_t>(chunk & 0xFFu));
        }
    }
    return out;
}

inline std::optional<std::array<uint8_t, 64>> parseP256PublicKeyPoint(const std::vector<uint8_t>& der) {
    static const uint8_t prefix[] = {
        0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
        0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04
    };
    if (der.size() != sizeof(prefix) + 64) {
        return std::nullopt;
    }
    for (size_t i = 0; i < sizeof(prefix); ++i) {
        if (der[i] != prefix[i]) {
            return std::nullopt;
        }
    }
    std::array<uint8_t, 64> point{};
    for (size_t i = 0; i < 64; ++i) {
        point[i] = der[sizeof(prefix) + i];
    }
    return point;
}

inline std::optional<std::array<uint8_t, 64>> derEcdsaSignatureToRaw(const std::vector<uint8_t>& der) {
    if (der.size() < 8 || der.size() > 72 || der[0] != 0x30 || der[1] >= 0x80 ||
        static_cast<size_t>(der[1]) + 2 != der.size()) {
        return std::nullopt;
    }
    std::array<uint8_t, 64> raw{};
    size_t pos = 2;
    for (size_t part = 0; part < 2; ++part) {
        if (pos + 2 > der.size() || der[pos] != 0x02) {
            return std::nullopt;
        }
        const size_t len = der[pos + 1];
        pos += 2;
        if (len == 0 || len > 33 || pos + len > der.size()) {
            return std::nullopt;
        }
        const uint8_t* start = der.data() + pos;
        size_t useLen = len;
        if (start[0] & 0x80u) {
            return std::nullopt;
        }
        if (start[0] == 0x00) {
            if (len == 1 || !(start[1] & 0x80u)) {
                return std::nullopt;
            }
            ++start;
            --useLen;
        }
        if (useLen > 32) {
            return std::nullopt;
        }
        const size_t offset = part * 32 + (32 - useLen);
        for (size_t i = 0; i < useLen; ++i) {
            raw[offset + i] = start[i];
        }
        pos += len;
    }
    if (pos != der.size()) {
        return std::nullopt;
    }
    return raw;
}

struct ParsedReleaseMetadata {
    bool isDraft = true;
    bool isPrerelease = true;
    std::optional<std::string> tagName;
    std::string body;
    ReleaseAssets assets;
};

inline ReleaseAssets extractReleaseAssetUrlsFromRoot(
    const JsonValue& root,
    std::string_view binaryAssetName,
    std::string_view checksumsAssetName,
    std::optional<UpdateSource> requiredSource = std::nullopt
) {
    ReleaseAssets result;
    if (!root.isObject()) {
        return result;
    }
    const JsonValue* assetsField = root.getField("assets");
    if (!assetsField) {
        return result;
    }
    const auto* assets = assetsField->asArray();
    if (!assets) {
        return result;
    }
    for (const JsonValue& item : *assets) {
        if (!item.isObject()) {
            continue;
        }
        const JsonValue* nameField = item.getField("name");
        const JsonValue* urlField = item.getField("browser_download_url");
        if (!nameField || !urlField) {
            continue;
        }
        auto nameVal = nameField->asString();
        auto urlVal = urlField->asString();
        if (!nameVal || !urlVal) {
            continue;
        }
        bool allowed = requiredSource.has_value()
            ? isAllowedDownloadUrlForSource(*urlVal, *requiredSource)
            : isAllowedDownloadUrl(*urlVal);
        if (!allowed) {
            continue;
        }
        if (*nameVal == binaryAssetName && result.binaryUrl.empty()) {
            result.binaryUrl = *urlVal;
        } else if (*nameVal == checksumsAssetName && result.checksumsUrl.empty()) {
            result.checksumsUrl = *urlVal;
        } else if (*nameVal == kSumsSignatureAssetName && result.signatureUrl.empty()) {
            result.signatureUrl = *urlVal;
        }
    }
    return result;
}

inline std::optional<ParsedReleaseMetadata> parseReleaseMetadata(
    std::string_view releaseJson,
    std::string_view binaryAssetName,
    std::string_view checksumsAssetName,
    std::optional<UpdateSource> requiredSource = std::nullopt
) {
    auto root = parseJson(releaseJson);
    if (!root || !root->isObject()) {
        return std::nullopt;
    }
    ParsedReleaseMetadata meta;
    if (const auto* f = root->getField("draft")) {
        meta.isDraft = f->asBool().value_or(true);
    }
    if (const auto* f = root->getField("prerelease")) {
        meta.isPrerelease = f->asBool().value_or(true);
    }
    if (const auto* f = root->getField("tag_name")) {
        if (auto rawTag = f->asString()) {
            meta.tagName = trimWhitespace(*rawTag);
        }
    }
    if (const auto* f = root->getField("body")) {
        meta.body = f->asString().value_or("");
    }
    meta.assets = extractReleaseAssetUrlsFromRoot(*root, binaryAssetName, checksumsAssetName, requiredSource);
    return meta;
}

inline ReleaseAssets extractReleaseAssetUrls(
    std::string_view releaseJson,
    std::string_view binaryAssetName,
    std::string_view checksumsAssetName,
    std::optional<UpdateSource> requiredSource = std::nullopt
) {
    auto root = parseJson(releaseJson);
    if (!root || !root->isObject()) {
        return {};
    }
    return extractReleaseAssetUrlsFromRoot(*root, binaryAssetName, checksumsAssetName, requiredSource);
}

inline constexpr const wchar_t* kBetaSiteUrl = L"https://beta.jewguard.dev";
inline constexpr const char* kGithubLatestReleaseApiUrl = "https://api.github.com/repos/jewguard/cinejoy/releases/latest";
inline constexpr const char* kGiteaLatestReleaseApiUrl = "https://git.jewguard.dev/api/v1/repos/admin/cinejoy/releases/latest";

struct MockHttpResponse {
    bool transportOk = false;
    unsigned long statusCode = 0;
    bool notModified = false;
    std::string etag;
    std::string body;
};

struct ReleaseResolutionOutcome {
    UpdateCheckStatus status = UpdateCheckStatus::Offline;
    UpdateSource source = UpdateSource::Offline;
    std::string cleanVersion;
    std::string tagName;
    std::string responseEtag;
    ChangelogSummary changelog;
    ReleaseAssets assets;
    std::string expectedSha256;
    std::string message;
};

inline ReleaseResolutionOutcome resolveReleaseWithMirrorFallback(
    std::string_view currentVersion,
    std::string_view binaryAssetName,
    std::string_view checksumsAssetName,
    std::string_view activeGithubEtag,
    bool manual,
    const std::function<MockHttpResponse(std::string_view url, std::string_view etag, UpdateSource source)>& fetchMetadata,
    const std::function<std::optional<std::string>(std::string_view url, UpdateSource source)>& fetchText = {},
    const std::function<bool(std::string_view sums, std::string_view signature)>& verifySignature = {}
) {
    bool verificationFailed = false;
    UpdateSource failedSource = UpdateSource::Offline;
    auto trySource = [&](UpdateSource src) -> std::optional<ReleaseResolutionOutcome> {
        const bool isGithub = (src == UpdateSource::Github);
        const std::string_view apiUrl = isGithub ? kGithubLatestReleaseApiUrl : kGiteaLatestReleaseApiUrl;
        const std::string_view sentEtag = (isGithub && !manual) ? activeGithubEtag : std::string_view{};

        MockHttpResponse resp = fetchMetadata(apiUrl, sentEtag, src);
        if (isGithub && (!resp.transportOk || resp.statusCode >= 500u)) {
            resp = fetchMetadata(apiUrl, sentEtag, src);
        }
        if (!resp.transportOk) {
            return std::nullopt;
        }
        if (isGithub && resp.notModified) {
            ReleaseResolutionOutcome out;
            out.status = UpdateCheckStatus::UpToDate;
            out.source = UpdateSource::Github;
            out.responseEtag = resp.etag;
            out.message = "You're up to date.";
            return out;
        }
        if (resp.statusCode != 200u) {
            return std::nullopt;
        }
        auto meta = parseReleaseMetadata(resp.body, binaryAssetName, checksumsAssetName, src);
        if (!meta || meta->isDraft || meta->isPrerelease || !meta->tagName || meta->tagName->empty()) {
            return std::nullopt;
        }
        if (!parseSemVer(*meta->tagName, true).has_value()) {
            return std::nullopt;
        }
        std::string cleanVer = meta->tagName->substr(1);
        if (!isNewerVersion(*meta->tagName, currentVersion)) {
            ReleaseResolutionOutcome out;
            out.status = UpdateCheckStatus::UpToDate;
            out.source = src;
            out.cleanVersion = cleanVer;
            out.tagName = *meta->tagName;
            out.responseEtag = isGithub ? resp.etag : std::string{};
            out.message = "You're up to date.";
            return out;
        }
        if (meta->assets.binaryUrl.empty() || meta->assets.checksumsUrl.empty()) {
            return std::nullopt;
        }
        std::string expectedSha;
        if (fetchText) {
            auto sumsOpt = fetchText(meta->assets.checksumsUrl, src);
            if (!sumsOpt) {
                return std::nullopt;
            }
            if (verifySignature) {
                if (meta->assets.signatureUrl.empty()) {
                    verificationFailed = true;
                    failedSource = src;
                    return std::nullopt;
                }
                auto sigOpt = fetchText(meta->assets.signatureUrl, src);
                if (!sigOpt) {
                    return std::nullopt;
                }
                if (!verifySignature(*sumsOpt, *sigOpt)) {
                    verificationFailed = true;
                    failedSource = src;
                    return std::nullopt;
                }
            }
            auto sumsMap = parseSha256Sums(*sumsOpt);
            auto it = sumsMap.find(std::string(binaryAssetName));
            if (it == sumsMap.end()) {
                return std::nullopt;
            }
            expectedSha = it->second;
        }
        ReleaseResolutionOutcome out;
        out.status = UpdateCheckStatus::Available;
        out.source = src;
        out.cleanVersion = cleanVer;
        out.tagName = *meta->tagName;
        out.responseEtag = isGithub ? resp.etag : std::string{};
        out.changelog = parseShortChangelog(meta->body);
        out.assets = meta->assets;
        out.expectedSha256 = expectedSha;
        out.message = "Update available.";
        return out;
    };

    if (auto ghRes = trySource(UpdateSource::Github)) {
        return *ghRes;
    }
    const bool primaryFailed = verificationFailed;
    if (auto giteaRes = trySource(UpdateSource::Gitea)) {
        if (!primaryFailed || giteaRes->status != UpdateCheckStatus::UpToDate) {
            return *giteaRes;
        }
    }
    if (verificationFailed) {
        ReleaseResolutionOutcome failedOut;
        failedOut.status = UpdateCheckStatus::Error;
        failedOut.source = failedSource;
        failedOut.message = "Update verification failed.";
        return failedOut;
    }
    ReleaseResolutionOutcome offlineOut;
    offlineOut.status = UpdateCheckStatus::Offline;
    offlineOut.source = UpdateSource::Offline;
    offlineOut.message = "Unable to reach update servers right now.";
    return offlineOut;
}

namespace BridgeAuthValidator {

inline bool isRecentUserGesture(
    uint64_t lastInputTickMs,
    uint64_t nowTickMs,
    uint64_t maxAgeMs = 2500ULL
) {
    if (lastInputTickMs == 0ULL || maxAgeMs == 0ULL || nowTickMs < lastInputTickMs) {
        return false;
    }
    return (nowTickMs - lastInputTickMs) <= maxAgeMs;
}

inline bool validateBridgeMessage(
    std::string_view providedToken,
    std::string_view expectedToken,
    std::string_view topFrameUrl,
    std::string_view senderUrl,
    bool requireRecentGesture = false,
    uint64_t lastInputTickMs = 0ULL,
    uint64_t nowTickMs = 0ULL
) {
    if (expectedToken.empty() || providedToken.size() != 64) {
        return false;
    }
    if (!constantTimeEquals(providedToken, expectedToken)) {
        return false;
    }
    if (!adblock::isCineJoyHttpsUrl(topFrameUrl) || !adblock::isCineJoyHttpsUrl(senderUrl)) {
        return false;
    }
    if (senderUrl != topFrameUrl) {
        return false;
    }
    if (requireRecentGesture && !isRecentUserGesture(lastInputTickMs, nowTickMs)) {
        return false;
    }
    return true;
}

}

}
