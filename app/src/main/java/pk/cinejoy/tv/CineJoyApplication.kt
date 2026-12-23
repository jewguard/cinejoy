package pk.cinejoy.tv

import android.app.Application
import android.content.ComponentCallbacks2
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.os.Process
import java.net.InetAddress
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.system.exitProcess

class CineJoyApplication : Application() {

    companion object {
        const val HOME_URL = "https://cinejoy.pk"
        private const val PREFS_NAME = "cinejoy_recovery_state"
        private const val KEY_LAST_URL = "last_url"
        private const val KEY_LAST_CRASH_AT = "last_crash_at"
        private const val CRASH_COOLDOWN_MS = 4000L

        fun saveLastUrl(prefs: SharedPreferences, url: String?) {
            if (url.isNullOrBlank() || url == "about:blank") {
                return
            }
            if (!AdBlockerFilter.isCineJoyHttpsUrl(url)) {
                return
            }
            try {
                prefs.edit().putString(KEY_LAST_URL, url).apply()
            } catch (_: Throwable) {
            }
        }

        fun saveLastUrl(context: Context, url: String?) {
            try {
                val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                saveLastUrl(prefs, url)
            } catch (_: Throwable) {
            }
        }

        fun clearRecoveryUrl(prefs: SharedPreferences) {
            try {
                prefs.edit().remove(KEY_LAST_URL).apply()
            } catch (_: Throwable) {
            }
        }

        fun clearRecoveryUrl(context: Context) {
            try {
                val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                clearRecoveryUrl(prefs)
            } catch (_: Throwable) {
            }
        }

        fun consumeRecoveryUrl(prefs: SharedPreferences): String {
            return try {
                val saved = prefs.getString(KEY_LAST_URL, null)
                prefs.edit().remove(KEY_LAST_URL).apply()
                if (!saved.isNullOrBlank() && AdBlockerFilter.isCineJoyHttpsUrl(saved)) {
                    saved
                } else {
                    HOME_URL
                }
            } catch (_: Throwable) {
                HOME_URL
            }
        }

        fun isRepeatCrash(nowMs: Long, lastCrashMs: Long): Boolean {
            val sinceLast = nowMs - lastCrashMs
            return lastCrashMs > 0L && sinceLast in 0L until CRASH_COOLDOWN_MS
        }

        fun consumeRecoveryUrl(context: Context): String {
            return try {
                val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                consumeRecoveryUrl(prefs)
            } catch (_: Throwable) {
                HOME_URL
            }
        }
    }

    private val isRecovering = AtomicBoolean(false)
    private var previousCrashHandler: Thread.UncaughtExceptionHandler? = null

    override fun onCreate() {
        super.onCreate()
        installUncaughtExceptionHandler()
        prewarmScriptsAsync()
        prewarmDnsAsync()
    }

    private fun prewarmScriptsAsync() {
        try {
            Thread({
                try {
                    SpatialNavigationEngine.prewarmScripts()
                } catch (_: Throwable) {
                }
            }, "CineJoyScriptWarm").apply {
                isDaemon = true
            }.start()
        } catch (_: Throwable) {
        }
    }

    private fun prewarmDnsAsync() {
        val homeHosts = arrayOf(
            "cinejoy.pk",
            "api.themoviedb.org",
            "image.tmdb.org",
            "lists2.wing.st",
            "server2.wing.st",
            "fonts.gstatic.com"
        )
        val watchHosts = arrayOf(
            "api2.wing.st",
            "imdb2.wing.st",
            "subs2.wing.st",
            "recaps.wing.st",
            "trailers.wing.st",
            "api.introdb.app",
            "api.theintrodb.org",
            "erebus.cursed.st",
            "nebula.bright67.online"
        )
        try {
            val executor = Executors.newFixedThreadPool(4) { runnable ->
                Thread({
                    try {
                        Process.setThreadPriority(Process.THREAD_PRIORITY_BACKGROUND)
                    } catch (_: Throwable) {
                    }
                    runnable.run()
                }, "CineJoyDnsWarm").apply {
                    isDaemon = true
                    priority = Thread.MIN_PRIORITY
                }
            }
            for (host in homeHosts) {
                executor.execute {
                    try {
                        InetAddress.getByName(host)
                    } catch (_: Throwable) {
                    }
                }
            }
            for (host in watchHosts) {
                executor.execute {
                    try {
                        InetAddress.getByName(host)
                    } catch (_: Throwable) {
                    }
                }
            }
            executor.shutdown()
        } catch (_: Throwable) {
        }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= ComponentCallbacks2.TRIM_MEMORY_BACKGROUND) {
            ResilientNetworkClient.evictIdleConnectionsIfInitialized()
        }
    }

    private fun installUncaughtExceptionHandler() {
        previousCrashHandler = Thread.getDefaultUncaughtExceptionHandler()
        Thread.setDefaultUncaughtExceptionHandler { thread, throwable ->
            recoverSilently(thread, throwable)
        }
    }

    private fun shouldRelaunchNow(): Boolean {
        return try {
            val prefs = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val now = System.currentTimeMillis()
            val lastCrash = prefs.getLong(KEY_LAST_CRASH_AT, 0L)
            if (isRepeatCrash(now, lastCrash)) {
                prefs.edit().remove(KEY_LAST_URL).commit()
                false
            } else {
                prefs.edit().putLong(KEY_LAST_CRASH_AT, now).commit()
                true
            }
        } catch (_: Throwable) {
            true
        }
    }

    private fun relaunchMainActivity() {
        try {
            val restartIntent = Intent(applicationContext, MainActivity::class.java).apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TASK or
                        Intent.FLAG_ACTIVITY_NO_ANIMATION
                )
            }
            startActivity(restartIntent)
        } catch (_: Throwable) {
        }
    }

    private fun recoverSilently(thread: Thread, throwable: Throwable) {
        if (!isRecovering.compareAndSet(false, true)) {
            return
        }
        if (shouldRelaunchNow()) {
            relaunchMainActivity()
            try {
                Thread.sleep(150L)
            } catch (_: Throwable) {
            }
            Process.killProcess(Process.myPid())
            exitProcess(0)
        }
        val prev = previousCrashHandler
        if (prev != null) {
            prev.uncaughtException(thread, throwable)
        } else {
            Process.killProcess(Process.myPid())
            exitProcess(0)
        }
    }
}
