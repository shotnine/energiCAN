package io.github.shotnine.energican.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Lock
import androidx.compose.material3.Icon
import androidx.compose.ui.Alignment
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import io.github.shotnine.energican.model.ABRPUploader
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.Prefs
import java.text.DateFormat
import java.util.Date

/** Settings → ABRP live data: token, API key, options and what was last sent. */
@Composable
fun ABRPScreen(model: AppModel, onBack: () -> Unit) {
    var enabled by Prefs.bool("abrp.enabled", false)
    var token by Prefs.string("abrp.token", "")
    var apiKey by Prefs.string("abrp.apiKey", "")
    var sendGPS by Prefs.bool("abrp.gps", true)
    var carModel by Prefs.string("abrp.carModel", "")
    var adjustedSoc by Prefs.bool("abrp.adjustedSOC", false)
    var sendDemo by Prefs.bool("abrp.sendDemo", false)
    var showButton by Prefs.bool("abrp.button", true)
    var openOnConnect by Prefs.bool("abrp.openOnConnect", false)
    val context = androidx.compose.ui.platform.LocalContext.current
    // Read so the toggle label refreshes when either correction changes.
    Prefs.int(io.github.shotnine.energican.model.SignalStore.SOC_OFFSET_KEY, 0).value
    Prefs.int(io.github.shotnine.energican.model.SignalStore.SOC_RESERVE_KEY, 0).value
    var preview by remember { mutableStateOf<String?>(null) }
    val uri = LocalUriHandler.current
    val abrp = model.abrp
    val keyMissing = apiKey.isBlank() && ABRPUploader.BUILT_IN_API_KEY.isEmpty()

    val status = when {
        !enabled -> "Off"
        token.isBlank() -> "Needs token"
        keyMissing -> "Needs API key"
        model.demo != null && !sendDemo -> "Paused (demo)"
        abrp.lastStatus == "ok" -> "Sending"
        abrp.lastStatus != null -> abrp.lastStatus!!
        else -> "Waiting for the bike"
    }

    Column(Modifier.fillMaxSize()) {
        Bar("ABRP live data", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())) {
            Group(footer = "While energiCAN is connected to the bike it sends the charge level, power, speed, charging state, pack voltage/current, battery temperature, odometer and range to A Better Route Planner every 5 seconds. Demo data isn't sent unless you turn on Send demo data too.") {
                SwitchRow("Send live data to ABRP", enabled) { enabled = it }
            }
            Group("1. Your ABRP token", "In ABRP open your vehicle's settings, choose Live data → Generic (\"Link Generic\"), and copy the token it shows.") {
                LockedSecret("ABRP token", token) { token = it }
            }
            Group("2. Your API key", if (ABRPUploader.BUILT_IN_API_KEY.isEmpty())
                "ABRP also needs a telemetry API key. Log in on the ABRP website, open API keys → Telemetry, create a key and paste it here. It's free."
                else "Optional: leave empty to use energiCAN's own key.") {
                LockedSecret("ABRP API key", apiKey) { apiKey = it }
                ActionRow("Get a free API key") { uri.openUri(ABRPUploader.KEYS_URL) }
            }
            Group(footer = "Location uses the phone's GPS while the app is connected. The ABRP app adds its own location when it's open, so you can leave this off. Send demo data too sends a running demo's made-up numbers to ABRP as if they came from the bike: they replace its real charge level there until the bike sends again. Use it only to try ABRP out. The car model code is only needed if ABRP doesn't already know which bike the token belongs to. Send corrected battery % applies the correction you set to match the dash, instead of the battery's own value; energy left follows it.") {
                SwitchRow("Include phone location", sendGPS) { sendGPS = it }
                SwitchRow("Send demo data too", sendDemo) { sendDemo = it }
                SwitchRow("Send corrected battery % (${io.github.shotnine.energican.model.SignalStore.correctionLabel})", adjustedSoc) { adjustedSoc = it }
                OutlinedTextField(carModel, { carModel = it.trim() }, Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
                    label = { Text("ABRP car model code (optional)") }, singleLine = true,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false))
            }
            Group("ABRP app", "The button sits at the top left of the dashboard once live data is set up. Open ABRP when connected switches to ABRP once per connection, a few seconds after the bike goes live, but not while it's plugged in. While connected, energiCAN keeps sending in the background (with a \"Connected to the bike\" notification).") {
                SwitchRow("ABRP button on the dashboard", showButton) { showButton = it }
                SwitchRow("Open ABRP when connected", openOnConnect) { openOnConnect = it }
                ActionRow("Open ABRP now") { ABRPUploader.openApp(context) }
            }
            Group("Status", "ABRP processes live data about a minute after it arrives.") {
                ValueRow("Status", status)
                abrp.lastSentMs?.let {
                    ValueRow("Last sent", DateFormat.getTimeInstance(DateFormat.MEDIUM).format(Date(it)))
                    ValueRow("Points this session", "${abrp.sentCount}")
                }
                abrp.lastError?.let { Footnote(it, color = Color(0xFFFF6B6B), modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) }
                ActionRow("Send one point now", enabled = token.isNotBlank() && !keyMissing) { abrp.sendNow() }
                ActionRow("Show what would be sent") {
                    preview = ABRPUploader.telemetry(model, sendGPS, carModel)?.toString(2)
                        ?: "No charge level from the bike yet, so nothing would be sent."
                }
            }
            Spacer(Modifier.height(40.dp))
        }
    }
    preview?.let { text ->
        AlertDialog(onDismissRequest = { preview = null },
            confirmButton = { TextButton({ preview = null }) { Text("OK") } },
            title = { Text("Telemetry") },
            text = { Text(text, fontFamily = FontFamily.Monospace) })
    }
}

