#pragma once

#include <cctype>
#include <string>
#include <string_view>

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

inline bool isCineJoyHost(std::string_view host) {
    std::string normalized = toLowerAscii(host);
    return !normalized.empty() && endsWithHost(normalized, "cinejoy.pk");
}

inline bool isAllowedServiceHost(std::string_view host) {
    return !host.empty();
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
    (void)rawUrl;
    return false;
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
    if (parts.scheme != "https" || parts.hasUserInfo || isBlockedUrl(rawUrl)) {
        return false;
    }
    if (isMainFrame) {
        return isAllowedServiceHost(parts.host);
    }
    return true;
}

}
