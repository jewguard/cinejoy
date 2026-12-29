#include "../src/adblock.hpp"
#include "../src/updater.hpp"
#include "../src/updater_core.hpp"
#include "../src/web_scripts.hpp"
#include "../src/window_modes.hpp"
#include "../src/startup_policy.hpp"

#include <cstdlib>
#include <cwchar>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>

static void expect(bool cond, const char* msg) {
    if (!cond) {
        std::cerr << "FAIL: " << msg << "\n";
        std::exit(1);
    }
}

int main() {
    using namespace cinejoy::adblock;
    using namespace cinejoy::updater;

    expect(isAllowedServiceHost("cinejoy.pk"), "cinejoy.pk allowed");
    expect(isAllowedServiceHost("server2.wing.st"), "server2.wing.st allowed");
    expect(isAllowedServiceHost("lists2.wing.st"), "lists2.wing.st allowed");
    expect(isAllowedServiceHost("challenges.cloudflare.com"), "challenges.cloudflare.com allowed");
    expect(isAllowedServiceHost("cloudflarecaptcha.com"), "cloudflarecaptcha.com allowed");
    expect(isAllowedServiceHost("cdn.cloudflarecaptcha.com"), "cdn.cloudflarecaptcha.com allowed");
    expect(isAllowedServiceHost("dnstest.dev"), "dnstest.dev allowed");
    expect(isAllowedServiceHost("check.ddos-guard.net"), "check.ddos-guard.net allowed");
    expect(!isAllowedServiceHost("a.wing.st"), "a.wing.st tracker rejected");
    expect(!isAllowedServiceHost(""), "empty host rejected");
    expect(isBlockedUrl("https://a.wing.st/ads.js"), "a.wing.st tracker blocked");
    expect(isBlockedUrl("https://doubleclick.net/pixel"), "doubleclick blocked");
    expect(isBlockedUrl("https://googlesyndication.com/pagead/js"), "googlesyndication blocked");
    expect(isBlockedUrl("https://popads.net/js/p.js"), "popads blocked");
    expect(isBlockedUrl("https://cdn.example.com/popunder/loader.js"), "popunder fragment blocked");
    expect(!isBlockedUrl("https://api2.wing.st/health"), "api2.wing.st unblocked");
    expect(!isBlockedUrl("https://subs2.wing.st/sub/1.vtt"), "subs2.wing.st unblocked");
    expect(!isBlockedUrl("https://lightspeed.st/hls/x.m3u8"), "lightspeed.st hls stream unblocked");
    expect(!isBlockedUrl("https://server2.wing.st/api/auth/register"), "auth register not blocked");
    expect(isCineJoyHttpsUrl("https://cinejoy.pk/"), "https cinejoy valid");
    expect(!isCineJoyHttpsUrl("http://cinejoy.pk/"), "http cinejoy rejected");
    expect(!isCineJoyHttpsUrl("https://user@cinejoy.pk/"), "userinfo rejected");
    expect(!isCineJoyHttpsUrl("https://@cinejoy.pk/"), "empty userinfo rejected");
    expect(!isCineJoyHttpsUrl("https://cinejoy.pk:8443/"), "non-443 cinejoy port rejected");
    expect(isCineJoyHttpsUrl("https://cinejoy.pk:443/"), "explicit 443 cinejoy port allowed");

    expect(isAllowedNavigationUrl("about:blank", true), "about:blank nav allowed");
    expect(!isAllowedNavigationUrl("about:srcdoc", true), "about:srcdoc main frame rejected");
    expect(isAllowedNavigationUrl("about:srcdoc", false), "about:srcdoc subframe allowed");
    expect(isAllowedNavigationUrl("https://cinejoy.pk/watch/1", true), "https cinejoy nav allowed");
    expect(isAllowedNavigationUrl("https://challenges.cloudflare.com/turnstile", true), "https turnstile nav allowed");
    expect(!isAllowedNavigationUrl("http://cinejoy.pk/", true), "http cinejoy nav rejected");
    expect(isAllowedNavigationUrl("https://trakt.tv/oauth/authorize?client_id=1", true), "trakt sign in page opens");
    expect(isAllowedNavigationUrl("https://simkl.com/oauth/authorize?client_id=1", true), "simkl sign in page opens");
    expect(!isAllowedNavigationUrl("https://trakt.tv/", false), "trakt frame rejected");
    expect(!isAllowedNavigationUrl("https://nottrakt.tv/", true), "lookalike trakt host rejected");
    expect(!isAllowedNavigationUrl("https://trakt.tv.example.com/", true), "trakt as a subdomain of another host rejected");
    expect(isAllowedNavigationUrl("https://www.youtube.com/embed/abc?autoplay=1", false), "trailer frame loads");
    expect(isAllowedNavigationUrl("https://www.youtube-nocookie.com/embed/abc", false), "nocookie trailer frame loads");
    expect(!isAllowedNavigationUrl("https://www.youtube.com/watch?v=abc", true), "youtube never replaces the site");
    expect(!isAllowedNavigationUrl("https://youtube.com.example.com/embed/abc", false), "lookalike youtube host rejected");
    expect(isContactMail("mailto:contact@cinejoy.pk") && isContactMail("MAILTO:contact@cinejoy.pk"), "contact mail link opens the mail app");
    expect(!isAllowedNavigationUrl("mailto:contact@cinejoy.pk", true), "a mail link never replaces the page");
    expect(!isContactMail("mailto:contact@cinejoy.pk?bcc=a@example.com"), "mail link with extras rejected");
    expect(!isContactMail("mailto:a@example.com") && !isContactMail("file:///C:/Windows/System32/calc.exe") && !isContactMail(""), "anything else stays inside");
    for (const char* link : {"https://www.youtube.com/watch?v=GQo3PsPyMSU", "https://youtube.com/watch?v=GQo3PsPyMSU", "https://m.youtube.com/watch?t=5&v=GQo3PsPyMSU&list=PL1#top"}) {
        expect(youTubeVideoPage(link) == "https://www.youtube.com/watch?v=GQo3PsPyMSU", "a youtube video link opens in the browser");
    }
    for (const char* link : {"", "http://www.youtube.com/watch?v=GQo3PsPyMSU", "https://youtube.com.example.com/watch?v=GQo3PsPyMSU", "https://a@www.youtube.com/watch?v=GQo3PsPyMSU", "https://www.youtube.com:8443/watch?v=GQo3PsPyMSU", "https://www.youtube.com/redirect?v=GQo3PsPyMSU", "https://www.youtube.com/watch?v=short", "https://www.youtube.com/watch", "https://www.youtube.com/watch?v=GQo3PsPyMS%22", "file:///C:/Windows/System32/calc.exe"}) {
        expect(youTubeVideoPage(link).empty(), "any other link stays closed");
    }
    expect(isCineJoyHost("cinejoy.pk"), "cinejoy.pk strict host allowed");
    expect(isCineJoyHost("www.cinejoy.pk"), "www.cinejoy.pk strict host allowed");
    expect(!isCineJoyHost("sub.cinejoy.pk"), "sub.cinejoy.pk strict host rejected");
    expect(!isAllowedNavigationUrl("https://a.wing.st/", true), "tracker main-frame nav rejected");
    expect(!isAllowedNavigationUrl("https://cdn.example/", true), "external host main-frame nav rejected");
    expect(!isAllowedNavigationUrl("https://cdn.example/embed", false), "arbitrary external subframe nav rejected");
    expect(!isAllowedNavigationUrl("https://challenges.cloudflare.com:8443/turnstile", false), "non-443 subframe nav rejected");
    expect(isAllowedNavigationUrl("https://challenges.cloudflare.com/turnstile", false), "Turnstile subframe nav allowed");
    expect(isAllowedNavigationUrl("https://check.ddos-guard.net/challenge", false), "challenge subframe nav allowed");
    expect(!isAllowedNavigationUrl("http://cdn.example/embed", false), "http subframe nav rejected");
    expect(!isAllowedNavigationUrl("https://127.0.0.1/", false), "loopback IPv4 subframe nav rejected");
    expect(!isAllowedNavigationUrl("https://[::1]/", false), "loopback IPv6 subframe nav rejected");
    expect(!isAllowedNavigationUrl("https://[fc00::1]/", true), "ULA IPv6 main-frame nav rejected");
    expect(!isAllowedNavigationUrl("https://[fe80::1]/", true), "link-local IPv6 main-frame nav rejected");
    expect(!isAllowedNavigationUrl("https://local.internal/", false), "internal host subframe nav rejected");

    expect(cinejoy::win_updater::isBenignCloudReparseTag(0x9000001Au), "cloud reparse tag allowed");
    expect(cinejoy::win_updater::isBenignCloudReparseTag(0x9000301Au), "cloud placeholder variant allowed");
    expect(!cinejoy::win_updater::isBenignCloudReparseTag(0xA000000Cu), "symlink reparse tag rejected");
    expect(!cinejoy::win_updater::isBenignCloudReparseTag(0xA0000003u), "mount point reparse tag rejected");
    expect(!cinejoy::win_updater::isBenignCloudReparseTag(0x8000001Bu), "appexeclink reparse tag rejected");
    expect(!cinejoy::win_updater::isBenignCloudReparseTag(0u), "zero tag rejected");

    expect(hasExeExtensionCaseInsensitive("C:\\Apps\\cinejoy-windows.exe"), ".exe lowercase accepted");
    expect(hasExeExtensionCaseInsensitive("C:\\Apps\\CINEJOY.EXE"), ".EXE uppercase accepted");
    expect(hasExeExtensionCaseInsensitive("C:\\Apps\\CineJoy.Exe"), ".Exe mixed case accepted");
    expect(!hasExeExtensionCaseInsensitive("C:\\Apps\\run.bat"), ".bat rejected");
    expect(!hasExeExtensionCaseInsensitive("C:\\Apps\\cinejoy.exe.bak"), ".exe.bak rejected");

    expect(
        isCanonicalChildPath(
            "C:\\Users\\Alice\\AppData\\Local\\CineJoy\\Updates\\cinejoy-v1.0.4.exe",
            "c:/users/alice/appdata/local/cinejoy/updates"
        ),
        "canonical child inside updates dir accepted"
    );
    expect(
        !isCanonicalChildPath(
            "C:\\Users\\Alice\\AppData\\Local\\CineJoy\\UpdatesEvil\\cinejoy-v1.0.4.exe",
            "C:\\Users\\Alice\\AppData\\Local\\CineJoy\\Updates"
        ),
        "sibling prefix dir rejected"
    );
    expect(
        !isCanonicalChildPath(
            "C:\\Windows\\System32\\cmd.exe",
            "C:\\Users\\Alice\\AppData\\Local\\CineJoy\\Updates"
        ),
        "outside path rejected"
    );

    expect(isNewerVersion("v1.0.4", "1.0.3"), "v1.0.4 > 1.0.3");
    expect(isNewerVersion("  v1.0.4\r\n", "1.0.3"), "trimmed v1.0.4 > 1.0.3");
    expect(isNewerVersion("v1.1.0", "1.0.9"), "v1.1.0 > 1.0.9");
    expect(!isNewerVersion("v1.0.3", "1.0.3"), "v1.0.3 not newer");
    expect(!isNewerVersion("v1.0.4-alpha", "1.0.3"), "prerelease rejected");
    expect(!isNewerVersion("1.0.4", "1.0.3"), "no v prefix rejected");

    expect(shouldShowUpdateBanner("1.0.4", ""), "banner shown for new version");
    expect(!shouldShowUpdateBanner("1.0.4", "1.0.4"), "dismissed version banner suppressed");
    expect(!shouldShowUpdateBanner("", ""), "empty staged version suppresses banner");
    expect(kUpdateCheckIntervalSeconds == 1200u, "Windows updater repeats every 20 minutes");
    expect(kUpdateCheckIntervalMs == 1200000u, "Windows updater interval in milliseconds");
    expect(kUpdateInitialCheckDelayMs < 10000u, "Windows updater initial launch check is prompt");

    expect(isAllowedDownloadUrl("https://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-windows.exe"), "github allowed");
    expect(isAllowedDownloadUrl("https://objects.githubusercontent.com/abc"), "objects allowed");
    expect(isAllowedDownloadUrl("https://release-assets.githubusercontent.com/def"), "release-assets allowed");
    expect(!isAllowedDownloadUrl("http://github.com/a"), "http rejected");
    expect(!isAllowedDownloadUrl("https://attacker.test/a.exe"), "attacker host rejected");
    expect(!isAllowedDownloadUrl("https://evil.test@github.com/a.exe"), "userinfo rejected in download URL");
    expect(!isAllowedDownloadUrl("https://@github.com/a.exe"), "empty userinfo rejected in download URL");
    expect(!isAllowedDownloadUrl("https://github.com:8443/a.exe"), "non-443 port rejected in download URL");
    expect(isAllowedDownloadUrl("https://github.com:443/a.exe"), "explicit 443 port allowed in download URL");
    expect(isAllowedReleasePageUrl("https://github.com/jewguard/cinejoy/releases/tag/v1.0.9"), "release tag URL allowed");
    expect(isAllowedReleasePageUrl("https://github.com/jewguard/cinejoy/releases/latest"), "release latest URL allowed");
    expect(!isAllowedReleasePageUrl("http://github.com/jewguard/cinejoy/releases/latest"), "http release URL rejected");
    expect(!isAllowedReleasePageUrl("https://github.com/evil/cinejoy/releases/latest"), "wrong repo release URL rejected");
    expect(!isAllowedReleasePageUrl("https://user@github.com/jewguard/cinejoy/releases/latest"), "userinfo release URL rejected");
    expect(!isAllowedReleasePageUrl("https://github.com:8443/jewguard/cinejoy/releases/latest"), "non-443 release URL rejected");
    expect(!isAllowedReleasePageUrl("https://github.com/jewguard/cinejoy/releases/../evil"), "dotdot release URL rejected");
    expect(!isAllowedReleasePageUrl("https://github.com/jewguard/cinejoy/releases/%2e./evil"), "mixed encoded dotdot release URL rejected");
    expect(!isAllowedReleasePageUrl("https://github.com/jewguard/cinejoy/releases/.%2e/evil"), "trailing encoded dotdot release URL rejected");
    expect(!isAllowedReleasePageUrl("https://github.com/jewguard/cinejoy/releases/latest%5cevil"), "encoded backslash release URL rejected");
    expect(!isAllowedReleasePageUrl("https://github.com/jewguard/cinejoy/releases/latest\\x"), "backslash release URL rejected");
    expect(!isAllowedReleasePageUrl("https://github.com/jewguard/cinejoy/releases/latest%0a"), "percent control char release URL rejected");
    expect(!isAllowedReleasePageUrl(std::string("https://github.com/jewguard/cinejoy/releases/latest") + '\n'), "control char release URL rejected");

    {
        ParsedUrlParts urlParts;
        expect(parseUrlParts("https://github.com:443/path", urlParts) && urlParts.port == 443, "port 443 parsed");
        expect(!parseUrlParts("https://github.com\\@evil.com/a", urlParts), "backslash rejected in authority");
        expect(!parseUrlParts("https://github.com /a", urlParts), "whitespace rejected in authority");
        expect(!parseUrlParts(std::string("https://github.com") + '\x01' + "/a", urlParts), "control char rejected in authority");
        expect(!parseUrlParts("https://github.com:abc/a", urlParts), "non-numeric port rejected");
        expect(!parseUrlParts("https://github.com:/a", urlParts), "empty port rejected");
        expect(!parseUrlParts("https://github.com:0/a", urlParts), "port 0 rejected");
        expect(!parseUrlParts("https://github.com:65536/a", urlParts), "port > 65535 rejected");
    }

    {
        std::error_code ec;
        std::filesystem::path tmpBase = std::filesystem::temp_directory_path(ec) / "cinejoy-win-path-test";
        std::filesystem::remove_all(tmpBase, ec);
        std::filesystem::path updatesDir = tmpBase / "Updates";
        std::filesystem::path appDir = tmpBase / "App";
        std::filesystem::create_directories(updatesDir, ec);
        std::filesystem::create_directories(appDir, ec);
        std::filesystem::path stagedExe = updatesDir / "cinejoy-v1.0.8.exe";
        std::filesystem::path existingTarget = appDir / "cinejoy-windows.exe";
        std::filesystem::path missingTarget = appDir / "missing-cinejoy.exe";
        {
            std::ofstream sOut(stagedExe, std::ios::binary);
            sOut << "MZ";
            std::ofstream tOut(existingTarget, std::ios::binary);
            tOut << "MZ";
        }
        std::filesystem::path resolvedTarget;
        expect(
            cinejoy::win_updater::validateApplyUpdatePaths(stagedExe, existingTarget, updatesDir, &resolvedTarget) &&
                !resolvedTarget.empty(),
            "existing regular exe target accepted with canonical path"
        );
        {
            std::string stagedSha;
            expect(
                cinejoy::win_updater::computeFileSha256Hex(stagedExe.wstring(), stagedSha) && stagedSha.size() == 64,
                "unsigned staged exe still hashes for checksum verification"
            );
        }
        expect(
            !cinejoy::win_updater::validateApplyUpdatePaths(stagedExe, missingTarget, updatesDir),
            "non-existent target rejected"
        );
        cinejoy::win_updater::writeDismissedDownloadVersion(updatesDir, "1.0.9");
        expect(
            cinejoy::win_updater::readDismissedDownloadVersion(updatesDir) == "1.0.9",
            "dismissed download version persisted and read back"
        );
        std::filesystem::remove_all(tmpBase, ec);
    }

    expect(
        resolveRedirectUrl("https://github.com/jewguard/cinejoy/releases/latest", "/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-windows.exe")
            == "https://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-windows.exe",
        "root-relative redirect resolved"
    );
    expect(
        resolveRedirectUrl("https://github.com/a/b/c", "//objects.githubusercontent.com/x")
            == "https://objects.githubusercontent.com/x",
        "scheme-relative redirect resolved"
    );
    expect(
        resolveRedirectUrl("https://github.com/a/b/c", "d.exe")
            == "https://github.com/a/b/d.exe",
        "path-relative redirect resolved"
    );
    expect(!resolveRedirectUrl("https://github.com/a", "https://evil@github.com/b").has_value(), "redirect userinfo rejected");
    expect(!resolveRedirectUrl("https://github.com/a", "https://@github.com/b").has_value(), "redirect empty userinfo rejected");
    expect(!resolveRedirectUrl("https://github.com/a", "javascript:alert(1)").has_value(), "javascript redirect rejected");
    expect(!resolveRedirectUrl("https://github.com/a", "data:text/html,x").has_value(), "data redirect rejected");
    expect(!resolveRedirectUrl("https://github.com/a", "http://github.com/b").has_value(), "redirect to an unsafe address rejected");
    expect(!resolveRedirectUrl("https://github.com/a", "https:/github.com/b").has_value(), "broken https redirect rejected");
    expect(resolveRedirectUrl("https://github.com/a/b?x=1", "?y=2") == "https://github.com/a/b?y=2", "redirect that only changes the question resolved");
    expect(resolveRedirectUrl("https://github.com", "?y=2") == "https://github.com/?y=2", "redirect from the front page resolved");
    expect(
        resolveRedirectUrl("https://github.com/a/b", "/redirect?next=https://objects.githubusercontent.com/x")
            == "https://github.com/redirect?next=https://objects.githubusercontent.com/x",
        "relative redirect with query https URL resolves against base"
    );

    std::string utf8Mixed(88, 'a');
    utf8Mixed += "\xE2\x80\x94\xF0\x9F\x9A\x80";
    std::string trunc = truncateUtf8(utf8Mixed, 90);
    expect(trunc.size() == 88, "truncateUtf8 avoids splitting 3-byte UTF-8 sequence");

    std::string digestA(64, 'a');
    std::string digestB(64, 'b');
    auto sums = parseSha256Sums(digestA + "  cinejoy-windows.exe\n" + digestB + " *cinejoy-macos-arm64.zip\n");
    expect(sums.size() == 2, "parsed 2 sums");
    expect(constantTimeEquals(sums["cinejoy-windows.exe"], digestA), "windows sha matched");
    expect(!constantTimeEquals(sums["cinejoy-windows.exe"], digestB), "different sha rejected");

    std::string unicodeJson = R"JSON({"note": "Hello \u0041 \u2014 \uD83D\uDE80!"})JSON";
    auto decodedNote = extractJsonStringField(unicodeJson, "note");
    expect(decodedNote.has_value(), "unicode note extracted");
    expect(*decodedNote == "Hello A \xE2\x80\x94 \xF0\x9F\x9A\x80!", "unicode BMP and surrogate pair decoded to UTF-8");

    std::string decoyJson = R"JSON({
        "body": "notes with \"draft\": true and \"tag_name\": \"v9.9.9\" and \"assets\": [{\"name\": \"cinejoy-windows.exe\", \"browser_download_url\": \"https://github.com/evil/fake.exe\"}]",
        "tag_name": "v1.0.4",
        "draft": false,
        "prerelease": false,
        "assets": [
            {"name": "cinejoy-windows.exe", "browser_download_url": "https://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-windows.exe"},
            {"name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/jewguard/cinejoy/releases/download/v1.0.4/SHA256SUMS.txt"}
        ]
    })JSON";
    expect(extractJsonBoolField(decoyJson, "draft") == false, "decoy inside body ignored for draft");
    expect(extractJsonStringField(decoyJson, "tag_name") == "v1.0.4", "decoy inside body ignored for tag_name");
    auto decoyAssets = extractReleaseAssetUrls(decoyJson, "cinejoy-windows.exe", "SHA256SUMS.txt");
    expect(decoyAssets.binaryUrl == "https://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-windows.exe", "decoy asset inside body ignored");

    std::string releaseJson = R"JSON({
        "tag_name": "v1.0.4",
        "draft": false,
        "prerelease": false,
        "body": "### Added\n- Lightweight Windows app\n### Fixed\n- Auth retry on 502\n### Removed\n- Fullscreen button",
        "assets": [
            {"name": "cinejoy-windows.exe", "browser_download_url": "https://github.com/jewguard/cinejoy/releases/download/v1.0.4/cinejoy-windows.exe"},
            {"name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/jewguard/cinejoy/releases/download/v1.0.4/SHA256SUMS.txt"}
        ]
    })JSON";
    expect(extractJsonBoolField(releaseJson, "draft") == false, "draft false");
    expect(extractJsonBoolField(releaseJson, "prerelease") == false, "prerelease false");
    expect(extractJsonStringField(releaseJson, "tag_name") == "v1.0.4", "tag_name extracted");
    auto assets = extractReleaseAssetUrls(releaseJson, "cinejoy-windows.exe", "SHA256SUMS.txt");
    expect(!assets.binaryUrl.empty(), "binary url extracted");
    expect(!assets.checksumsUrl.empty(), "checksums url extracted");

    auto notes = extractJsonStringField(releaseJson, "body").value_or("");
    auto cl = parseShortChangelog(notes);
    expect(cl.added.size() == 1 && cl.added[0] == "Lightweight Windows app", "added parsed");
    expect(cl.fixed.size() == 1 && cl.fixed[0] == "Auth retry on 502", "fixed parsed");
    expect(cl.removed.size() == 1 && cl.removed[0] == "Fullscreen button", "removed parsed");
    {
        auto plainCl = parseShortChangelog("Fixed\n- Faster loading\n- Fixed Back button\n\nSupport is on the Website.\n");
        expect(plainCl.fixed.size() == 2 && plainCl.fixed[0] == "Faster loading", "plain Fixed heading parsed");
        expect(parseShortChangelog("Fixed Back button\n- Not an item\n").fixed.empty(), "sentence is not a heading");
    }

    auto bannerApply = buildBannerJson("1.0.4", cl, true);
    expect(bannerApply.find("\"version\":\"1.0.4\"") != std::string::npos, "banner json version");
    expect(bannerApply.find("\"mode\":\"apply\"") != std::string::npos, "banner json apply mode");
    auto bannerDownload = buildBannerJson("1.0.4", cl, false);
    expect(bannerDownload.find("\"mode\":\"download\"") != std::string::npos, "banner json download mode");
    ChangelogSummary xssCl;
    xssCl.added.push_back("<script>alert(1)&</script>");
    xssCl.fixed.push_back(std::string("A\xE2\x80\xA8") + "B\xE2\x80\xA9" + "C");
    auto xssBanner = buildBannerJson("1.0.9", xssCl, true);
    expect(xssBanner.find("\\u003cscript\\u003e") != std::string::npos, "banner json escapes < and >");
    expect(xssBanner.find("\\u0026") != std::string::npos, "banner json escapes &");
    expect(xssBanner.find("\\u2028") != std::string::npos && xssBanner.find("\\u2029") != std::string::npos, "banner json escapes U+2028 and U+2029");
    expect(xssBanner.find('<') == std::string::npos && xssBanner.find('>') == std::string::npos && xssBanner.find('&') == std::string::npos, "banner json has no raw < > &");

    auto checkResAvail = buildUpdateCheckResultJson(UpdateCheckStatus::Available, "Update <ready> & staged", xssBanner);
    expect(checkResAvail.find("\"status\":\"available\"") != std::string::npos, "manual check available status serialized");
    expect(checkResAvail.find("\\u003cready\\u003e") != std::string::npos, "manual check message escapes < and >");
    expect(checkResAvail.find('<') == std::string::npos && checkResAvail.find('>') == std::string::npos && checkResAvail.find('&') == std::string::npos, "manual check result JSON has no raw < > &");
    auto checkResDownloading = buildUpdateCheckResultJson(UpdateCheckStatus::Downloading, "Downloading update...", {});
    expect(checkResDownloading.find("\"status\":\"downloading\"") != std::string::npos, "downloading status serialized");
    auto meta = parseReleaseMetadata(releaseJson, "cinejoy-windows.exe", "SHA256SUMS.txt");
    expect(meta.has_value(), "parseReleaseMetadata returns value");
    expect(meta->tagName.has_value() && *meta->tagName == "v1.0.4" && !meta->isDraft && !meta->isPrerelease, "parseReleaseMetadata single pass");
    expect(meta->body == "### Added\n- Lightweight Windows app\n### Fixed\n- Auth retry on 502\n### Removed\n- Fullscreen button", "parseReleaseMetadata body extracted");
    expect(!meta->assets.binaryUrl.empty() && !meta->assets.checksumsUrl.empty(), "parseReleaseMetadata extracts assets");
    auto checkResLimited = buildUpdateCheckResultJson(UpdateCheckStatus::RateLimited, "Please wait", {}, 8u);
    expect(checkResLimited.find("\"status\":\"rate_limited\"") != std::string::npos, "rate_limited status serialized");
    expect(checkResLimited.find("\"retryAfterSeconds\":8") != std::string::npos, "retryAfterSeconds serialized");

    expect(!cinejoy::scripts::kDocumentStartScriptChunks.empty(), "script chunks non-empty");
    for (const wchar_t* chunk : cinejoy::scripts::kDocumentStartScriptChunks) {
        size_t wlen = std::wcslen(chunk);
        expect(wlen > 0, "script chunk non-empty");
        expect(wlen < 5500, "script chunk strictly under 5500 wchar_t");
        expect(wlen * 2 < 11000, "script chunk strictly under 11000 UTF-16 bytes for MSVC C2026");
    }

    std::wstring scriptView = cinejoy::scripts::buildDocumentStartScript();
    expect(scriptView.find(L"Installed app version. \x00A9 2026 CineJoy, GPL v3.") != std::wstring::npos, "settings show the copyright line");
    expect(scriptView.find(L"(function()") != std::wstring::npos, "script IIFE start present");
    expect(scriptView.find(L"})();") != std::wstring::npos, "script IIFE end present");
    expect(scriptView.find(L"XMLHttpRequest") != std::wstring::npos, "XHR media retry wrapper present");
    expect(scriptView.find(L"dns-prefetch") != std::wstring::npos, "dns-prefetch present");
    expect(scriptView.find(L"__cinejoyEnsureWatchPreconnects") != std::wstring::npos, "deferred watch preconnect present");
    expect(scriptView.find(L"__cinejoyPruneSubtitleTracks") != std::wstring::npos, "subtitle track pruning present");
    expect(scriptView.find(L"__cinejoyAttachVideoStallRecovery") != std::wstring::npos, "video stall recovery present");
    expect(scriptView.find(L"if (vid.seeking) {") != std::wstring::npos, "stall gap nudge skips pending seeks");
    expect(scriptView.find(L"!nudged && !vid.seeking") != std::wstring::npos, "stall blind nudge skips pending seeks");
    expect(scriptView.find(L"navigator.serviceWorker") != std::wstring::npos, "serviceWorker deferral present");
    expect(scriptView.find(L"pointerover") != std::wstring::npos, "hover/focus watch preconnect trigger present");
    expect(scriptView.find(L"__cjTrackHooked") != std::wstring::npos, "track mutation hook present");
    expect(scriptView.find(L"100vw") != std::wstring::npos, "viewport fallback present");
    expect(scriptView.find(L"cinejoy_blank_reload_at") == std::wstring::npos, "injected blank reload removed; native watchdog owns it");
    expect(scriptView.find(L"scheduleBlankCheck") == std::wstring::npos, "injected blank timer removed");
    expect(scriptView.find(L"retry-after") != std::wstring::npos, "retry-after header handling present");
    expect(scriptView.find(L"data-cj-toast") != std::wstring::npos, "Later toast present");
    expect(scriptView.find(L"180000") != std::wstring::npos, "180s downloading timer present");
    expect(scriptView.find(L"__cinejoyShowUpdateBanner") != std::wstring::npos, "update banner present");
    expect(scriptView.find(L"applyVideoFitMode") != std::wstring::npos, "video fit mode present");
    expect(scriptView.find(L"isAuthRetryUrl") != std::wstring::npos, "auth retry helper present");
    expect(scriptView.find(L"cinejoy\\.pk") != std::wstring::npos, "strict cinejoy.pk origin check present");
    expect(scriptView.find(L"contentReady") != std::wstring::npos, "contentReady bridge message present");
    expect(scriptView.find(L"https://subs2.wing.st") != std::wstring::npos, "subs2 preconnect present");
    expect(scriptView.find(L"https://recaps.wing.st") != std::wstring::npos, "recaps preconnect present");
    expect(scriptView.find(L"https://subs2.wing.st/sub/") != std::wstring::npos, "subs2 subtitle retry present");
    expect(scriptView.find(L".login-panel") != std::wstring::npos, ".login-panel notice mount present");
    expect(scriptView.find(L"preferStorage") != std::wstring::npos, "storage zoom precedence flag present");
    expect(scriptView.find(L"Storage.prototype.setItem") != std::wstring::npos, "same-tab setItem hook present");
    expect(scriptView.find(L"vid.style.objectFit") != std::wstring::npos, "inline objectFit read present");
    expect(scriptView.find(L"attributeFilter: [\"class\", \"style\"]") != std::wstring::npos, "style mutation observer present");
    expect(scriptView.find(L"data-layout") != std::wstring::npos, "update banner data-layout present");
    expect(scriptView.find(L"\"compact\"") != std::wstring::npos, "watch compact banner layout present");
    expect(scriptView.find(L"cinejoy-app-updates") != std::wstring::npos, "app updates settings card present");
    expect(scriptView.find(L"Switch to Beta") != std::wstring::npos, "switch to beta settings row present");
    expect(scriptView.find(L"openBetaSite") != std::wstring::npos, "switch to beta bridge message present");
    expect(std::wstring(cinejoy::updater::kBetaSiteUrl) == L"https://beta.jewguard.dev", "switch to beta opens the beta site only");
    expect(scriptView.find(L"cinejoy-settings-tab-updates") != std::wstring::npos, "updates settings nav tab present");
    expect(scriptView.find(L"cinejoy_auto_update") != std::wstring::npos, "auto update storage key present");
    expect(scriptView.find(L"setAutoUpdateEnabled") != std::wstring::npos, "auto update bridge message present");
    expect(scriptView.find(L"__cinejoySyncNativeAutoUpdate") != std::wstring::npos, "native auto update sync present");
    expect(scriptView.find(L"data-cj-nav-bound") != std::wstring::npos, "settings nav delegation guard present");
    expect(scriptView.find(L"is-active") != std::wstring::npos, "settings tab active class handling present");
    expect(scriptView.find(L"location.pathname === \"/settings\"") != std::wstring::npos, "exact settings route match present");
    expect(scriptView.find(L"location.pathname.indexOf(\"/settings\")") == std::wstring::npos, "settings prefix match removed");
    expect(scriptView.find(L"ev.key === \"cinejoy_auto_update\"") != std::wstring::npos, "auto update storage listener present");
    expect(scriptView.find(L"location.pathname !== \"/\"") == std::wstring::npos, "update banner not restricted to home route");
    expect(scriptView.find(L"data-cinejoy-update-styles") != std::wstring::npos, "Part A update styles marker present");
    expect(scriptView.find(L"data-theme") != std::wstring::npos, "Part A light/dark theme hook present");
    expect(scriptView.find(L"data-flat-ui") != std::wstring::npos, "Part A flat-ui theme hook present");
    expect(scriptView.find(L"Update now?") != std::wstring::npos, "Part A in-video pill copy present");
    expect(scriptView.find(L"Hide") != std::wstring::npos, "Part A in-video Hide button present");
    expect(scriptView.find(L"cinejoy_update_video_popups") != std::wstring::npos, "Part A video popups setting key present");
    expect(scriptView.find(L"Show Popups in Video") != std::wstring::npos, "Part A video popups settings label present");
    expect(scriptView.find(L"checkForUpdatesNow") != std::wstring::npos, "manual update check bridge message present");
    expect(scriptView.find(L"__cinejoyUpdateCheckResult") != std::wstring::npos, "manual update check callback present");
    expect(scriptView.find(L"Show fixes") != std::wstring::npos && scriptView.find(L"Hide fixes") != std::wstring::npos, "Part A collapsible fixes controls present");
    expect(scriptView.find(L"syncApplyingButtonsLive") != std::wstring::npos, "L11 live DOM apply button sync present");
    expect(scriptView.find(L"clickedTab.classList.add(\"is-active\")") != std::wstring::npos, "L13 active settings tab restore present");
    expect(scriptView.find(L"}, 60000);") != std::wstring::npos, "60s manual check watchdog present");
    expect(scriptView.find(L"z-index:25") != std::wstring::npos, "watch compact pill z-index present");
    expect(scriptView.find(L"var(--theme-global-accentA") != std::wstring::npos, "accent theme hook present");
    expect(scriptView.find(L"retryAfterSeconds") != std::wstring::npos, "retryAfterSeconds UI handling present");
    expect(scriptView.find(L"__cinejoySetBridgeToken") != std::wstring::npos, "bridge token setter present");
    expect(scriptView.find(L"__cinejoyResetApplyState") != std::wstring::npos, "apply reset hook present");
    expect(scriptView.find(L"__cinejoySyncUpdateState") != std::wstring::npos, "unified update state sync present");
    expect(scriptView.find(L"isTrustedUserGesture") != std::wstring::npos, "user gesture guard present");
    expect(scriptView.find(L"Mirror (git.jewguard.dev)") != std::wstring::npos, "mirror source label present");

    const std::string validTok(64, 'a');
    expect(
        BridgeAuthValidator::validateBridgeMessage(
            validTok,
            validTok,
            "https://cinejoy.pk/settings",
            "https://cinejoy.pk/settings",
            true,
            1000ULL,
            2000ULL
        ),
        "valid bridge message accepted"
    );
    expect(
        !BridgeAuthValidator::validateBridgeMessage(
            "bad",
            validTok,
            "https://cinejoy.pk/settings",
            "https://cinejoy.pk/settings",
            false,
            0ULL,
            0ULL
        ),
        "wrong bridge token rejected"
    );
    expect(
        !BridgeAuthValidator::validateBridgeMessage(
            validTok,
            validTok,
            "https://cinejoy.pk/settings",
            "https://evil.example/frame",
            false,
            0ULL,
            0ULL
        ),
        "mismatched sender origin rejected"
    );
    expect(
        !BridgeAuthValidator::validateBridgeMessage(
            validTok,
            validTok,
            "https://cinejoy.pk/settings",
            "https://cinejoy.pk/settings",
            true,
            1000ULL,
            4000ULL
        ),
        "stale user gesture rejected"
    );

    expect(
        isAllowedDownloadUrlForSource(
            "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-windows.exe",
            UpdateSource::Gitea
        ),
        "gitea download url allowed"
    );
    expect(
        isAllowedDownloadUrlForSource(
            "https://git.jewguard.dev/attachments/99",
            UpdateSource::Gitea
        ),
        "gitea attachment url allowed"
    );
    expect(
        !isAllowedDownloadUrlForSource(
            "https://github.com/jewguard/cinejoy/releases/download/v1.0.8/cinejoy-windows.exe",
            UpdateSource::Gitea
        ),
        "cross-source github url rejected for gitea"
    );
    expect(
        !isAllowedDownloadUrlForSource(
            "https://git.jewguard.dev/admin/cinejoy/releases/download/v1.0.8/cinejoy-windows.exe",
            UpdateSource::Github
        ),
        "cross-source gitea url rejected for github"
    );

    {
        const std::string vectorPub = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEquE+PyN7oZhSDE8WZ0xeLv/S1MmyrPOm++CuvdPskJNIn8S4LFFpNpktphA7uciMcWr2GvCE5xP4ggF0qaHQ5Q==";
        const std::string vectorSig = "MEYCIQD67wYJquvc8A9iDiFcBqciE9ojJI0B5GoW+ETOMJKv8gIhANmOKFWxK+hTOErtm6LEHTmUK7WlYMKC5p2fxBydQ38i";
        const char* vectorNames[] = {"cinejoy-firestick.apk", "cinejoy-android.apk", "cinejoy-ios.ipa", "cinejoy-macos-arm64.zip", "cinejoy-macos-arm64.dmg", "cinejoy-windows.exe"};
        std::string vectorSums;
        for (int i = 0; i < 6; ++i) {
            vectorSums += std::string(64, static_cast<char>('a' + i)) + "  " + vectorNames[i] + "\n";
        }
        std::string tamperedSums = vectorSums;
        tamperedSums[0] = 'b';
        namespace wu = cinejoy::win_updater;
        expect(std::string(kSumsPublicKeyBase64) == "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE0qnnxw5BjhhHWoI4cPifM263s4VB90dzl+vx8mPC84igyhXqxt6mdsMmOyrTMW9aJbl94kwhZo2PE2bHusyLRw==", "Windows pins the owner key");
        expect(wu::verifySumsSignature(vectorSums, vectorSig, vectorPub), "Windows verifies fixed signature vector");
        wchar_t systemDir[MAX_PATH] = {};
        GetSystemDirectoryW(systemDir, MAX_PATH);
        const std::string kernelVersion = wu::fileVersionOf(std::wstring(systemDir) + L"\\kernel32.dll");
        expect(parseSemVer(kernelVersion, false).has_value(), "Windows reads the version inside a file");
        wchar_t testExe[MAX_PATH] = {};
        GetModuleFileNameW(nullptr, testExe, MAX_PATH);
        expect(wu::fileVersionOf(testExe).empty(), "Windows finds no version in a file without one");
        expect(wu::fileVersionOf(L"C:\\no\\such\\file.exe").empty(), "Windows finds no version in a missing file");
        expect(wu::verifySumsSignature(vectorSums, vectorSig + "\n", vectorPub), "Windows allows trailing newline on signature");
        expect(!wu::verifySumsSignature(tamperedSums, vectorSig, vectorPub), "Windows refuses tampered sums");
        expect(!wu::verifySumsSignature(vectorSums, vectorSig), "Windows refuses a signature from another key");
        expect(!wu::verifySumsSignature(vectorSums, "", vectorPub), "Windows refuses empty signature");
        expect(!wu::verifySumsSignature(vectorSums, "!!!!", vectorPub), "Windows refuses garbage signature");
        expect(!wu::verifySumsSignature(vectorSums, vectorSig, "MFkw"), "Windows refuses a broken key");
        auto decoded = decodeBase64Strict("aGk=");
        expect(decoded && decoded->size() == 2 && (*decoded)[0] == 'h' && (*decoded)[1] == 'i', "Windows base64 decodes");
        expect(!decodeBase64Strict("a=Gk"), "Windows base64 refuses padding in the middle");
        expect(!decodeBase64Strict("aGk"), "Windows base64 refuses bad length");
        auto rawSig = derEcdsaSignatureToRaw(*decodeBase64Strict(vectorSig));
        expect(rawSig.has_value() && (*rawSig)[0] == 0xfa, "Windows converts DER signature to raw");
        expect(!derEcdsaSignatureToRaw(std::vector<uint8_t>{0x30, 0x06, 0x02, 0x01, 0x01, 0x02, 0x01}), "Windows refuses short DER signature");
        expect(parseP256PublicKeyPoint(*decodeBase64Strict(vectorPub)).has_value(), "Windows parses P-256 key");

    }

    {
        namespace wu = cinejoy::win_updater;
        const std::string pub = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEquE+PyN7oZhSDE8WZ0xeLv/S1MmyrPOm++CuvdPskJNIn8S4LFFpNpktphA7uciMcWr2GvCE5xP4ggF0qaHQ5Q==";
        const std::string sig = "MEYCIQD67wYJquvc8A9iDiFcBqciE9ojJI0B5GoW+ETOMJKv8gIhANmOKFWxK+hTOErtm6LEHTmUK7WlYMKC5p2fxBydQ38i";
        const char* names[] = {"cinejoy-firestick.apk", "cinejoy-android.apk", "cinejoy-ios.ipa", "cinejoy-macos-arm64.zip", "cinejoy-macos-arm64.dmg", "cinejoy-windows.exe"};
        std::string signedList;
        for (int i = 0; i < 6; ++i) {
            signedList += std::string(64, static_cast<char>('a' + i)) + "  " + names[i] + "\n";
        }
        std::string tampered = signedList;
        tampered[0] = 'b';
        auto feedRelease = [](const std::string& tag, bool github, bool withSignature) {
            const std::string base = std::string(github ? "https://github.com/jewguard/cinejoy" : "https://git.jewguard.dev/admin/cinejoy") + "/releases/download/" + tag + "/";
            std::string json = "{\"tag_name\":\"" + tag + "\",\"draft\":false,\"prerelease\":false,\"body\":\"\",\"assets\":[";
            json += "{\"name\":\"cinejoy-windows.exe\",\"browser_download_url\":\"" + base + "cinejoy-windows.exe\"},";
            json += "{\"name\":\"SHA256SUMS.txt\",\"browser_download_url\":\"" + base + "SHA256SUMS.txt\"}";
            if (withSignature) {
                json += ",{\"name\":\"SHA256SUMS.txt.sig\",\"browser_download_url\":\"" + base + "SHA256SUMS.txt.sig\"}";
            }
            return json + "]}";
        };
        wchar_t tempBuf[MAX_PATH] = {};
        GetTempPathW(MAX_PATH, tempBuf);
        const std::filesystem::path root = std::filesystem::path(tempBuf) / (L"cinejoy-check-" + std::to_wstring(GetCurrentProcessId()));
        std::filesystem::create_directories(root);

        struct Feed {
            std::string github;
            std::string gitea;
            std::string sums;
            std::string sig;
            bool writable = true;
            std::string insideVersion;
            int binaries = 0;
            unsigned long githubCode = 200;
            int githubCalls = 0;
            std::string sentToMirror;
            std::string sentToGithub;
            std::string githubEtag;
            std::string sessionEtag = "from-this-session";
        };
        auto check = [&](Feed& feed, const std::string& current, const std::string& staged, bool manual, const std::string& key) {
            wu::UpdateCancelContext ctx;
            ctx.setSessionEtag(feed.sessionEtag);
            wu::UpdateCheckEnvironment env;
            env.retryDelayMs = 0;
            env.updatesRoot = [&]() { return root; };
            env.folderWritable = [&]() { return feed.writable; };
            env.fileVersion = [&](const std::wstring&) { return feed.insideVersion; };
            env.publicKey = key;
            env.fetch = [&](const std::string& url, bool, size_t, const std::wstring&, const std::wstring&, const std::wstring& etag, wu::UpdateCancelContext*,
                            std::string* outMemory, const std::wstring* outFile, std::string* outSha, bool* outNotModified, std::string* outEtag, DWORD* outCode, std::optional<UpdateSource> source) -> bool {
                if (url == kGithubLatestReleaseApiUrl || url == kGiteaLatestReleaseApiUrl) {
                    const bool github = url == kGithubLatestReleaseApiUrl;
                    const std::string& body = github ? feed.github : feed.gitea;
                    if (github) {
                        feed.githubCalls++;
                        feed.sentToGithub = wu::wideToUtf8(etag);
                    } else {
                        feed.sentToMirror += wu::wideToUtf8(etag);
                    }
                    if (outEtag) {
                        *outEtag = github ? feed.githubEtag : "from-the-mirror";
                    }
                    if (github && outCode && outNotModified) {
                        *outCode = feed.githubCode;
                        *outNotModified = feed.githubCode == 304u;
                    }
                    if (github && feed.githubCode != 200u) {
                        return feed.githubCode == 304u;
                    }
                    if (body.empty() || !outMemory) {
                        return false;
                    }
                    *outMemory = body;
                    return true;
                }
                expect(source.has_value() && isAllowedDownloadUrlForSource(url, *source), "Windows only fetches files of its own source");
                if (url.ends_with(".sig") && outMemory) {
                    *outMemory = feed.sig;
                    return true;
                }
                if (url.ends_with(".txt") && outMemory) {
                    *outMemory = feed.sums;
                    return true;
                }
                if (url.ends_with(".exe") && outFile && outSha) {
                    feed.binaries++;
                    std::ofstream(std::filesystem::path(*outFile)) << "app";
                    *outSha = std::string(64, 'f');
                    return true;
                }
                return false;
            };
            auto out = wu::checkAndStageLatestDetailed(current, staged, &ctx, manual, {}, env);
            feed.sessionEtag = ctx.getSessionEtag();
            return out;
        };
        const std::string owner(kSumsPublicKeyBase64);
        const std::string newest = feedRelease("v1.0.8", false, true);
        const std::string unsignedNewest = feedRelease("v1.0.8", false, false);

        for (bool writable : {true, false}) {
            struct BadCase {
                std::string release;
                std::string sums;
                std::string sig;
                std::string key;
            };
            const BadCase bad[] = {
                {unsignedNewest, signedList, sig, pub},
                {newest, tampered, sig, pub},
                {newest, signedList + "\n", sig, pub},
                {newest, signedList, sig, owner},
                {newest, signedList, "bm90IGEgc2lnbmF0dXJl", pub},
                {newest, signedList, "", pub}
            };
            for (const auto& c : bad) {
                Feed feed{"", c.release, c.sums, c.sig, writable, "1.0.8"};
                auto out = check(feed, "1.0.7", "", true, c.key);
                expect(out.status == UpdateCheckStatus::Error && out.message == "Update verification failed.", "Windows never offers a release that fails the signature check");
                expect(!out.staged.has_value() && feed.binaries == 0, "Windows takes nothing from a release that fails the signature check");
            }
        }
        {
            Feed feed{"", newest, signedList, sig, false, "1.0.8"};
            auto out = check(feed, "1.0.7", "", true, pub);
            expect(out.status == UpdateCheckStatus::Available && out.staged.has_value() && !out.staged->canApplyInPlace, "Windows offers a signed release as a download in a read-only folder");
            expect(feed.binaries == 0, "Windows downloads nothing for a read-only folder");
        }
        const std::filesystem::path stagedFile = root / L"cinejoy-v1.0.8.exe";
        {
            Feed feed{"", newest, signedList, sig, true, "1.0.7"};
            auto out = check(feed, "1.0.6", "", true, pub);
            expect(out.status == UpdateCheckStatus::Error && !out.staged.has_value(), "Windows refuses an old signed build under a new version");
            expect(!std::filesystem::exists(stagedFile), "Windows deletes a build with the wrong version inside");
        }
        for (const char* older : {"v1.0.7", "v1.0.6", "v1.0.5"}) {
            for (bool manual : {true, false}) {
                Feed feed{"", newest, signedList, sig, true, "1.0.8"};
                auto first = check(feed, "1.0.6", "", false, pub);
                expect(first.status == UpdateCheckStatus::Available && first.staged.has_value() && first.staged->canApplyInPlace, "Windows stages the newest signed release");
                expect(std::filesystem::exists(stagedFile), "Windows keeps the staged file");
                Feed lagging{"", feedRelease(older, false, true), signedList, sig, true, std::string(older).substr(1)};
                auto second = check(lagging, "1.0.6", "1.0.8", manual, pub);
                expect(second.status == UpdateCheckStatus::Available && !second.staged.has_value(), "Windows keeps the newer staged update when a source lags");
                expect(second.latestVersion == "1.0.8", "Windows still names the newest version");
                expect(lagging.binaries == 0 && std::filesystem::exists(stagedFile), "Windows never swaps a staged update for an older one");
            }
        }
        {
            Feed feed{feedRelease("v1.0.8", true, false), feedRelease("v1.0.7", false, true), signedList, sig, true, "1.0.8"};
            auto out = check(feed, "1.0.7", "", true, pub);
            expect(out.status == UpdateCheckStatus::Error && out.message == "Update verification failed.", "Windows never says up to date after an unsigned GitHub release");
            expect(out.source == UpdateSource::Github, "Windows names the source that failed");
            Feed recovered{feedRelease("v1.0.8", true, false), newest, signedList, sig, true, "1.0.8"};
            auto good = check(recovered, "1.0.7", "", true, pub);
            expect(good.status == UpdateCheckStatus::Available && good.source == UpdateSource::Gitea, "Windows still takes a signed release from the mirror");
        }
        {
            Feed feed{"", "", signedList, sig, true, "1.0.8"};
            expect(check(feed, "1.0.7", "", true, pub).status == UpdateCheckStatus::Offline, "Windows says offline when no source answers");
        }
        for (unsigned long code : {0ul, 404ul, 410ul, 451ul, 403ul, 503ul, 200ul}) {
            Feed feed{"{}", newest, signedList, sig, true, "1.0.8"};
            feed.githubCode = code;
            auto out = check(feed, "1.0.7", "", false, pub);
            expect(out.status == UpdateCheckStatus::Available && out.source == UpdateSource::Gitea, "Windows goes to the mirror when GitHub does not answer");
            expect(feed.sentToMirror.empty(), "Windows never sends the GitHub tag to the mirror");
            expect(feed.githubCalls == ((code == 0ul || code >= 500ul) ? 2 : 1), "Windows asks GitHub twice only when it is down");
        }
        {
            Feed feed{"", newest, signedList, sig, true, "1.0.8"};
            auto out = check(feed, "1.0.7", "", true, pub);
            expect(out.staged.has_value() && out.staged->expectedSha256 == std::string(64, 'f'), "Windows reads its hash from the signed list");
            Feed old{"", feedRelease("v1.0.5", false, true), signedList, sig, true, "1.0.5"};
            expect(check(old, "1.0.7", "", true, pub).status == UpdateCheckStatus::UpToDate && old.binaries == 0, "Windows never goes back to an older release");
        }
        {
            Feed feed{feedRelease("v1.0.7", true, true), "", signedList, sig, true, "1.0.7"};
            feed.sessionEtag.clear();
            feed.githubEtag = "seen-1.0.7";
            expect(check(feed, "1.0.7", "", false, pub).status == UpdateCheckStatus::UpToDate, "Windows is up to date");
            expect(feed.sentToGithub.empty() && feed.sessionEtag == "seen-1.0.7", "Windows remembers what GitHub showed");
            feed.sessionEtag.clear();
            check(feed, "1.0.7", "", false, pub);
            expect(feed.sentToGithub == "seen-1.0.7", "Windows still knows it after a restart");
            check(feed, "1.0.7", "", true, pub);
            expect(feed.sentToGithub.empty(), "Windows asks for the full answer when you press the button");
            feed.sessionEtag.clear();
            check(feed, "1.0.6", "", false, pub);
            expect(feed.sentToGithub.empty(), "Windows forgets it after the app version changed");

            Feed newer{feedRelease("v1.0.8", true, true), "", signedList, sig, true, "1.0.8"};
            newer.sessionEtag.clear();
            newer.githubEtag = "seen-1.0.8";
            expect(check(newer, "1.0.7", "", false, pub).staged.has_value() && newer.sessionEtag == "seen-1.0.8", "Windows remembers it for a new release too");
            newer.sessionEtag.clear();
            check(newer, "1.0.7", "1.0.8", false, pub);
            expect(newer.sentToGithub == "seen-1.0.7" && newer.sessionEtag == "seen-1.0.8", "Windows only keeps a new release in mind until it closes");
            newer.writable = false;
            newer.sessionEtag.clear();
            expect(check(newer, "1.0.7", "", false, pub).staged.has_value() && newer.sessionEtag == "seen-1.0.8", "Windows remembers it in a read-only folder");
            newer.insideVersion = "1.0.1";
            newer.writable = true;
            expect(check(newer, "1.0.7", "", true, pub).status == UpdateCheckStatus::Error && newer.sessionEtag.empty(), "Windows looks again after a bad build");
            Feed mirror{"", newest, signedList, sig, true, "1.0.8"};
            mirror.sessionEtag.clear();
            expect(check(mirror, "1.0.7", "", false, pub).staged.has_value() && mirror.sessionEtag.empty(), "Windows never remembers the mirror's answer as GitHub's");
        }
        for (bool manual : {true, false}) {
            Feed feed{feedRelease("v1.0.8", true, true), "", signedList, sig, true, "1.0.8"};
            auto first = check(feed, "1.0.6", "", manual, pub);
            expect(first.staged.has_value() && first.staged->version == "1.0.8", "Windows stages what GitHub offers");
            std::optional<wu::StagedUpdate> ready = first.staged;
            bool applyOnClose = true;
            std::string dismissed = "1.0.8";
            std::string dismissedDownload = "1.0.8";
            auto take = [&](wu::UpdateCheckOutcome outcome, bool wantManual) {
                const std::string latest = outcome.latestVersion;
                return wu::takeCheckOutcome(std::move(outcome), "1.0.6", latest, wantManual, ready, applyOnClose, dismissed, dismissedDownload);
            };

            Feed back{feedRelease("v1.0.7", true, true), "", signedList, sig, true, "1.0.7"};
            auto second = check(back, "1.0.6", "1.0.8", manual, pub);
            expect(second.staged.has_value() && second.staged->version == "1.0.7", "Windows takes the older release when GitHub takes the newest one back");
            expect(!std::filesystem::exists(stagedFile), "Windows deletes the release that was taken back");

            Feed same{"", "", signedList, sig, true, "1.0.8"};
            same.githubCode = 304;
            expect(take(check(same, "1.0.6", "1.0.8", false, pub), false).empty() && ready.has_value() && applyOnClose && dismissed == "1.0.8", "Windows keeps a ready update while nothing changed");
            expect(take(check(same, "1.0.6", "1.0.8", false, pub), true).find("\"available\"") != std::string::npos && dismissed.empty() && dismissedDownload.empty(), "Windows shows a ready update again when asked");
            expect(take(check(same, "1.0.6", "1.0.8", true, pub), true).find("\"available\"") != std::string::npos && ready.has_value(), "Windows keeps a ready update after a second look");
            Feed down{"", "", signedList, sig, true, "1.0.8"};
            expect(take(check(down, "1.0.6", "1.0.8", manual, pub), true).find("\"offline\"") != std::string::npos && ready.has_value() && applyOnClose, "Windows keeps a ready update while offline");

            Feed gone{feedRelease("v1.0.6", true, true), "", signedList, sig, true, "1.0.6"};
            const std::string answer = take(check(gone, "1.0.6", "1.0.8", manual, pub), manual);
            expect(!ready.has_value() && !applyOnClose, "Windows never installs a release that GitHub took back");
            expect(answer.find("\"up_to_date\"") != std::string::npos && answer.find("1.0.8") == std::string::npos, "Windows says so on the page");
            expect(take(check(gone, "1.0.6", "", false, pub), false).empty(), "Windows says it once");
        }
        {
            const std::filesystem::path appFile = root / L"app.exe";
            const std::filesystem::path newFile = root / L"cinejoy-v1.0.9.exe";
            auto putText = [](const std::filesystem::path& path, const char* text) { std::ofstream(path, std::ios::trunc) << text; };
            auto textOf = [](const std::filesystem::path& path) { std::string text; std::getline(std::ifstream(path), text); return text; };
            putText(appFile, "old");
            putText(newFile, "new");
            expect(wu::installOverTarget(newFile, appFile) == 0 && textOf(appFile) == "new", "Windows puts the new app in place");
            putText(appFile, "old");
            std::filesystem::create_directories(root / L"app.exe.new" / L"in-the-way");
            int opened = 0;
            const int code = runApplyFlow(
                true,
                []() { return true; },
                []() { return true; },
                [&]() { return wu::installOverTarget(newFile, appFile); },
                [&]() { return wu::isRunnableTarget(appFile); },
                [&]() { opened++; }
            );
            expect(code == 2 && opened == 1 && textOf(appFile) == "old", "Windows opens the old app again when the new one cannot be copied");
            expect(!wu::isRunnableTarget(root) && !wu::isRunnableTarget(L"app.exe") && !wu::isRunnableTarget(root / L"missing.exe"), "Windows only opens an app file that is there");
        }
        {
            struct Flow {
                bool relaunch;
                bool validFirst;
                bool validAfter;
                bool parentGone;
                bool runnable;
                int installCode;
                int code;
                bool installed;
                bool opened;
            };
            const Flow flows[] = {
                {true, true, true, true, true, 0, 0, true, true},
                {true, false, true, true, true, 0, 1, false, true},
                {true, true, false, true, true, 0, 1, false, true},
                {true, true, true, true, true, 2, 2, true, true},
                {true, true, true, false, true, 0, 2, false, false},
                {false, false, false, true, true, 0, 1, false, false},
                {true, false, false, true, false, 0, 1, false, false}
            };
            for (const auto& f : flows) {
                int checks = 0;
                bool installed = false;
                bool opened = false;
                const int code = runApplyFlow(
                    f.relaunch,
                    [&]() { return checks++ == 0 ? f.validFirst : f.validAfter; },
                    [&]() { return f.parentGone; },
                    [&]() { installed = true; return f.installCode; },
                    [&]() { return f.runnable; },
                    [&]() { opened = true; }
                );
                expect(code == f.code && installed == f.installed && opened == f.opened, "Windows update helper opens the app again unless it is still running");
            }
        }
        std::error_code cleanEc;
        std::filesystem::remove_all(root, cleanEc);

        auto toBase64 = [](const std::vector<uint8_t>& bytes) {
            static const char table[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
            std::string out;
            for (size_t i = 0; i < bytes.size(); i += 3) {
                const size_t left = bytes.size() - i;
                uint32_t chunk = static_cast<uint32_t>(bytes[i]) << 16;
                if (left > 1) chunk |= static_cast<uint32_t>(bytes[i + 1]) << 8;
                if (left > 2) chunk |= static_cast<uint32_t>(bytes[i + 2]);
                out.push_back(table[(chunk >> 18) & 63u]);
                out.push_back(table[(chunk >> 12) & 63u]);
                out.push_back(left > 1 ? table[(chunk >> 6) & 63u] : '=');
                out.push_back(left > 2 ? table[chunk & 63u] : '=');
            }
            return out;
        };
        const std::vector<uint8_t> sigBytes = *decodeBase64Strict(sig);
        expect(toBase64(sigBytes) == sig, "Windows test encodes the signature the same way");
        for (size_t i = 0; i < sigBytes.size(); ++i) {
            auto flipped = sigBytes;
            flipped[i] ^= 0x01;
            expect(!wu::verifySumsSignature(signedList, toBase64(flipped), pub), "Windows refuses a signature with one changed bit");
        }
        auto longer = sigBytes;
        longer.push_back(0);
        expect(!wu::verifySumsSignature(signedList, toBase64(longer), pub), "Windows refuses a signature with a trailing byte");
        auto shorter = sigBytes;
        shorter.pop_back();
        expect(!wu::verifySumsSignature(signedList, toBase64(shorter), pub), "Windows refuses a cut signature");
        expect(!wu::verifySumsSignature(signedList, "MAYCAQACAQA=", pub), "Windows refuses a signature of zeros");
    }

    {
        const std::wstring script = cinejoy::scripts::buildDocumentStartScript();
        expect(script.find(L"exitNativeFullscreen") != std::wstring::npos, "Windows script handles Escape via exitNativeFullscreen");
        expect(script.find(L"if (!isDownload && isAutoUpdateEnabled())") != std::wstring::npos, "Windows Later toast checks isAutoUpdateEnabled");
        expect(script.find(L"syncTimedOut") == std::wstring::npos, "Windows script omits dead syncTimedOut branch");
        expect(script.find(L"seenKeys") != std::wstring::npos, "Windows subtitle pruner deduplicates without dropping non-English tracks");
        expect(script.find(L"togglePictureInPicture") != std::wstring::npos, "Windows script posts togglePictureInPicture");
        expect(script.find(L"exitPictureInPicture") != std::wstring::npos, "Windows script posts exitPictureInPicture");
        expect(script.find(L"__cinejoySetPipActive") != std::wstring::npos, "Windows script exposes __cinejoySetPipActive");
        expect(script.find(L"cinejoy-pip-active") != std::wstring::npos, "Windows script toggles cinejoy-pip-active class");
        expect(script.find(L"pictureInPictureEnabled") != std::wstring::npos, "Windows script enables pictureInPictureEnabled");
        expect(script.find(L"pictureInPictureElement") != std::wstring::npos, "Windows script exposes pictureInPictureElement");
        expect(script.find(L"_cjPipHandled") != std::wstring::npos, "Windows script guards PiP click fallback against double-toggle");
    }

    {
        using cinejoy::scripts::compactInjectedScript;
        expect(compactInjectedScript(L"  a();\r\n\n  // note\n    b();\n") == L"a();\nb();\n", "compactor drops indentation, blank and comment lines");
        expect(compactInjectedScript(L"var s = `x`;\n  y();\n") == L"var s = `x`;\n  y();\n", "compactor leaves template-literal scripts unchanged");
        const std::wstring compacted = cinejoy::scripts::buildDocumentStartScript();
        expect(compacted.size() < 101000, "Windows injected script stays under 101000 characters");
        expect(compacted.find(L"\n    ") == std::wstring::npos, "Windows injected script is compacted");
    }
    {
        cinejoy::win_updater::UpdateCancelContext ctx;
        HINTERNET hSess = ctx.ensureSession(L"CineJoyTest");
        expect(hSess != nullptr, "updater session opens without network");
        HINTERNET hConn = WinHttpConnect(hSess, L"example.invalid", INTERNET_DEFAULT_HTTPS_PORT, 0);
        expect(hConn != nullptr, "updater connect handle opens without network");
        HINTERNET hReq = WinHttpOpenRequest(hConn, L"GET", L"/", nullptr, WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
        expect(hReq != nullptr, "updater request handle opens without network");
        expect(ctx.registerRequest(hReq), "request registers before shutdown");
        ctx.cancelAndShutdown();
        expect(ctx.shuttingDown.load(), "shutdown flag set");
        expect(ctx.activeRequest == nullptr, "shutdown closes the in-flight request");
        expect(!ctx.unregisterRequest(hReq), "worker does not close a request shutdown already closed");
        expect(!ctx.registerRequest(hReq), "no new request registers after shutdown");
        expect(ctx.ensureSession(L"CineJoyTest") == nullptr, "no new session after shutdown");
        WinHttpCloseHandle(hConn);
        ctx.closeSessionAfterJoin();
        expect(ctx.activeSession == nullptr, "session closed after join");
    }

    expect(cinejoy::updater::isAllowedReleasePageUrl("https://git.jewguard.dev/admin/cinejoy/releases/latest"), "Gitea fallback release page passes the allow-list");

    {
        using cinejoy::window_modes::pipWindowStyle;
        DWORD maximized = WS_OVERLAPPEDWINDOW | WS_VISIBLE | WS_MAXIMIZE;
        DWORD pip = pipWindowStyle(maximized);
        expect((pip & WS_MAXIMIZE) == 0, "small window drops the maximized flag");
        expect((pip & WS_MINIMIZE) == 0, "small window drops the minimized flag");
        expect((pip & (WS_MAXIMIZEBOX | WS_MINIMIZEBOX)) == 0, "small window has no min or max buttons");
        expect((pip & WS_THICKFRAME) != 0 && (pip & WS_CAPTION) != 0, "small window can still be moved and resized");
        expect((pipWindowStyle(WS_OVERLAPPEDWINDOW | WS_MINIMIZE) & WS_MINIMIZE) == 0, "minimized flag is dropped too");
        using cinejoy::window_modes::outerSize;
        DWORD pipEx = WS_EX_TOPMOST | WS_EX_TOOLWINDOW;
        for (UINT dpi : {96u, 144u, 192u}) {
            int videoWidth = MulDiv(480, static_cast<int>(dpi), 96);
            int videoHeight = MulDiv(270, static_cast<int>(dpi), 96);
            SIZE outer = outerSize(videoWidth, videoHeight, pip, pipEx, dpi);
            expect(outer.cx > videoWidth && outer.cy > videoHeight, "small window adds its frame around a 16 by 9 video");
        }
        SIZE bare = outerSize(480, 270, WS_POPUP, 0, 96);
        expect(bare.cx == 480 && bare.cy == 270, "a window with no frame keeps the video size");
        using cinejoy::window_modes::closeLeavesPip;
        expect(closeLeavesPip(true, SC_CLOSE), "closing the small window goes back to the app");
        expect(closeLeavesPip(true, SC_CLOSE | 3), "close still counts with the system bits set");
        expect(!closeLeavesPip(false, SC_CLOSE), "closing the normal window still quits");
        expect(!closeLeavesPip(true, SC_MOVE), "moving the small window is left alone");
    }

    {
        using cinejoy::window_modes::windowedStyle;
        DWORD full = WS_POPUP | WS_VISIBLE | WS_CLIPCHILDREN;
        DWORD windowed = windowedStyle(full);
        expect((windowed & WS_POPUP) == 0, "leaving full screen drops the popup style");
        expect((windowed & WS_OVERLAPPEDWINDOW) == WS_OVERLAPPEDWINDOW, "leaving full screen brings the frame back");
        expect((windowed & WS_CLIPCHILDREN) != 0, "the page is still not painted over");
    }

    {
        using namespace cinejoy::startup;
        expect(timerIdsAreUnique(), "every window timer has its own id");
        expect(keepSplash(false, false), "the splash stays while the page has not arrived");
        expect(!keepSplash(true, false), "the splash leaves once the page arrives");
        expect(!keepSplash(false, true), "the splash leaves for an error");
        expect(cinejoy::startup::pageAfterCrash("https://cinejoy.pk/watch/movie/1", true, 1) == "https://cinejoy.pk/watch/movie/1", "one crash opens the same page again");
        expect(cinejoy::startup::pageAfterCrash("https://cinejoy.pk/watch/movie/1", true, 2).empty(), "a page that keeps crashing goes home");
        expect(cinejoy::startup::pageAfterCrash("https://example.com/", false, 1).empty(), "a page outside CineJoy goes home");
        for (const char* page : {"https://cinejoy.pk", "https://cinejoy.pk/", "https://www.cinejoy.pk/?a=1", "https://cinejoy.pk/#top", ""}) {
            expect(!offersHome(page), "the home page only offers Retry");
        }
        for (const char* page : {"https://cinejoy.pk/movie/1", "https://cinejoy.pk/watch/tv/1/1/1?x=/", "https://cinejoy.pk/settings"}) {
            expect(offersHome(page), "a page that keeps failing has a way home");
        }
        expect(retryOnNetworkReturn(true, true, false), "the page reloads when the network is back");
        expect(!retryOnNetworkReturn(false, true, false), "a working page is never reloaded");
        expect(!retryOnNetworkReturn(true, false, false), "a crashed page is not reloaded by the network");
        expect(!retryOnNetworkReturn(true, true, true), "a minimized window waits");
    }

    {
        auto matchesAny = [](const std::string& url) {
            for (const std::string& pattern : resourceFilterPatterns()) {
                if (url.find(pattern.substr(1, pattern.size() - 2)) != std::string::npos) {
                    return true;
                }
            }
            return false;
        };
        for (std::string_view host : kBlockedHosts) {
            std::string direct = "https://" + std::string(host) + "/x";
            std::string sub = "https://cdn." + std::string(host) + "./x";
            expect(isBlockedUrl(direct) && matchesAny(direct), "blocked host reaches the blocker");
            expect(isBlockedUrl(sub) && matchesAny(sub), "blocked subdomain reaches the blocker");
        }
        for (std::string_view frag : kBlockedPathFragments) {
            std::string url = "https://cdn.example.com/x/" + std::string(frag) + "?a=1";
            expect(isBlockedUrl(url) && matchesAny(url), "blocked path reaches the blocker");
        }
        expect(!matchesAny("https://cinejoy.pk/_next/static/chunks/main.js"), "page files skip the blocker");
        expect(!matchesAny("https://image.tmdb.org/t/p/w500/poster.jpg"), "posters skip the blocker");
        expect(!matchesAny("https://server2.wing.st/hls/seg1.ts"), "video pieces skip the blocker");
    }

    {
        const uint64_t now = 1800000000000ULL;
        expect(updateCheckDelayAfterRestoreMs(now - kUpdateCheckIntervalMs * 5ULL, now) == kUpdateInitialCheckDelayMs, "overdue check runs soon after restore");
        expect(updateCheckDelayAfterRestoreMs(now - 60000ULL, now) == kUpdateCheckIntervalMs - 60000u, "recent check keeps its schedule");
        expect(updateCheckDelayAfterRestoreMs(now - (kUpdateCheckIntervalMs - 1000ULL), now) == kUpdateInitialCheckDelayMs, "nearly due check waits the short delay");
        expect(updateCheckDelayAfterRestoreMs(0, now) == kUpdateInitialCheckDelayMs, "never checked runs soon");
        expect(updateCheckDelayAfterRestoreMs(now + 60000ULL, now) == kUpdateInitialCheckDelayMs, "clock moved back runs soon");
    }

    std::cout << "ALL WINDOWS C++20 TESTS PASSED\n";
    return 0;
}
