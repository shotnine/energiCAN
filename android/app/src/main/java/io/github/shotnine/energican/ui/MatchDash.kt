package io.github.shotnine.energican.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.SignalRole
import io.github.shotnine.energican.model.SignalStore
import kotlin.math.abs
import kotlin.math.roundToInt

fun correctionLabel(v: Int) = if (v == 0) "None" else "%+d %%".format(v)

/**
 * The quick way to make the app's battery % match the bike's dash: step the number to what the dash shows.
 * Opened by tapping the battery bar, or from Battery size.
 */
@Composable
fun MatchDashScreen(model: AppModel, onCompare: () -> Unit, onBack: (() -> Unit)?, onDone: (() -> Unit)? = null) {
    model.tickCount // refresh with new data
    var offset by Prefs.int(SignalStore.SOC_OFFSET_KEY, 0)
    val raw = model.signals.rawValue(SignalRole.SOC)?.roundToInt()
    val shown = raw?.let { (it + offset).coerceIn(0, 100) }

    @Composable
    fun step(icon: ImageVector, name: String, by: Int, enabled: Boolean) =
        FilledTonalIconButton({ offset = (offset + by).coerceIn(-10, 10) }, Modifier.size(60.dp), enabled = enabled) { Icon(icon, name) }

    Column(Modifier.fillMaxSize()) {
        Bar("Match your dash", onBack) { if (onDone != null) TextButton(onDone) { Text("Done") } }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Group {
                Column(Modifier.fillMaxWidth().padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text("What does your dash show?", fontWeight = FontWeight.SemiBold)
                    if (shown != null) {
                        Row(Modifier.padding(vertical = 14.dp), verticalAlignment = Alignment.CenterVertically) {
                            step(Icons.Default.Remove, "Lower", -1, offset > -10 && shown > 0)
                            Text("$shown %", Modifier.weight(1f), fontSize = 52.sp, fontWeight = FontWeight.Black, textAlign = TextAlign.Center, maxLines = 1)
                            step(Icons.Default.Add, "Higher", 1, offset < 10 && shown < 100)
                        }
                        Footnote("Press − or + until it matches. It's saved as you go.", align = TextAlign.Center)
                    } else Footnote("Connect to the bike first, so there's a battery % to match.", align = TextAlign.Center, modifier = Modifier.padding(top = 12.dp))
                }
            }
            Group(" ", "The battery and the dash can differ by a few percent. The correction is used everywhere in the app. ABRP gets the battery's own number unless you change that in ABRP settings.") {
                if (raw != null) ValueRow("Battery sends", "$raw %")
                ValueRow("Correction", correctionLabel(offset))
                val reserve by Prefs.int(SignalStore.SOC_RESERVE_KEY, 0)
                if (reserve > 0) ValueRow("Hidden reserve (experimental)", "$reserve %")
                if (offset != 0) ActionRow("Remove correction") { offset = 0 }
                if (abs(offset) == 10) Footnote("10 % is the most the app can correct.", color = Palette.high, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
            }
            Group(" ", "If it matches now but is off again at another charge level, save a few readings here.") {
                ValueRow("Compare at several charge levels", "›") { onCompare() }
            }
        }
    }
}

/** The match screen over the dashboard, for the battery bar. */
@Composable
fun MatchDashDialog(model: AppModel, onClose: () -> Unit) {
    var comparing by remember { mutableStateOf(false) }
    Dialog(onClose, DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Color.Black) {
            if (comparing) {
                BackHandler { comparing = false }
                BatteryCheckScreen(model) { comparing = false }
            } else MatchDashScreen(model, { comparing = true }, null, onClose)
        }
    }
}
