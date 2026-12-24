package pk.cinejoy.tv

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.Settings
import androidx.core.content.FileProvider
import okhttp3.Dispatcher
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.InputStream
import java.net.URI
import java.nio.file.Files
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

enum class UpdateSource(val wireValue: String, val displayLabel: String) {
    GITHUB("github", "GitHub"),
    GITEA("gitea", "Mirror (git.jewguard.dev)"),
    OFFLINE("offline", "Offline"),
    NONE("", "Not checked yet")
}

data class ChangelogSummary(
    val added: List<String>,
    val fixed: List<String>,
    val removed: List<String>
)

enum class UpdateCheckStatus(val wireValue: String) {
    AVAILABLE("available"),
    DOWNLOADING("downloading"),
    UP_TO_DATE("up_to_date"),
    RATE_LIMITED("rate_limited"),
    OFFLINE("offline"),
    ERROR("error")
}

data class UpdateCheckResult(
    val status: UpdateCheckStatus,
    val staged: StagedUpdateInfo?,
    val message: String,
    val retryAfterSeconds: Int? = null,
    val source: UpdateSource = UpdateSource.NONE,
    val currentVersion: String = "",
    val latestVersion: String? = null,
    val lastCheckedAtMs: Long = 0L
) {
    fun toResultJson(): String {
        val obj = JSONObject()
        obj.put("status", status.wireValue)
        obj.put("message", message)
        obj.put("source", source.wireValue)
        obj.put("sourceLabel", source.displayLabel)
        if (currentVersion.isNotEmpty()) {
            obj.put("currentVersion", currentVersion)
        }
        if (!latestVersion.isNullOrBlank()) {
            obj.put("latestVersion", latestVersion)
        }
        if (lastCheckedAtMs > 0L) {
            obj.put("lastCheckedAtMs", lastCheckedAtMs)
        }
        if (retryAfterSeconds != null && retryAfterSeconds > 0) {
            obj.put("retryAfterSeconds", retryAfterSeconds)
        }
        if (staged != null) {
            val bannerObj = JSONObject()
            bannerObj.put("version", staged.version)
            bannerObj.put("mode", "apply")
            bannerObj.put("source", staged.source.wireValue)
            bannerObj.put("sourceLabel", staged.source.displayLabel)
            bannerObj.put("added", JSONArray(staged.changelog.added))
            bannerObj.put("fixed", JSONArray(staged.changelog.fixed))
            bannerObj.put("removed", JSONArray(staged.changelog.removed))
            obj.put("banner", bannerObj)
        }
        return obj.toString()
            .replace("<", "\\u003c")
            .replace(">", "\\u003e")
            .replace("&", "\\u0026")
            .replace("\u2028", "\\u2028")
            .replace("\u2029", "\\u2029")
    }
}

data class StagedUpdateInfo(
    val version: String,
    val apkPath: String,
    val sha256: String,
    val changelog: ChangelogSummary,
    val source: UpdateSource = UpdateSource.GITHUB
) {
    fun toBannerJson(): String {
        val obj = JSONObject()
        obj.put("version", version)
        obj.put("mode", "apply")
        obj.put("source", source.wireValue)
        obj.put("sourceLabel", source.displayLabel)
        obj.put("added", JSONArray(changelog.added))
        obj.put("fixed", JSONArray(changelog.fixed))
        obj.put("removed", JSONArray(changelog.removed))
        return obj.toString()
            .replace("<", "\\u003c")
            .replace(">", "\\u003e")
            .replace("&", "\\u0026")
            .replace("\u2028", "\\u2028")
            .replace("\u2029", "\\u2029")
    }
}

data class HttpFetchResponse(
    val code: Int,
    val headers: Map<String, String> = emptyMap(),
    val bodyBytes: ByteArray = ByteArray(0)
)

