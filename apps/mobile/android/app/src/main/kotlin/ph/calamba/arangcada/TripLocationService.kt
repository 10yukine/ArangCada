package ph.calamba.arangcada

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Main-thread only. Retain the engine, never the Activity. The existing Dart
// publisher owns permission checks, the authenticated client and the GPS loop.
internal class TripLocationHost(
    private val app: Context,
    val engine: FlutterEngine,
) {
    companion object {
        const val LAUNCH = "launch"
        private const val START_TIMEOUT_MS = 10_000L
        private var nextLaunch = 0L
        var retained: TripLocationHost? = null
            private set
    }

    // A reattached engine can briefly have callbacks from the old Activity.
    // Retain an identity token, not an Activity or its window/view.
    private var activity: Any? = null
    private val attached get() = activity != null
    var visible = false
        private set

    fun attach(token: Any) {
        activity = token
        visible = false
    }

    fun show(token: Any, value: Boolean) {
        if (activity !== token || visible == value) return
        visible = value
        service?.visibilityChanged()
    }

    fun detach(token: Any) {
        if (activity !== token) return
        show(token, false)
        activity = null
    }

    fun shouldDestroyWith(token: Any) =
        retained !== this && (activity == null || activity === token)

    private val channel = MethodChannel(
        engine.dartExecutor.binaryMessenger, "ph.calamba.arangcada/trip_location"
    )
    private val main = Handler(Looper.getMainLooper())
    private val startTimeout = Runnable { finish() }
    private var generation: Int? = null
    private var launch: Long = 0L
    private var startDeadline = 0L
    private var pending: MethodChannel.Result? = null
    private var service: TripLocationService? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.arguments as? Int
            if (id == null) {
                result.notImplemented()
            } else when (call.method) {
                "start" -> start(id, result)
                "check" -> result.success(generation == id && service?.canShare() == true)
                "renew" -> result.success(generation == id && service?.confirmUpload() == true)
                "stop" -> {
                    if (generation == id) finish()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start(id: Int, result: MethodChannel.Result) {
        if (!visible || !attached || retained != null || !tripLocationAllowed(app)) {
            result.success(false)
            return
        }
        generation = id
        // Unlike a Dart generation, a process-local launch never collides
        // when a new FlutterEngine replaces a previously destroyed engine.
        launch = ++nextLaunch
        pending = result
        startDeadline = SystemClock.elapsedRealtime() + START_TIMEOUT_MS
        retained = this
        main.postDelayed(startTimeout, START_TIMEOUT_MS)
        try {
            ContextCompat.startForegroundService(app, Intent(app, TripLocationService::class.java)
                .putExtra(LAUNCH, launch))
            // Do not reply true until Android actually promotes this service.
        } catch (_: RuntimeException) {
            finish()
        }
    }

    fun expects(token: Long) = retained === this && generation != null && launch == token

    fun canPromote(token: Long): Boolean {
        if (!expects(token)) return false
        // Handler delays use uptime; an off-screen device may have slept.
        if (pending != null && SystemClock.elapsedRealtime() >= startDeadline) {
            finish()
            return false
        }
        return true
    }

    fun promoted(instance: TripLocationService, token: Long) {
        if (!canPromote(token)) return
        service = instance
        main.removeCallbacks(startTimeout)
        val reply = pending
        pending = null
        reply?.success(true)
    }

    fun ended(token: Long) {
        if (!expects(token)) return
        val id = generation
        finish()
        channel.invokeMethod("stopped", id)
    }

    private fun finish() {
        if (generation == null) return
        generation = null
        if (retained === this) retained = null
        main.removeCallbacks(startTimeout)
        val reply = pending
        pending = null
        service?.releaseTrip()
        service = null
        app.stopService(Intent(app, TripLocationService::class.java))
        reply?.success(false)
        if (!attached) {
            // Let the channel event/reply complete before tearing down Dart.
            main.post { if (!attached && retained !== this) engine.destroy() }
        }
    }
}

private const val CHANNEL = "driver_trip_location"

private fun tripLocationAllowed(context: Context): Boolean = try {
    locationAndNotificationAllowed(context)
} catch (_: SecurityException) {
    false
}

private fun locationAndNotificationAllowed(context: Context): Boolean {
    if (ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION)
        != PackageManager.PERMISSION_GRANTED) return false
    val location = context.getSystemService(LocationManager::class.java) ?: return false
    if (!LocationManagerCompat.isLocationEnabled(location)) return false
    // Android 13+ can run an FGS without a notification in the drawer. That
    // is not the visible location-sharing experience promised to the driver.
    if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return false
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return false
        if (manager.getNotificationChannel(CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE)
            return false
    }
    return true
}

class TripLocationService : Service() {
    private companion object {
        const val NOTIFICATION = 44217
        const val LOCK_REFRESH_MS = 60_000L
    }

    private val handler = Handler(Looper.getMainLooper())
    private val expire = Runnable { checkDeadline() }
    private var owner: TripLocationHost? = null
    private var launch = 0L
    private var lease: TripLocationLease? = null
    private var lock: PowerManager.WakeLock? = null
    private var lockUntil = 0L

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val token = intent?.getLongExtra(TripLocationHost.LAUNCH, 0L) ?: 0L
        val host = TripLocationHost.retained
        if (host == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        // A queued old start must never promote, renew or stop a later trip.
        if (!host.canPromote(token) || (lease != null && launch == token)) return START_NOT_STICKY
        releaseTrip()
        owner = host
        launch = token
        try {
            val notification = notification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(NOTIFICATION, notification)
            }
            if (!tripLocationAllowed(this)) {
                host.ended(token)
            } else {
                lease = TripLocationLease(SystemClock.elapsedRealtime())
                checkDeadline()
                if (lease != null) host.promoted(this, token)
            }
        } catch (_: RuntimeException) {
            // Permission or visibility may have changed since the request.
            host.ended(token)
        }
        // A killed process has no verified trip or session. Restore via the app.
        return START_NOT_STICKY
    }

    // A delayed timer/event is not permission to read or send a fresh fix.
    // Reads of the lease never extend it.
    fun canShare(): Boolean {
        val current = lease ?: return false
        if (current.remaining(SystemClock.elapsedRealtime()) <= 0 || !tripLocationAllowed(this)) {
            owner?.ended(launch)
            return false
        }
        return true
    }

    fun confirmUpload(): Boolean {
        val now = SystemClock.elapsedRealtime()
        val current = lease ?: return false
        if (!tripLocationAllowed(this) || !current.confirm(now)) {
            owner?.ended(launch)
            return false
        }
        updateWakeLock(now)
        // The already-scheduled check reads the latest deadline when it fires.
        return true
    }

    fun visibilityChanged() {
        if (lease == null) return
        checkDeadline()
    }

    private fun checkDeadline() {
        handler.removeCallbacks(expire)
        val now = SystemClock.elapsedRealtime()
        val remaining = lease?.remaining(now) ?: return
        if (remaining <= 0L || !tripLocationAllowed(this)) {
            owner?.ended(launch)
            return
        }
        // Also detect a channel disabled while disconnected. Checking the
        // elapsed clock on each callback prevents late callbacks reviving GPS.
        handler.postDelayed(expire, minOf(remaining, LOCK_REFRESH_MS))
        updateWakeLock(now)
    }

    private fun updateWakeLock(now: Long) {
        val remaining = lease?.remaining(now) ?: 0L
        if (owner?.visible != false || remaining <= 0L) {
            releaseLock()
            return
        }
        val until = now + remaining
        val power = getSystemService(PowerManager::class.java) ?: return
        val held = lock ?: power.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK, "ArangCada:TripLocation"
        ).also {
            it.setReferenceCounted(false)
            lock = it
        }
        if (held.isHeld && until - lockUntil < LOCK_REFRESH_MS && lockUntil - now > LOCK_REFRESH_MS) return
        // Bounded by the last confirmed trip write. Never keep a visible UI awake.
        held.acquire(remaining)
        lockUntil = until
    }

    private fun releaseLock() {
        lock?.let { if (it.isHeld) it.release() }
        lock = null
        lockUntil = 0L
    }

    fun releaseTrip() {
        lease = null
        handler.removeCallbacks(expire)
        releaseLock()
        owner = null
    }

    override fun onDestroy() {
        val host = owner
        val token = launch
        releaseTrip()
        stopForeground(STOP_FOREGROUND_REMOVE)
        host?.ended(token)
        super.onDestroy()
    }

    private fun notification(): Notification {
        val openTrip = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java)?.createNotificationChannel(
                NotificationChannel(CHANNEL, "Trip location", NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, CHANNEL)
        } else {
            Notification.Builder(this).setPriority(Notification.PRIORITY_LOW)
        }
        return builder
            .setSmallIcon(android.R.drawable.ic_menu_mylocation)
            .setContentTitle("ArangCada trip GPS")
            .setContentText("Sharing your location for this ride. Tap to return.")
            .setContentIntent(openTrip)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .build()
    }
}
