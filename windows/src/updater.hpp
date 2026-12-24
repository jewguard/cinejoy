#pragma once

#include "updater_core.hpp"
#include <windows.h>
#include <winhttp.h>
#include <bcrypt.h>
#include <shlobj.h>
#include <winver.h>
#include <array>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <functional>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

namespace cinejoy::win_updater {

struct StagedUpdate {
    std::string version;
    bool canApplyInPlace = false;
    std::wstring releaseUrl;
    std::wstring stagedExePath;
    std::string bannerJson;
    std::string expectedSha256;
    updater::UpdateSource source = updater::UpdateSource::Github;
};

struct ScopedWinHttpHandle {
    HINTERNET handle = nullptr;
    ScopedWinHttpHandle() = default;
    explicit ScopedWinHttpHandle(HINTERNET h) : handle(h) {}
    ~ScopedWinHttpHandle() {
        reset();
    }
    ScopedWinHttpHandle(const ScopedWinHttpHandle&) = delete;
    ScopedWinHttpHandle& operator=(const ScopedWinHttpHandle&) = delete;
    void reset(HINTERNET h = nullptr) {
        if (handle != nullptr) {
            WinHttpCloseHandle(handle);
        }
        handle = h;
    }
    HINTERNET get() const { return handle; }
    void release() { handle = nullptr; }
    explicit operator bool() const { return handle != nullptr; }
};

struct UpdateCancelContext {
    std::mutex sessionMutex;
    std::atomic<bool> shuttingDown{false};
    HINTERNET activeSession = nullptr;
    HINTERNET activeRequest = nullptr;
    std::string sessionEtag;

    std::string getSessionEtag() {
        std::lock_guard<std::mutex> lock(sessionMutex);
        return sessionEtag;
    }

    void setSessionEtag(const std::string& etag) {
        std::lock_guard<std::mutex> lock(sessionMutex);
        if (!etag.empty()) {
            sessionEtag = etag;
        }
    }

    void clearSessionEtag() {
        std::lock_guard<std::mutex> lock(sessionMutex);
        sessionEtag.clear();
    }

    HINTERNET ensureSession(const std::wstring& userAgent) {
        std::lock_guard<std::mutex> lock(sessionMutex);
        if (shuttingDown.load()) {
            return nullptr;
        }
        if (activeSession == nullptr) {
            HINTERNET hSess = WinHttpOpen(
                userAgent.c_str(),
                WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                WINHTTP_NO_PROXY_NAME,
                WINHTTP_NO_PROXY_BYPASS,
                0
            );
            if (hSess == nullptr) {
                return nullptr;
            }
            DWORD redirectPolicy = WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
            WinHttpSetOption(hSess, WINHTTP_OPTION_REDIRECT_POLICY, &redirectPolicy, sizeof(redirectPolicy));
#if defined(WINHTTP_OPTION_ENABLE_HTTP_PROTOCOL) && defined(WINHTTP_PROTOCOL_FLAG_HTTP2)
            DWORD http2Flags = WINHTTP_PROTOCOL_FLAG_HTTP2;
            WinHttpSetOption(hSess, WINHTTP_OPTION_ENABLE_HTTP_PROTOCOL, &http2Flags, sizeof(http2Flags));
#endif
            WinHttpSetTimeouts(hSess, 5000, 10000, 10000, 15000);
            activeSession = hSess;
        }
        return activeSession;
    }

    bool registerRequest(HINTERNET hRequest) {
        std::lock_guard<std::mutex> lock(sessionMutex);
        if (shuttingDown.load()) {
            return false;
        }
        activeRequest = hRequest;
        return true;
    }

    bool unregisterRequest(HINTERNET hRequest) {
        std::lock_guard<std::mutex> lock(sessionMutex);
        if (activeRequest == hRequest) {
            activeRequest = nullptr;
            return true;
        }
        return false;
    }

    void cancelAndShutdown() {
        std::lock_guard<std::mutex> lock(sessionMutex);
        shuttingDown.store(true);
        if (activeRequest != nullptr) {
            WinHttpCloseHandle(activeRequest);
            activeRequest = nullptr;
        }
    }

    void closeSessionAfterJoin() {
        std::lock_guard<std::mutex> lock(sessionMutex);
        if (activeSession != nullptr) {
            WinHttpCloseHandle(activeSession);
            activeSession = nullptr;
        }
    }
};

inline std::wstring utf8ToWide(std::string_view input) {
    if (input.empty()) return {};
    int needed = MultiByteToWideChar(CP_UTF8, 0, input.data(), static_cast<int>(input.size()), nullptr, 0);
    if (needed <= 0) return {};
    std::wstring out(static_cast<size_t>(needed), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, input.data(), static_cast<int>(input.size()), out.data(), needed);
    return out;
}

inline std::string wideToUtf8(std::wstring_view input) {
    if (input.empty()) return {};
    int needed = WideCharToMultiByte(CP_UTF8, 0, input.data(), static_cast<int>(input.size()), nullptr, 0, nullptr, nullptr);
    if (needed <= 0) return {};
    std::string out(static_cast<size_t>(needed), '\0');
    WideCharToMultiByte(CP_UTF8, 0, input.data(), static_cast<int>(input.size()), out.data(), needed, nullptr, nullptr);
    return out;
}

inline std::wstring getLocalAppDataCineJoyDir() {
    PWSTR rawPath = nullptr;
    std::wstring base;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr, &rawPath)) && rawPath != nullptr) {
        base = rawPath;
        CoTaskMemFree(rawPath);
    }
    if (base.empty()) {
        return {};
    }
    std::filesystem::path dir = std::filesystem::path(base) / L"CineJoy";
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    return dir.wstring();
}

inline constexpr bool isBenignCloudReparseTag(uint32_t tag) {
    return (tag & ~0x0000F000u) == 0x9000001Au;
}

inline bool isReparsePoint(const std::filesystem::path& p) {
    DWORD attrs = GetFileAttributesW(p.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_REPARSE_POINT) == 0) {
        return false;
    }
    std::wstring query = p.wstring();
    while (query.size() > 3 && (query.back() == L'\\' || query.back() == L'/')) {
        query.pop_back();
    }
    WIN32_FIND_DATAW fd{};
    HANDLE hFind = FindFirstFileW(query.c_str(), &fd);
    if (hFind == INVALID_HANDLE_VALUE) {
        return true;
    }
    FindClose(hFind);
    return !isBenignCloudReparseTag(static_cast<uint32_t>(fd.dwReserved0));
}

inline std::filesystem::path getUpdatesRootDir() {
    std::filesystem::path baseDir(getLocalAppDataCineJoyDir());
    if (baseDir.empty() || isReparsePoint(baseDir)) {
        return {};
    }
    std::filesystem::path dir = baseDir / L"Updates";
    if (isReparsePoint(dir)) {
        return {};
    }
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    if (ec || isReparsePoint(dir)) {
        return {};
    }
    return dir;
}

