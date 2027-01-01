#pragma once

// Pure release-parsing helpers (no Windows dependency) used by the update check.

#include <array>
#include <optional>
#include <string>
#include <string_view>

namespace gurustream::updater {

inline constexpr char kRepo[] = "Antisocialdude/GuruStreamm";
inline constexpr char kAssetName[] = "gurustreams-windows.exe";

struct Release {
    std::string tag;
    std::string assetUrl;
};

inline bool parseVersion(std::string_view text, std::array<long, 3>& out) {
    if (!text.empty() && text.front() == 'v') {
        text.remove_prefix(1);
    }
    int index = 0;
    long value = 0;
    bool haveDigits = false;
    for (char c : text) {
        if (c >= '0' && c <= '9') {
            value = value * 10 + (c - '0');
            if (value > 1000000) {
                return false;
            }
            haveDigits = true;
        } else if (c == '.') {
            if (!haveDigits || index >= 2) {
                return false;
            }
            out[index++] = value;
            value = 0;
            haveDigits = false;
        } else {
            return false;
        }
    }
    if (!haveDigits || index != 2) {
        return false;
    }
    out[2] = value;
    return true;
}

inline bool isNewerVersion(std::string_view candidate, std::string_view current) {
    std::array<long, 3> a{}, b{};
    if (!parseVersion(candidate, a) || !parseVersion(current, b)) {
        return false;
    }
    return a > b;
}

// Reads the first JSON string value for `key` at or after `from`. Only used for GitHub's compact JSON.
inline std::optional<std::string> jsonStringValue(const std::string& json, std::string_view key, size_t from, size_t* next) {
    std::string needle = "\"" + std::string(key) + "\"";
    size_t pos = json.find(needle, from);
    if (pos == std::string::npos) {
        return std::nullopt;
    }
    pos = json.find(':', pos + needle.size());
    if (pos == std::string::npos) {
        return std::nullopt;
    }
    pos = json.find('"', pos + 1);
    if (pos == std::string::npos) {
        return std::nullopt;
    }
    std::string value;
    size_t i = pos + 1;
    for (; i < json.size(); ++i) {
        char c = json[i];
        if (c == '\\' && i + 1 < json.size()) {
            value.push_back(json[++i]);
            continue;
        }
        if (c == '"') {
            break;
        }
        value.push_back(c);
    }
    if (i >= json.size()) {
        return std::nullopt;
    }
    if (next) {
        *next = i + 1;
    }
    return value;
}

// Parses GitHub's /releases/latest JSON and returns the Windows asset for that release.
inline std::optional<Release> parseLatestRelease(const std::string& json) {
    auto tag = jsonStringValue(json, "tag_name", 0, nullptr);
    if (!tag) {
        return std::nullopt;
    }
    const std::string prefix = std::string("https://github.com/") + kRepo + "/releases/download/";
    const std::string suffix = std::string("/") + kAssetName;
    size_t cursor = 0;
    while (true) {
        size_t next = 0;
        auto url = jsonStringValue(json, "browser_download_url", cursor, &next);
        if (!url) {
            break;
        }
        cursor = next;
        if (url->rfind(prefix, 0) == 0 && url->size() > suffix.size() &&
            url->compare(url->size() - suffix.size(), suffix.size(), suffix) == 0) {
            return Release{*tag, *url};
        }
    }
    return std::nullopt;
}

}  // namespace gurustream::updater
