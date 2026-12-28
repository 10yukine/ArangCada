package ph.calamba.arangcada

// Plain JVM clock checks: no Android device, Gradle, location or network.
// From android/: kotlinc app/src/main/kotlin/ph/calamba/arangcada/TripLocationLease.kt \
//   qa/TripLocationLeaseChecks.kt -include-runtime -d /tmp/arangcada-lease.jar
// java -jar /tmp/arangcada-lease.jar
fun main() {
    val grace = 15L * 60 * 1000
    val start = 1_234L
    val first = TripLocationLease(start)
    check(first.remaining(start) == grace)
    check(first.remaining(start + grace - 1) == 1L)
    check(first.remaining(start + grace) == 0L)
    check(!first.confirm(start + grace))
    check(first.remaining(start + grace * 3) == 0L)
    check(!first.confirm(start + grace * 3))
    val active = TripLocationLease(start)
    val firstUpload = start + 3_241
    val lastUpload = firstUpload + 4_000
    check(active.confirm(firstUpload))
    check(active.confirm(lastUpload))
    check(active.remaining(start + grace) == lastUpload - start)
    check(active.remaining(lastUpload + grace - 1) == 1L)
    check(!active.confirm(lastUpload + grace))
    check(first.remaining(lastUpload + grace) == 0L)
    println("12/12 trip lease clock checks passed")
}