inline bool isRegularFileNoReparse(const std::filesystem::path& p) {
    DWORD attrs = GetFileAttributesW(p.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES || (attrs & FILE_ATTRIBUTE_DIRECTORY) != 0) {
        return false;
    }
    if ((attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0) {
        return !isReparsePoint(p);
    }
    return true;
}

inline bool isDirectoryWritable(const std::filesystem::path& dir) {
    if (dir.empty() || isReparsePoint(dir)) {
        return false;
    }
    std::filesystem::path probe = dir / (L".cinejoy-write-test-" + std::to_wstring(GetCurrentProcessId()) + L".tmp");
    if (isReparsePoint(probe)) {
        return false;
    }
    DeleteFileW(probe.c_str());
    if (isReparsePoint(probe)) {
        return false;
    }
    HANDLE h = CreateFileW(
        probe.c_str(),
        GENERIC_WRITE,
        0,
        nullptr,
        CREATE_NEW,
        FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE | FILE_FLAG_OPEN_REPARSE_POINT,
        nullptr
    );
    if (h == INVALID_HANDLE_VALUE) {
        return false;
    }
    CloseHandle(h);
    return true;
}

inline bool validateApplyUpdatePaths(
    const std::filesystem::path& sourcePath,
    const std::filesystem::path& targetPath,
    const std::filesystem::path& updatesRootDir,
    std::filesystem::path* outCanonicalTarget = nullptr
) {
    if (sourcePath.empty() || !sourcePath.has_parent_path() ||
        targetPath.empty() || !targetPath.has_parent_path()) {
        return false;
    }
    if (isReparsePoint(sourcePath) || isReparsePoint(sourcePath.parent_path()) ||
        isReparsePoint(targetPath) || isReparsePoint(targetPath.parent_path()) ||
        isReparsePoint(updatesRootDir)) {
        return false;
    }
    if (!isRegularFileNoReparse(sourcePath) || !isRegularFileNoReparse(targetPath)) {
        return false;
    }
    if (!updater::hasExeExtensionCaseInsensitive(wideToUtf8(sourcePath.wstring())) ||
        !updater::hasExeExtensionCaseInsensitive(wideToUtf8(targetPath.wstring()))) {
        return false;
    }
    std::error_code ec;
    auto canonicalRoot = std::filesystem::canonical(updatesRootDir, ec);
    if (ec) return false;
    auto canonicalSource = std::filesystem::canonical(sourcePath, ec);
    if (ec) return false;
    auto canonicalTarget = std::filesystem::canonical(targetPath, ec);
    if (ec || !canonicalTarget.has_parent_path() || isReparsePoint(canonicalTarget.parent_path())) {
        return false;
    }

    std::string rootUtf8 = wideToUtf8(canonicalRoot.wstring());
    std::string srcUtf8 = wideToUtf8(canonicalSource.wstring());
    std::string dstUtf8 = wideToUtf8(canonicalTarget.wstring());

    if (!updater::isCanonicalChildPath(srcUtf8, rootUtf8, true)) {
        return false;
    }
    if (updater::normalizePathForComparison(srcUtf8, true) == updater::normalizePathForComparison(dstUtf8, true)) {
        return false;
    }
    if (!isDirectoryWritable(canonicalTarget.parent_path())) {
        return false;
    }
    if (outCanonicalTarget != nullptr) {
        *outCanonicalTarget = canonicalTarget;
    }
    return true;
}

inline bool sha256Bytes(std::string_view data, std::array<BYTE, 32>& out) {
    BCRYPT_ALG_HANDLE hAlg = nullptr;
    BCRYPT_HASH_HANDLE hHash = nullptr;
    if (data.size() > 16u * 1024u * 1024u ||
        BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) != 0) {
        return false;
    }
    DWORD hashObjSize = 0;
    DWORD cbData = 0;
    if (BCryptGetProperty(hAlg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PBYTE>(&hashObjSize), sizeof(DWORD), &cbData, 0) != 0) {
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return false;
    }
    std::vector<BYTE> hashObj(hashObjSize);
    bool ok = BCryptCreateHash(hAlg, &hHash, hashObj.data(), hashObjSize, nullptr, 0, 0) == 0;
    if (ok) {
        std::vector<BYTE> copy(data.size());
        if (!data.empty()) {
            std::memcpy(copy.data(), data.data(), data.size());
        }
        ok = BCryptHashData(hHash, copy.empty() ? nullptr : copy.data(), static_cast<ULONG>(copy.size()), 0) == 0 &&
            BCryptFinishHash(hHash, out.data(), static_cast<ULONG>(out.size()), 0) == 0;
        BCryptDestroyHash(hHash);
    }
    BCryptCloseAlgorithmProvider(hAlg, 0);
    return ok;
}

inline bool verifySumsSignature(
    std::string_view sumsText,
    std::string_view signatureText,
    std::string_view publicKeyBase64 = updater::kSumsPublicKeyBase64
) {
    if (sumsText.empty()) {
        return false;
    }
    auto keyDer = updater::decodeBase64Strict(publicKeyBase64);
    auto sigDer = updater::decodeBase64Strict(signatureText);
    if (!keyDer || !sigDer) {
        return false;
    }
    auto point = updater::parseP256PublicKeyPoint(*keyDer);
    auto rawSig = updater::derEcdsaSignatureToRaw(*sigDer);
    if (!point || !rawSig) {
        return false;
    }
    std::array<BYTE, 32> digest{};
    if (!sha256Bytes(sumsText, digest)) {
        return false;
    }
    std::vector<BYTE> blob(sizeof(BCRYPT_ECCKEY_BLOB) + 64);
    BCRYPT_ECCKEY_BLOB header{};
    header.dwMagic = BCRYPT_ECDSA_PUBLIC_P256_MAGIC;
    header.cbKey = 32;
    std::memcpy(blob.data(), &header, sizeof(header));
    std::memcpy(blob.data() + sizeof(header), point->data(), 64);
    BCRYPT_ALG_HANDLE hAlg = nullptr;
    if (BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_ECDSA_P256_ALGORITHM, nullptr, 0) != 0) {
        return false;
    }
    BCRYPT_KEY_HANDLE hKey = nullptr;
    bool ok = false;
    if (BCryptImportKeyPair(hAlg, nullptr, BCRYPT_ECCPUBLIC_BLOB, &hKey, blob.data(), static_cast<ULONG>(blob.size()), 0) == 0) {
        std::array<BYTE, 64> sigBytes{};
        std::memcpy(sigBytes.data(), rawSig->data(), 64);
        ok = BCryptVerifySignature(hKey, nullptr, digest.data(), static_cast<ULONG>(digest.size()), sigBytes.data(), static_cast<ULONG>(sigBytes.size()), 0) == 0;
        BCryptDestroyKey(hKey);
    }
    BCryptCloseAlgorithmProvider(hAlg, 0);
    return ok;
}

inline bool computeFileSha256Hex(const std::wstring& filePath, std::string& hexOut) {
    BCRYPT_ALG_HANDLE hAlg = nullptr;
    BCRYPT_HASH_HANDLE hHash = nullptr;
    if (BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) != 0) {
        return false;
    }
    DWORD hashObjSize = 0;
    DWORD cbData = 0;
    DWORD hashLen = 0;
    if (BCryptGetProperty(hAlg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PBYTE>(&hashObjSize), sizeof(DWORD), &cbData, 0) != 0 ||
        BCryptGetProperty(hAlg, BCRYPT_HASH_LENGTH, reinterpret_cast<PBYTE>(&hashLen), sizeof(DWORD), &cbData, 0) != 0 ||
        hashLen != 32) {
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return false;
    }
    std::vector<BYTE> hashObj(hashObjSize);
    std::vector<BYTE> hashBytes(hashLen);
    if (BCryptCreateHash(hAlg, &hHash, hashObj.data(), hashObjSize, nullptr, 0, 0) != 0) {
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return false;
    }

    HANDLE hFile = CreateFileW(filePath.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (hFile == INVALID_HANDLE_VALUE) {
        BCryptDestroyHash(hHash);
        BCryptCloseAlgorithmProvider(hAlg, 0);
        return false;
    }

    std::vector<BYTE> buf(128 * 1024);
    DWORD bytesRead = 0;
    bool ok = true;
    while (true) {
        if (!ReadFile(hFile, buf.data(), static_cast<DWORD>(buf.size()), &bytesRead, nullptr)) {
            ok = false;
            break;
        }
        if (bytesRead == 0) {
            break;
        }
        if (BCryptHashData(hHash, buf.data(), bytesRead, 0) != 0) {
            ok = false;
            break;
        }
    }
    CloseHandle(hFile);

    if (ok && BCryptFinishHash(hHash, hashBytes.data(), hashLen, 0) == 0) {
        static constexpr char kHex[] = "0123456789abcdef";
        hexOut.clear();
        hexOut.reserve(64);
        for (BYTE b : hashBytes) {
            hexOut.push_back(kHex[(b >> 4) & 0x0F]);
            hexOut.push_back(kHex[b & 0x0F]);
        }
    } else {
        ok = false;
    }

    BCryptDestroyHash(hHash);
    BCryptCloseAlgorithmProvider(hAlg, 0);
    return ok;
}



inline std::string fileVersionOf(const std::wstring& path) {
    DWORD ignored = 0;
    DWORD size = GetFileVersionInfoSizeW(path.c_str(), &ignored);
    if (size == 0 || size > 1024u * 1024u) {
        return {};
    }
    std::vector<BYTE> block(size);
    VS_FIXEDFILEINFO* info = nullptr;
    UINT infoLen = 0;
    if (!GetFileVersionInfoW(path.c_str(), 0, size, block.data()) ||
        !VerQueryValueW(block.data(), L"\\", reinterpret_cast<LPVOID*>(&info), &infoLen) ||
        info == nullptr || infoLen < sizeof(VS_FIXEDFILEINFO)) {
        return {};
    }
    return std::to_string(HIWORD(info->dwFileVersionMS)) + "." +
        std::to_string(LOWORD(info->dwFileVersionMS)) + "." +
        std::to_string(HIWORD(info->dwFileVersionLS));
}

