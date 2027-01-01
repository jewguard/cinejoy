package com.gurustream.app

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.net.Uri
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Checks GitHub Releases for a newer signed APK and offers to open its download link.
 * The download is never installed silently; the user always confirms in the browser.
 */
object UpdateChecker {

    // Repository that publishes the GuruStream releases.
    const val GITHUB_REPO = "Antisocialdude/GuruStreamm"
    const val ASSET_NAME = "gurustreams-android.apk"

    private data class Release(val tag: String, val apkUrl: String, val pageUrl: String)

    fun checkInBackground(activity: Activity) {
        Thread {
            val release = runCatching { fetchLatest() }.getOrNull() ?: return@Thread
            if (!isNewer(release.tag, BuildConfig.VERSION_NAME)) return@Thread
            activity.runOnUiThread {
                if (activity.isFinishing) return@runOnUiThread
                AlertDialog.Builder(activity)
                    .setTitle("GuruStream ${release.tag} is available")
                    .setMessage("Download the new version and install it over this one.")
                    .setPositiveButton("Download") { _, _ ->
                        activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(release.apkUrl)))
                    }
                    .setNegativeButton("Later", null)
                    .show()
            }
        }.start()
    }

    private fun fetchLatest(): Release? {
        val connection = URL("https://api.github.com/repos/$GITHUB_REPO/releases/latest")
            .openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 10_000
            connection.readTimeout = 10_000
            connection.setRequestProperty("Accept", "application/vnd.github+json")
            connection.setRequestProperty("User-Agent", "GuruStream-Android")
            if (connection.responseCode != 200) return null
            val json = JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
            val tag = json.optString("tag_name")
            val assets = json.optJSONArray("assets") ?: return null
            for (i in 0 until assets.length()) {
                val asset = assets.getJSONObject(i)
                val url = asset.optString("browser_download_url")
                if (asset.optString("name") == ASSET_NAME && url.startsWith("https://github.com/")) {
                    return Release(tag, url, json.optString("html_url"))
                }
            }
            return null
        } finally {
            connection.disconnect()
        }
    }

    internal fun isNewer(tag: String, current: String): Boolean {
        val candidate = parse(tag) ?: return false
        val installed = parse(current) ?: return false
        for (i in 0 until 3) {
            if (candidate[i] != installed[i]) return candidate[i] > installed[i]
        }
        return false
    }

    private fun parse(version: String): IntArray? {
        val parts = version.trim().removePrefix("v").split('.')
        if (parts.size != 3) return null
        val numbers = parts.map { it.toIntOrNull() ?: return null }
        return numbers.toIntArray()
    }
}