/** A saved secret shown locked (masked, read-only) so it isn't changed by accident. Edit unlocks
 *  it; Save asks before replacing a saved value with a different one. */
@Composable
private fun LockedSecret(title: String, value: String, onSave: (String) -> Unit) {
    var editing by remember { mutableStateOf(false) }
    var draft by remember { mutableStateOf("") }
    var confirm by remember { mutableStateOf(false) }
    val clipboard = LocalClipboardManager.current
    fun commit() { onSave(draft.trim()); draft = ""; editing = false }

    if (value.isEmpty() || editing) {
        OutlinedTextField(draft, { draft = it.trim() }, Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
            label = { Text(title) }, singleLine = true,
            visualTransformation = if (draft.isEmpty()) VisualTransformation.None else PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false))
        ActionRow(if (draft.isEmpty()) "Paste" else "Paste over") {
            clipboard.getText()?.text?.trim()?.takeIf { it.isNotEmpty() }?.let { draft = it }
        }
        Row {
            Box(Modifier.weight(1f)) {
                ActionRow("Save", enabled = draft.isNotBlank()) {
                    if (value.isEmpty() || draft.trim() == value) commit() else confirm = true
                }
            }
            if (value.isNotEmpty()) Box(Modifier.weight(1f)) {
                ActionRow("Cancel", color = Palette.dim) { editing = false; draft = "" }
            }
        }
    } else {
        Row(Modifier.fillMaxWidth().padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Default.Lock, null, tint = Palette.dim, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(title, Modifier.weight(1f))
            Text(masked(value), color = Palette.dim, fontFamily = FontFamily.Monospace)
            TextButton({ draft = value; editing = true }) { Text("Edit") }
        }
    }
    if (confirm) Confirm("Change the $title?", "The saved $title will be replaced. ABRP live data will use the new one from now on.",
        "Change", true, { confirm = false }) { confirm = false; commit() }
}

/** Dots and the last 4 characters, so you can tell which one is saved. */
private fun masked(s: String) = if (s.length <= 4) "•".repeat(s.length) else "••••" + s.takeLast(4)