inline std::optional<uint64_t> parseUnsignedDecimalWide(const wchar_t* s) {
    if (!s || *s == L'\0') {
        return std::nullopt;
    }
    uint64_t val = 0;
    for (const wchar_t* p = s; *p != L'\0'; p++) {
        if (*p < L'0' || *p > L'9') {
            return std::nullopt;
        }
        uint64_t digit = static_cast<uint64_t>(*p - L'0');
        if (val > (UINT64_MAX - digit) / 10ULL) {
            return std::nullopt;
        }
        val = val * 10ULL + digit;
    }
    return val;
}

inline std::pair<std::string, std::string> readStoredReleaseEtag(const std::filesystem::path& updatesDir) {
    if (updatesDir.empty() || isReparsePoint(updatesDir)) {
        return {};
    }
    std::filesystem::path etagFile = updatesDir / L"release.etag";
    if (!isRegularFileNoReparse(etagFile)) {
        return {};
    }
    std::ifstream in(etagFile, std::ios::in | std::ios::binary);
    if (!in.is_open()) {
        return {};
    }
    std::string ver;
    std::string etag;
    std::getline(in, ver);
    std::getline(in, etag);
    return {updater::trimWhitespace(ver), updater::trimWhitespace(etag)};
}

inline void writeStoredReleaseEtag(
    const std::filesystem::path& updatesDir,
    const std::string& version,
    const std::string& etag
) {
    if (updatesDir.empty() || version.empty() || etag.empty() || isReparsePoint(updatesDir)) {
        return;
    }
    std::filesystem::path etagFile = updatesDir / L"release.etag";
    if (isReparsePoint(etagFile)) {
        return;
    }
    std::ofstream out(etagFile, std::ios::out | std::ios::trunc | std::ios::binary);
    if (out.is_open()) {
        out << version << "\n" << etag << "\n";
    }
}

inline std::string readDismissedDownloadVersion(const std::filesystem::path& updatesDir) {
    if (updatesDir.empty() || isReparsePoint(updatesDir)) {
        return {};
    }
    std::filesystem::path dismissedFile = updatesDir / L"dismissed_download.ver";
    if (!isRegularFileNoReparse(dismissedFile)) {
        return {};
    }
    std::ifstream in(dismissedFile, std::ios::in | std::ios::binary);
    if (!in.is_open()) {
        return {};
    }
    std::string ver;
    std::getline(in, ver);
    return updater::trimWhitespace(ver);
}

inline void writeDismissedDownloadVersion(
    const std::filesystem::path& updatesDir,
    const std::string& version
) {
    if (updatesDir.empty() || version.empty() || isReparsePoint(updatesDir)) {
        return;
    }
    std::filesystem::path dismissedFile = updatesDir / L"dismissed_download.ver";
    if (isReparsePoint(dismissedFile)) {
        return;
    }
    std::ofstream out(dismissedFile, std::ios::out | std::ios::trunc | std::ios::binary);
    if (out.is_open()) {
        out << version << "\n";
    }
}

inline void clearDismissedDownloadVersion(const std::filesystem::path& updatesDir) {
    if (updatesDir.empty() || isReparsePoint(updatesDir)) {
        return;
    }
    std::filesystem::path dismissedFile = updatesDir / L"dismissed_download.ver";
    if (!isReparsePoint(dismissedFile)) {
        DeleteFileW(dismissedFile.c_str());
    }
}

inline bool readAutoUpdateEnabled(const std::filesystem::path& updatesRoot) {
    if (updatesRoot.empty() || isReparsePoint(updatesRoot)) {
        return true;
    }
    std::error_code ec;
    std::filesystem::path prefPath = updatesRoot / L"auto_update.pref";
    if (isReparsePoint(prefPath) || std::filesystem::is_symlink(prefPath, ec) || !std::filesystem::is_regular_file(prefPath, ec)) {
        return true;
    }
    std::ifstream in(prefPath, std::ios::binary);
    if (!in.is_open()) {
        return true;
    }
    std::string val;
    std::getline(in, val);
    while (!val.empty() && (val.back() == '\r' || val.back() == '\n' || val.back() == ' ')) {
        val.pop_back();
    }
    return val != "0" && val != "false";
}

inline void writeAutoUpdateEnabled(const std::filesystem::path& updatesRoot, bool enabled) {
    if (updatesRoot.empty() || isReparsePoint(updatesRoot)) {
        return;
    }
    std::error_code ec;
    std::filesystem::create_directories(updatesRoot, ec);
    if (ec || isReparsePoint(updatesRoot)) {
        return;
    }
    std::filesystem::path prefPath = updatesRoot / L"auto_update.pref";
    if (isReparsePoint(prefPath) || std::filesystem::is_symlink(prefPath, ec)) {
        return;
    }
    std::ofstream out(prefPath, std::ios::binary | std::ios::trunc);
    if (out.is_open()) {
        out << (enabled ? "1" : "0");
    }
}

inline void pruneLeftoverUpdateArtifacts(const std::string& currentVersion) {
    wchar_t selfBuf[MAX_PATH] = {};
    DWORD selfLen = GetModuleFileNameW(nullptr, selfBuf, MAX_PATH);
    if (selfLen > 0 && selfLen < MAX_PATH) {
        std::wstring selfW(selfBuf, selfLen);
        std::filesystem::path oldP(selfW + L".old");
        std::filesystem::path newP(selfW + L".new");
        if (!isReparsePoint(oldP)) {
            std::error_code rmEc;
            std::filesystem::remove(oldP, rmEc);
        }
        if (!isReparsePoint(newP)) {
            std::error_code rmEc;
            std::filesystem::remove(newP, rmEc);
        }
    }

    std::filesystem::path updatesDir = getUpdatesRootDir();
    if (updatesDir.empty() || isReparsePoint(updatesDir)) {
        return;
    }
    std::error_code iterEc;
    for (const auto& entry : std::filesystem::directory_iterator(updatesDir, iterEc)) {
        if (iterEc) break;
        if (isReparsePoint(entry.path())) {
            continue;
        }
        std::wstring fname = entry.path().filename().wstring();
        std::string utf8Name = wideToUtf8(fname);
        if (utf8Name == "release.etag" || utf8Name == "dismissed_download.ver" || utf8Name == "auto_update.pref") {
            continue;
        }
        if (utf8Name.size() > 4 && utf8Name.compare(utf8Name.size() - 4, 4, ".tmp") == 0) {
            std::error_code rmEc;
            std::filesystem::remove(entry.path(), rmEc);
            continue;
        }
        if (utf8Name.rfind("cinejoy-v", 0) == 0 && updater::hasExeExtensionCaseInsensitive(utf8Name)) {
            std::string ver = utf8Name.substr(9, utf8Name.size() - 13);
            std::string tag = "v" + ver;
            if (!updater::isNewerVersion(tag, currentVersion)) {
                std::error_code rmEc;
                std::filesystem::remove(entry.path(), rmEc);
            }
        }
    }
}

