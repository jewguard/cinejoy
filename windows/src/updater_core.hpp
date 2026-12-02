#pragma once

#include "adblock.hpp"
#include <cstdint>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <tuple>
#include <unordered_map>
#include <vector>

namespace cinejoy::updater {

inline constexpr uint32_t kUpdateInitialCheckDelayMs = 1500u;
inline constexpr uint32_t kUpdateCheckIntervalSeconds = 45u * 60u;
inline constexpr uint32_t kUpdateCheckIntervalMs = kUpdateCheckIntervalSeconds * 1000u;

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

inline bool isAllowedDownloadUrl(std::string_view rawUrl) {
    adblock::ParsedUrlParts parts;
    if (!adblock::parseUrlParts(rawUrl, parts)) {
        return false;
    }
    if (parts.scheme != "https") {
        return false;
    }
    return parts.host == "github.com" ||
        parts.host == "objects.githubusercontent.com" ||
        parts.host == "release-assets.githubusercontent.com";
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
            std::string item = trimWhitespace(std::string_view(line).substr(2));
            if (item.size() > 90) {
                item.resize(90);
            }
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
    out.reserve(input.size() + 8);
    for (unsigned char ch : input) {
        switch (ch) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (ch < 0x20) {
                    out += ' ';
                } else {
                    out.push_back(static_cast<char>(ch));
                }
                break;
        }
    }
    return out;
}

inline std::string buildBannerJson(std::string_view version, const ChangelogSummary& changelog, bool canApplyInPlace = true) {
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
        char c = json[i++];
        if (c == '"') {
            nextPos = i;
            return true;
        }
        if (c == '\\' && i < json.size()) {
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
                    out.push_back(esc);
                    break;
            }
        } else {
            out.push_back(c);
        }
    }
    return false;
}

inline std::optional<std::string> extractJsonStringField(std::string_view json, std::string_view key, size_t startPos = 0) {
    std::string pattern = "\"";
    pattern += key;
    pattern += "\"";
    size_t pos = startPos;
    while (pos < json.size()) {
        auto found = json.find(pattern, pos);
        if (found == std::string_view::npos) {
            return std::nullopt;
        }
        size_t colon = found + pattern.size();
        while (colon < json.size() && std::isspace(static_cast<unsigned char>(json[colon]))) {
            colon++;
        }
        if (colon >= json.size() || json[colon] != ':') {
            pos = found + 1;
            continue;
        }
        size_t valPos = colon + 1;
        while (valPos < json.size() && std::isspace(static_cast<unsigned char>(json[valPos]))) {
            valPos++;
        }
        if (valPos < json.size() && json[valPos] == '"') {
            std::string val;
            size_t nextPos = 0;
            if (unescapeJsonStringAt(json, valPos, val, nextPos)) {
                return val;
            }
        }
        pos = found + 1;
    }
    return std::nullopt;
}

inline std::optional<bool> extractJsonBoolField(std::string_view json, std::string_view key) {
    std::string pattern = "\"";
    pattern += key;
    pattern += "\"";
    auto found = json.find(pattern);
    if (found == std::string_view::npos) {
        return std::nullopt;
    }
    size_t colon = found + pattern.size();
    while (colon < json.size() && std::isspace(static_cast<unsigned char>(json[colon]))) {
        colon++;
    }
    if (colon >= json.size() || json[colon] != ':') {
        return std::nullopt;
    }
    size_t valPos = colon + 1;
    while (valPos < json.size() && std::isspace(static_cast<unsigned char>(json[valPos]))) {
        valPos++;
    }
    if (json.substr(valPos, 4) == "true") {
        return true;
    }
    if (json.substr(valPos, 5) == "false") {
        return false;
    }
    return std::nullopt;
}

struct ReleaseAssets {
    std::string binaryUrl;
    std::string checksumsUrl;
};

inline ReleaseAssets extractReleaseAssetUrls(
    std::string_view releaseJson,
    std::string_view binaryAssetName,
    std::string_view checksumsAssetName
) {
    ReleaseAssets result;
    auto assetsKey = releaseJson.find("\"assets\"");
    if (assetsKey == std::string_view::npos) {
        return result;
    }
    size_t pos = assetsKey;
    while (pos < releaseJson.size()) {
        auto namePos = releaseJson.find("\"name\"", pos);
        if (namePos == std::string_view::npos) {
            break;
        }
        auto nameVal = extractJsonStringField(releaseJson, "name", namePos);
        auto dlPos = releaseJson.find("\"browser_download_url\"", namePos);
        if (!nameVal || dlPos == std::string_view::npos) {
            break;
        }
        auto nextNamePos = releaseJson.find("\"name\"", namePos + 6);
        if (nextNamePos != std::string_view::npos && nextNamePos < dlPos) {
            pos = nextNamePos;
            continue;
        }
        auto dlVal = extractJsonStringField(releaseJson, "browser_download_url", dlPos);
        if (dlVal && isAllowedDownloadUrl(*dlVal)) {
            if (*nameVal == binaryAssetName && result.binaryUrl.empty()) {
                result.binaryUrl = *dlVal;
            } else if (*nameVal == checksumsAssetName && result.checksumsUrl.empty()) {
                result.checksumsUrl = *dlVal;
            }
        }
        pos = dlPos + 20;
    }
    return result;
}

}
