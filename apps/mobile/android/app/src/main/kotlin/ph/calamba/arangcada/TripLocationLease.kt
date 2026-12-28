package ph.calamba.arangcada

/** One generation only. Caller supplies elapsed (not wall-clock) time. */
internal class TripLocationLease(startedAt: Long) {
    companion object {
        const val GRACE_MS = 15 * 60 * 1000L
    }

    private var deadline = startedAt + GRACE_MS

    fun remaining(now: Long): Long = (deadline - now).coerceAtLeast(0L)

    /** Only called after the trip-scoped location RPC actually succeeded. */
    fun confirm(now: Long): Boolean {
        if (remaining(now) == 0L) return false // Never resurrect a lapsed trip.
        deadline = now + GRACE_MS
        return true
    }
}