class GitHubUpdater(
    private val context: Context,
    private val currentVersion: String,
    private val assetName: String
) {

    companion object {
        const val LATEST_RELEASE_URL = "https://api.github.com/repos/jewguard/cinejoy/releases/latest"
        const val LATEST_GITEA_RELEASE_URL = "https://git.jewguard.dev/api/v1/repos/admin/cinejoy/releases/latest"
        const val GITEA_HOST = "git.jewguard.dev"
        const val UPDATE_INITIAL_CHECK_DELAY_MS = 1_500L
        const val UPDATE_CHECK_INTERVAL_SECONDS = 20 * 60
        const val UPDATE_CHECK_INTERVAL_MS = UPDATE_CHECK_INTERVAL_SECONDS * 1000L

        fun firstCheckDelayMs(nowMs: Long, lastCheckedAtMs: Long): Long {
            if (lastCheckedAtMs <= 0L || lastCheckedAtMs > nowMs) return UPDATE_INITIAL_CHECK_DELAY_MS
            val left = UPDATE_CHECK_INTERVAL_MS - (nowMs - lastCheckedAtMs)
            return left.coerceIn(UPDATE_INITIAL_CHECK_DELAY_MS, UPDATE_CHECK_INTERVAL_MS)
        }
        const val MANUAL_CHECK_COOLDOWN_MS = 12_000L
        private const val SHA256SUMS_NAME = "SHA256SUMS.txt"
        private const val MAX_METADATA_BYTES = 1024L * 1024L
        private const val MAX_DOWNLOAD_BYTES = 200L * 1024L * 1024L
        private const val MAX_REDIRECTS = 5
        const val APK_CALL_TIMEOUT_MINUTES = 30L
        private const val PREFS_NAME = "cinejoy_updater_state"
        fun shouldSuppressUpdateBanner(
            stagedVersion: String,
            dismissedVersion: String?,
            applyOnNextOpen: Boolean,
            canRequestPackageInstalls: Boolean
        ): Boolean {
            if (applyOnNextOpen && !canRequestPackageInstalls) {
                return false
            }
            return dismissedVersion == stagedVersion
        }

        private const val KEY_STAGED_VERSION = "staged_version"
        private const val KEY_STAGED_PATH = "staged_path"
        private const val KEY_STAGED_SHA = "staged_sha"
        private const val KEY_APPLY_ON_NEXT_OPEN = "apply_on_next_open"
        private const val KEY_DISMISSED_VERSION = "dismissed_version"
        private const val KEY_ETAG_VERSION = "etag_app_version"
        private const val KEY_ETAG_VALUE = "latest_release_etag"
        private const val KEY_AUTO_UPDATE_ENABLED = "auto_update_enabled"

        private val SEMVER_TAG_REGEX = Regex("^v(\\d+)\\.(\\d+)\\.(\\d+)$")
        private val SEMVER_PLAIN_REGEX = Regex("^v?(\\d+)\\.(\\d+)\\.(\\d+)$")
        private val SHA256_HEX_REGEX = Regex("^[0-9a-f]{64}$")
        private val DEBUG_CN_REGEX = Regex("(^|,)\\s*CN\\s*=\\s*Android Debug\\s*(,|\$)", RegexOption.IGNORE_CASE)
        private val ALLOWED_DOWNLOAD_HOSTS = setOf(
            "github.com",
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com"
        )

        private fun compareSemVer(a: Triple<Int, Int, Int>, b: Triple<Int, Int, Int>): Int {
            if (a.first != b.first) return a.first.compareTo(b.first)
            if (a.second != b.second) return a.second.compareTo(b.second)
            return a.third.compareTo(b.third)
        }

        fun computeDerSha256Hex(certBytes: ByteArray): String? {
            if (certBytes.isEmpty()) {
                return null
            }
            return try {
                MessageDigest.getInstance("SHA-256")
                    .digest(certBytes)
                    .joinToString("") { "%02x".format(it) }
            } catch (_: Throwable) {
                null
            }
        }

        fun extractCertificateSubjectDn(certBytes: ByteArray): String? {
            if (certBytes.isEmpty()) {
                return null
            }
            return try {
                val cert = CertificateFactory.getInstance("X.509")
                    .generateCertificate(ByteArrayInputStream(certBytes)) as? X509Certificate
                cert?.subjectX500Principal?.name
            } catch (_: Throwable) {
                null
            }
        }

        fun isDebugCertificateSubject(subjectDn: String?): Boolean {
            if (subjectDn.isNullOrBlank()) {
                return false
            }
            return DEBUG_CN_REGEX.containsMatchIn(subjectDn.trim())
        }

        fun isStrictlyNewerArchiveVersion(
            archiveVersionCode: Long,
            installedVersionCode: Long,
            archiveVersionName: String? = null,
            installedVersionName: String? = null
        ): Boolean {
            if (archiveVersionCode <= installedVersionCode) {
                return false
            }
            val archVer = parseVersionString(archiveVersionName)
            val currVer = parseVersionString(installedVersionName)
            if (archVer != null && currVer != null && compareSemVer(archVer, currVer) <= 0) {
                return false
            }
            return true
        }

        fun isExpectedArchiveVersion(archiveVersionName: String?, expectedVersion: String?): Boolean {
            val archVer = parseVersionString(archiveVersionName) ?: return false
            return archVer == parseVersionString(expectedVersion)
        }

        fun verifySignerDigests(
            installedDigests: List<String>,
            archiveDigests: List<String>,
            installedHasMultipleSigners: Boolean,
            archiveHasMultipleSigners: Boolean,
            expectedReleaseSha256: String,
            enforcePinnedSigner: Boolean,
            archiveSubjectDns: List<String?>? = null,
            rejectDebugSigner: Boolean = true
        ): Boolean {
            if (installedHasMultipleSigners || archiveHasMultipleSigners) {
                return false
            }
            if (installedDigests.size != 1 || archiveDigests.size != 1) {
                return false
            }
            val installedHex = installedDigests[0].trim().lowercase()
            val archiveHex = archiveDigests[0].trim().lowercase()
            if (!SHA256_HEX_REGEX.matches(installedHex) || !SHA256_HEX_REGEX.matches(archiveHex)) {
                return false
            }
            if (!constantTimeEquals(installedHex, archiveHex)) {
                return false
            }
            if (enforcePinnedSigner) {
                val pinnedHex = expectedReleaseSha256.trim().lowercase()
                if (!SHA256_HEX_REGEX.matches(pinnedHex) || !constantTimeEquals(archiveHex, pinnedHex)) {
                    return false
                }
            }
            if (archiveSubjectDns != null) {
                if (archiveSubjectDns.size != archiveDigests.size) {
                    return false
                }
                for (dn in archiveSubjectDns) {
                    if (dn.isNullOrBlank()) {
                        return false
                    }
                    if (rejectDebugSigner && isDebugCertificateSubject(dn)) {
                        return false
                    }
                }
            }
            return true
        }

        fun parseReleaseTag(tag: String?): Triple<Int, Int, Int>? {
            if (tag.isNullOrBlank()) {
                return null
            }
            val match = SEMVER_TAG_REGEX.matchEntire(tag.trim()) ?: return null
            val major = match.groupValues[1].toIntOrNull() ?: return null
            val minor = match.groupValues[2].toIntOrNull() ?: return null
            val patch = match.groupValues[3].toIntOrNull() ?: return null
            return Triple(major, minor, patch)
        }

        fun parseVersionString(version: String?): Triple<Int, Int, Int>? {
            if (version.isNullOrBlank()) {
                return null
            }
            val match = SEMVER_PLAIN_REGEX.matchEntire(version.trim()) ?: return null
            val major = match.groupValues[1].toIntOrNull() ?: return null
            val minor = match.groupValues[2].toIntOrNull() ?: return null
            val patch = match.groupValues[3].toIntOrNull() ?: return null
            return Triple(major, minor, patch)
        }

        fun isNewerVersion(candidateTag: String?, currentVersion: String?): Boolean {
            val cand = parseReleaseTag(candidateTag) ?: return false
            val curr = parseVersionString(currentVersion) ?: return false
            if (cand.first != curr.first) return cand.first > curr.first
            if (cand.second != curr.second) return cand.second > curr.second
            return cand.third > curr.third
        }

        fun isAllowedGiteaDownloadUrl(rawUrl: String?): Boolean {
            if (rawUrl.isNullOrBlank()) {
                return false
            }
            val trimmed = rawUrl.trim()
            val lower = trimmed.lowercase(Locale.US)
            if (trimmed.contains("..") ||
                lower.contains("%2e%2e") ||
                lower.contains("%2e.") ||
                lower.contains(".%2e") ||
                lower.contains("%5c") ||
                trimmed.any { it.code <= 0x20 || it.code == 0x7F || it == '\\' }
            ) {
                return false
            }
            return try {
                val uri = URI(trimmed)
                val scheme = uri.scheme?.lowercase(Locale.US) ?: return false
                val host = uri.host?.lowercase(Locale.US) ?: return false
                if (!uri.rawUserInfo.isNullOrEmpty() || uri.rawAuthority?.contains("@") == true) {
                    return false
                }
                val port = uri.port
                if (port != -1 && port != 443) {
                    return false
                }
                val path = (uri.rawPath ?: uri.path ?: "").lowercase(Locale.US)
                scheme == "https" &&
                    host == GITEA_HOST &&
                    (path.startsWith("/admin/cinejoy/releases/download/") || path.startsWith("/attachments/"))
            } catch (_: Throwable) {
                false
            }
        }

        fun isAllowedDownloadUrlForSource(rawUrl: String?, source: UpdateSource): Boolean {
            if (source == UpdateSource.GITEA) {
                return isAllowedGiteaDownloadUrl(rawUrl)
            }
            if (rawUrl.isNullOrBlank()) {
                return false
            }
            return try {
                val uri = URI(rawUrl.trim())
                val scheme = uri.scheme?.lowercase(Locale.US) ?: return false
                val host = uri.host?.lowercase(Locale.US) ?: return false
                if (!uri.rawUserInfo.isNullOrEmpty() || uri.rawAuthority?.contains("@") == true) {
                    return false
                }
                val port = uri.port
                if (port != -1 && port != 443) {
                    return false
                }
                scheme == "https" && ALLOWED_DOWNLOAD_HOSTS.contains(host)
            } catch (_: Throwable) {
                false
            }
        }

        fun isAllowedDownloadUrl(rawUrl: String?): Boolean {
            return isAllowedDownloadUrlForSource(rawUrl, UpdateSource.GITHUB) ||
                isAllowedGiteaDownloadUrl(rawUrl)
        }

        fun isContainedRegularFile(file: File, allowedDir: File): Boolean {
            return try {
                if (!file.exists() || !file.isFile) {
                    return false
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    if (Files.isSymbolicLink(file.toPath()) || Files.isSymbolicLink(allowedDir.toPath())) {
                        return false
                    }
                }
                val canonicalDir = allowedDir.canonicalPath
                val canonicalFile = file.canonicalPath
                val prefix = if (canonicalDir.endsWith(File.separator)) canonicalDir else canonicalDir + File.separator
                canonicalFile.startsWith(prefix) && canonicalFile.lowercase(Locale.US).endsWith(".apk")
            } catch (_: Throwable) {
                false
            }
        }

        fun readStreamBounded(input: InputStream, maxBytes: Long): ByteArray? {
            val out = ByteArrayOutputStream()
            val buf = ByteArray(64 * 1024)
            var total = 0L
            while (true) {
                val read = input.read(buf)
                if (read < 0) break
                total += read
                if (total > maxBytes) {
                    return null
                }
                out.write(buf, 0, read)
            }
            return out.toByteArray()
        }

        fun parseSha256Sums(content: String?): Map<String, String> {
            if (content.isNullOrBlank()) {
                return emptyMap()
            }
            val out = mutableMapOf<String, String>()
            val lineRegex = Regex("^([0-9a-fA-F]{64})\\s+\\*?(.+)$")
            for (rawLine in content.lineSequence()) {
                val trimmed = rawLine.trim()
                if (trimmed.isEmpty()) continue
                val match = lineRegex.matchEntire(trimmed) ?: continue
                val digest = match.groupValues[1].lowercase(Locale.US)
                val fileToken = match.groupValues[2].trim().substringAfterLast('/')
                if (fileToken.isNotEmpty()) {
                    out[fileToken] = digest
                }
            }
            return out
        }

        fun constantTimeEquals(a: String?, b: String?): Boolean {
            if (a == null || b == null || a.length != b.length) {
                return false
            }
            var diff = 0
            for (i in a.indices) {
                diff = diff or (a[i].code xor b[i].code)
            }
            return diff == 0
        }

        fun parseShortChangelog(markdown: String?): ChangelogSummary {
            if (markdown.isNullOrBlank()) {
                return ChangelogSummary(emptyList(), emptyList(), emptyList())
            }
            val added = mutableListOf<String>()
            val fixed = mutableListOf<String>()
            val removed = mutableListOf<String>()
            var section = ""

            for (rawLine in markdown.lineSequence()) {
                val line = rawLine.trim()
                if (line.isEmpty()) continue
                val lower = line.lowercase(Locale.US)
                val bare = lower.trimEnd(':').trim()
                if (bare == "added" || bare == "fixed" || bare == "removed") {
                    section = bare
                    continue
                }
                if (lower.startsWith("### ") || lower.startsWith("## ")) {
                    val heading = lower.trimStart('#').trim()
                    section = when {
                        heading.startsWith("added") -> "added"
                        heading.startsWith("fixed") -> "fixed"
                        heading.startsWith("removed") -> "removed"
                        else -> ""
                    }
                    continue
                }
                if (line.startsWith("- ") || line.startsWith("* ")) {
                    val item = line.substring(2).trim().replace(Regex("\\s+"), " ").take(90)
                    if (item.isEmpty()) continue
                    when (section) {
                        "added" -> if (added.size < 3) added.add(item)
                        "fixed" -> if (fixed.size < 3) fixed.add(item)
                        "removed" -> if (removed.size < 3) removed.add(item)
                    }
                }
            }
            return ChangelogSummary(added, fixed, removed)
        }
    }

    private val appContext = context.applicationContext
    private val mainHandler = Handler(Looper.getMainLooper())
    private val checkExecutor: ExecutorService = newBackgroundExecutor("CineJoyUpdaterCheck")
    private val applyExecutor: ExecutorService = newBackgroundExecutor("CineJoyUpdaterApply")
    private val isShutdown = AtomicBoolean(false)
    private val isChecking = AtomicBoolean(false)
    private val isApplying = AtomicBoolean(false)
    private val checkLock = Any()
    private var checkRunning = false
    private var lastManualCheckMs: Long? = null
    private val pendingCheckCallbacks = mutableListOf<Pair<Boolean, (UpdateCheckResult) -> Unit>>()

    @Volatile
    private var metadataClientCreated = false

    @Volatile
    private var downloadClientCreated = false

    private val metadataHttpClient: OkHttpClient by lazy {
        metadataClientCreated = true
        ResilientNetworkClient.okHttpClient.newBuilder()
            .dispatcher(Dispatcher())
            .callTimeout(18, TimeUnit.SECONDS)
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(15, TimeUnit.SECONDS)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
    }

    private val downloadHttpClient: OkHttpClient by lazy {
        downloadClientCreated = true
        ResilientNetworkClient.okHttpClient.newBuilder()
            .dispatcher(Dispatcher())
            .callTimeout(APK_CALL_TIMEOUT_MINUTES, TimeUnit.MINUTES)
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
    }

    internal fun apkDownloadClient(): OkHttpClient = downloadHttpClient

    @Volatile
    private var latestStaged: StagedUpdateInfo? = null

    @Volatile
    private var sessionEtag: String? = null

    @Volatile
    private var awaitingInstallPermission = false

    @Volatile
    private var lastSource: UpdateSource = UpdateSource.NONE

    @Volatile
    private var lastLatestVersion: String? = null

    @Volatile
    private var lastCheckedAtMs: Long = 0L

    internal var httpFetchExecutor: ((String, Map<String, String>) -> HttpFetchResponse?)? = null
    internal var sumsPublicKey: String = StableSumsSignature.PUBLIC_KEY
    internal var apkSignatureVerifierOverride: ((File, String) -> Boolean)? = null
    internal var clockMsProvider: (() -> Long)? = null

    private fun currentEpochMs(): Long {
        return clockMsProvider?.invoke() ?: System.currentTimeMillis()
    }

    fun getCurrentVersion(): String = currentVersion

    fun getLastSource(): UpdateSource = lastSource

    fun getLastLatestVersion(): String? = lastLatestVersion

    fun getLastCheckedAtMs(): Long = lastCheckedAtMs

    fun buildSyncStateJson(): String {
        val obj = JSONObject()
        obj.put("autoUpdateEnabled", isAutoUpdateEnabled())
        obj.put("currentVersion", currentVersion)
        if (!lastLatestVersion.isNullOrBlank()) {
            obj.put("latestVersion", lastLatestVersion)
        } else {
            obj.put("latestVersion", JSONObject.NULL)
        }
        obj.put("source", lastSource.wireValue)
        obj.put("sourceLabel", lastSource.displayLabel)
        obj.put("lastCheckedAtMs", lastCheckedAtMs)
        return obj.toString()
            .replace("<", "\\u003c")
            .replace(">", "\\u003e")
            .replace("&", "\\u0026")
            .replace("\u2028", "\\u2028")
            .replace("\u2029", "\\u2029")
    }

    private fun newBackgroundExecutor(threadName: String): ExecutorService {
        return Executors.newSingleThreadExecutor { runnable ->
            Thread({
                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                } catch (_: Throwable) {
                }
                runnable.run()
            }, threadName).apply {
                isDaemon = true
            }
        }
    }

    private fun updatesDirectory(): File = File(appContext.filesDir, "updates")

    fun shutdown() {
        if (isShutdown.compareAndSet(false, true)) {
            val pending: List<Pair<Boolean, (UpdateCheckResult) -> Unit>>
            synchronized(checkLock) {
                pending = pendingCheckCallbacks.toList()
                pendingCheckCallbacks.clear()
                checkRunning = false
                isChecking.set(false)
            }
            if (pending.isNotEmpty()) {
                val cancelled = UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Update check cancelled.")
                mainHandler.post {
                    for ((_, cb) in pending) {
                        cb(cancelled)
                    }
                }
            }
            if (metadataClientCreated) {
                try {
                    metadataHttpClient.dispatcher.cancelAll()
                    metadataHttpClient.dispatcher.executorService.shutdown()
                } catch (_: Throwable) {
                }
            }
            if (downloadClientCreated) {
                try {
                    downloadHttpClient.dispatcher.cancelAll()
                    downloadHttpClient.dispatcher.executorService.shutdown()
                } catch (_: Throwable) {
                }
            }
            checkExecutor.shutdownNow()
            applyExecutor.shutdownNow()
        }
    }

    fun isAutoUpdateEnabled(): Boolean {
        return appContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .getBoolean(KEY_AUTO_UPDATE_ENABLED, true)
    }

    fun setAutoUpdateEnabled(enabled: Boolean) {
        val editor = appContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putBoolean(KEY_AUTO_UPDATE_ENABLED, enabled)
        if (!enabled) {
            editor.putBoolean(KEY_APPLY_ON_NEXT_OPEN, false)
        }
        editor.apply()
    }

    fun checkPendingDeferredInstallAsync(
        allowPermissionPrompt: Boolean,
        requireAutoUpdate: Boolean = true
    ) {
        if ((requireAutoUpdate && !isAutoUpdateEnabled()) || isShutdown.get() || !isApplying.compareAndSet(false, true)) {
            return
        }
        try {
            applyExecutor.execute {
                try {
                    if (requireAutoUpdate && !isAutoUpdateEnabled()) {
                        return@execute
                    }
                    val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                    if (!prefs.getBoolean(KEY_APPLY_ON_NEXT_OPEN, false)) {
                        return@execute
                    }
                    if (!allowPermissionPrompt && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                        !appContext.packageManager.canRequestPackageInstalls()
                    ) {
                        return@execute
                    }
                    val version = prefs.getString(KEY_STAGED_VERSION, null) ?: return@execute
                    val path = prefs.getString(KEY_STAGED_PATH, null) ?: return@execute
                    val expectedSha = prefs.getString(KEY_STAGED_SHA, null) ?: return@execute
                    if (!isNewerVersion("v$version", currentVersion)) {
                        clearStagedState()
                        return@execute
                    }
                    val apkFile = File(path)
                    if (!isContainedRegularFile(apkFile, updatesDirectory()) || !verifyStagedApk(apkFile, expectedSha, version)) {
                        clearStagedState()
                        return@execute
                    }
                    mainHandler.post {
                        if (!isShutdown.get() && (!requireAutoUpdate || isAutoUpdateEnabled())) {
                            launchApkInstallerOnMain(apkFile, allowPermissionPrompt)
                        }
                    }
                } catch (_: Throwable) {
                } finally {
                    isApplying.set(false)
                }
            }
        } catch (_: RejectedExecutionException) {
            isApplying.set(false)
        }
    }

    fun onHostResumed() {
        if (awaitingInstallPermission) {
            awaitingInstallPermission = false
            checkPendingDeferredInstallAsync(allowPermissionPrompt = false, requireAutoUpdate = false)
        }
    }

    fun checkForUpdateAsync(onReady: (StagedUpdateInfo) -> Unit) {
        checkForUpdateDetailedAsync(manual = false) { result ->
            if (result.status == UpdateCheckStatus.AVAILABLE && result.staged != null) {
                onReady(result.staged)
            }
        }
    }

    private fun notifyManualDownloading(version: String) {
        val cbs: List<(UpdateCheckResult) -> Unit>
        synchronized(checkLock) {
            cbs = pendingCheckCallbacks.filter { it.first }.map { it.second }
        }
        if (cbs.isEmpty() || isShutdown.get()) {
            return
        }
        val prog = UpdateCheckResult(UpdateCheckStatus.DOWNLOADING, null, "Downloading update v$version...")
        mainHandler.post {
            if (!isShutdown.get()) {
                for (cb in cbs) {
                    cb(prog)
                }
            }
        }
    }

    fun checkForUpdateDetailedAsync(manual: Boolean, onResult: (UpdateCheckResult) -> Unit) {
        val nowMs = System.nanoTime() / 1_000_000L
        var immediateResult: UpdateCheckResult? = null
        var shouldStart = false
        synchronized(checkLock) {
            val prevManualMs = lastManualCheckMs
            val elapsedMs = if (prevManualMs != null) nowMs - prevManualMs else -1L
            if (isShutdown.get()) {
                immediateResult = UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Update check unavailable.")
            } else if (!manual && !isAutoUpdateEnabled()) {
                immediateResult = UpdateCheckResult(UpdateCheckStatus.UP_TO_DATE, null, "Auto update disabled.")
            } else if (checkRunning) {
                pendingCheckCallbacks.add(manual to onResult)
                return
            } else if (manual && prevManualMs != null && elapsedMs in 0L until MANUAL_CHECK_COOLDOWN_MS) {
                val remainingMs = MANUAL_CHECK_COOLDOWN_MS - elapsedMs
                val retrySec = ((remainingMs + 999L) / 1000L).toInt().coerceAtLeast(1)
                immediateResult = UpdateCheckResult(
                    UpdateCheckStatus.RATE_LIMITED,
                    null,
                    "Please wait before checking again.",
                    retrySec
                )
            } else {
                checkRunning = true
                isChecking.set(true)
                if (manual) {
                    lastManualCheckMs = nowMs
                }
                pendingCheckCallbacks.add(manual to onResult)
                shouldStart = true
            }
        }
        val imm = immediateResult
        if (imm != null) {
            mainHandler.post {
                if (!isShutdown.get()) {
                    onResult(imm)
                }
            }
            return
        }
        if (!shouldStart) {
            return
        }
        try {
            checkExecutor.execute {
                var result = UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to check for updates right now.")
                var anyManualWaiter = manual
                try {
                    synchronized(checkLock) {
                        anyManualWaiter = anyManualWaiter || pendingCheckCallbacks.any { it.first }
                    }
                    result = fetchAndStageLatestDetailed(manual || anyManualWaiter)
                    if (result.status == UpdateCheckStatus.AVAILABLE && result.staged != null) {
                        latestStaged = result.staged
                    }
                } catch (_: Throwable) {
                } finally {
                    val callbacks: List<Pair<Boolean, (UpdateCheckResult) -> Unit>>
                    synchronized(checkLock) {
                        callbacks = pendingCheckCallbacks.toList()
                        pendingCheckCallbacks.clear()
                        checkRunning = false
                        isChecking.set(false)
                    }
                    if (!isShutdown.get() && callbacks.isNotEmpty()) {
                        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        val dismissed = prefs.getString(KEY_DISMISSED_VERSION, null)
                        val applyOnNextOpen = prefs.getBoolean(KEY_APPLY_ON_NEXT_OPEN, false)
                        val canInstall = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            appContext.packageManager.canRequestPackageInstalls()
                        val staged = result.staged
                        val clearDismissedIfNeeded = result.status == UpdateCheckStatus.AVAILABLE &&
                            staged != null &&
                            callbacks.any { it.first } &&
                            dismissed == staged.version
                        if (clearDismissedIfNeeded) {
                            prefs.edit().remove(KEY_DISMISSED_VERSION).apply()
                        }
                        mainHandler.post {
                            if (!isShutdown.get()) {
                                for ((reqManual, cb) in callbacks) {
                                    if (!reqManual && result.status == UpdateCheckStatus.AVAILABLE && staged != null &&
                                        shouldSuppressUpdateBanner(staged.version, dismissed, applyOnNextOpen, canInstall)
                                    ) {
                                        cb(UpdateCheckResult(UpdateCheckStatus.UP_TO_DATE, null, "You're up to date."))
                                    } else {
                                        cb(result)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } catch (_: RejectedExecutionException) {
            val callbacks: List<Pair<Boolean, (UpdateCheckResult) -> Unit>>
            synchronized(checkLock) {
                callbacks = pendingCheckCallbacks.toList()
                pendingCheckCallbacks.clear()
                checkRunning = false
                isChecking.set(false)
            }
            val err = UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to check for updates right now.")
            mainHandler.post {
                for ((_, cb) in callbacks) {
                    cb(err)
                }
            }
        }
    }

    fun applyUpdateNowAsync() {
        val staged = latestStaged ?: return
        if (isShutdown.get() || !isApplying.compareAndSet(false, true)) {
            return
        }
        try {
            applyExecutor.execute {
                try {
                    val apkFile = File(staged.apkPath)
                    if (!isContainedRegularFile(apkFile, updatesDirectory()) || !verifyStagedApk(apkFile, staged.sha256, staged.version)) {
                        clearStagedState()
                        return@execute
                    }
                    appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                        .edit()
                        .putBoolean(KEY_APPLY_ON_NEXT_OPEN, true)
                        .apply()
                    mainHandler.post {
                        if (!isShutdown.get()) {
                            launchApkInstallerOnMain(apkFile, allowPermissionPrompt = true)
                        }
                    }
                } catch (_: Throwable) {
                } finally {
                    isApplying.set(false)
                }
            }
        } catch (_: RejectedExecutionException) {
            isApplying.set(false)
        }
    }

    fun deferUpdateOnClose() {
        val staged = latestStaged ?: return
        appContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_DISMISSED_VERSION, staged.version)
            .putBoolean(KEY_APPLY_ON_NEXT_OPEN, isAutoUpdateEnabled())
            .apply()
    }

    private fun pruneStaleUpdates(keepFileName: String?) {
        try {
            val dir = updatesDirectory()
            if (!dir.exists() || !dir.isDirectory) return
            dir.listFiles()?.forEach { file ->
                if (keepFileName == null || file.name != keepFileName) {
                    file.delete()
                }
            }
        } catch (_: Throwable) {
        }
    }

    internal fun checkForUpdateBlocking(manual: Boolean): UpdateCheckResult {
        val result = fetchAndStageLatestDetailed(manual)
        if (result.status == UpdateCheckStatus.AVAILABLE && result.staged != null) {
            latestStaged = result.staged
        }
        return result
    }

    internal fun nothingIsReady(result: UpdateCheckResult): Boolean {
        return result.status == UpdateCheckStatus.UP_TO_DATE && latestStaged == null
    }

    private fun headerIgnoreCase(headers: Map<String, String>, targetKey: String): String? {
        for ((k, v) in headers) {
            if (k.equals(targetKey, ignoreCase = true)) {
                return v
            }
        }
        return null
    }

    private fun executeMetadataGet(
        url: String,
        acceptHeader: String,
        etagHeader: String?
    ): HttpFetchResponse? {
        val headers = linkedMapOf(
            "Accept" to acceptHeader,
            "User-Agent" to "CineJoy-Android/$currentVersion"
        )
        if (!etagHeader.isNullOrBlank()) {
            headers["If-None-Match"] = etagHeader
        }
        val mockExec = httpFetchExecutor
        if (mockExec != null) {
            return try {
                mockExec(url, headers)
            } catch (_: Throwable) {
                null
            }
        }
        val reqBuilder = Request.Builder().url(url)
        for ((k, v) in headers) {
            reqBuilder.header(k, v)
        }
        return try {
            metadataHttpClient.newCall(reqBuilder.build()).execute().use { resp ->
                val respHeaders = linkedMapOf<String, String>()
                resp.header("ETag")?.let { respHeaders["ETag"] = it }
                val bytes = if (resp.isSuccessful && resp.body != null) {
                    val body = resp.body!!
                    if (body.contentLength() > MAX_METADATA_BYTES) {
                        return null
                    }
                    readStreamBounded(body.byteStream(), MAX_METADATA_BYTES) ?: return null
                } else {
                    ByteArray(0)
                }
                HttpFetchResponse(resp.code, respHeaders, bytes)
            }
        } catch (_: Throwable) {
            null
        }
    }

    private fun stagedUpdateNewerThan(mirrorVersion: String): StagedUpdateInfo? {
        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val staged = latestStaged ?: StagedUpdateInfo(
            version = prefs.getString(KEY_STAGED_VERSION, null) ?: return null,
            apkPath = prefs.getString(KEY_STAGED_PATH, null) ?: return null,
            sha256 = prefs.getString(KEY_STAGED_SHA, null) ?: return null,
            changelog = ChangelogSummary(emptyList(), emptyList(), emptyList()),
            source = UpdateSource.GITEA
        )
        if (!isNewerVersion("v${staged.version}", currentVersion) ||
            !isNewerVersion("v${staged.version}", mirrorVersion)
        ) {
            return null
        }
        val apkFile = File(staged.apkPath)
        if (!isContainedRegularFile(apkFile, updatesDirectory()) ||
            !verifyStagedApk(apkFile, staged.sha256, staged.version)
        ) {
            return null
        }
        return staged
    }

    private data class SourceAttemptOutcome(
        val terminalResult: UpdateCheckResult? = null,
        val shouldFallbackToMirror: Boolean = false,
        val verificationFailed: Boolean = false
    )

    private fun tryFetchFromSource(source: UpdateSource, manual: Boolean): SourceAttemptOutcome {
        val isGithub = (source == UpdateSource.GITHUB)
        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val persistedEtag = if (isGithub && prefs.getString(KEY_ETAG_VERSION, null) == currentVersion) {
            prefs.getString(KEY_ETAG_VALUE, null)
        } else {
            null
        }
        val activeEtag = if (!isGithub || manual) null else (sessionEtag ?: persistedEtag)
        val apiUrl = if (isGithub) LATEST_RELEASE_URL else LATEST_GITEA_RELEASE_URL
        val acceptHdr = if (isGithub) "application/vnd.github+json" else "application/json"

        var resp = executeMetadataGet(apiUrl, acceptHdr, activeEtag)
        if (isGithub && (resp == null || resp.code in 500..599)) {
            if (httpFetchExecutor == null) {
                try {
                    Thread.sleep(250L)
                } catch (_: InterruptedException) {
                    return SourceAttemptOutcome(
                        terminalResult = UpdateCheckResult(
                            status = UpdateCheckStatus.ERROR,
                            staged = null,
                            message = "Unable to check for updates right now.",
                            source = lastSource,
                            currentVersion = currentVersion,
                            latestVersion = lastLatestVersion,
                            lastCheckedAtMs = lastCheckedAtMs
                        ),
                        shouldFallbackToMirror = false
                    )
                }
            }
            resp = executeMetadataGet(apiUrl, acceptHdr, activeEtag)
        }

        if (resp == null) {
            return SourceAttemptOutcome(shouldFallbackToMirror = true)
        }
        if (isGithub && resp.code == 304) {
            val nowMs = currentEpochMs()
            lastSource = UpdateSource.GITHUB
            lastCheckedAtMs = nowMs
            val cached = latestStaged
            if (cached != null && isNewerVersion("v${cached.version}", currentVersion)) {
                lastLatestVersion = cached.version
                return SourceAttemptOutcome(
                    terminalResult = UpdateCheckResult(
                        status = UpdateCheckStatus.AVAILABLE,
                        staged = cached,
                        message = "Update available.",
                        source = UpdateSource.GITHUB,
                        currentVersion = currentVersion,
                        latestVersion = cached.version,
                        lastCheckedAtMs = nowMs
                    )
                )
            }
            return SourceAttemptOutcome(
                terminalResult = UpdateCheckResult(
                    status = UpdateCheckStatus.UP_TO_DATE,
                    staged = null,
                    message = "You're up to date.",
                    source = UpdateSource.GITHUB,
                    currentVersion = currentVersion,
                    latestVersion = lastLatestVersion,
                    lastCheckedAtMs = nowMs
                )
            )
        }
        if (resp.code == 404 || resp.code == 410 || resp.code == 451 ||
            resp.code == 403 || resp.code == 429 || resp.code !in 200..299
        ) {
            return SourceAttemptOutcome(shouldFallbackToMirror = true)
        }

        val responseEtag = if (isGithub) headerIgnoreCase(resp.headers, "ETag") else null
        val releaseJson = try {
            if (resp.bodyBytes.isEmpty()) {
                return SourceAttemptOutcome(shouldFallbackToMirror = true)
            }
            JSONObject(String(resp.bodyBytes, Charsets.UTF_8))
        } catch (_: Throwable) {
            return SourceAttemptOutcome(shouldFallbackToMirror = true)
        }

        if (releaseJson.optBoolean("draft", true) || releaseJson.optBoolean("prerelease", true)) {
            return SourceAttemptOutcome(shouldFallbackToMirror = true)
        }
        val tagName = releaseJson.optString("tag_name", "").trim()
        if (tagName.isBlank() || parseReleaseTag(tagName) == null) {
            return SourceAttemptOutcome(shouldFallbackToMirror = true)
        }
        val cleanTagVer = tagName.drop(1)
        val newerStaged = if (isGithub) null else stagedUpdateNewerThan(cleanTagVer)
        if (newerStaged != null) {
            val nowMs = currentEpochMs()
            lastSource = source
            lastLatestVersion = newerStaged.version
            lastCheckedAtMs = nowMs
            return SourceAttemptOutcome(
                terminalResult = UpdateCheckResult(
                    status = UpdateCheckStatus.AVAILABLE,
                    staged = newerStaged,
                    message = "Update available.",
                    source = source,
                    currentVersion = currentVersion,
                    latestVersion = newerStaged.version,
                    lastCheckedAtMs = nowMs
                )
            )
        }
        if (!isNewerVersion(tagName, currentVersion)) {
            val nowMs = currentEpochMs()
            lastSource = source
            lastLatestVersion = cleanTagVer
            lastCheckedAtMs = nowMs
            clearStagedState()
            if (isGithub && !responseEtag.isNullOrBlank()) {
                prefs.edit()
                    .putString(KEY_ETAG_VERSION, currentVersion)
                    .putString(KEY_ETAG_VALUE, responseEtag)
                    .apply()
                sessionEtag = responseEtag
            }
            pruneStaleUpdates(null)
            return SourceAttemptOutcome(
                terminalResult = UpdateCheckResult(
                    status = UpdateCheckStatus.UP_TO_DATE,
                    staged = null,
                    message = "You're up to date.",
                    source = source,
                    currentVersion = currentVersion,
                    latestVersion = cleanTagVer,
                    lastCheckedAtMs = nowMs
                )
            )
        }

        val existing = latestStaged
        if (existing != null && existing.version == cleanTagVer &&
            isContainedRegularFile(File(existing.apkPath), updatesDirectory())
        ) {
            val nowMs = currentEpochMs()
            lastSource = source
            lastLatestVersion = cleanTagVer
            lastCheckedAtMs = nowMs
            if (isGithub && !responseEtag.isNullOrBlank()) {
                sessionEtag = responseEtag
            }
            val updatedStaged = existing.copy(source = source)
            return SourceAttemptOutcome(
                terminalResult = UpdateCheckResult(
                    status = UpdateCheckStatus.AVAILABLE,
                    staged = updatedStaged,
                    message = "Update available.",
                    source = source,
                    currentVersion = currentVersion,
                    latestVersion = cleanTagVer,
                    lastCheckedAtMs = nowMs
                )
            )
        }

        val assets = releaseJson.optJSONArray("assets")
            ?: return SourceAttemptOutcome(shouldFallbackToMirror = true)
        var apkDownloadUrl: String? = null
        var sumsDownloadUrl: String? = null
        var sigDownloadUrl: String? = null
        for (i in 0 until assets.length()) {
            val item = assets.optJSONObject(i) ?: continue
            val name = item.optString("name", "")
            val url = item.optString("browser_download_url", "")
            if (name == assetName && isAllowedDownloadUrlForSource(url, source)) {
                apkDownloadUrl = url
            } else if (name == SHA256SUMS_NAME && isAllowedDownloadUrlForSource(url, source)) {
                sumsDownloadUrl = url
            } else if (name == StableSumsSignature.SIG_ASSET_NAME && isAllowedDownloadUrlForSource(url, source)) {
                sigDownloadUrl = url
            }
        }
        if (apkDownloadUrl == null || sumsDownloadUrl == null) {
            return SourceAttemptOutcome(shouldFallbackToMirror = true)
        }
        if (sigDownloadUrl == null) {
            return SourceAttemptOutcome(shouldFallbackToMirror = true, verificationFailed = true)
        }

        val sumsText = nullWhenCutOff { downloadSmallText(sumsDownloadUrl, source) }
            ?: return SourceAttemptOutcome(shouldFallbackToMirror = true)
        val sigText = nullWhenCutOff { downloadSmallText(sigDownloadUrl, source) }
            ?: return SourceAttemptOutcome(shouldFallbackToMirror = true)
        if (!StableSumsSignature.verify(sumsText, sigText, sumsPublicKey)) {
            return SourceAttemptOutcome(shouldFallbackToMirror = true, verificationFailed = true)
        }
        val sumsMap = parseSha256Sums(sumsText)
        val expectedSha = sumsMap[assetName]
            ?: return SourceAttemptOutcome(shouldFallbackToMirror = true)

        val updatesDir = updatesDirectory()
        if (!updatesDir.exists()) {
            updatesDir.mkdirs()
        }
        val destFile = File(updatesDir, "cinejoy-$cleanTagVer.apk")
        val tempFile = File(updatesDir, "cinejoy-$cleanTagVer.tmp")

        if (!isContainedRegularFile(destFile, updatesDir) || !verifyStagedApk(destFile, expectedSha, cleanTagVer)) {
            notifyManualDownloading(cleanTagVer)
            if (tempFile.exists()) {
                tempFile.delete()
            }
            val computedSha = nullWhenCutOff { downloadAndHash(apkDownloadUrl, tempFile, source) } ?: run {
                tempFile.delete()
                return SourceAttemptOutcome(shouldFallbackToMirror = true)
            }
            if (!constantTimeEquals(computedSha, expectedSha) || !verifyApkSigningMatchesInstalledChecked(tempFile, cleanTagVer)) {
                tempFile.delete()
                val nowMs = currentEpochMs()
                lastSource = source
                lastLatestVersion = cleanTagVer
                lastCheckedAtMs = nowMs
                return SourceAttemptOutcome(
                    terminalResult = UpdateCheckResult(
                        status = UpdateCheckStatus.ERROR,
                        staged = null,
                        message = "Update verification failed.",
                        source = source,
                        currentVersion = currentVersion,
                        latestVersion = cleanTagVer,
                        lastCheckedAtMs = nowMs
                    ),
                    shouldFallbackToMirror = false
                )
            }
            if (destFile.exists()) {
                destFile.delete()
            }
            if (!tempFile.renameTo(destFile)) {
                tempFile.delete()
                val nowMs = currentEpochMs()
                return SourceAttemptOutcome(
                    terminalResult = UpdateCheckResult(
                        status = UpdateCheckStatus.ERROR,
                        staged = null,
                        message = "Unable to stage update package.",
                        source = source,
                        currentVersion = currentVersion,
                        latestVersion = lastLatestVersion,
                        lastCheckedAtMs = nowMs
                    ),
                    shouldFallbackToMirror = false
                )
            }
            if (!isContainedRegularFile(destFile, updatesDir)) {
                destFile.delete()
                val nowMs = currentEpochMs()
                return SourceAttemptOutcome(
                    terminalResult = UpdateCheckResult(
                        status = UpdateCheckStatus.ERROR,
                        staged = null,
                        message = "Unable to stage update package.",
                        source = source,
                        currentVersion = currentVersion,
                        latestVersion = lastLatestVersion,
                        lastCheckedAtMs = nowMs
                    ),
                    shouldFallbackToMirror = false
                )
            }
            pruneStaleUpdates(destFile.name)
        }

        if (isGithub && !responseEtag.isNullOrBlank()) {
            sessionEtag = responseEtag
        }
        val nowMs = currentEpochMs()
        lastSource = source
        lastLatestVersion = cleanTagVer
        lastCheckedAtMs = nowMs
        val changelog = parseShortChangelog(releaseJson.optString("body", ""))
        appContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_STAGED_VERSION, cleanTagVer)
            .putString(KEY_STAGED_PATH, destFile.canonicalPath)
            .putString(KEY_STAGED_SHA, expectedSha)
            .apply()

        val staged = StagedUpdateInfo(
            version = cleanTagVer,
            apkPath = destFile.canonicalPath,
            sha256 = expectedSha,
            changelog = changelog,
            source = source
        )
        return SourceAttemptOutcome(
            terminalResult = UpdateCheckResult(
                status = UpdateCheckStatus.AVAILABLE,
                staged = staged,
                message = "Update available.",
                source = source,
                currentVersion = currentVersion,
                latestVersion = cleanTagVer,
                lastCheckedAtMs = nowMs
            )
        )
    }

    private fun nullWhenCutOff(work: () -> String?): String? {
        return try {
            work()
        } catch (error: IOException) {
            if (isShutdown.get()) {
                throw error
            }
            null
        }
    }

    private fun fetchAndStageLatestDetailed(manual: Boolean): UpdateCheckResult {
        val primary = tryFetchFromSource(UpdateSource.GITHUB, manual)
        if (primary.terminalResult != null) {
            return primary.terminalResult
        }
        val mirror = tryFetchFromSource(UpdateSource.GITEA, manual)
        if (mirror.terminalResult != null &&
            !(primary.verificationFailed && mirror.terminalResult.status == UpdateCheckStatus.UP_TO_DATE)
        ) {
            return mirror.terminalResult
        }
        val nowMs = currentEpochMs()
        if (primary.verificationFailed || mirror.verificationFailed) {
            lastCheckedAtMs = nowMs
            return UpdateCheckResult(
                status = UpdateCheckStatus.ERROR,
                staged = null,
                message = "Update verification failed.",
                source = if (mirror.verificationFailed) UpdateSource.GITEA else UpdateSource.GITHUB,
                currentVersion = currentVersion,
                latestVersion = lastLatestVersion,
                lastCheckedAtMs = nowMs
            )
        }
        lastSource = UpdateSource.OFFLINE
        lastCheckedAtMs = nowMs
        return UpdateCheckResult(
            status = UpdateCheckStatus.OFFLINE,
            staged = null,
            message = "Unable to reach update servers right now.",
            source = UpdateSource.OFFLINE,
            currentVersion = currentVersion,
            latestVersion = lastLatestVersion,
            lastCheckedAtMs = nowMs
        )
    }

    private fun verifyApkSigningMatchesInstalledChecked(apkFile: File, expectedVersion: String): Boolean {
        val sigOverride = apkSignatureVerifierOverride
        if (sigOverride != null) {
            return sigOverride(apkFile, expectedVersion)
        }
        return verifyApkSigningMatchesInstalled(apkFile, expectedVersion)
    }

    private fun writeBytesAndHash(bytes: ByteArray, outputFile: File): String? {
        if (bytes.isEmpty() || bytes.size.toLong() > MAX_DOWNLOAD_BYTES) {
            return null
        }
        val digest = MessageDigest.getInstance("SHA-256")
        FileOutputStream(outputFile).use { out ->
            out.write(bytes)
            out.flush()
        }
        digest.update(bytes)
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun openValidatedStream(
        initialUrl: String,
        client: OkHttpClient,
        requiredSource: UpdateSource? = null
    ): okhttp3.Response? {
        var currentUrl = initialUrl
        for (hop in 0..MAX_REDIRECTS) {
            val allowed = if (requiredSource != null) {
                isAllowedDownloadUrlForSource(currentUrl, requiredSource)
            } else {
                isAllowedDownloadUrl(currentUrl)
            }
            if (!allowed) {
                return null
            }
            val req = Request.Builder()
                .url(currentUrl)
                .header("User-Agent", "CineJoy-Android/$currentVersion")
                .build()
            val resp = client.newCall(req).execute()
            if (resp.code in 301..308) {
                val loc = resp.header("Location")
                resp.close()
                if (loc.isNullOrBlank()) {
                    return null
                }
                currentUrl = try {
                    URI(currentUrl).resolve(loc).toString()
                } catch (_: Throwable) {
                    return null
                }
                continue
            }
            if (!resp.isSuccessful) {
                resp.close()
                return null
            }
            return resp
        }
        return null
    }

    private fun downloadSmallText(url: String, requiredSource: UpdateSource? = null): String? {
        val mockExec = httpFetchExecutor
        if (mockExec != null) {
            var currentUrl = url
            for (hop in 0..MAX_REDIRECTS) {
                val allowed = if (requiredSource != null) {
                    isAllowedDownloadUrlForSource(currentUrl, requiredSource)
                } else {
                    isAllowedDownloadUrl(currentUrl)
                }
                if (!allowed) {
                    return null
                }
                val resp = mockExec(
                    currentUrl,
                    mapOf("User-Agent" to "CineJoy-Android/$currentVersion")
                ) ?: return null
                if (resp.code in 301..308) {
                    val loc = headerIgnoreCase(resp.headers, "Location") ?: return null
                    currentUrl = try {
                        URI(currentUrl).resolve(loc).toString()
                    } catch (_: Throwable) {
                        return null
                    }
                    continue
                }
                if (resp.code !in 200..299 || resp.bodyBytes.size.toLong() > MAX_METADATA_BYTES) {
                    return null
                }
                return String(resp.bodyBytes, Charsets.UTF_8)
            }
            return null
        }
        val resp = openValidatedStream(url, metadataHttpClient, requiredSource) ?: return null
        return resp.use { r ->
            val body = r.body ?: return null
            if (body.contentLength() > MAX_METADATA_BYTES) return null
            val bytes = readStreamBounded(body.byteStream(), MAX_METADATA_BYTES) ?: return null
            String(bytes, Charsets.UTF_8)
        }
    }

    private fun downloadAndHash(url: String, outputFile: File, requiredSource: UpdateSource? = null): String? {
        val mockExec = httpFetchExecutor
        if (mockExec != null) {
            var currentUrl = url
            for (hop in 0..MAX_REDIRECTS) {
                val allowed = if (requiredSource != null) {
                    isAllowedDownloadUrlForSource(currentUrl, requiredSource)
                } else {
                    isAllowedDownloadUrl(currentUrl)
                }
                if (!allowed) {
                    return null
                }
                val resp = mockExec(
                    currentUrl,
                    mapOf("User-Agent" to "CineJoy-Android/$currentVersion")
                ) ?: return null
                if (resp.code in 301..308) {
                    val loc = headerIgnoreCase(resp.headers, "Location") ?: return null
                    currentUrl = try {
                        URI(currentUrl).resolve(loc).toString()
                    } catch (_: Throwable) {
                        return null
                    }
                    continue
                }
                if (resp.code !in 200..299) {
                    return null
                }
                return writeBytesAndHash(resp.bodyBytes, outputFile)
            }
            return null
        }
        val resp = openValidatedStream(url, downloadHttpClient, requiredSource) ?: return null
        return resp.use { r ->
            val body = r.body ?: return null
            val contentLength = body.contentLength()
            if (contentLength > MAX_DOWNLOAD_BYTES) {
                return null
            }
            val digest = MessageDigest.getInstance("SHA-256")
            var totalBytes = 0L
            body.byteStream().use { input ->
                FileOutputStream(outputFile).use { out ->
                    val buffer = ByteArray(128 * 1024)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        totalBytes += read
                        if (totalBytes > MAX_DOWNLOAD_BYTES) {
                            return null
                        }
                        digest.update(buffer, 0, read)
                        out.write(buffer, 0, read)
                    }
                    out.flush()
                }
            }
            if (totalBytes <= 0L) {
                return null
            }
            digest.digest().joinToString("") { "%02x".format(it) }
        }
    }

    private fun verifyStagedApk(apkFile: File, expectedSha: String, expectedVersion: String): Boolean {
        val actualSha = computeFileSha256(apkFile) ?: return false
        if (!constantTimeEquals(actualSha, expectedSha)) {
            return false
        }
        return verifyApkSigningMatchesInstalledChecked(apkFile, expectedVersion)
    }

    private fun computeFileSha256(file: File): String? {
        return try {
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(128 * 1024)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    digest.update(buffer, 0, read)
                }
            }
            digest.digest().joinToString("") { "%02x".format(it) }
        } catch (_: Throwable) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun verifyApkSigningMatchesInstalled(apkFile: File, expectedVersion: String): Boolean {
        return try {
            val pm = appContext.packageManager
            val installedSigs: Array<Signature>
            val archiveSigs: Array<Signature>
            val installedMulti: Boolean
            val archiveMulti: Boolean
            val installedVersionCode: Long
            val archiveVersionCode: Long
            val installedVersionName: String?
            val archiveVersionName: String?
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val installedInfo = pm.getPackageInfo(appContext.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                val archiveInfo = pm.getPackageArchiveInfo(apkFile.absolutePath, PackageManager.GET_SIGNING_CERTIFICATES)
                    ?: return false
                if (archiveInfo.packageName != appContext.packageName) {
                    return false
                }
                val installedSigning = installedInfo.signingInfo ?: return false
                val archiveSigning = archiveInfo.signingInfo ?: return false
                installedMulti = installedSigning.hasMultipleSigners()
                archiveMulti = archiveSigning.hasMultipleSigners()
                installedSigs = installedSigning.apkContentsSigners ?: return false
                archiveSigs = archiveSigning.apkContentsSigners ?: return false
                installedVersionCode = installedInfo.longVersionCode
                archiveVersionCode = archiveInfo.longVersionCode
                installedVersionName = installedInfo.versionName
                archiveVersionName = archiveInfo.versionName
            } else {
                val installedInfo = pm.getPackageInfo(appContext.packageName, PackageManager.GET_SIGNATURES)
                val archiveInfo = pm.getPackageArchiveInfo(apkFile.absolutePath, PackageManager.GET_SIGNATURES)
                    ?: return false
                if (archiveInfo.packageName != appContext.packageName) {
                    return false
                }
                installedSigs = installedInfo.signatures ?: return false
                archiveSigs = archiveInfo.signatures ?: return false
                installedMulti = installedSigs.size > 1
                archiveMulti = archiveSigs.size > 1
                installedVersionCode = installedInfo.versionCode.toLong()
                archiveVersionCode = archiveInfo.versionCode.toLong()
                installedVersionName = installedInfo.versionName
                archiveVersionName = archiveInfo.versionName
            }
            if (!isExpectedArchiveVersion(archiveVersionName, expectedVersion)) {
                return false
            }
            if (!isStrictlyNewerArchiveVersion(
                    archiveVersionCode = archiveVersionCode,
                    installedVersionCode = installedVersionCode,
                    archiveVersionName = archiveVersionName,
                    installedVersionName = installedVersionName
                )
            ) {
                return false
            }
            val installedDigests = installedSigs.mapNotNull { computeDerSha256Hex(it.toByteArray()) }
            val archiveDigests = archiveSigs.mapNotNull { computeDerSha256Hex(it.toByteArray()) }
            if (installedDigests.size != installedSigs.size || archiveDigests.size != archiveSigs.size) {
                return false
            }
            val archiveSubjects = archiveSigs.map { extractCertificateSubjectDn(it.toByteArray()) }
            verifySignerDigests(
                installedDigests = installedDigests,
                archiveDigests = archiveDigests,
                installedHasMultipleSigners = installedMulti,
                archiveHasMultipleSigners = archiveMulti,
                expectedReleaseSha256 = BuildConfig.EXPECTED_SIGNER_SHA256,
                enforcePinnedSigner = !BuildConfig.DEBUG,
                archiveSubjectDns = archiveSubjects,
                rejectDebugSigner = !BuildConfig.DEBUG
            )
        } catch (_: Throwable) {
            false
        }
    }

    private fun launchApkInstallerOnMain(apkFile: File, allowPermissionPrompt: Boolean): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !appContext.packageManager.canRequestPackageInstalls()) {
                if (!allowPermissionPrompt) {
                    return false
                }
                awaitingInstallPermission = true
                val fallbackIntents = listOf(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:${appContext.packageName}")
                    ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) },
                    Intent(Settings.ACTION_SECURITY_SETTINGS).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) },
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:${appContext.packageName}")
                    ).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) },
                    Intent(Settings.ACTION_SETTINGS).apply { addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
                )
                for (permIntent in fallbackIntents) {
                    try {
                        appContext.startActivity(permIntent)
                        return false
                    } catch (_: Throwable) {
                    }
                }
                awaitingInstallPermission = false
                return false
            }
            val installIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val contentUri = FileProvider.getUriForFile(
                    appContext,
                    "${appContext.packageName}.fileprovider",
                    apkFile
                )
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(contentUri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                }
            } else {
                updatesDirectory().setExecutable(true, false)
                apkFile.setReadable(true, false)
                @Suppress("DEPRECATION")
                Intent(Intent.ACTION_INSTALL_PACKAGE).apply {
                    data = Uri.fromFile(apkFile)
                    putExtra(Intent.EXTRA_NOT_UNKNOWN_SOURCE, true)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
            }
            appContext.startActivity(installIntent)
            appContext
                .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putBoolean(KEY_APPLY_ON_NEXT_OPEN, false)
                .apply()
            true
        } catch (_: Throwable) {
            awaitingInstallPermission = false
            false
        }
    }

    private fun clearStagedState() {
        latestStaged = null
        sessionEtag = null
        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val path = prefs.getString(KEY_STAGED_PATH, null)
        if (!path.isNullOrBlank()) {
            try {
                val f = File(path)
                if (isContainedRegularFile(f, updatesDirectory())) {
                    f.delete()
                }
            } catch (_: Throwable) {
            }
        }
        prefs.edit()
            .remove(KEY_STAGED_VERSION)
            .remove(KEY_STAGED_PATH)
            .remove(KEY_STAGED_SHA)
            .remove(KEY_ETAG_VERSION)
            .remove(KEY_ETAG_VALUE)
            .putBoolean(KEY_APPLY_ON_NEXT_OPEN, false)
            .apply()
    }
}
