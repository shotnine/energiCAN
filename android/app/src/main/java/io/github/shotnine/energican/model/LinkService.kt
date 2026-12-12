package io.github.shotnine.energican.model

import android.Manifest
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.IBinder
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/**
 * Keeps energiCAN running while it's linked to the bike and another app is on screen (Android's
 * counterpart of the iPhone app's Bluetooth background mode and state restoration): a foreground
 * service of type connectedDevice, plus location while a ride is being recorded so its GPS track
 * keeps going. Its notification is the ongoing range notification's slot ("Connected to the bike"
 * when that one is off).
 *
 * Started from the app's refresh while energiCAN is on screen (Android doesn't let a background app
 * start one), once a dongle link is wanted; it stays through reconnects (ignition cycles) and stops
 * when the rider disconnects or exits.
 */
class LinkService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val location = intent?.getBooleanExtra(EXTRA_LOCATION, false) == true && hasLocation(this)
        var types = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
        if (location) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
        val ok = runCatching {
            ServiceCompat.startForeground(this, Notifier.LIVE_ID, Notifier.liveNotification(), types)
        }.isSuccess
        if (!ok) { running = false; stopSelf(); return START_NOT_STICKY }
        running = true
        withLocation = location
        // A shown range notification is redrawn over the base one.
        Notifier.redrawLive()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        running = false
        withLocation = false
        super.onDestroy()
    }

    companion object {
        private const val EXTRA_LOCATION = "location"
        @Volatile var running = false; private set
        private var withLocation = false

        private fun hasLocation(c: Context) =
            ContextCompat.checkSelfPermission(c, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

        /** From the refresh: starts, updates or stops the service to match what's wanted. */
        fun sync(context: Context, wanted: Boolean, location: Boolean, foreground: Boolean) {
            if (!wanted) {
                if (running) { running = false; context.stopService(Intent(context, LinkService::class.java)) }
                return
            }
            val loc = location && hasLocation(context)
            // Starting it, or adding location to it, only works with the app on screen.
            if (!foreground) return
            if (running && loc == withLocation) return
            val i = Intent(context, LinkService::class.java).putExtra(EXTRA_LOCATION, loc)
            runCatching { ContextCompat.startForegroundService(context, i) }.onSuccess { running = true; withLocation = loc }
        }
    }
}
