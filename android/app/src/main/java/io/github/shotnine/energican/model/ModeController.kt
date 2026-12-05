package io.github.shotnine.energican.model

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.TxFrame
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Sets the ride map (0x81) and regen level (0x82), and checks the bike's 0x109 broadcast afterwards. */
class ModeController(private val model: AppModel) {
    val enabledPref = Prefs.bool("modeControlsEnabled", false)
    val allowWhileMovingPref = Prefs.bool("modeChangeWhileMoving", false)
    var status by mutableStateOf<String?>(null); private set
    var working by mutableStateOf(false); private set

    val available get() = enabledPref.value || model.charging.demoMode
    val parked get() = (model.currentSpeedKmh ?: Double.POSITIVE_INFINITY) < 1

    suspend fun setRide(map: Int) = set("Ride mode", 0x81, map, RideModes.rideName(map)) { it.rideMap }
    suspend fun setRegen(level: Int) = set("Regen", 0x82, level, RideModes.regenName(level)) { it.regenMap }

    private suspend fun set(kind: String, commandId: Int, value: Int, name: String, read: (RideModes) -> Int?) {
        if (!available) { status = "Turn on mode controls in Settings first."; return }
        if (!model.dashboardStreaming && model.demo == null) { status = "Tap Go live first, so the app can see the bike switch."; return }
        if (!allowWhileMovingPref.value) {
            if (model.currentSpeedKmh == null) { status = "No speed reading yet, so I can't tell the bike is stopped."; return }
            if (!parked) { status = "Stop the bike to change modes, or allow it in Settings."; return }
        }
        if (value !in 0..3 || working) return
        if (read(model.rideModes) == value) { status = null; return }
        working = true
        try {
            status = "Switching to $name…"
            val frame = TxFrame(0x120, listOf(commandId, 0xFF, value, 0, 0, 0, 0, 0))
            try {
                if (model.charging.sendCommand("$kind → $name", listOf(frame)) == null) {
                    status = "Busy with another command; try again."; return
                }
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                status = "$kind change failed: ${e.message}"; return
            }
            repeat(30) {
                if (read(model.rideModes) == value) {
                    val ok = "$kind: $name ✓"
                    status = ok
                    model.scope.launch { delay(3000); if (status == ok) status = null }
                    return
                }
                delay(200)
            }
            status = "The bike didn't switch to $name. It may not accept this from the OBD port; use the bike's buttons."
        } finally {
            working = false
        }
    }
}