inline bool winHttpFetchWithValidatedRedirects(
    const std::string& initialUrl,
    bool allowApiHost,
    size_t maxBytes,
    const std::wstring& userAgent,
    const std::wstring& acceptHeader,
    const std::wstring& ifNoneMatch,
    UpdateCancelContext* cancelCtx,
    std::string* outMemory,
    const std::wstring* outFilePath,
    std::string* outSha256Hex,
    bool* outNotModified = nullptr,
    std::string* outEtag = nullptr,
    DWORD* outStatusCode = nullptr,
    std::optional<updater::UpdateSource> requiredSource = std::nullopt
) {
    if (outNotModified != nullptr) {
        *outNotModified = false;
    }
    if (outEtag != nullptr) {
        outEtag->clear();
    }
    if (outStatusCode != nullptr) {
        *outStatusCode = 0;
    }
    if (!cancelCtx || cancelCtx->shuttingDown.load()) {
        return false;
    }
    HINTERNET hSession = cancelCtx->ensureSession(userAgent);
    if (!hSession) {
        return false;
    }

    std::string currentUrl = initialUrl;

    for (int hop = 0; hop < 6; hop++) {
        if (cancelCtx->shuttingDown.load()) {
            return false;
        }
        adblock::ParsedUrlParts parts;
        if (!adblock::parseUrlParts(currentUrl, parts) || parts.scheme != "https" ||
            parts.hasUserInfo || (parts.port != -1 && parts.port != 443)) {
            return false;
        }
        bool apiHostAllowed = false;
        if (allowApiHost && hop == 0) {
            if (parts.host == "api.github.com" && (!requiredSource.has_value() || *requiredSource == updater::UpdateSource::Github)) {
                apiHostAllowed = true;
            } else if (parts.host == "git.jewguard.dev" &&
                       adblock::toLowerAscii(parts.path).rfind("/api/v1/repos/admin/cinejoy/releases", 0) == 0 &&
                       (!requiredSource.has_value() || *requiredSource == updater::UpdateSource::Gitea)) {
                apiHostAllowed = true;
            }
        }
        bool dlAllowed = requiredSource.has_value()
            ? updater::isAllowedDownloadUrlForSource(currentUrl, *requiredSource)
            : updater::isAllowedDownloadUrl(currentUrl);
        if (!dlAllowed && !apiHostAllowed) {
            return false;
        }

        std::wstring wUrl = utf8ToWide(currentUrl);
        URL_COMPONENTS uc{};
        uc.dwStructSize = sizeof(uc);
        wchar_t userBuf[128] = {};
        wchar_t passBuf[128] = {};
        wchar_t hostBuf[256] = {};
        wchar_t pathBuf[4096] = {};
        uc.lpszUserName = userBuf;
        uc.dwUserNameLength = static_cast<DWORD>(std::size(userBuf));
        uc.lpszPassword = passBuf;
        uc.dwPasswordLength = static_cast<DWORD>(std::size(passBuf));
        uc.lpszHostName = hostBuf;
        uc.dwHostNameLength = static_cast<DWORD>(std::size(hostBuf));
        uc.lpszUrlPath = pathBuf;
        uc.dwUrlPathLength = static_cast<DWORD>(std::size(pathBuf));
        if (!WinHttpCrackUrl(wUrl.c_str(), 0, 0, &uc)) {
            return false;
        }
        std::string crackedHost = adblock::toLowerAscii(
            wideToUtf8(std::wstring_view(uc.lpszHostName, uc.dwHostNameLength))
        );
        if (uc.nScheme != INTERNET_SCHEME_HTTPS ||
            uc.nPort != INTERNET_DEFAULT_HTTPS_PORT ||
            uc.dwHostNameLength == 0 ||
            uc.dwUserNameLength != 0 ||
            uc.dwPasswordLength != 0 ||
            crackedHost != parts.host) {
            return false;
        }

        std::wstring reqPath = (uc.dwUrlPathLength > 0) ? std::wstring(uc.lpszUrlPath, uc.dwUrlPathLength) : L"/";
        ScopedWinHttpHandle hConnect(WinHttpConnect(
            hSession,
            std::wstring(uc.lpszHostName, uc.dwHostNameLength).c_str(),
            uc.nPort,
            0
        ));
        if (!hConnect) {
            return false;
        }
        ScopedWinHttpHandle hRequest(WinHttpOpenRequest(
            hConnect.get(),
            L"GET",
            reqPath.c_str(),
            nullptr,
            WINHTTP_NO_REFERER,
            WINHTTP_DEFAULT_ACCEPT_TYPES,
            WINHTTP_FLAG_SECURE
        ));
        if (!hRequest) {
            return false;
        }
        if (!cancelCtx->registerRequest(hRequest.get())) {
            return false;
        }
        struct RequestRegistration {
            UpdateCancelContext* ctx;
            ScopedWinHttpHandle* request;
            ~RequestRegistration() {
                if (!ctx->unregisterRequest(request->get())) {
                    request->release();
                }
            }
        } requestRegistration{cancelCtx, &hRequest};

        if (outSha256Hex == nullptr) {
#ifdef WINHTTP_OPTION_DECOMPRESSION
            DWORD decompFlags = WINHTTP_DECOMPRESSION_FLAG_ALL;
            WinHttpSetOption(hRequest.get(), WINHTTP_OPTION_DECOMPRESSION, &decompFlags, sizeof(decompFlags));
#endif
        }

        if (!acceptHeader.empty()) {
            std::wstring hdr = L"Accept: " + acceptHeader + L"\r\n";
            WinHttpAddRequestHeaders(hRequest.get(), hdr.c_str(), static_cast<DWORD>(hdr.size()), WINHTTP_ADDREQ_FLAG_ADD);
        }
        if (hop == 0 && !ifNoneMatch.empty()) {
            std::wstring etagHdr = L"If-None-Match: " + ifNoneMatch + L"\r\n";
            WinHttpAddRequestHeaders(hRequest.get(), etagHdr.c_str(), static_cast<DWORD>(etagHdr.size()), WINHTTP_ADDREQ_FLAG_ADD);
        }

        BOOL sent = WinHttpSendRequest(hRequest.get(), WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0) &&
            WinHttpReceiveResponse(hRequest.get(), nullptr);
        if (!sent) {
            return false;
        }

        DWORD statusCode = 0;
        DWORD statusSize = sizeof(statusCode);
        WinHttpQueryHeaders(
            hRequest.get(),
            WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
            WINHTTP_HEADER_NAME_BY_INDEX,
            &statusCode,
            &statusSize,
            WINHTTP_NO_HEADER_INDEX
        );
        if (outStatusCode != nullptr) {
            *outStatusCode = statusCode;
        }

        if (outEtag != nullptr) {
            wchar_t etagBuf[256] = {};
            DWORD etagLen = sizeof(etagBuf);
            if (WinHttpQueryHeaders(hRequest.get(), WINHTTP_QUERY_ETAG, WINHTTP_HEADER_NAME_BY_INDEX, etagBuf, &etagLen, WINHTTP_NO_HEADER_INDEX)) {
                *outEtag = updater::trimWhitespace(wideToUtf8(etagBuf));
            }
        }

        if (statusCode == 304) {
            if (outNotModified != nullptr) {
                *outNotModified = true;
            }
            return true;
        }

        if (statusCode >= 301 && statusCode <= 308) {
            DWORD locSize = 0;
            WinHttpQueryHeaders(hRequest.get(), WINHTTP_QUERY_LOCATION, WINHTTP_HEADER_NAME_BY_INDEX, nullptr, &locSize, WINHTTP_NO_HEADER_INDEX);
            if (locSize == 0 || locSize > 8192) {
                return false;
            }
            std::wstring locBuf(locSize / sizeof(wchar_t), L'\0');
            if (!WinHttpQueryHeaders(hRequest.get(), WINHTTP_QUERY_LOCATION, WINHTTP_HEADER_NAME_BY_INDEX, locBuf.data(), &locSize, WINHTTP_NO_HEADER_INDEX)) {
                return false;
            }
            while (!locBuf.empty() && locBuf.back() == L'\0') {
                locBuf.pop_back();
            }
            auto nextUrl = updater::resolveRedirectUrl(currentUrl, wideToUtf8(locBuf));
            if (!nextUrl) {
                return false;
            }
            currentUrl = std::move(*nextUrl);
            continue;
        }

        if (statusCode != 200) {
            return false;
        }

        wchar_t clBuf[64] = {};
        DWORD clLen = sizeof(clBuf);
        if (WinHttpQueryHeaders(hRequest.get(), WINHTTP_QUERY_CONTENT_LENGTH, WINHTTP_HEADER_NAME_BY_INDEX, clBuf, &clLen, WINHTTP_NO_HEADER_INDEX)) {
            auto parsedLen = parseUnsignedDecimalWide(clBuf);
            if (!parsedLen || *parsedLen > static_cast<uint64_t>(maxBytes)) {
                return false;
            }
        }

        BCRYPT_ALG_HANDLE hAlg = nullptr;
        BCRYPT_HASH_HANDLE hHash = nullptr;
        std::vector<BYTE> hashObj;
        std::vector<BYTE> hashBytes(32);
        if (outSha256Hex != nullptr) {
            DWORD objSize = 0;
            DWORD cb = 0;
            DWORD hashLen = 0;
            if (BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) != 0 ||
                BCryptGetProperty(hAlg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PBYTE>(&objSize), sizeof(DWORD), &cb, 0) != 0 ||
                BCryptGetProperty(hAlg, BCRYPT_HASH_LENGTH, reinterpret_cast<PBYTE>(&hashLen), sizeof(DWORD), &cb, 0) != 0 ||
                hashLen != 32) {
                if (hAlg != nullptr) BCryptCloseAlgorithmProvider(hAlg, 0);
                return false;
            }
            hashObj.resize(objSize);
            if (BCryptCreateHash(hAlg, &hHash, hashObj.data(), objSize, nullptr, 0, 0) != 0 || hHash == nullptr) {
                BCryptCloseAlgorithmProvider(hAlg, 0);
                return false;
            }
        }

        HANDLE hOutFile = INVALID_HANDLE_VALUE;
        if (outFilePath != nullptr) {
            std::filesystem::path outObj(*outFilePath);
            if (isReparsePoint(outObj) || (outObj.has_parent_path() && isReparsePoint(outObj.parent_path()))) {
                if (hHash != nullptr) BCryptDestroyHash(hHash);
                if (hAlg != nullptr) BCryptCloseAlgorithmProvider(hAlg, 0);
                return false;
            }
            DeleteFileW(outFilePath->c_str());
            if (isReparsePoint(outObj)) {
                if (hHash != nullptr) BCryptDestroyHash(hHash);
                if (hAlg != nullptr) BCryptCloseAlgorithmProvider(hAlg, 0);
                return false;
            }
            hOutFile = CreateFileW(
                outFilePath->c_str(),
                GENERIC_WRITE,
                0,
                nullptr,
                CREATE_NEW,
                FILE_ATTRIBUTE_NORMAL | FILE_FLAG_OPEN_REPARSE_POINT,
                nullptr
            );
            if (hOutFile == INVALID_HANDLE_VALUE) {
                if (hHash != nullptr) BCryptDestroyHash(hHash);
                if (hAlg != nullptr) BCryptCloseAlgorithmProvider(hAlg, 0);
                return false;
            }
        }

        if (outMemory != nullptr) {
            outMemory->clear();
        }
        std::vector<char> chunk(128 * 1024);
        size_t totalRead = 0;
        bool readOk = true;
        while (true) {
            if (cancelCtx->shuttingDown.load()) {
                readOk = false;
                break;
            }
            DWORD avail = 0;
            if (!WinHttpQueryDataAvailable(hRequest.get(), &avail)) {
                readOk = false;
                break;
            }
            if (avail == 0) {
                break;
            }
            DWORD toRead = avail < chunk.size() ? avail : static_cast<DWORD>(chunk.size());
            DWORD didRead = 0;
            if (!WinHttpReadData(hRequest.get(), chunk.data(), toRead, &didRead)) {
                readOk = false;
                break;
            }
            if (didRead == 0) {
                break;
            }
            totalRead += didRead;
            if (totalRead > maxBytes) {
                readOk = false;
                break;
            }
            if (hHash != nullptr && BCryptHashData(hHash, reinterpret_cast<PUCHAR>(chunk.data()), didRead, 0) != 0) {
                readOk = false;
                break;
            }
            if (outMemory != nullptr) {
                outMemory->append(chunk.data(), didRead);
            }
            if (hOutFile != INVALID_HANDLE_VALUE) {
                DWORD written = 0;
                if (!WriteFile(hOutFile, chunk.data(), didRead, &written, nullptr) || written != didRead) {
                    readOk = false;
                    break;
                }
            }
        }

        if (hOutFile != INVALID_HANDLE_VALUE) {
            CloseHandle(hOutFile);
        }
        if (readOk && totalRead > 0 && hHash != nullptr && outSha256Hex != nullptr) {
            if (BCryptFinishHash(hHash, hashBytes.data(), 32, 0) == 0) {
                static constexpr char kHex[] = "0123456789abcdef";
                outSha256Hex->clear();
                outSha256Hex->reserve(64);
                for (BYTE b : hashBytes) {
                    outSha256Hex->push_back(kHex[(b >> 4) & 0x0F]);
                    outSha256Hex->push_back(kHex[b & 0x0F]);
                }
            } else {
                readOk = false;
            }
        }
        if (hHash != nullptr) BCryptDestroyHash(hHash);
        if (hAlg != nullptr) BCryptCloseAlgorithmProvider(hAlg, 0);

        return readOk && totalRead > 0;
    }

    return false;
}

