package pk.cinejoy.tv

import android.content.pm.PackageManager
import org.junit.Assert.assertEquals
import org.junit.Test

class ArchiveSignerTest {

    @Suppress("DEPRECATION")
    @Test
    fun android9And10AreAskedForTheSignerInTheOldWayToo() {
        val flags = GitHubUpdater.ARCHIVE_SIGNER_FLAGS
        assertEquals(PackageManager.GET_SIGNATURES, flags and PackageManager.GET_SIGNATURES)
        assertEquals(PackageManager.GET_SIGNING_CERTIFICATES, flags and PackageManager.GET_SIGNING_CERTIFICATES)
    }
}
