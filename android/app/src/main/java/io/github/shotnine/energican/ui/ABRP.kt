package io.github.shotnine.energican.ui

import androidx.compose.foundation.layout.Column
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
    var preview by remember { mutableStateOf<String?>(null) }
    val clipboard = LocalClipboardManager.current
    val uri = LocalUriHandler.current
    val abrp = model.abrp
    val keyMissing = apiKey.isBlank() && ABRPUploader.BUILT_IN_API_KEY.isEmpty()

    fun paste(set: (String) -> Unit) { clipboard.getText()?.text?.trim()?.takeIf { it.isNotEmpty() }?.let(set) }

    @Composable
    fun Secret(label: String, value: String, onChange: (String) -> Unit) {
        OutlinedTextField(value, { onChange(it.trim()) }, Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
            label = { Text(label) }, singleLine = true,
            visualTransformation = if (value.isEmpty()) VisualTransformation.None else PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false))
    }

    val status = when {
        !enabled -> "Off"
        token.isBlank() -> "Needs token"
        keyMissing -> "Needs API key"
        model.demo != null -> "Paused (demo)"
        abrp.lastStatus == "ok" -> "Sending"
        abrp.lastStatus != null -> abrp.lastStatus!!
        else -> "Waiting for the bike"
    }

    Column(Modifier.fillMaxSize()) {
        Bar("ABRP live data", onBack)
        Column(Modifier.verticalScroll(rememberScrollState())) {
            Group(footer = "While energiCAN is connected to the bike it sends the charge level, power, speed, charging state, pack voltage/current, battery temperature, odometer and range to A Better Route Planner every 5 seconds. Demo data is never sent.") {
                SwitchRow("Send live data to ABRP", enabled) { enabled = it }
            }
            Group("1. Your ABRP token", "In ABRP open your vehicle's settings, choose Live data → Generic (\"Link Generic\"), and copy the token it shows.") {
                Secret("ABRP token", token) { token = it }
                ActionRow(if (token.isEmpty()) "Paste token" else "Paste over token") { paste { token = it } }
            }
            Group("2. Your API key", if (ABRPUploader.BUILT_IN_API_KEY.isEmpty())
                "ABRP also needs a telemetry API key. Log in on the ABRP website, open API keys → Telemetry, create a key and paste it here. It's free."
                else "Optional: leave empty to use energiCAN's own key.") {
                Secret("ABRP API key", apiKey) { apiKey = it }
                ActionRow(if (apiKey.isEmpty()) "Paste API key" else "Paste over API key") { paste { apiKey = it } }
                ActionRow("Get a free API key") { uri.openUri(ABRPUploader.KEYS_URL) }
            }
            Group(footer = "Location uses the phone's GPS while the app is connected. The ABRP app adds its own location when it's open, so you can leave this off. The car model code is only needed if ABRP doesn't already know which bike the token belongs to.") {
                SwitchRow("Include phone location", sendGPS) { sendGPS = it }
                OutlinedTextField(carModel, { carModel = it.trim() }, Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 4.dp),
                    label = { Text("ABRP car model code (optional)") }, singleLine = true,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.None, autoCorrectEnabled = false))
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