struct UpdateCheckOutcome {
    updater::UpdateCheckStatus status = updater::UpdateCheckStatus::Offline;
    std::optional<StagedUpdate> staged;
    std::string message;
    updater::UpdateSource source = updater::UpdateSource::None;
    std::string latestVersion;
    uint64_t lastCheckedAtMs = 0ULL;
};

inline std::string takeCheckOutcome(
    UpdateCheckOutcome outcome,
    const std::string& currentVersion,
    const std::string& lastLatestVersion,
    bool wantManual,
    std::optional<StagedUpdate>& staged,
    bool& applyOnClose,
    std::string& dismissedVersion,
    std::string& dismissedDownloadVersion
) {
    using updater::UpdateCheckStatus;
    const bool withdrawn = staged.has_value() && outcome.status == UpdateCheckStatus::UpToDate &&
        !outcome.latestVersion.empty() && !updater::isNewerVersion("v" + outcome.latestVersion, currentVersion);
    if (withdrawn) {
        staged.reset();
        applyOnClose = false;
    }
    if (outcome.status == UpdateCheckStatus::Available && outcome.staged.has_value()) {
        staged = std::move(*outcome.staged);
    }
    if (!wantManual && !withdrawn) {
        return {};
    }
    if (staged.has_value() && (outcome.status == UpdateCheckStatus::Available || outcome.status == UpdateCheckStatus::UpToDate)) {
        if (dismissedVersion == staged->version) {
            dismissedVersion.clear();
        }
        if (dismissedDownloadVersion == staged->version) {
            dismissedDownloadVersion.clear();
        }
        return updater::buildUpdateCheckResultJson(
            UpdateCheckStatus::Available,
            "Update available.",
            staged->bannerJson,
            0u,
            outcome.source,
            currentVersion,
            staged->version,
            outcome.lastCheckedAtMs
        );
    }
    const bool unreadable = outcome.status == UpdateCheckStatus::Available;
    return updater::buildUpdateCheckResultJson(
        unreadable ? UpdateCheckStatus::Error : outcome.status,
        unreadable ? "Unable to read update information." : outcome.message,
        {},
        0u,
        outcome.source,
        currentVersion,
        lastLatestVersion,
        outcome.lastCheckedAtMs
    );
}

inline uint64_t currentEpochMs() {
    FILETIME ft{};
    GetSystemTimeAsFileTime(&ft);
    uint64_t ticks = (static_cast<uint64_t>(ft.dwHighDateTime) << 32) | ft.dwLowDateTime;
    constexpr uint64_t kUnixEpochTicks = 116444736000000000ULL;
    return ticks > kUnixEpochTicks ? (ticks - kUnixEpochTicks) / 10000ULL : 0ULL;
}

inline bool isRunningFolderWritable() {
    wchar_t selfBuf[MAX_PATH] = {};
    DWORD selfLen = GetModuleFileNameW(nullptr, selfBuf, MAX_PATH);
    if (selfLen == 0 || selfLen >= MAX_PATH) {
        return false;
    }
    std::filesystem::path selfPath(selfBuf);
    return isRegularFileNoReparse(selfPath) && isDirectoryWritable(selfPath.parent_path());
}

struct UpdateCheckEnvironment {
    std::function<bool(
        const std::string&,
        bool,
        size_t,
        const std::wstring&,
        const std::wstring&,
        const std::wstring&,
        UpdateCancelContext*,
        std::string*,
        const std::wstring*,
        std::string*,
        bool*,
        std::string*,
        DWORD*,
        std::optional<updater::UpdateSource>
    )> fetch = winHttpFetchWithValidatedRedirects;
    std::function<std::filesystem::path()> updatesRoot = getUpdatesRootDir;
    std::function<bool()> folderWritable = isRunningFolderWritable;
    std::function<std::string(const std::wstring&)> fileVersion = fileVersionOf;
    std::string publicKey = std::string(updater::kSumsPublicKeyBase64);
    DWORD retryDelayMs = 250;
};

