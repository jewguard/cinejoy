#pragma once

// Ad, tracker and top-level navigation rules shared by the desktop shell.
// Pure string logic with no Windows dependency so it can be unit tested anywhere.

#include <string>
#include <string_view>
#include <vector>

namespace gurustream::adblock {

inline std::string toLowerAscii(std::string_view input) {
    std::string out;
    out.reserve(input.size());
    for (unsigned char ch : input) {
        out.push_back((ch >= 'A' && ch <= 'Z') ? static_cast<char>(ch + 32) : static_cast<char>(ch));
    }
    return out;
}

inline std::string schemeOf(std::string_view url) {
    // Handles both "https://host" and opaque forms such as "about:blank".
    auto pos = url.find(':');
    if (pos == std::string_view::npos || pos == 0) {
        return {};
    }
    return toLowerAscii(url.substr(0, pos));
}

inline std::string hostOf(std::string_view url) {
    auto pos = url.find("://");
    if (pos == std::string_view::npos) {
        return {};
    }
    std::string_view rest = url.substr(pos + 3);
    auto end = rest.find_first_of("/?#");
    std::string_view authority = (end == std::string_view::npos) ? rest : rest.substr(0, end);
    auto at = authority.rfind('@');
    if (at != std::string_view::npos) {
        authority = authority.substr(at + 1);
    }
    if (!authority.empty() && authority.front() == '[') {
        return {};  // IPv6 literals are never on the site or embed lists.
    }
    auto colon = authority.find(':');
    if (colon != std::string_view::npos) {
        authority = authority.substr(0, colon);
    }
    std::string host = toLowerAscii(authority);
    while (!host.empty() && host.back() == '.') {
        host.pop_back();
    }
    return host;
}

inline std::string pathOf(std::string_view url) {
    auto pos = url.find("://");
    if (pos == std::string_view::npos) {
        return {};
    }
    std::string_view rest = url.substr(pos + 3);
    auto slash = rest.find('/');
    if (slash == std::string_view::npos) {
        return {};
    }
    std::string_view path = rest.substr(slash);
    auto cut = path.find_first_of("?#");
    if (cut != std::string_view::npos) {
        path = path.substr(0, cut);
    }
    return toLowerAscii(path);
}

inline bool domainMatch(const std::string& host, std::string_view domain) {
    if (host == domain) {
        return true;
    }
    return host.size() > domain.size() + 1 &&
        host.compare(host.size() - domain.size(), domain.size(), domain) == 0 &&
        host[host.size() - domain.size() - 1] == '.';
}

inline const std::vector<std::string_view>& blockedDomains() {
    static const std::vector<std::string_view> domains = {
        "doubleclick.net", "googlesyndication.com", "googleadservices.com",
        "google-analytics.com", "googletagmanager.com", "googletagservices.com",
        "adservice.google.com", "adnxs.com", "adsrvr.org", "amazon-adsystem.com",
        "criteo.com", "criteo.net", "taboola.com", "outbrain.com", "mgid.com",
        "revcontent.com", "rubiconproject.com", "pubmatic.com", "openx.net",
        "casalemedia.com", "smartadserver.com", "popads.net", "popcash.net",
        "propellerads.com", "propellerclick.com", "exoclick.com", "exosrv.com",
        "juicyads.com", "trafficjunky.com", "trafficstars.com", "adsterra.com",
        "highperformanceformat.com", "highcpmgate.com", "profitablegatecpm.com",
        "effectivegatecpm.com", "topcreativeformat.com", "acscdn.com",
        "onclickalgo.com", "onclickmax.com", "onclkds.com", "adcash.com",
        "admaven.com", "hilltopads.net", "clickadu.com", "monetag.com",
        "alwingulla.com", "dolohen.com", "histats.com", "hotjar.com",
        "clarity.ms", "mixpanel.com", "segment.io", "amplitude.com",
        "scorecardresearch.com", "quantserve.com", "chartbeat.com", "bidgear.com",
        "adskeeper.com", "realsrv.com", "tsyndicate.com", "tsyndicate.net",
        "adtng.com", "wpadmngr.com",
    };
    return domains;
}

inline const std::vector<std::string_view>& blockedPathFragments() {
    static const std::vector<std::string_view> fragments = {
        "/pagead/", "/popunder", "/adserver/", "popads.js", "/adframe", "/vast.xml",
    };
    return fragments;
}

// Embed hosts that may load at top level. Any host label starting with one of the prefixes counts.
inline const std::vector<std::string_view>& embedLabelPrefixes() {
    static const std::vector<std::string_view> prefixes = {"bingeapi", "vidsrc"};
    return prefixes;
}

inline const std::vector<std::string_view>& allowedTopLevelDomains() {
    static const std::vector<std::string_view> domains = {"gurustreams.vercel.app", "ani.pm"};
    return domains;
}

inline bool isBlockedUrl(std::string_view url) {
    std::string host = hostOf(url);
    if (host.empty()) {
        return false;
    }
    for (std::string_view domain : blockedDomains()) {
        if (domainMatch(host, domain)) {
            return true;
        }
    }
    std::string path = pathOf(url);
    for (std::string_view fragment : blockedPathFragments()) {
        if (path.find(fragment) != std::string::npos) {
            return true;
        }
    }
    return false;
}

inline bool isAllowedTopLevel(std::string_view url) {
    std::string scheme = schemeOf(url);
    if (scheme == "about" || scheme == "data" || scheme == "blob") {
        return true;  // Internal pages such as the offline page.
    }
    if (scheme != "http" && scheme != "https") {
        return false;  // intent://, market://, mailto:, custom protocols.
    }
    std::string host = hostOf(url);
    if (host.empty()) {
        return false;
    }
    for (std::string_view domain : allowedTopLevelDomains()) {
        if (domainMatch(host, domain)) {
            return true;
        }
    }
    size_t start = 0;
    while (start <= host.size()) {
        size_t dot = host.find('.', start);
        std::string label = host.substr(start, dot == std::string::npos ? std::string::npos : dot - start);
        for (std::string_view prefix : embedLabelPrefixes()) {
            if (label.rfind(prefix, 0) == 0) {
                return true;
            }
        }
        if (dot == std::string::npos) {
            break;
        }
        start = dot + 1;
    }
    return false;
}

}  // namespace gurustream::adblock
