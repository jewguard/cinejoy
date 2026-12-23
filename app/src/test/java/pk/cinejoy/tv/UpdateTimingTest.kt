package pk.cinejoy.tv

import android.content.Context
import android.content.ContextWrapper
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class UpdateTimingTest {

    @Test
    fun returningToTheAppWaitsForTheRestOfTheInterval() {
        val now = 1_800_000_000_000L
        val interval = GitHubUpdater.UPDATE_CHECK_INTERVAL_MS
        val first = GitHubUpdater.UPDATE_INITIAL_CHECK_DELAY_MS
        assertEquals(first, GitHubUpdater.firstCheckDelayMs(now, 0L))
        assertEquals(first, GitHubUpdater.firstCheckDelayMs(now, now + 5_000L))
        assertEquals(interval - 60_000L, GitHubUpdater.firstCheckDelayMs(now, now - 60_000L))
        assertEquals(first, GitHubUpdater.firstCheckDelayMs(now, now - interval - 1L))
        assertEquals(first, GitHubUpdater.firstCheckDelayMs(now, now - interval + 100L))
    }

    @Test
    fun updateDownloadsAreNotCutOffOnSlowWifi() {
        val dir = Files.createTempDirectory("cj-timing").toFile()
        try {
            val context = object : ContextWrapper(null) {
                override fun getApplicationContext(): Context = this
                override fun getFilesDir(): File = dir
                override fun getPackageName(): String = "pk.cinejoy.tv"
            }
            val updater = GitHubUpdater(context, "1.0.7", "cinejoy-firestick.apk")
            val client = updater.apkDownloadClient()
            assertTrue(client.callTimeoutMillis >= 30 * 60 * 1000)
            assertEquals(30_000, client.readTimeoutMillis)
            updater.shutdown()
        } finally {
            dir.deleteRecursively()
        }
    }
}
