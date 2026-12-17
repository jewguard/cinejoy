package pk.cinejoy.tv

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RepeatKeyGateTest {

    @Test
    fun firstPressAlwaysGoesThrough() {
        val gate = RepeatKeyGate()
        assertTrue(gate.tryAcquire(false, 1_000L))
        // A fresh press is never dropped, even while the last one is still running.
        assertTrue(gate.tryAcquire(false, 1_010L))
    }

    @Test
    fun heldKeyWaitsForThePreviousStep() {
        val gate = RepeatKeyGate(maxWaitMs = 400L)
        assertTrue(gate.tryAcquire(false, 1_000L))
        assertFalse(gate.tryAcquire(true, 1_050L))
        assertFalse(gate.tryAcquire(true, 1_399L))
        gate.release()
        assertTrue(gate.tryAcquire(true, 1_420L))
    }

    @Test
    fun heldKeyIsNotStuckIfThePageNeverAnswers() {
        val gate = RepeatKeyGate(maxWaitMs = 400L)
        assertTrue(gate.tryAcquire(true, 1_000L))
        assertFalse(gate.tryAcquire(true, 1_200L))
        assertTrue(gate.tryAcquire(true, 1_400L))
    }

    @Test
    fun clockGoingBackwardsDoesNotBlockKeys() {
        val gate = RepeatKeyGate(maxWaitMs = 400L)
        assertTrue(gate.tryAcquire(true, 5_000L))
        assertTrue(gate.tryAcquire(true, 4_000L))
    }
}
