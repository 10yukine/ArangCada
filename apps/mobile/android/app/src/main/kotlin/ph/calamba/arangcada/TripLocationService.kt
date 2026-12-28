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
        var retained: TripLocationHost? = null
            private set
    }

    var attached = false
    var visible = false
        set(value) {
            field = value
            service?.updateWakeLock()
        }

    private val channel = MethodChannel(
        engine.dartExecutor.binaryMessenger, "ph.calamba.arangcada/trip_location"
    )
    private var generation: Int? = null
    private var service: TripLocationService? = null

    init {
        channel.setMethodCallHandler { call, result ->
            val id = call.arguments as? Int
            if (id == null) {
                result.notImplemented()
            } else when (call.method) {
                "start" -> result.success(start(id))
                "renew" -> {
                    if (generation == id) service?.renew()
                    result.success(generation == id)
                }
                "stop" -> {
                    if (generation == id) finish()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun start(id: Int): Boolean {
        if (!visible || !attached || retained != null) return false
        if (ContextCompat.checkSelfPermission(app, Manifest.permission.ACCESS_FINE_LOCATION)
            != PackageManager.PERMISSION_GRANTED) return false
        val manager = app.getSystemService(LocationManager::class.java)
        if (manager == null || !LocationManagerCompat.isLocationEnabled(manager)) return false
        generation = id
        retained = this
        return try {
            ContextCompat.startForegroundService(app, Intent(app, TripLocationService::class.java))
            true
        } catch (_: RuntimeException) {
            // Android can deny launch if the screen locks during acceptance.
            finish()
            false
        }
    }

    fun connected(instance: TripLocationService) {
        service = instance
    }

    fun ended(instance: TripLocationService) {
        if (service !== instance) return
        val id = generation
        service = null
        finish()
        channel.invokeMethod("stopped", id)
    }

    private fun finish() {
        generation = null
        if (retained === this) retained = null
        service = null
        app.stopService(Intent(app, TripLocationService::class.java))
        if (!attached) {
            // Let the pending channel reply finish before tearing down Dart.
            Handler(Looper.getMainLooper()).post {
                if (!attached && retained !== this) engine.destroy()
            }
        }
    }
}

class TripLocationService : Service() {
    private companion object {
        const val CHANNEL = "driver_trip_location"
        const val NOTIFICATION = 44217
        // Allow a coverage gap, but never hold GPS indefinitely if the server
        // stops confirming that this driver is still on the trip.
        const val GRACE_MS = 15 * 60 * 1000L
    }

    private val handler = Handler(Looper.getMainLooper())
    private val expire = Runnable { stopSelf() }
    private var owner: TripLocationHost? = null
    private var lock: PowerManager.WakeLock? = null
    private var expiresAt = 0L

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val host = TripLocationHost.retained
        if (host == null) {
            stopSelf(startId)
            return START_NOT_STICKY
        }
        owner = host
        host.connected(this)
        try {
            val notification = notification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
            } else {
                startForeground(NOTIFICATION, notification)
            }
            renew()
        } catch (_: RuntimeException) {
            // Permission or visibility may have changed after the start request.
            stopSelf(startId)
        }
        // A killed process has no verified trip or session. Restore via the app.
        return START_NOT_STICKY
    }

    fun renew() {
        val now = SystemClock.elapsedRealtime()
        if (expiresAt - now > GRACE_MS - 60_000L) return
        expiresAt = now + GRACE_MS
        handler.removeCallbacks(expire)
        handler.postDelayed(expire, GRACE_MS)
        updateWakeLock()
    }

    fun updateWakeLock() {
        val remaining = expiresAt - SystemClock.elapsedRealtime()
        if (owner?.visible != false || remaining <= 0L) {
            releaseLock()
            return
        }
        val power = getSystemService(PowerManager::class.java) ?: return
        val held = lock ?: power.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK, "ArangCada:TripLocation"
        ).also {
            it.setReferenceCounted(false)
            lock = it
        }
        // Only keep the CPU awake when the trip UI is off screen.
        held.acquire(remaining)
    }

    private fun releaseLock() {
        lock?.let { if (it.isHeld) it.release() }
        lock = null
    }

    override fun onDestroy() {
        handler.removeCallbacks(expire)
        releaseLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        owner?.ended(this)
        owner = null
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
