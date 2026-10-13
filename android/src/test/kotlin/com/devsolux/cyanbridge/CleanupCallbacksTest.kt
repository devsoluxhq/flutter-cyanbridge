package com.devsolux.cyanbridge
import org.junit.Assert.*
import org.junit.Test

class CleanupCallbacksTest {
    @Test fun closingAndAlreadyClosedCallersAllObserveOneResult() {
        val cleanup = CleanupCallbacks(); val error = java.io.IOException("network lost")
        val replies = mutableListOf<Throwable?>()
        cleanup.onComplete { replies.add(it) }
        // A network owner's failure callback re-enters close before the first close returns.
        cleanup.onComplete { replies.add(it); cleanup.onComplete { nested -> replies.add(nested) } }
        cleanup.complete(error); cleanup.complete(null)
        cleanup.onComplete { replies.add(it) }
        assertEquals(4,replies.size); assertTrue(replies.all { it === error })
    }
}