inline std::optional<UpdateCheckOutcome> tryCheckAndStageFromSource(
    updater::UpdateSource source,
    const std::string& currentVersion,
    const std::string& alreadyStagedVersion,
    UpdateCancelContext* cancelCtx,
    bool manual,
    const std::function<void(const std::string&)>& onDownloading,
    bool* verificationFailed = nullptr,
    const UpdateCheckEnvironment& env = {}
) {
    const bool isGithub = (source == updater::UpdateSource::Github);
    const std::wstring ua = utf8ToWide("CineJoy-Windows/" + currentVersion);
    std::filesystem::path updatesDir = env.updatesRoot();
    std::string activeEtag;
    if (isGithub) {
        activeEtag = cancelCtx ? cancelCtx->getSessionEtag() : "";
        if (!manual && activeEtag.empty() && !updatesDir.empty()) {
            auto storedEtag = readStoredReleaseEtag(updatesDir);
            if (storedEtag.first == currentVersion && !storedEtag.second.empty()) {
                activeEtag = storedEtag.second;
            }
        }
    }
    std::wstring ifNoneMatchW = (isGithub && !manual && !activeEtag.empty()) ? utf8ToWide(activeEtag) : L"";
    const std::string apiUrl = isGithub ? updater::kGithubLatestReleaseApiUrl : updater::kGiteaLatestReleaseApiUrl;
    const std::wstring acceptHdr = isGithub ? L"application/vnd.github+json" : L"application/json";

    auto fetchMetaOnce = [&](std::string& outBody, bool& outNotMod, std::string& outEtag, DWORD& outCode) -> bool {
        outBody.clear();
        outNotMod = false;
        outEtag.clear();
        outCode = 0;
        return env.fetch(
            apiUrl,
            true,
            1024 * 1024,
            ua,
            acceptHdr,
            ifNoneMatchW,
            cancelCtx,
            &outBody,
            nullptr,
            nullptr,
            &outNotMod,
            &outEtag,
            &outCode,
            source
        );
    };

    std::string releaseBody;
    bool notModified = false;
    std::string responseEtag;
    DWORD statusCode = 0;
    bool fetchedOk = fetchMetaOnce(releaseBody, notModified, responseEtag, statusCode);
    const bool refused = statusCode >= 400u && statusCode < 500u;
    if (isGithub && !fetchedOk && !refused) {
        if (!cancelCtx || !cancelCtx->shuttingDown.load()) {
            Sleep(env.retryDelayMs);
            fetchedOk = fetchMetaOnce(releaseBody, notModified, responseEtag, statusCode);
        }
    }
    if (!fetchedOk) {
        return std::nullopt;
    }
    if (isGithub && notModified) {
        uint64_t nowMs = currentEpochMs();
        return UpdateCheckOutcome{
            updater::UpdateCheckStatus::UpToDate,
            std::nullopt,
            "You're up to date.",
            updater::UpdateSource::Github,
            alreadyStagedVersion,
            nowMs
        };
    }

    auto meta = updater::parseReleaseMetadata(releaseBody, "cinejoy-windows.exe", "SHA256SUMS.txt", source);
    if (!meta || meta->isDraft || meta->isPrerelease || !meta->tagName || meta->tagName->empty()) {
        return std::nullopt;
    }
    const std::string tagName = *meta->tagName;
    if (!updater::parseSemVer(tagName, true).has_value()) {
        return std::nullopt;
    }
    const std::string cleanVersion = tagName.substr(1);
    const bool stagedIsNewer = !isGithub && !alreadyStagedVersion.empty() &&
        updater::isNewerVersion("v" + alreadyStagedVersion, currentVersion) &&
        updater::isNewerVersion("v" + alreadyStagedVersion, cleanVersion);
    if (stagedIsNewer) {
        return UpdateCheckOutcome{
            updater::UpdateCheckStatus::Available,
            std::nullopt,
            "Update available.",
            source,
            alreadyStagedVersion,
            currentEpochMs()
        };
    }
    if (!updater::isNewerVersion(tagName, currentVersion)) {
        uint64_t nowMs = currentEpochMs();
        if (isGithub && !responseEtag.empty()) {
            writeStoredReleaseEtag(updatesDir, currentVersion, responseEtag);
            if (cancelCtx) {
                cancelCtx->setSessionEtag(responseEtag);
            }
        }
        return UpdateCheckOutcome{
            updater::UpdateCheckStatus::UpToDate,
            std::nullopt,
            "You're up to date.",
            source,
            cleanVersion,
            nowMs
        };
    }
    if (!manual && cleanVersion == alreadyStagedVersion) {
        if (isGithub && !responseEtag.empty() && cancelCtx) {
            cancelCtx->setSessionEtag(responseEtag);
        }
        return UpdateCheckOutcome{
            updater::UpdateCheckStatus::UpToDate,
            std::nullopt,
            "You're up to date.",
            source,
            cleanVersion,
            currentEpochMs()
        };
    }

    const std::string releaseUrlUtf8 = isGithub
        ? ("https://github.com/jewguard/cinejoy/releases/tag/" + tagName)
        : ("https://git.jewguard.dev/admin/cinejoy/releases/tag/" + tagName);
    const std::wstring fallbackReleaseUrl = isGithub
        ? std::wstring(L"https://github.com/jewguard/cinejoy/releases/latest")
        : std::wstring(L"https://git.jewguard.dev/admin/cinejoy/releases/latest");
    const std::wstring releaseUrl = updater::isAllowedReleasePageUrl(releaseUrlUtf8)
        ? utf8ToWide(releaseUrlUtf8)
        : fallbackReleaseUrl;
    auto changelog = updater::parseShortChangelog(meta->body);

    const auto& assets = meta->assets;
    if (assets.binaryUrl.empty() || assets.checksumsUrl.empty()) {
        return std::nullopt;
    }

    std::string sumsBody;
    if (!env.fetch(
            assets.checksumsUrl,
            false,
            1024 * 1024,
            ua,
            L"text/plain",
            L"",
            cancelCtx,
            &sumsBody,
            nullptr,
            nullptr,
            nullptr,
            nullptr,
            nullptr,
            source)) {
        return std::nullopt;
    }

    if (assets.signatureUrl.empty()) {
        if (verificationFailed) {
            *verificationFailed = true;
        }
        return std::nullopt;
    }
    std::string sigBody;
    if (!env.fetch(
            assets.signatureUrl,
            false,
            64 * 1024,
            ua,
            L"text/plain",
            L"",
            cancelCtx,
            &sigBody,
            nullptr,
            nullptr,
            nullptr,
            nullptr,
            nullptr,
            source)) {
        return std::nullopt;
    }
    if (!verifySumsSignature(sumsBody, sigBody, env.publicKey)) {
        if (verificationFailed) {
            *verificationFailed = true;
        }
        return std::nullopt;
    }

    auto sumsMap = updater::parseSha256Sums(sumsBody);
    auto it = sumsMap.find("cinejoy-windows.exe");
    if (it == sumsMap.end()) {
        return std::nullopt;
    }
    const std::string expectedSha = it->second;

    const bool writable = !updatesDir.empty() && !isReparsePoint(updatesDir) && env.folderWritable();
    if (!writable) {
        uint64_t nowMs = currentEpochMs();
        if (isGithub && !responseEtag.empty() && cancelCtx) {
            cancelCtx->setSessionEtag(responseEtag);
        }
        return UpdateCheckOutcome{
            updater::UpdateCheckStatus::Available,
            StagedUpdate{
                cleanVersion,
                false,
                releaseUrl,
                L"",
                updater::buildBannerJson(cleanVersion, changelog, false, source),
                "",
                source
            },
            "Update available.",
            source,
            cleanVersion,
            nowMs
        };
    }

    std::wstring destFileName = utf8ToWide("cinejoy-v" + cleanVersion + ".exe");
    std::filesystem::path destPath = updatesDir / destFileName;
    std::filesystem::path tempPath = updatesDir / utf8ToWide("cinejoy-v" + cleanVersion + ".tmp");
    if (isReparsePoint(updatesDir) || isReparsePoint(destPath) || isReparsePoint(tempPath)) {
        return UpdateCheckOutcome{
            updater::UpdateCheckStatus::Error,
            std::nullopt,
            "Unable to prepare update directory.",
            source,
            cleanVersion,
            currentEpochMs()
        };
    }

    std::string existingSha;
    bool alreadyVerified = isRegularFileNoReparse(destPath) &&
        computeFileSha256Hex(destPath.wstring(), existingSha) &&
        updater::constantTimeEquals(existingSha, expectedSha);

    if (!alreadyVerified) {
        if (onDownloading) {
            onDownloading(cleanVersion);
        }
        {
            std::error_code rmEc;
            std::filesystem::remove(tempPath, rmEc);
        }
        std::string computedSha;
        std::wstring tempW = tempPath.wstring();
        if (!env.fetch(
                assets.binaryUrl,
                false,
                200ULL * 1024ULL * 1024ULL,
                ua,
                L"application/octet-stream",
                L"",
                cancelCtx,
                nullptr,
                &tempW,
                &computedSha,
                nullptr,
                nullptr,
                nullptr,
                source)) {
            if (!isReparsePoint(tempPath)) {
                std::error_code rmEc;
                std::filesystem::remove(tempPath, rmEc);
            }
            return std::nullopt;
        }
        if (!updater::constantTimeEquals(computedSha, expectedSha)) {
            if (!isReparsePoint(tempPath)) {
                std::error_code rmEc;
                std::filesystem::remove(tempPath, rmEc);
            }
            if (cancelCtx) cancelCtx->clearSessionEtag();
            return UpdateCheckOutcome{
                updater::UpdateCheckStatus::Error,
                std::nullopt,
                "Update checksum verification failed.",
                source,
                cleanVersion,
                currentEpochMs()
            };
        }
        if (isReparsePoint(tempPath) || isReparsePoint(destPath) || isReparsePoint(updatesDir)) {
            return UpdateCheckOutcome{
                updater::UpdateCheckStatus::Error,
                std::nullopt,
                "Unable to prepare update file.",
                source,
                cleanVersion,
                currentEpochMs()
            };
        }
        {
            std::error_code rmEc;
            std::filesystem::remove(destPath, rmEc);
        }
        std::error_code renEc;
        std::filesystem::rename(tempPath, destPath, renEc);
        if (renEc || !isRegularFileNoReparse(destPath)) {
            if (!isReparsePoint(tempPath)) {
                std::error_code rmEc;
                std::filesystem::remove(tempPath, rmEc);
            }
            return UpdateCheckOutcome{
                updater::UpdateCheckStatus::Error,
                std::nullopt,
                "Unable to stage update binary.",
                source,
                cleanVersion,
                currentEpochMs()
            };
        }
    }

    if (env.fileVersion(destPath.wstring()) != cleanVersion) {
        std::error_code rmEc;
        std::filesystem::remove(destPath, rmEc);
        if (cancelCtx) cancelCtx->clearSessionEtag();
        return UpdateCheckOutcome{
            updater::UpdateCheckStatus::Error,
            std::nullopt,
            "Update version check failed.",
            source,
            cleanVersion,
            currentEpochMs()
        };
    }

    std::error_code iterEc;
    for (const auto& entry : std::filesystem::directory_iterator(updatesDir, iterEc)) {
        if (iterEc) break;
        if (isReparsePoint(entry.path())) {
            continue;
        }
        std::wstring name = entry.path().filename().wstring();
        if (name != destFileName && name != L"release.etag" && name != L"dismissed_download.ver" && name != L"auto_update.pref") {
            std::error_code rmEc;
            std::filesystem::remove_all(entry.path(), rmEc);
        }
    }

    if (isGithub && !responseEtag.empty() && cancelCtx) {
        cancelCtx->setSessionEtag(responseEtag);
    }

    return UpdateCheckOutcome{
        updater::UpdateCheckStatus::Available,
        StagedUpdate{
            cleanVersion,
            true,
            releaseUrl,
            destPath.wstring(),
            updater::buildBannerJson(cleanVersion, changelog, true, source),
            expectedSha,
            source
        },
        "Update available.",
        source,
        cleanVersion,
        currentEpochMs()
    };
}

