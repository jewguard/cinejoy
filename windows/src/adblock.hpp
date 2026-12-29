#pragma once

#include <array>
#include <cctype>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace cinejoy::adblock {

inline std::string toLowerAscii(std::string_view input) {
    std::string out;
    out.reserve(input.size());
    for (unsigned char ch : input) {
        out.push_back(static_cast<char>(std::tolower(ch)));
    }
    return out;
}

inline std::string trimAndStripTrailingDots(std::string_view input) {
    size_t start = 0;
    size_t end = input.size();
    while (start < end && static_cast<unsigned char>(input[start]) <= 0x20u) {
        ++start;
    }
    while (end > start && (static_cast<unsigned char>(input[end - 1]) <= 0x20u || input[end - 1] == '.')) {
        --end;
    }
    return toLowerAscii(input.substr(start, end - start));
}

struct ParsedUrlParts {
    std::string scheme;
    std::string host;
    std::string path;
    int port = -1;
    bool hasUserInfo = false;
};

inline bool parseUrlParts(std::string_view rawUrl, ParsedUrlParts& out) {
    out.port = -1;
    out.hasUserInfo = false;
    auto schemeEnd = rawUrl.find("://");
    if (schemeEnd == std::string_view::npos || schemeEnd == 0) {
        return false;
    }
    out.scheme = toLowerAscii(rawUrl.substr(0, schemeEnd));
    std::string_view rest = rawUrl.substr(schemeEnd + 3);
    auto authorityEnd = rest.find_first_of("/?#");
    std::string_view authority = (authorityEnd == std::string_view::npos) ? rest : rest.substr(0, authorityEnd);
    for (unsigned char uc : authority) {
        if (uc == '\\' || uc <= 0x20u || uc == 0x7Fu) {
            return false;
        }
    }
    auto atPos = authority.rfind('@');
    out.hasUserInfo = (atPos != std::string_view::npos);
    if (atPos != std::string_view::npos) {
        authority = authority.substr(atPos + 1);
    }
    std::string_view portView;
    if (!authority.empty() && authority.front() == '[') {
        auto closeBracket = authority.find(']');
        if (closeBracket == std::string_view::npos) {
            return false;
        }
        std::string_view afterBracket = authority.substr(closeBracket + 1);
        if (!afterBracket.empty()) {
            if (afterBracket.front() != ':') {
                return false;
            }
            portView = afterBracket.substr(1);
            if (portView.empty()) {
                return false;
            }
        }
        authority = authority.substr(1, closeBracket - 1);
    } else {
        auto colonPos = authority.find(':');
        if (colonPos != std::string_view::npos) {
            portView = authority.substr(colonPos + 1);
            if (portView.empty()) {
                return false;
            }
            authority = authority.substr(0, colonPos);
        }
    }
    if (!portView.empty()) {
        if (portView.size() > 5) {
            return false;
        }
        int portVal = 0;
        for (char c : portView) {
            if (c < '0' || c > '9') {
                return false;
            }
            portVal = portVal * 10 + (c - '0');
        }
        if (portVal < 1 || portVal > 65535) {
            return false;
        }
        out.port = portVal;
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

inline bool parseNonStandardIPv4(std::string_view rawHost, uint32_t& outIp) {
    std::vector<std::string_view> parts;
    size_t start = 0;
    while (start <= rawHost.size()) {
        auto dot = rawHost.find('.', start);
        if (dot == std::string_view::npos) {
            parts.push_back(rawHost.substr(start));
            break;
        }
        parts.push_back(rawHost.substr(start, dot - start));
        start = dot + 1;
        if (parts.size() > 4) {
            return false;
        }
    }
    if (parts.empty() || parts.size() > 4) {
        return false;
    }
    uint64_t values[4]{};
    for (size_t i = 0; i < parts.size(); ++i) {
        std::string_view p = parts[i];
        if (p.empty()) {
            return false;
        }
        uint64_t val = 0;
        if (p.size() >= 2 && p[0] == '0' && (p[1] == 'x' || p[1] == 'X')) {
            if (p.size() == 2) {
                return false;
            }
            for (size_t j = 2; j < p.size(); ++j) {
                char c = p[j];
                uint64_t d = 0;
                if (c >= '0' && c <= '9') d = static_cast<uint64_t>(c - '0');
                else if (c >= 'a' && c <= 'f') d = static_cast<uint64_t>(c - 'a' + 10);
                else if (c >= 'A' && c <= 'F') d = static_cast<uint64_t>(c - 'A' + 10);
                else return false;
                if (val > 0xFFFFFFFFULL) return false;
                val = (val << 4) | d;
            }
        } else if (p.size() > 1 && p[0] == '0') {
            for (char c : p) {
                if (c < '0' || c > '7') return false;
                if (val > 0xFFFFFFFFULL) return false;
                val = (val << 3) | static_cast<uint64_t>(c - '0');
            }
        } else {
            for (char c : p) {
                if (c < '0' || c > '9') return false;
                if (val > 0xFFFFFFFFULL) return false;
                val = val * 10ULL + static_cast<uint64_t>(c - '0');
            }
        }
        values[i] = val;
    }
    for (size_t i = 0; i + 1 < parts.size(); ++i) {
        if (values[i] > 255ULL) {
            return false;
        }
    }
    uint64_t lastLimit = 1ULL << (8 * (5 - parts.size()));
    if (values[parts.size() - 1] >= lastLimit) {
        return false;
    }
    uint64_t ip = 0;
    for (size_t i = 0; i + 1 < parts.size(); ++i) {
        ip |= (values[i] << (24 - i * 8));
    }
    ip |= values[parts.size() - 1];
    if (ip > 0xFFFFFFFFULL) {
        return false;
    }
    outIp = static_cast<uint32_t>(ip);
    return true;
}

inline bool isDisallowedIPv4(uint32_t ip) {
    uint32_t b0 = (ip >> 24) & 0xFFu;
    uint32_t b1 = (ip >> 16) & 0xFFu;
    uint32_t b2 = (ip >> 8) & 0xFFu;
    if (b0 == 0u || b0 == 10u || b0 == 127u) return true;
    if (b0 == 100u && b1 >= 64u && b1 <= 127u) return true;
    if (b0 == 169u && b1 == 254u) return true;
    if (b0 == 172u && b1 >= 16u && b1 <= 31u) return true;
    if (b0 == 192u && b1 == 0u && (b2 == 0u || b2 == 2u)) return true;
    if (b0 == 192u && b1 == 168u) return true;
    if (b0 == 198u && (b1 == 18u || b1 == 19u)) return true;
    if (b0 == 198u && b1 == 51u && b2 == 100u) return true;
    if (b0 == 203u && b1 == 0u && b2 == 113u) return true;
    if (b0 >= 224u) return true;
    return false;
}

inline bool parseIPv6Hextets(std::string_view seg, std::vector<uint16_t>& out) {
    out.clear();
    if (seg.empty()) {
        return true;
    }
    size_t start = 0;
    while (start <= seg.size()) {
        auto colon = seg.find(':', start);
        std::string_view part = (colon == std::string_view::npos) ? seg.substr(start) : seg.substr(start, colon - start);
        if (part.empty()) {
            return false;
        }
        if (part.find('.') != std::string_view::npos) {
            if (colon != std::string_view::npos) {
                return false;
            }
            uint32_t v4 = 0;
            size_t dotCount = 0;
            for (char c : part) {
                if (c == '.') ++dotCount;
                else if (c < '0' || c > '9') return false;
            }
            if (dotCount != 3 || !parseNonStandardIPv4(part, v4)) {
                return false;
            }
            out.push_back(static_cast<uint16_t>((v4 >> 16) & 0xFFFFu));
            out.push_back(static_cast<uint16_t>(v4 & 0xFFFFu));
        } else {
            if (part.size() > 4) {
                return false;
            }
            uint16_t h = 0;
            for (char c : part) {
                uint16_t d = 0;
                if (c >= '0' && c <= '9') d = static_cast<uint16_t>(c - '0');
                else if (c >= 'a' && c <= 'f') d = static_cast<uint16_t>(c - 'a' + 10);
                else if (c >= 'A' && c <= 'F') d = static_cast<uint16_t>(c - 'A' + 10);
                else return false;
                h = static_cast<uint16_t>((h << 4) | d);
            }
            out.push_back(h);
        }
        if (colon == std::string_view::npos) {
            break;
        }
        start = colon + 1;
    }
    return true;
}

inline bool parseIPv6Bytes(std::string_view raw, std::array<uint8_t, 16>& bytes) {
    std::array<uint16_t, 8> hextets{};
    auto dbl = raw.find("::");
    if (dbl != std::string_view::npos) {
        if (raw.find("::", dbl + 2) != std::string_view::npos) {
            return false;
        }
        std::vector<uint16_t> left;
        std::vector<uint16_t> right;
        if (!parseIPv6Hextets(raw.substr(0, dbl), left) || !parseIPv6Hextets(raw.substr(dbl + 2), right)) {
            return false;
        }
        if (left.size() + right.size() >= 8) {
            return false;
        }
        for (size_t i = 0; i < left.size(); ++i) {
            hextets[i] = left[i];
        }
        size_t rightStart = 8 - right.size();
        for (size_t i = 0; i < right.size(); ++i) {
            hextets[rightStart + i] = right[i];
        }
    } else {
        std::vector<uint16_t> all;
        if (!parseIPv6Hextets(raw, all) || all.size() != 8) {
            return false;
        }
        for (size_t i = 0; i < 8; ++i) {
            hextets[i] = all[i];
        }
    }
    for (size_t i = 0; i < 8; ++i) {
        bytes[i * 2] = static_cast<uint8_t>((hextets[i] >> 8) & 0xFFu);
        bytes[i * 2 + 1] = static_cast<uint8_t>(hextets[i] & 0xFFu);
    }
    return true;
}

inline bool isDisallowedHost(std::string_view rawHost) {
    std::string host = trimAndStripTrailingDots(rawHost);
    if (host.size() >= 2 && host.front() == '[' && host.back() == ']') {
        host = trimAndStripTrailingDots(std::string_view(host).substr(1, host.size() - 2));
    }
    if (host.empty()) {
        return true;
    }
    if (host == "localhost" ||
        endsWithHost(host, "localhost") ||
        endsWithHost(host, "local") ||
        endsWithHost(host, "localdomain") ||
        endsWithHost(host, "internal") ||
        endsWithHost(host, "home.arpa")) {
        return true;
    }
    uint32_t v4 = 0;
    if (parseNonStandardIPv4(host, v4)) {
        return isDisallowedIPv4(v4);
    }
    if (host.find(':') != std::string::npos) {
        if (host.find('%') != std::string::npos) {
            return true;
        }
        std::array<uint8_t, 16> b{};
        if (!parseIPv6Bytes(host, b)) {
            return true;
        }
        bool allZero = true;
        for (uint8_t x : b) {
            if (x != 0u) {
                allZero = false;
                break;
            }
        }
        if (allZero) return true;
        bool isLoopback = (b[15] == 1u);
        for (size_t i = 0; i < 15 && isLoopback; ++i) {
            if (b[i] != 0u) isLoopback = false;
        }
        if (isLoopback) return true;
        if ((b[0] & 0xFEu) == 0xFCu) return true;
        if (b[0] == 0xFEu && (b[1] & 0xC0u) == 0x80u) return true;
        if (b[0] == 0xFEu && (b[1] & 0xC0u) == 0xC0u) return true;
        if (b[0] == 0xFFu) return true;
        bool isDiscard = (b[0] == 0x01u && b[1] == 0x00u);
        for (size_t i = 2; i < 8 && isDiscard; ++i) {
            if (b[i] != 0u) isDiscard = false;
        }
        if (isDiscard) return true;
        if (b[0] == 0x20u && b[1] == 0x01u && b[2] == 0x0Du && b[3] == 0xB8u) return true;
        if (b[0] == 0x20u && b[1] == 0x02u) {
            uint32_t sixToFour = (static_cast<uint32_t>(b[2]) << 24) |
                (static_cast<uint32_t>(b[3]) << 16) |
                (static_cast<uint32_t>(b[4]) << 8) |
                static_cast<uint32_t>(b[5]);
            if (isDisallowedIPv4(sixToFour)) return true;
        }
        bool isV4Mapped = (b[10] == 0xFFu && b[11] == 0xFFu);
        for (size_t i = 0; i < 10 && isV4Mapped; ++i) {
            if (b[i] != 0u) isV4Mapped = false;
        }
        bool isV4Compat = true;
        for (size_t i = 0; i < 12 && isV4Compat; ++i) {
            if (b[i] != 0u) isV4Compat = false;
        }
        bool isNat64 = (b[0] == 0x00u && b[1] == 0x64u && b[2] == 0xFFu && b[3] == 0x9Bu);
        for (size_t i = 4; i < 12 && isNat64; ++i) {
            if (b[i] != 0u) isNat64 = false;
        }
        bool isLocalNat64 = (b[0] == 0x00u && b[1] == 0x64u && b[2] == 0xFFu && b[3] == 0x9Bu && b[4] == 0x00u && b[5] == 0x01u);
        for (size_t i = 6; i < 12 && isLocalNat64; ++i) {
            if (b[i] != 0u) isLocalNat64 = false;
        }
        if (isV4Mapped || isV4Compat || isNat64 || isLocalNat64) {
            uint32_t mapped = (static_cast<uint32_t>(b[12]) << 24) |
                (static_cast<uint32_t>(b[13]) << 16) |
                (static_cast<uint32_t>(b[14]) << 8) |
                static_cast<uint32_t>(b[15]);
            return isDisallowedIPv4(mapped);
        }
    }
    return false;
}

inline constexpr std::array<std::string_view, 7> kAllowedWingHosts = {
    "api2.wing.st",
    "server2.wing.st",
    "lists2.wing.st",
    "subs2.wing.st",
    "imdb2.wing.st",
    "trailers.wing.st",
    "recaps.wing.st"
};

inline constexpr std::array<std::string_view, 68> kBlockedHosts = {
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
    "chartbeat.com",
    "bidgear.com",
    "adskeeper.com",
    "realsrv.com",
    "tsyndicate.com",
    "tsyndicate.net",
    "adtng.com",
    "wpadmngr.com"
};

inline constexpr std::array<std::string_view, 6> kBlockedPathFragments = {
    "/pagead/",
    "/popunder",
    "/adserver/",
    "popads.js",
    "/adframe",
    "/vast.xml"
};

inline constexpr std::array<std::string_view, 8> kMediaExtensions = {
    ".m3u8",
    ".ts",
    ".m4s",
    ".mp4",
    ".vtt",
    ".srt",
    ".aac",
    ".key"
};

inline bool isAllowedWingHost(std::string_view host) {
    for (std::string_view allowed : kAllowedWingHosts) {
        if (host == allowed) {
            return true;
        }
    }
    return false;
}

inline bool matchesBlockedDomain(std::string_view host) {
    std::string_view current = host;
    while (!current.empty()) {
        for (std::string_view blocked : kBlockedHosts) {
            if (current == blocked) {
                return true;
            }
        }
        auto dot = current.find('.');
        if (dot == std::string_view::npos) {
            break;
        }
        current = current.substr(dot + 1);
    }
    return false;
}

inline bool isCineJoyHost(std::string_view host) {
    std::string normalized = trimAndStripTrailingDots(host);
    return normalized == "cinejoy.pk" || normalized == "www.cinejoy.pk";
}

inline bool isAllowedServiceHost(std::string_view host) {
    std::string normalized = trimAndStripTrailingDots(host);
    if (normalized.empty() || isDisallowedHost(normalized)) {
        return false;
    }
    if (endsWithHost(normalized, "a.wing.st")) {
        return false;
    }
    return normalized == "cinejoy.pk" ||
        normalized == "www.cinejoy.pk" ||
        isAllowedWingHost(normalized) ||
        endsWithHost(normalized, "themoviedb.org") ||
        endsWithHost(normalized, "tmdb.org") ||
        endsWithHost(normalized, "cloudflare.com") ||
        endsWithHost(normalized, "cloudflarecaptcha.com") ||
        endsWithHost(normalized, "dnstest.dev") ||
        endsWithHost(normalized, "ddos-guard.net") ||
        endsWithHost(normalized, "hcaptcha.com") ||
        endsWithHost(normalized, "recaptcha.net") ||
        endsWithHost(normalized, "trakt.tv") ||
        endsWithHost(normalized, "simkl.com") ||
        normalized == "accounts.google.com" ||
        normalized == "appleid.apple.com" ||
        normalized == "github.com" ||
        normalized == "discord.com" ||
        normalized == "cdn.discordapp.com" ||
        normalized == "api.introdb.app" ||
        normalized == "api.theintrodb.org";
}

inline bool isAllowedSubframeHost(std::string_view host) {
    std::string normalized = trimAndStripTrailingDots(host);
    if (normalized.empty() || isDisallowedHost(normalized)) {
        return false;
    }
    return normalized == "cinejoy.pk" ||
        normalized == "www.cinejoy.pk" ||
        endsWithHost(normalized, "challenges.cloudflare.com") ||
        endsWithHost(normalized, "cloudflarecaptcha.com") ||
        endsWithHost(normalized, "ddos-guard.net") ||
        endsWithHost(normalized, "hcaptcha.com") ||
        endsWithHost(normalized, "recaptcha.net") ||
        endsWithHost(normalized, "youtube.com") ||
        endsWithHost(normalized, "youtube-nocookie.com");
}

inline bool isContactMail(std::string_view rawUrl) {
    return toLowerAscii(rawUrl) == "mailto:contact@cinejoy.pk";
}

inline std::string youTubeVideoPage(std::string_view rawUrl) {
    ParsedUrlParts parts;
    if (!parseUrlParts(rawUrl, parts) || parts.hasUserInfo || parts.port != -1 || parts.scheme != "https" || parts.path != "/watch" ||
        (parts.host != "youtube.com" && parts.host != "www.youtube.com" && parts.host != "m.youtube.com")) {
        return {};
    }
    std::string_view query = rawUrl.substr(0, rawUrl.find('#'));
    auto at = query.find('?');
    while (at != std::string_view::npos) {
        query.remove_prefix(at + 1);
        at = query.find('&');
        std::string_view item = query.substr(0, at);
        if (item.substr(0, 2) != "v=") {
            continue;
        }
        std::string id(item.substr(2));
        bool isId = id.size() == 11;
        for (unsigned char ch : id) {
            isId = isId && (std::isalnum(ch) || ch == '-' || ch == '_');
        }
        return isId ? "https://www.youtube.com/watch?v=" + id : std::string();
    }
    return {};
}

inline bool isCineJoyHttpsUrl(std::string_view rawUrl) {
    ParsedUrlParts parts;
    if (!parseUrlParts(rawUrl, parts) || parts.hasUserInfo) {
        return false;
    }
    if (parts.port != -1 && parts.port != 443) {
        return false;
    }
    return parts.scheme == "https" && isCineJoyHost(parts.host);
}

inline bool isBlockedUrl(std::string_view rawUrl) {
    ParsedUrlParts parts;
    if (!parseUrlParts(rawUrl, parts)) {
        return false;
    }
    std::string host = trimAndStripTrailingDots(parts.host);
    if (host.empty()) {
        return false;
    }
    if (endsWithHost(host, "a.wing.st")) {
        return true;
    }
    if (isAllowedServiceHost(host)) {
        return false;
    }
    if (matchesBlockedDomain(host)) {
        return true;
    }
    for (std::string_view ext : kMediaExtensions) {
        if (parts.path.size() >= ext.size() &&
            parts.path.compare(parts.path.size() - ext.size(), ext.size(), ext) == 0) {
            return false;
        }
    }
    std::string lowerFull = toLowerAscii(rawUrl);
    for (std::string_view frag : kBlockedPathFragments) {
        if (lowerFull.find(frag) != std::string::npos) {
            return true;
        }
    }
    return false;
}

inline std::vector<std::string> resourceFilterPatterns() {
    std::vector<std::string> patterns;
    patterns.reserve(kBlockedHosts.size() + kBlockedPathFragments.size());
    for (std::string_view host : kBlockedHosts) {
        patterns.push_back("*" + std::string(host) + "*");
    }
    for (std::string_view frag : kBlockedPathFragments) {
        patterns.push_back("*" + std::string(frag) + "*");
    }
    return patterns;
}

inline bool isAllowedNavigationUrl(std::string_view rawUrl, bool isMainFrame) {
    if (rawUrl == "about:blank") {
        return true;
    }
    if (!isMainFrame && rawUrl == "about:srcdoc") {
        return true;
    }
    ParsedUrlParts parts;
    if (!parseUrlParts(rawUrl, parts)) {
        return false;
    }
    if (parts.port != -1 && parts.port != 443) {
        return false;
    }
    if (parts.scheme != "https" || parts.hasUserInfo || parts.host.empty() || isDisallowedHost(parts.host) || isBlockedUrl(rawUrl)) {
        return false;
    }
    if (isMainFrame) {
        return isAllowedServiceHost(parts.host);
    }
    return isAllowedSubframeHost(parts.host);
}

}
