#pragma once

#include "updater_core.hpp"
#include <windows.h>
#include <winhttp.h>
#include <bcrypt.h>
#include <shlobj.h>
#include <atomic>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <functional>
#include <string>
#include <vector>

namespace cinejoy::win_updater {

struct StagedUpdate {
    std::string version;
    bool canApplyInPlace = false;
    std::wstring releaseUrl;
    std::wstring stagedExePath;
    std::string bannerJson;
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
    } else {
        wchar_t buf[MAX_PATH] = {};
        GetTempPathW(MAX_PATH, buf);
        base = buf;
    }
    std::filesystem::path dir = std::filesystem::path(base) / L"CineJoy";
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    return dir.wstring();
}

inline std::filesystem::path getUpdatesRootDir() {
    std::filesystem::path dir = std::filesystem::path(getLocalAppDataCineJoyDir()) / L"Updates";
    std::error_code ec;
    std::filesystem::create_directories(dir, ec);
    return dir;
}

inline bool isReparsePoint(const std::filesystem::path& p) {
    DWORD attrs = GetFileAttributesW(p.c_str());
    return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_REPARSE_POINT) != 0;
}

inline bool isRegularFileNoReparse(const std::filesystem::path& p) {
    DWORD attrs = GetFileAttributesW(p.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES) {
        return false;
    }
    return (attrs & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) == 0;
}

inline bool isDirectoryWritable(const std::filesystem::path& dir) {
    if (isReparsePoint(dir)) {
        return false;
    }
    std::filesystem::path probe = dir / (L".cinejoy-write-test-" + std::to_wstring(GetCurrentProcessId()) + L".tmp");
    HANDLE h = CreateFileW(probe.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE, nullptr);
    if (h == INVALID_HANDLE_VALUE) {
        return false;
    }
    CloseHandle(h);
    return true;
}

