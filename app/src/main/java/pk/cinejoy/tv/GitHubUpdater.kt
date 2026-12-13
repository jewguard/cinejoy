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
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.URI
import java.nio.file.Files
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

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
    ERROR("error")
}

data class UpdateCheckResult(
    val status: UpdateCheckStatus,
    val staged: StagedUpdateInfo?,
    val message: String,
    val retryAfterSeconds: Int? = null
) {
    fun toResultJson(): String {
        val obj = JSONObject()
        obj.put("status", status.wireValue)
        obj.put("message", message)
        if (retryAfterSeconds != null && retryAfterSeconds > 0) {
            obj.put("retryAfterSeconds", retryAfterSeconds)
        }
        if (staged != null) {
            val bannerObj = JSONObject()
            bannerObj.put("version", staged.version)
            bannerObj.put("mode", "apply")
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
    val changelog: ChangelogSummary
) {
    fun toBannerJson(): String {
        val obj = JSONObject()
        obj.put("version", version)
        obj.put("mode", "apply")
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

class GitHubUpdater(
    private val context: Context,
    private val currentVersion: String,
    private val assetName: String
) {

    companion object {
        const val LATEST_RELEASE_URL = "https://api.github.com/repos/jewguard/cinejoy/releases/latest"
        const val UPDATE_INITIAL_CHECK_DELAY_MS = 1_500L
        const val UPDATE_CHECK_INTERVAL_SECONDS = 20 * 60
        const val UPDATE_CHECK_INTERVAL_MS = UPDATE_CHECK_INTERVAL_SECONDS * 1000L
        const val MANUAL_CHECK_COOLDOWN_MS = 12_000L
        private const val SHA256SUMS_NAME = "SHA256SUMS.txt"
        private const val MAX_METADATA_BYTES = 1024L * 1024L
        private const val MAX_DOWNLOAD_BYTES = 200L * 1024L * 1024L
        private const val MAX_REDIRECTS = 5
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
        private val ALLOWED_DOWNLOAD_HOSTS = setOf(
            "github.com",
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com"
        )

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

        fun isAllowedDownloadUrl(rawUrl: String?): Boolean {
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
            .callTimeout(180, TimeUnit.SECONDS)
            .connectTimeout(12, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .followRedirects(false)
            .followSslRedirects(false)
            .build()
    }

    @Volatile
    private var latestStaged: StagedUpdateInfo? = null

    @Volatile
    private var sessionEtag: String? = null

    @Volatile
    private var awaitingInstallPermission = false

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
                    if (!isContainedRegularFile(apkFile, updatesDirectory()) || !verifyStagedApk(apkFile, expectedSha)) {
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
                    if (!isContainedRegularFile(apkFile, updatesDirectory()) || !verifyStagedApk(apkFile, staged.sha256)) {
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

    private fun fetchAndStageLatestDetailed(manual: Boolean): UpdateCheckResult {
        val prefs = appContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val persistedEtag = if (prefs.getString(KEY_ETAG_VERSION, null) == currentVersion) {
            prefs.getString(KEY_ETAG_VALUE, null)
        } else {
            null
        }
        val activeEtag = if (manual) null else (sessionEtag ?: persistedEtag)
        val reqBuilder = Request.Builder()
            .url(LATEST_RELEASE_URL)
            .header("Accept", "application/vnd.github+json")
            .header("User-Agent", "CineJoy-Android/$currentVersion")
        if (!activeEtag.isNullOrBlank()) {
            reqBuilder.header("If-None-Match", activeEtag)
        }
        var responseEtag: String? = null
        val releaseJson = metadataHttpClient.newCall(reqBuilder.build()).execute().use { resp ->
            if (resp.code == 304) {
                val cached = latestStaged
                return if (cached != null) {
                    UpdateCheckResult(UpdateCheckStatus.AVAILABLE, cached, "Update available.")
                } else {
                    UpdateCheckResult(UpdateCheckStatus.UP_TO_DATE, null, "You're up to date.")
                }
            }
            if (resp.code == 403 || resp.code == 429) {
                return UpdateCheckResult(UpdateCheckStatus.RATE_LIMITED, null, "Update server rate limit reached. Try again later.")
            }
            if (!resp.isSuccessful) {
                return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to check for updates right now.")
            }
            responseEtag = resp.header("ETag")
            val body = resp.body ?: return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to read update information.")
            if (body.contentLength() > MAX_METADATA_BYTES) {
                return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to read update information.")
            }
            val rawBytes = readStreamBounded(body.byteStream(), MAX_METADATA_BYTES)
                ?: return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to read update information.")
            JSONObject(String(rawBytes, Charsets.UTF_8))
        }
        if (releaseJson.optBoolean("draft", true) || releaseJson.optBoolean("prerelease", true)) {
            return UpdateCheckResult(UpdateCheckStatus.UP_TO_DATE, null, "You're up to date.")
        }
        val tagName = releaseJson.optString("tag_name", "").trim()
        if (tagName.isBlank()) {
            return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to read update information.")
        }
        if (!isNewerVersion(tagName, currentVersion)) {
            if (!responseEtag.isNullOrBlank()) {
                prefs.edit()
                    .putString(KEY_ETAG_VERSION, currentVersion)
                    .putString(KEY_ETAG_VALUE, responseEtag)
                    .apply()
                sessionEtag = responseEtag
            }
            pruneStaleUpdates(null)
            return UpdateCheckResult(UpdateCheckStatus.UP_TO_DATE, null, "You're up to date.")
        }
        val cleanVersion = tagName.drop(1)
        val existing = latestStaged
        if (existing != null && existing.version == cleanVersion &&
            isContainedRegularFile(File(existing.apkPath), updatesDirectory())
        ) {
            if (!responseEtag.isNullOrBlank()) {
                sessionEtag = responseEtag
            }
            return UpdateCheckResult(UpdateCheckStatus.AVAILABLE, existing, "Update available.")
        }
        val assets = releaseJson.optJSONArray("assets")
            ?: return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to locate update assets.")
        var apkDownloadUrl: String? = null
        var sumsDownloadUrl: String? = null
        for (i in 0 until assets.length()) {
            val item = assets.optJSONObject(i) ?: continue
            val name = item.optString("name", "")
            val url = item.optString("browser_download_url", "")
            if (name == assetName && isAllowedDownloadUrl(url)) {
                apkDownloadUrl = url
            } else if (name == SHA256SUMS_NAME && isAllowedDownloadUrl(url)) {
                sumsDownloadUrl = url
            }
        }
        if (apkDownloadUrl == null || sumsDownloadUrl == null) {
            return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to locate update assets.")
        }

        val sumsText = downloadSmallText(sumsDownloadUrl)
            ?: return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to verify update checksums.")
        val sumsMap = parseSha256Sums(sumsText)
        val expectedSha = sumsMap[assetName]
            ?: return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to verify update checksums.")

        val updatesDir = updatesDirectory()
        if (!updatesDir.exists()) {
            updatesDir.mkdirs()
        }
        val destFile = File(updatesDir, "cinejoy-$cleanVersion.apk")
        val tempFile = File(updatesDir, "cinejoy-$cleanVersion.tmp")

        if (!isContainedRegularFile(destFile, updatesDir) || !verifyStagedApk(destFile, expectedSha)) {
            notifyManualDownloading(cleanVersion)
            if (tempFile.exists()) {
                tempFile.delete()
            }
            val computedSha = downloadAndHash(apkDownloadUrl, tempFile) ?: run {
                tempFile.delete()
                return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to download update package.")
            }
            if (!constantTimeEquals(computedSha, expectedSha) || !verifyApkSigningMatchesInstalled(tempFile)) {
                tempFile.delete()
                return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Update verification failed.")
            }
            if (destFile.exists()) {
                destFile.delete()
            }
            if (!tempFile.renameTo(destFile)) {
                tempFile.delete()
                return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to stage update package.")
            }
            if (!isContainedRegularFile(destFile, updatesDir)) {
                destFile.delete()
                return UpdateCheckResult(UpdateCheckStatus.ERROR, null, "Unable to stage update package.")
            }
            pruneStaleUpdates(destFile.name)
        }

        if (!responseEtag.isNullOrBlank()) {
            sessionEtag = responseEtag
        }
        val changelog = parseShortChangelog(releaseJson.optString("body", ""))
        appContext
            .getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_STAGED_VERSION, cleanVersion)
            .putString(KEY_STAGED_PATH, destFile.canonicalPath)
            .putString(KEY_STAGED_SHA, expectedSha)
            .apply()

        val staged = StagedUpdateInfo(
            version = cleanVersion,
            apkPath = destFile.canonicalPath,
            sha256 = expectedSha,
            changelog = changelog
        )
        return UpdateCheckResult(UpdateCheckStatus.AVAILABLE, staged, "Update available.")
    }

    private fun openValidatedStream(initialUrl: String, client: OkHttpClient): okhttp3.Response? {
        var currentUrl = initialUrl
        for (hop in 0..MAX_REDIRECTS) {
            if (!isAllowedDownloadUrl(currentUrl)) {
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

    private fun downloadSmallText(url: String): String? {
        val resp = openValidatedStream(url, metadataHttpClient) ?: return null
        return resp.use { r ->
            val body = r.body ?: return null
            if (body.contentLength() > MAX_METADATA_BYTES) return null
            val bytes = readStreamBounded(body.byteStream(), MAX_METADATA_BYTES) ?: return null
            String(bytes, Charsets.UTF_8)
        }
    }

    private fun downloadAndHash(url: String, outputFile: File): String? {
        val resp = openValidatedStream(url, downloadHttpClient) ?: return null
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

    private fun verifyStagedApk(apkFile: File, expectedSha: String): Boolean {
        val actualSha = computeFileSha256(apkFile) ?: return false
        if (!constantTimeEquals(actualSha, expectedSha)) {
            return false
        }
        return verifyApkSigningMatchesInstalled(apkFile)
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
    private fun verifyApkSigningMatchesInstalled(apkFile: File): Boolean {
        return try {
            val pm = appContext.packageManager
            val installedSigs: Array<Signature>
            val archiveSigs: Array<Signature>
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val installedInfo = pm.getPackageInfo(appContext.packageName, PackageManager.GET_SIGNING_CERTIFICATES)
                val archiveInfo = pm.getPackageArchiveInfo(apkFile.absolutePath, PackageManager.GET_SIGNING_CERTIFICATES)
                    ?: return false
                if (archiveInfo.packageName != appContext.packageName) {
                    return false
                }
                installedSigs = installedInfo.signingInfo?.apkContentsSigners ?: return false
                archiveSigs = archiveInfo.signingInfo?.apkContentsSigners ?: return false
            } else {
                val installedInfo = pm.getPackageInfo(appContext.packageName, PackageManager.GET_SIGNATURES)
                val archiveInfo = pm.getPackageArchiveInfo(apkFile.absolutePath, PackageManager.GET_SIGNATURES)
                    ?: return false
                if (archiveInfo.packageName != appContext.packageName) {
                    return false
                }
                installedSigs = installedInfo.signatures ?: return false
                archiveSigs = archiveInfo.signatures ?: return false
            }
            if (installedSigs.isEmpty() || archiveSigs.isEmpty()) {
                return false
            }
            val installedSet = installedSigs.map { it.toByteArray().contentHashCode() to it.toCharsString() }.toSet()
            val archiveSet = archiveSigs.map { it.toByteArray().contentHashCode() to it.toCharsString() }.toSet()
            installedSet == archiveSet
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
