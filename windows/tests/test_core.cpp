// Portable unit tests for the GuruStream desktop rules. Exit code 0 means every check passed.

#include <cstdio>
#include <string>

#include "adblock.hpp"
#include "release_core.hpp"

namespace {

int failures = 0;

void check(bool ok, const char* name) {
    if (!ok) {
        ++failures;
        std::printf("FAILED: %s\n", name);
    }
}

}  // namespace

int main() {
    using namespace gurustream;

    // Top-level navigation rules.
    check(adblock::isAllowedTopLevel("https://gurustreams.vercel.app/watch/123"), "site allowed");
    check(adblock::isAllowedTopLevel("https://www.gurustreams.vercel.app/"), "site subdomain allowed");
    check(adblock::isAllowedTopLevel("https://player.bingeapi.example/embed/1"), "bingeapi embed allowed");
    check(adblock::isAllowedTopLevel("https://vidsrc.example/embed/movie/1"), "vidsrc embed allowed");
    check(adblock::isAllowedTopLevel("https://ani.pm/embed/2"), "ani.pm allowed");
    check(!adblock::isAllowedTopLevel("https://example-ads.test/landing"), "external redirect cancelled");
    check(!adblock::isAllowedTopLevel("intent://scan/#Intent;scheme=zxing;end"), "intent scheme cancelled");
    check(!adblock::isAllowedTopLevel("market://details?id=x"), "market scheme cancelled");
    check(adblock::isAllowedTopLevel("about:blank"), "about allowed");

    // Network blocking rules.
    check(adblock::isBlockedUrl("https://ad.doubleclick.net/pixel"), "doubleclick blocked");
    check(adblock::isBlockedUrl("https://DOUBLECLICK.NET/x"), "case-insensitive block");
    check(adblock::isBlockedUrl("https://cdn.example.com/pagead/js/adsbygoogle.js"), "pagead path blocked");
    check(!adblock::isBlockedUrl("https://gurustreams.vercel.app/_next/static/app.js"), "site asset not blocked");
    check(!adblock::isBlockedUrl("https://player.bingeapi.example/embed/1"), "embed not blocked");
    check(!adblock::isBlockedUrl("https://notdoubleclick.net.example/"), "suffix lookalike not blocked");

    // Host and scheme parsing.
    check(adblock::hostOf("https://user@Host.Example:443/a?b#c") == "host.example", "host parsing");
    check(adblock::schemeOf("HTTPS://x") == "https", "scheme parsing");

    // Version parsing and comparison.
    check(updater::isNewerVersion("v1.0.1", "1.0.0"), "patch newer");
    check(updater::isNewerVersion("v1.1.0", "1.0.9"), "minor newer");
    check(!updater::isNewerVersion("v1.0.0", "1.0.0"), "same not newer");
    check(!updater::isNewerVersion("v0.9.9", "1.0.0"), "older not newer");
    check(!updater::isNewerVersion("latest", "1.0.0"), "garbage not newer");

    // Release JSON: pick the Windows asset.
    const std::string json =
        R"({"tag_name":"v1.0.0","assets":[)"
        R"({"name":"gurustreams-android.apk","browser_download_url":"https://github.com/Antisocialdude/GuruStreamm/releases/download/v1.0.0/gurustreams-android.apk"},)"
        R"({"name":"gurustreams-windows.exe","browser_download_url":"https://github.com/Antisocialdude/GuruStreamm/releases/download/v1.0.0/gurustreams-windows.exe"}]})";
    auto release = updater::parseLatestRelease(json);
    check(release.has_value(), "release parsed");
    if (release) {
        check(release->tag == "v1.0.0", "tag parsed");
        check(release->assetUrl.find("gurustreams-windows.exe") != std::string::npos, "windows asset chosen");
    }
    check(!updater::parseLatestRelease(R"({"tag_name":"v1.0.0","assets":[]})").has_value(), "missing asset rejected");

    if (failures == 0) {
        std::printf("All GuruStream desktop tests passed.\n");
        return 0;
    }
    std::printf("%d check(s) failed.\n", failures);
    return 1;
}