inline bool validateApplyUpdatePaths(
    const std::filesystem::path& sourcePath,
    const std::filesystem::path& targetPath,
    const std::filesystem::path& updatesRootDir
) {
    if (isReparsePoint(sourcePath) || isReparsePoint(targetPath) || isReparsePoint(updatesRootDir)) {
        return false;
    }
    if (!isRegularFileNoReparse(sourcePath)) {
        return false;
    }
    if (!updater::hasExeExtensionCaseInsensitive(wideToUtf8(sourcePath.wstring())) ||
        !updater::hasExeExtensionCaseInsensitive(wideToUtf8(targetPath.wstring()))) {
        return false;
    }
    DWORD targetAttrs = GetFileAttributesW(targetPath.c_str());
    if (targetAttrs != INVALID_FILE_ATTRIBUTES && !isRegularFileNoReparse(targetPath)) {
        return false;
    }
    std::error_code ec;
    auto canonicalRoot = std::filesystem::canonical(updatesRootDir, ec);
    if (ec) return false;
    auto canonicalSource = std::filesystem::canonical(sourcePath, ec);
    if (ec) return false;
    auto canonicalTarget = std::filesystem::weakly_canonical(targetPath, ec);
    if (ec) return false;

    std::string rootUtf8 = wideToUtf8(canonicalRoot.wstring());
    std::string srcUtf8 = wideToUtf8(canonicalSource.wstring());
    std::string dstUtf8 = wideToUtf8(canonicalTarget.wstring());

    if (!updater::isCanonicalChildPath(srcUtf8, rootUtf8, true)) {
        return false;
    }
    if (updater::normalizePathForComparison(srcUtf8, true) == updater::normalizePathForComparison(dstUtf8, true)) {
        return false;
    }
    return isDirectoryWritable(canonicalTarget.parent_path());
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

    std::vector<BYTE> buf(32 * 1024);
    DWORD bytesRead = 0;
    bool ok = true;
    while (ReadFile(hFile, buf.data(), static_cast<DWORD>(buf.size()), &bytesRead, nullptr) && bytesRead > 0) {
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

inline bool winHttpFetchWithValidatedRedirects(
    const std::string& initialUrl,
    bool allowApiHost,
    size_t maxBytes,
    const std::wstring& userAgent,
    const std::wstring& acceptHeader,
    std::atomic<bool>* shuttingDown,
    std::atomic<HINTERNET>* activeSessionSlot,
    std::string* outMemory,
    const std::wstring* outFilePath,
    std::string* outSha256Hex
) {
    if (shuttingDown && shuttingDown->load()) {
        return false;
    }
    HINTERNET hSession = WinHttpOpen(
        userAgent.c_str(),
        WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
        WINHTTP_NO_PROXY_NAME,
        WINHTTP_NO_PROXY_BYPASS,
        0
    );
    if (!hSession) {
        return false;
    }
    if (activeSessionSlot) {
        activeSessionSlot->store(hSession);
    }

    DWORD redirectPolicy = WINHTTP_OPTION_REDIRECT_POLICY_NEVER;
    WinHttpSetOption(hSession, WINHTTP_OPTION_REDIRECT_POLICY, &redirectPolicy, sizeof(redirectPolicy));
    WinHttpSetTimeouts(hSession, 12000, 12000, 15000, 30000);

    std::string currentUrl = initialUrl;
    bool success = false;

    for (int hop = 0; hop < 6; hop++) {
        if (shuttingDown && shuttingDown->load()) {
            break;
        }
        adblock::ParsedUrlParts parts;
        if (!adblock::parseUrlParts(currentUrl, parts) || parts.scheme != "https") {
            break;
        }
        bool hostAllowed = updater::isAllowedDownloadUrl(currentUrl) ||
            (allowApiHost && hop == 0 && parts.host == "api.github.com");
        if (!hostAllowed) {
            break;
        }

        std::wstring wUrl = utf8ToWide(currentUrl);
        URL_COMPONENTS uc{};
        uc.dwStructSize = sizeof(uc);
        wchar_t hostBuf[256] = {};
        wchar_t pathBuf[2048] = {};
        uc.lpszHostName = hostBuf;
        uc.dwHostNameLength = static_cast<DWORD>(std::size(hostBuf));
        uc.lpszUrlPath = pathBuf;
        uc.dwUrlPathLength = static_cast<DWORD>(std::size(pathBuf));
        if (!WinHttpCrackUrl(wUrl.c_str(), 0, 0, &uc)) {
            break;
        }

        HINTERNET hConnect = WinHttpConnect(hSession, uc.lpszHostName, uc.nPort, 0);
        if (!hConnect) {
            break;
        }
        HINTERNET hRequest = WinHttpOpenRequest(
            hConnect,
            L"GET",
            uc.lpszUrlPath,
            nullptr,
            WINHTTP_NO_REFERER,
            WINHTTP_DEFAULT_ACCEPT_TYPES,
            WINHTTP_FLAG_SECURE
        );
        if (!hRequest) {
            WinHttpCloseHandle(hConnect);
            break;
        }

        if (!acceptHeader.empty()) {
            std::wstring hdr = L"Accept: " + acceptHeader + L"\r\n";
            WinHttpAddRequestHeaders(hRequest, hdr.c_str(), static_cast<DWORD>(hdr.size()), WINHTTP_ADDREQ_FLAG_ADD);
        }

        BOOL sent = WinHttpSendRequest(hRequest, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0) &&
            WinHttpReceiveResponse(hRequest, nullptr);
        if (!sent) {
            WinHttpCloseHandle(hRequest);
            WinHttpCloseHandle(hConnect);
            break;
        }

        DWORD statusCode = 0;
        DWORD statusSize = sizeof(statusCode);
        WinHttpQueryHeaders(
            hRequest,
            WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
            WINHTTP_HEADER_NAME_BY_INDEX,
            &statusCode,
            &statusSize,
            WINHTTP_NO_HEADER_INDEX
        );

        if (statusCode >= 301 && statusCode <= 308) {
            DWORD locSize = 0;
            WinHttpQueryHeaders(hRequest, WINHTTP_QUERY_LOCATION, WINHTTP_HEADER_NAME_BY_INDEX, nullptr, &locSize, WINHTTP_NO_HEADER_INDEX);
            if (locSize == 0 || locSize > 8192) {
                WinHttpCloseHandle(hRequest);
                WinHttpCloseHandle(hConnect);
                break;
            }
            std::wstring locBuf(locSize / sizeof(wchar_t), L'\0');
            if (!WinHttpQueryHeaders(hRequest, WINHTTP_QUERY_LOCATION, WINHTTP_HEADER_NAME_BY_INDEX, locBuf.data(), &locSize, WINHTTP_NO_HEADER_INDEX)) {
                WinHttpCloseHandle(hRequest);
                WinHttpCloseHandle(hConnect);
                break;
            }
            while (!locBuf.empty() && locBuf.back() == L'\0') {
                locBuf.pop_back();
            }
            currentUrl = wideToUtf8(locBuf);
            WinHttpCloseHandle(hRequest);
            WinHttpCloseHandle(hConnect);
            continue;
        }

        if (statusCode != 200) {
            WinHttpCloseHandle(hRequest);
            WinHttpCloseHandle(hConnect);
            break;
        }

        HANDLE hOutFile = INVALID_HANDLE_VALUE;
        if (outFilePath != nullptr) {
            hOutFile = CreateFileW(outFilePath->c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
            if (hOutFile == INVALID_HANDLE_VALUE) {
                WinHttpCloseHandle(hRequest);
                WinHttpCloseHandle(hConnect);
                break;
            }
        }

        BCRYPT_ALG_HANDLE hAlg = nullptr;
        BCRYPT_HASH_HANDLE hHash = nullptr;
        std::vector<BYTE> hashObj;
        std::vector<BYTE> hashBytes(32);
        if (outSha256Hex != nullptr) {
            DWORD objSize = 0;
            DWORD cb = 0;
            if (BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, nullptr, 0) == 0 &&
                BCryptGetProperty(hAlg, BCRYPT_OBJECT_LENGTH, reinterpret_cast<PBYTE>(&objSize), sizeof(DWORD), &cb, 0) == 0) {
                hashObj.resize(objSize);
                BCryptCreateHash(hAlg, &hHash, hashObj.data(), objSize, nullptr, 0, 0);
            }
        }

        if (outMemory != nullptr) {
            outMemory->clear();
        }
        std::vector<char> chunk(32 * 1024);
        size_t totalRead = 0;
        bool readOk = true;
        while (true) {
            if (shuttingDown && shuttingDown->load()) {
                readOk = false;
                break;
            }
            DWORD avail = 0;
            if (!WinHttpQueryDataAvailable(hRequest, &avail)) {
                readOk = false;
                break;
            }
            if (avail == 0) {
                break;
            }
            DWORD toRead = avail < chunk.size() ? avail : static_cast<DWORD>(chunk.size());
            DWORD didRead = 0;
            if (!WinHttpReadData(hRequest, chunk.data(), toRead, &didRead)) {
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

        WinHttpCloseHandle(hRequest);
        WinHttpCloseHandle(hConnect);
        success = readOk && totalRead > 0;
        break;
    }

    if (activeSessionSlot) {
        HINTERNET expected = hSession;
        if (activeSessionSlot->compare_exchange_strong(expected, nullptr)) {
            WinHttpCloseHandle(hSession);
        }
    } else {
        WinHttpCloseHandle(hSession);
    }
    return success;
}

inline std::optional<StagedUpdate> checkAndStageLatest(
    const std::string& currentVersion,
    const std::string& alreadyStagedVersion,
    std::atomic<bool>* shuttingDown,
    std::atomic<HINTERNET>* activeSessionSlot
) {
    const std::wstring ua = utf8ToWide("CineJoy-Windows/" + currentVersion);
    std::string releaseBody;
    if (!winHttpFetchWithValidatedRedirects(
            "https://api.github.com/repos/jewguard/cinejoy/releases/latest",
            true,
            1024 * 1024,
            ua,
            L"application/vnd.github+json",
            shuttingDown,
            activeSessionSlot,
            &releaseBody,
            nullptr,
            nullptr)) {
        return std::nullopt;
    }

    auto isDraft = updater::extractJsonBoolField(releaseBody, "draft");
    auto isPre = updater::extractJsonBoolField(releaseBody, "prerelease");
    if (isDraft.value_or(true) || isPre.value_or(true)) {
        return std::nullopt;
    }
    auto tagName = updater::extractJsonStringField(releaseBody, "tag_name");
    if (!tagName || !updater::shouldStageUpdate(*tagName, currentVersion, alreadyStagedVersion)) {
        return std::nullopt;
    }

    const std::string cleanVersion = tagName->substr(1);
    const std::wstring releaseUrl = utf8ToWide("https://github.com/jewguard/cinejoy/releases/tag/" + *tagName);
    auto notes = updater::extractJsonStringField(releaseBody, "body").value_or("");
    auto changelog = updater::parseShortChangelog(notes);

    wchar_t selfBuf[MAX_PATH] = {};
    DWORD selfLen = GetModuleFileNameW(nullptr, selfBuf, MAX_PATH);
    bool writable = false;
    if (selfLen > 0 && selfLen < MAX_PATH) {
        std::filesystem::path selfPath(selfBuf);
        writable = isRegularFileNoReparse(selfPath) && isDirectoryWritable(selfPath.parent_path());
    }
    if (!writable) {
        return StagedUpdate{
            cleanVersion,
            false,
            releaseUrl,
            L"",
            updater::buildBannerJson(cleanVersion, changelog, false)
        };
    }

    auto assets = updater::extractReleaseAssetUrls(releaseBody, "cinejoy-windows.exe", "SHA256SUMS.txt");
    if (assets.binaryUrl.empty() || assets.checksumsUrl.empty()) {
        return std::nullopt;
    }

    std::string sumsBody;
    if (!winHttpFetchWithValidatedRedirects(
            assets.checksumsUrl,
            false,
            1024 * 1024,
            ua,
            L"text/plain",
            shuttingDown,
            activeSessionSlot,
            &sumsBody,
            nullptr,
            nullptr)) {
        return std::nullopt;
    }

    auto sumsMap = updater::parseSha256Sums(sumsBody);
    auto it = sumsMap.find("cinejoy-windows.exe");
    if (it == sumsMap.end()) {
        return std::nullopt;
    }
    const std::string expectedSha = it->second;

    std::filesystem::path updatesDir = getUpdatesRootDir();
    std::error_code ec;
    std::filesystem::path destPath = updatesDir / utf8ToWide("cinejoy-v" + cleanVersion + ".exe");
    std::filesystem::path tempPath = updatesDir / utf8ToWide("cinejoy-v" + cleanVersion + ".tmp");

    std::string existingSha;
    bool alreadyVerified = isRegularFileNoReparse(destPath) &&
        computeFileSha256Hex(destPath.wstring(), existingSha) &&
        updater::constantTimeEquals(existingSha, expectedSha);

    if (!alreadyVerified) {
        std::filesystem::remove(tempPath, ec);
        std::string computedSha;
        std::wstring tempW = tempPath.wstring();
        if (!winHttpFetchWithValidatedRedirects(
                assets.binaryUrl,
                false,
                200ULL * 1024ULL * 1024ULL,
                ua,
                L"application/octet-stream",
                shuttingDown,
                activeSessionSlot,
                nullptr,
                &tempW,
                &computedSha)) {
            std::filesystem::remove(tempPath, ec);
            return std::nullopt;
        }
        if (!updater::constantTimeEquals(computedSha, expectedSha)) {
            std::filesystem::remove(tempPath, ec);
            return std::nullopt;
        }
        std::filesystem::remove(destPath, ec);
        std::filesystem::rename(tempPath, destPath, ec);
        if (ec) {
            std::filesystem::remove(tempPath, ec);
            return std::nullopt;
        }
    }

    return StagedUpdate{
        cleanVersion,
        true,
        releaseUrl,
        destPath.wstring(),
        updater::buildBannerJson(cleanVersion, changelog, true)
    };
}

inline bool launchStagedUpdater(const std::wstring& stagedExePath, bool relaunch) {
    wchar_t currentExe[MAX_PATH] = {};
    DWORD len = GetModuleFileNameW(nullptr, currentExe, MAX_PATH);
    if (len == 0 || len >= MAX_PATH) {
        return false;
    }
    if (!validateApplyUpdatePaths(std::filesystem::path(stagedExePath), std::filesystem::path(currentExe), getUpdatesRootDir())) {
        return false;
    }
    DWORD pid = GetCurrentProcessId();
    std::wstring cmdLine = L"\"";
    cmdLine += stagedExePath;
    cmdLine += L"\" --apply-update --wait-pid ";
    cmdLine += std::to_wstring(pid);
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
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    PROCESS_INFORMATION pi{};
    std::wstring cmd = L"\"" + targetPath + L"\"";
    std::vector<wchar_t> mutableCmd(cmd.begin(), cmd.end());
    mutableCmd.push_back(L'\0');
    if (CreateProcessW(targetPath.c_str(), mutableCmd.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &si, &pi)) {
        CloseHandle(pi.hThread);
        CloseHandle(pi.hProcess);
    }
}

inline int runApplyHelper(int argc, wchar_t** argv) {
    DWORD waitPid = 0;
    std::wstring targetPath;
    bool relaunch = false;
    for (int i = 1; i < argc; i++) {
        std::wstring arg = argv[i];
        if (arg == L"--wait-pid" && i + 1 < argc) {
            waitPid = static_cast<DWORD>(_wtoi(argv[++i]));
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
    if (!validateApplyUpdatePaths(src, dst, getUpdatesRootDir())) {
        return 1;
    }

    if (waitPid != 0) {
        HANDLE hParent = OpenProcess(SYNCHRONIZE, FALSE, waitPid);
        if (hParent != nullptr) {
            WaitForSingleObject(hParent, 30000);
            CloseHandle(hParent);
        }
    }

    bool replaced = false;
    for (int attempt = 0; attempt < 25; attempt++) {
        if (CopyFileW(selfPath, targetPath.c_str(), FALSE)) {
            replaced = true;
            break;
        }
        std::wstring tmpSwap = targetPath + L".new";
        if (CopyFileW(selfPath, tmpSwap.c_str(), FALSE)) {
            if (MoveFileExW(tmpSwap.c_str(), targetPath.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH)) {
                replaced = true;
                break;
            }
            DeleteFileW(tmpSwap.c_str());
        }
        Sleep(200);
    }

    if (relaunch && isRegularFileNoReparse(dst)) {
        launchTargetExe(targetPath);
    }
    return replaced ? 0 : 2;
}

}
