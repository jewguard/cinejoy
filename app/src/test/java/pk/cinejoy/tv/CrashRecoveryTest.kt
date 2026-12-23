package pk.cinejoy.tv

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class CrashRecoveryTest {
    @Test
    fun aClockThatWentBackStillLetsTheAppComeBackAfterACrash() {
        val lastCrash = 1_800_000_000_000L
        assertTrue(CineJoyApplication.isRepeatCrash(lastCrash, lastCrash))
        assertTrue(CineJoyApplication.isRepeatCrash(lastCrash + 3_999L, lastCrash))
        assertFalse(CineJoyApplication.isRepeatCrash(lastCrash + 4_000L, lastCrash))
        assertFalse(CineJoyApplication.isRepeatCrash(lastCrash - 1L, lastCrash))
        assertFalse(CineJoyApplication.isRepeatCrash(lastCrash - 86_400_000L, lastCrash))
        assertFalse(CineJoyApplication.isRepeatCrash(1_000L, 0L))
    }
}