inline UpdateCheckOutcome checkAndStageLatestDetailed(
    const std::string& currentVersion,
    const std::string& alreadyStagedVersion,
    UpdateCancelContext* cancelCtx,
    bool manual = false,
    const std::function<void(const std::string&)>& onDownloading = {},
    const UpdateCheckEnvironment& env = {}
) {
    bool primaryFailed = false;
    bool mirrorFailed = false;
    if (auto primary = tryCheckAndStageFromSource(
            updater::UpdateSource::Github,
            currentVersion,
            alreadyStagedVersion,
            cancelCtx,
            manual,
            onDownloading,
            &primaryFailed,
            env)) {
        return *primary;
    }
    if (auto mirror = tryCheckAndStageFromSource(
            updater::UpdateSource::Gitea,
            currentVersion,
            alreadyStagedVersion,
            cancelCtx,
            manual,
            onDownloading,
            &mirrorFailed,
            env)) {
        if (!primaryFailed || mirror->status != updater::UpdateCheckStatus::UpToDate) {
            return *mirror;
        }
    }
    if (primaryFailed || mirrorFailed) {
        return UpdateCheckOutcome{
            updater::UpdateCheckStatus::Error,
            std::nullopt,
            "Update verification failed.",
            mirrorFailed ? updater::UpdateSource::Gitea : updater::UpdateSource::Github,
            alreadyStagedVersion,
            currentEpochMs()
        };
    }
    return UpdateCheckOutcome{
        updater::UpdateCheckStatus::Offline,
        std::nullopt,
        "Unable to reach update servers right now.",
        updater::UpdateSource::Offline,
        alreadyStagedVersion,
        currentEpochMs()
    };
}

inline bool launchStagedUpdater(
    const std::wstring& stagedExePath,
    const std::string& expectedSha256,
    bool relaunch
) {
    if (expectedSha256.size() != 64) {
        return false;
    }
    wchar_t currentExe[MAX_PATH] = {};
    DWORD len = GetModuleFileNameW(nullptr, currentExe, MAX_PATH);
    if (len == 0 || len >= MAX_PATH) {
        return false;
    }
    if (!validateApplyUpdatePaths(std::filesystem::path(stagedExePath), std::filesystem::path(currentExe), getUpdatesRootDir())) {
        return false;
    }
    std::string liveSha;
    if (!computeFileSha256Hex(stagedExePath, liveSha) || !updater::constantTimeEquals(liveSha, expectedSha256)) {
        return false;
    }
    DWORD pid = GetCurrentProcessId();
    FILETIME ftCreate{}, ftExit{}, ftKernel{}, ftUser{};
    uint64_t createTicks = 0ULL;
    if (GetProcessTimes(GetCurrentProcess(), &ftCreate, &ftExit, &ftKernel, &ftUser)) {
        createTicks = (static_cast<uint64_t>(ftCreate.dwHighDateTime) << 32) | ftCreate.dwLowDateTime;
    }
    std::wstring cmdLine = L"\"";
    cmdLine += stagedExePath;
    cmdLine += L"\" --apply-update --wait-pid ";
    cmdLine += std::to_wstring(pid);
    if (createTicks > 0ULL) {
        cmdLine += L" --wait-ctime ";
        cmdLine += std::to_wstring(createTicks);
    }
    cmdLine += L" --target \"";
    cmdLine += currentExe;
    cmdLine += L"\"";
    if (relaunch) {
        cmdLine += L" --relaunch";
    }

    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    std::vector<wchar_t> mutableCmd(cmdLine.begin(), cmdLine.end());
    mutableCmd.push_back(L'\0');

    BOOL started = CreateProcessW(
        stagedExePath.c_str(),
        mutableCmd.data(),
        nullptr,
        nullptr,
        FALSE,
        0,
        nullptr,
        nullptr,
        &si,
        &pi
    );
    if (!started) {
        return false;
    }
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return true;
}

inline void launchTargetExe(const std::wstring& targetPath) {
    for (int attempt = 0; attempt < 4; attempt++) {
        STARTUPINFOW si{};
        si.cb = sizeof(si);
        PROCESS_INFORMATION pi{};
        std::wstring cmd = L"\"" + targetPath + L"\"";
        std::vector<wchar_t> mutableCmd(cmd.begin(), cmd.end());
        mutableCmd.push_back(L'\0');
        if (CreateProcessW(targetPath.c_str(), mutableCmd.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi)) {
            CloseHandle(pi.hThread);
            CloseHandle(pi.hProcess);
            return;
        }
        DWORD err = GetLastError();
        if (err != ERROR_SHARING_VIOLATION && err != ERROR_ACCESS_DENIED && err != ERROR_LOCK_VIOLATION) {
            return;
        }
        Sleep(75);
    }
}

