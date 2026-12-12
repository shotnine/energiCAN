package io.github.shotnine.energican

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.mutableStateOf
import androidx.core.content.ContextCompat
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.Notifier
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.ui.Root

object Graph {
    lateinit var model: AppModel
}

class MainActivity : ComponentActivity() {
    val permissionsGranted = mutableStateOf(false)

    private val requestPerms = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        refreshPermissions()
        if (permissionsGranted.value) Graph.model.transport.reconnectLast()
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        Prefs.init(applicationContext)
        Notifier.init(applicationContext)
        Notifier.askPermission = { if (Build.VERSION.SDK_INT >= 33 && !Notifier.allowed) requestNotif.launch(Manifest.permission.POST_NOTIFICATIONS) }
        if (!isModelReady()) {
            // A new process: an ongoing notification left by an earlier run is stale, clear it.
            Notifier.endLive()
            Graph.model = AppModel(applicationContext)
        }
        enableEdgeToEdge()
        refreshPermissions()
        setContent { Root(Graph.model, this) }
    }

    private fun isModelReady() = runCatching { Graph.model; true }.getOrDefault(false)

    override fun onStart() {
        super.onStart()
        Graph.model.inBackground = false
    }

    override fun onStop() {
        super.onStop()
        Graph.model.inBackground = true
    }

    override fun onResume() {
        super.onResume()
        refreshPermissions()
        if (permissionsGranted.value) {
            Graph.model.transport.refreshAdapterState()
            Graph.model.transport.reconnectLast()
        }
    }

    /** Settings → Screen: "portrait", "auto" (follows the phone's auto-rotate) or "landscape". */
    fun setOrientation(mode: String) {
        requestedOrientation = when (mode) {
            "auto" -> android.content.pm.ActivityInfo.SCREEN_ORIENTATION_USER
            "landscape" -> android.content.pm.ActivityInfo.SCREEN_ORIENTATION_USER_LANDSCAPE
            else -> android.content.pm.ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
        }
    }

    fun setStatusBarHidden(hidden: Boolean) {
        val c = androidx.core.view.WindowCompat.getInsetsController(window, window.decorView)
        c.systemBarsBehavior = androidx.core.view.WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        val bars = androidx.core.view.WindowInsetsCompat.Type.statusBars()
        if (hidden) c.hide(bars) else c.show(bars)
    }

    fun setKeepScreenOn(on: Boolean) {
        if (on) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private val needed: Array<String>
        get() = if (Build.VERSION.SDK_INT >= 31)
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    private fun refreshPermissions() {
        permissionsGranted.value = needed.all { ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED }
    }

    fun askPermissions() = requestPerms.launch(needed)

    fun hasLocation() = ContextCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private val requestNotif = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

    private val requestLocation = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}
    fun askLocation() = requestLocation.launch(Manifest.permission.ACCESS_FINE_LOCATION)
}
