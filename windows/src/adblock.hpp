#pragma once

#include <algorithm>
#include <array>
#include <cctype>
#include <string>
#include <string_view>
#include <unordered_set>

namespace cinejoy::adblock {

inline std::string toLowerAscii(std::string_view input) {
    std::string out;
    out.reserve(input.size());
    for (unsigned char ch : input) {
        out.push_back(static_cast<char>(std::tolower(ch)));
    }
    return out;
}

struct ParsedUrlParts {
    std::string scheme;
    std::string host;
    std::string path;
};

inline bool parseUrlParts(std::string_view rawUrl, ParsedUrlParts& out) {
    auto schemeEnd = rawUrl.find("://");
    if (schemeEnd == std::string_view::npos || schemeEnd == 0) {
        return false;
    }
    out.scheme = toLowerAscii(rawUrl.substr(0, schemeEnd));
    std::string_view rest = rawUrl.substr(schemeEnd + 3);
    auto authorityEnd = rest.find_first_of("/?#");
    std::string_view authority = (authorityEnd == std::string_view::npos) ? rest : rest.substr(0, authorityEnd);
    auto atPos = authority.rfind('@');
    if (atPos != std::string_view::npos) {
        authority = authority.substr(atPos + 1);
    }
    auto colonPos = authority.find(':');
    if (colonPos != std::string_view::npos) {
        authority = authority.substr(0, colonPos);
    }
    if (authority.empty()) {
        return false;
    }
    out.host = toLowerAscii(authority);
    if (authorityEnd != std::string_view::npos && rest[authorityEnd] == '/') {
        auto queryPos = rest.find_first_of("?#", authorityEnd);
        std::string_view pathView = (queryPos == std::string_view::npos)
            ? rest.substr(authorityEnd)
            : rest.substr(authorityEnd, queryPos - authorityEnd);
        out.path = toLowerAscii(pathView);
    } else {
        out.path.clear();
    }
    return true;
}

inline bool endsWithHost(std::string_view host, std::string_view base) {
    if (host == base) {
        return true;
    }
    if (host.size() <= base.size() + 1) {
        return false;
    }
    return host[host.size() - base.size() - 1] == '.' &&
        host.substr(host.size() - base.size()) == base;
}

inline bool isCineJoyHost(std::string_view host) {
    std::string normalized = toLowerAscii(host);
    return !normalized.empty() && endsWithHost(normalized, "cinejoy.pk");
}

inline bool isAllowedServiceHost(std::string_view host) {
    std::string normalized = toLowerAscii(host);
    if (normalized.empty()) {
        return false;
    }
    if (endsWithHost(normalized, "a.wing.st")) {
        return false;
    }
    if (normalized == "server2.wing.st" ||
        normalized == "lists2.wing.st" ||
        normalized == "api2.wing.st" ||
        normalized == "feb2.wing.st" ||
        normalized == "imdb2.wing.st" ||
        normalized == "trailers.wing.st" ||
        normalized == "dnstest.dev" ||
        normalized == "check.ddos-guard.net") {
        return true;
    }
    return endsWithHost(normalized, "cinejoy.pk") ||
        endsWithHost(normalized, "challenges.cloudflare.com") ||
        endsWithHost(normalized, "cloudflarecaptcha.com") ||
        endsWithHost(normalized, "tmdb.org");
}

inline bool isCineJoyHttpsUrl(std::string_view rawUrl) {
    ParsedUrlParts parts;
    if (!parseUrlParts(rawUrl, parts)) {
        return false;
    }
    return parts.scheme == "https" && isCineJoyHost(parts.host);
}

inline bool isBlockedUrl(std::string_view rawUrl);

inline bool isAllowedNavigationUrl(std::string_view rawUrl, bool isMainFrame) {
    if (rawUrl == "about:blank") {
        return true;
    }
    ParsedUrlParts parts;
    if (!parseUrlParts(rawUrl, parts)) {
        return false;
    }
    if (parts.scheme != "https" || isBlockedUrl(rawUrl)) {
        return false;
    }
    if (isMainFrame) {
        return isAllowedServiceHost(parts.host);
    }
    return true;
}

inline const std::unordered_set<std::string>& blockedHostsSet() {
    static const std::unordered_set<std::string> hosts = {
        "a.wing.st",
        "plausible.io",
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "google-analytics.com",
        "googletagmanager.com",
        "googletagservices.com",
        "adservice.google.com",
        "adnxs.com",
        "adsrvr.org",
        "amazon-adsystem.com",
        "criteo.com",
        "criteo.net",
        "taboola.com",
        "outbrain.com",
        "mgid.com",
        "revcontent.com",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "casalemedia.com",
        "smartadserver.com",
        "popads.net",
        "popcash.net",
        "propellerads.com",
        "propellerclick.com",
        "exoclick.com",
        "exosrv.com",
        "juicyads.com",
        "trafficjunky.com",
        "trafficstars.com",
        "adsterra.com",
        "highperformanceformat.com",
        "highcpmgate.com",
        "profitablegatecpm.com",
        "effectivegatecpm.com",
        "topcreativeformat.com",
        "acscdn.com",
        "onclickalgo.com",
        "onclickmax.com",
        "onclkds.com",
        "adcash.com",
        "admaven.com",
        "hilltopads.net",
        "clickadu.com",
        "monetag.com",
        "alwingulla.com",
        "dolohen.com",
        "histats.com",
        "mc.yandex.ru",
        "connect.facebook.net",
        "hotjar.com",
        "clarity.ms",
        "sentry.io",
        "mixpanel.com",
        "segment.io",
        "amplitude.com",
        "scorecardresearch.com",
        "quantserve.com",
        "chartbeat.com"
    };
    return hosts;
}

inline bool matchesBlockedDomain(std::string_view host) {
    const auto& hosts = blockedHostsSet();
    std::string current(host);
    while (!current.empty()) {
        if (hosts.find(current) != hosts.end()) {
            return true;
        }
        auto dot = current.find('.');
        if (dot == std::string::npos) {
            break;
        }
        current = current.substr(dot + 1);
    }
    return false;
}

inline bool isBlockedUrl(std::string_view rawUrl) {
    ParsedUrlParts parts;
    if (!parseUrlParts(rawUrl, parts)) {
        return false;
    }
    if (isAllowedServiceHost(parts.host)) {
        return false;
    }
    static constexpr std::array<std::string_view, 5> mediaExts = {
        ".m3u8", ".mp4", ".ts", ".vtt", ".srt"
    };
    for (auto ext : mediaExts) {
        if (parts.path.size() >= ext.size() &&
            parts.path.compare(parts.path.size() - ext.size(), ext.size(), ext) == 0) {
            return false;
        }
    }
    if (matchesBlockedDomain(parts.host)) {
        return true;
    }
    std::string lowerFull = toLowerAscii(rawUrl);
    static constexpr std::array<std::string_view, 4> fragments = {
        "/pagead/", "/popunder", "/adserver/", "popads.js"
    };
    for (auto frag : fragments) {
        if (lowerFull.find(frag) != std::string::npos) {
            return true;
        }
    }
    return false;
}

}