inline bool waitForParentToExit(DWORD pid, std::optional<uint64_t> createdAt, const std::filesystem::path& target) {
    HANDLE hParent = pid != 0 ? OpenProcess(SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid) : nullptr;
    if (hParent == nullptr) {
        return true;
    }
    bool parentMatches = true;
    if (createdAt.has_value()) {
        FILETIME ftCreate{}, ftExit{}, ftKernel{}, ftUser{};
        if (GetProcessTimes(hParent, &ftCreate, &ftExit, &ftKernel, &ftUser)) {
            uint64_t liveTicks = (static_cast<uint64_t>(ftCreate.dwHighDateTime) << 32) | ftCreate.dwLowDateTime;
            if (liveTicks != *createdAt) {
                parentMatches = false;
            }
        }
    }
    if (parentMatches) {
        wchar_t imgBuf[MAX_PATH] = {};
        DWORD imgLen = MAX_PATH;
        if (QueryFullProcessImageNameW(hParent, 0, imgBuf, &imgLen) && imgLen > 0) {
            std::error_code pEc;
            std::error_code tEc;
            auto canParent = std::filesystem::canonical(std::filesystem::path(imgBuf), pEc);
            auto canTarget = std::filesystem::canonical(target, tEc);
            if (!pEc && !tEc && updater::normalizePathForComparison(wideToUtf8(canParent.wstring()), true) !=
                                    updater::normalizePathForComparison(wideToUtf8(canTarget.wstring()), true)) {
                parentMatches = false;
            }
        }
    }
    const bool gone = !parentMatches || WaitForSingleObject(hParent, 15000) != WAIT_TIMEOUT;
    CloseHandle(hParent);
    return gone;
}

inline int installOverTarget(const std::filesystem::path& source, const std::filesystem::path& target) {
    const std::wstring sourceW = source.wstring();
    const std::wstring canonicalTargetW = target.wstring();
    std::error_code ec;
    uintmax_t selfSize = std::filesystem::file_size(source, ec);
    std::string selfSha;
    if (ec || selfSize == 0 || !computeFileSha256Hex(sourceW, selfSha)) {
        return 1;
    }

    std::wstring targetNew = canonicalTargetW + L".new";
    std::wstring targetOld = canonicalTargetW + L".old";
    std::filesystem::path newPathObj(targetNew);
    std::filesystem::path oldPathObj(targetOld);
    if (isReparsePoint(newPathObj) || isReparsePoint(oldPathObj)) {
        return 2;
    }
    DeleteFileW(targetNew.c_str());
    if (isReparsePoint(newPathObj)) {
        return 2;
    }
    if (!CopyFileW(sourceW.c_str(), targetNew.c_str(), FALSE)) {
        DeleteFileW(targetNew.c_str());
        return 2;
    }
    std::string copiedSha;
    ec.clear();
    uintmax_t copiedSize = std::filesystem::file_size(newPathObj, ec);
    if (ec || !isRegularFileNoReparse(newPathObj) || copiedSize != selfSize ||
        !computeFileSha256Hex(targetNew, copiedSha) || !updater::constantTimeEquals(copiedSha, selfSha)) {
        DeleteFileW(targetNew.c_str());
        return 2;
    }

    bool replaced = false;
    for (int attempt = 0; attempt < 65; attempt++) {
        DWORD retryDelay = attempt < 15 ? 25 : (attempt < 35 ? 75 : 225);
        if (isReparsePoint(oldPathObj) || isReparsePoint(newPathObj) || isReparsePoint(target)) {
            DeleteFileW(targetNew.c_str());
            return 2;
        }
        bool targetExists = GetFileAttributesW(canonicalTargetW.c_str()) != INVALID_FILE_ATTRIBUTES;
        bool oldExists = GetFileAttributesW(targetOld.c_str()) != INVALID_FILE_ATTRIBUTES;
        if (!targetExists && oldExists) {
            if (MoveFileExW(targetOld.c_str(), canonicalTargetW.c_str(), MOVEFILE_REPLACE_EXISTING)) {
                targetExists = true;
                oldExists = false;
            }
        }
        if (targetExists && oldExists) {
            DeleteFileW(targetOld.c_str());
        }
        if (isReparsePoint(oldPathObj)) {
            DeleteFileW(targetNew.c_str());
            return 2;
        }
        if (targetExists && ReplaceFileW(
                canonicalTargetW.c_str(),
                targetNew.c_str(),
                targetOld.c_str(),
                REPLACEFILE_IGNORE_MERGE_ERRORS,
                nullptr,
                nullptr)) {
            DeleteFileW(targetOld.c_str());
            replaced = true;
            break;
        }
        bool movedOld = false;
        if (GetFileAttributesW(canonicalTargetW.c_str()) != INVALID_FILE_ATTRIBUTES) {
            if (!MoveFileExW(canonicalTargetW.c_str(), targetOld.c_str(), MOVEFILE_REPLACE_EXISTING)) {
                Sleep(retryDelay);
                continue;
            }
            movedOld = true;
        }
        if (MoveFileExW(targetNew.c_str(), canonicalTargetW.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
            DeleteFileW(targetOld.c_str());
            replaced = true;
            break;
        }
        if (movedOld) {
            MoveFileExW(targetOld.c_str(), canonicalTargetW.c_str(), MOVEFILE_REPLACE_EXISTING);
        }
        Sleep(retryDelay);
    }

    if (!replaced) {
        if (GetFileAttributesW(canonicalTargetW.c_str()) == INVALID_FILE_ATTRIBUTES &&
            GetFileAttributesW(targetOld.c_str()) != INVALID_FILE_ATTRIBUTES &&
            !isReparsePoint(oldPathObj)) {
            MoveFileExW(targetOld.c_str(), canonicalTargetW.c_str(), MOVEFILE_REPLACE_EXISTING);
        }
        DeleteFileW(targetNew.c_str());
    }
    return replaced ? 0 : 2;
}

inline bool isRunnableTarget(const std::filesystem::path& target) {
    return target.is_absolute() && updater::hasExeExtensionCaseInsensitive(wideToUtf8(target.wstring())) && isRegularFileNoReparse(target);
}

inline int runApplyHelper(int argc, wchar_t** argv) {
    DWORD waitPid = 0;
    std::optional<uint64_t> waitCtime;
    std::wstring targetPath;
    bool relaunch = false;
    for (int i = 1; i < argc; i++) {
        std::wstring arg = argv[i];
        if (arg == L"--wait-pid" && i + 1 < argc) {
            auto parsedPid = parseUnsignedDecimalWide(argv[++i]);
            if (!parsedPid || *parsedPid == 0ULL || *parsedPid > 0xFFFFFFFFULL) {
                return 1;
            }
            waitPid = static_cast<DWORD>(*parsedPid);
        } else if (arg == L"--wait-ctime" && i + 1 < argc) {
            waitCtime = parseUnsignedDecimalWide(argv[++i]);
        } else if (arg == L"--target" && i + 1 < argc) {
            targetPath = argv[++i];
        } else if (arg == L"--relaunch") {
            relaunch = true;
        }
    }
    if (targetPath.empty()) {
        return 1;
    }

    wchar_t selfPath[MAX_PATH] = {};
    DWORD selfLen = GetModuleFileNameW(nullptr, selfPath, MAX_PATH);
    if (selfLen == 0 || selfLen >= MAX_PATH) {
        return 1;
    }
    std::filesystem::path src(selfPath);
    std::filesystem::path dst(targetPath);

    return updater::runApplyFlow(
        relaunch,
        [&]() {
            const std::filesystem::path wanted = dst;
            return validateApplyUpdatePaths(src, wanted, getUpdatesRootDir(), &dst);
        },
        [&]() { return waitForParentToExit(waitPid, waitCtime, dst); },
        [&]() { return installOverTarget(src, dst); },
        [&]() { return isRunnableTarget(dst); },
        [&]() { launchTargetExe(dst.wstring()); }
    );
}

}
