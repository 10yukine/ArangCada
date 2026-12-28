package ph.calamba.arangcada

import android.content.Context
import android.content.pm.ActivityInfo
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.view.View
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private val activityToken = Any()
    private var tripHost: TripLocationHost? = null

    // Reopening after a swipe attaches to the original signed-in isolate.
    override fun provideFlutterEngine(context: Context): FlutterEngine? =
        TripLocationHost.retained?.engine

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        tripHost = (TripLocationHost.retained?.takeIf { it.engine === flutterEngine }
            ?: TripLocationHost(applicationContext, flutterEngine)).also { it.attach(activityToken) }
    }

    override fun shouldDestroyEngineWithHost(): Boolean =
        tripHost?.shouldDestroyWith(activityToken) ?: true

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        tripHost?.detach(activityToken)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onStart() {
        super.onStart()
        tripHost?.show(activityToken, true)
    }

    override fun onStop() {
        tripHost?.show(activityToken, false)
        super.onStop()
    }

    private fun applyEdgeToEdge() {
        WindowCompat.setDecorFitsSystemWindows(window, false)
        window.statusBarColor = Color.TRANSPARENT
        window.navigationBarColor = Color.TRANSPARENT

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }

        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = (
            View.SYSTEM_UI_FLAG_LAYOUT_STABLE
            or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
            or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
        )

        val controller = WindowCompat.getInsetsController(window, window.decorView)
        controller.isAppearanceLightNavigationBars = true
        controller.isAppearanceLightStatusBars = true
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Lock regular phones (< 600dp smallest width) to portrait while
        // allowing tablets (>= 600dp) to rotate freely.
        if (resources.configuration.smallestScreenWidthDp < 600) {
            requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
        applyEdgeToEdge()
        window.decorView.setOnApplyWindowInsetsListener { _, insets ->
            applyEdgeToEdge()
            insets
        }
    }

    override fun onPostResume() {
        super.onPostResume()
        applyEdgeToEdge()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            applyEdgeToEdge()
        }
    }
}
