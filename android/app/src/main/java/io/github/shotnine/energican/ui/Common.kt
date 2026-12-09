package io.github.shotnine.energican.ui

import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import kotlinx.coroutines.launch
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedIconButton
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import java.io.File

object Palette {
    val drive = Color(0xFF34C759)
    val regen = Color(0xFF32ADE6)
    val low = Color(0xFF32ADE6)
    val high = Color(0xFFFF9500)
    val hot = Color(0xFFFF3B30)
    val yellow = Color(0xFFFFCC00)
    val dim = Color.White.copy(alpha = 0.45f)
    val card = Color.White.copy(alpha = 0.06f)
}

val AppColors = darkColorScheme(
    primary = Palette.drive, onPrimary = Color.Black, secondary = Palette.drive,
    background = Color.Black, surface = Color(0xFF111111), surfaceContainer = Color(0xFF1A1A1A),
)

val Mono = FontFamily.Monospace

/** A large number with its unit beside the baseline. */
@Composable
fun Readout(value: String, unit: String, size: TextUnit = 64.sp, color: Color = Color.White, modifier: Modifier = Modifier) {
    Row(modifier, verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.Center) {
        Text(value, fontSize = size, fontWeight = FontWeight.Black, color = color, maxLines = 1, softWrap = false,
            modifier = Modifier.alignByBaseline())
        Spacer(Modifier.width(6.dp))
        Text(unit, fontSize = (size.value * 0.28f).coerceAtLeast(14f).sp, fontWeight = FontWeight.SemiBold, color = Palette.dim,
            modifier = Modifier.alignByBaseline())
    }
}

@Composable
fun RowScope.Stat(title: String, value: String, color: Color = Color.White, onTap: (() -> Unit)? = null, onLongPress: (() -> Unit)? = null) {
    var m = Modifier.weight(1f)
    if (onTap != null) m = m.clickable { onTap() }
    if (onLongPress != null) m = m.then(Modifier.longPress(onLongPress))
    Column(m.padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(value, color = color, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(title, color = Palette.dim, fontSize = 12.sp)
    }
}

@Composable
fun Card(modifier: Modifier = Modifier, padding: Dp = 16.dp, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth().background(Palette.card, RoundedCornerShape(18.dp)).padding(padding), content = content)
}

@Composable
fun Footnote(text: String, color: Color = Palette.dim, align: TextAlign = TextAlign.Start, modifier: Modifier = Modifier) {
    Text(text, color = color, fontSize = 12.sp, textAlign = align, modifier = modifier)
}

@Composable
fun SectionHeader(text: String) {
    Text(text.uppercase(), color = MaterialTheme.colorScheme.primary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold,
        modifier = Modifier.padding(start = 16.dp, top = 20.dp, bottom = 6.dp))
}

/** A grouped settings card. */
@Composable
fun Group(header: String? = null, footer: String? = null, content: @Composable ColumnScope.() -> Unit) {
    if (header != null) SectionHeader(header)
    Column(Modifier.fillMaxWidth().padding(horizontal = 12.dp).background(Color(0xFF1C1C1E), RoundedCornerShape(12.dp)).padding(vertical = 4.dp), content = content)
    if (footer != null) Footnote(footer, modifier = Modifier.padding(start = 20.dp, end = 20.dp, top = 6.dp))
}

@Composable
fun SwitchRow(title: String, checked: Boolean, enabled: Boolean = true, subtitle: String? = null, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(enabled) { onChange(!checked) }.padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, color = if (enabled) Color.White else Palette.dim)
            if (subtitle != null) Footnote(subtitle)
        }
        Switch(checked, onChange, enabled = enabled)
    }
}

@Composable
fun ValueRow(title: String, value: String, onClick: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable { onClick() } else Modifier).padding(horizontal = 16.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f))
        Text(value, color = Palette.dim, textAlign = TextAlign.End)
    }
}

@Composable
fun ActionRow(title: String, color: Color = MaterialTheme.colorScheme.primary, enabled: Boolean = true, onClick: () -> Unit) {
    Text(title, color = if (enabled) color else Palette.dim,
        modifier = Modifier.fillMaxWidth().clickable(enabled) { onClick() }.padding(horizontal = 16.dp, vertical = 12.dp))
}

@Composable
fun StepperRow(title: String, value: String, onMinus: () -> Unit, onPlus: () -> Unit, minusEnabled: Boolean = true, plusEnabled: Boolean = true) {
    Row(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title)
            Text(value, color = Palette.drive, fontWeight = FontWeight.Bold)
        }
        OutlinedIconButton(onClick = onMinus, enabled = minusEnabled) { Icon(Icons.Default.Remove, "Less") }
        Spacer(Modifier.width(8.dp))
        OutlinedIconButton(onClick = onPlus, enabled = plusEnabled) { Icon(Icons.Default.Add, "More") }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun <T> Segmented(options: List<Pair<T, String>>, selected: T, modifier: Modifier = Modifier, onSelect: (T) -> Unit) {
    SingleChoiceSegmentedButtonRow(modifier.fillMaxWidth()) {
        options.forEachIndexed { i, (v, label) ->
            SegmentedButton(selected = v == selected, onClick = { onSelect(v) },
                shape = SegmentedButtonDefaults.itemShape(i, options.size)) { Text(label, maxLines = 1) }
        }
    }
}

@Composable
fun RowDivider() = HorizontalDivider(Modifier.padding(start = 16.dp), color = Color.White.copy(alpha = 0.08f))

@Composable
fun Confirm(title: String, message: String, confirm: String, destructive: Boolean = false, onDismiss: () -> Unit, onConfirm: () -> Unit) {
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = { Text(message) },
        confirmButton = {
            TextButton(onClick = { onDismiss(); onConfirm() }) { Text(confirm, color = if (destructive) Palette.hot else MaterialTheme.colorScheme.primary) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } },
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun Bar(title: String, onBack: (() -> Unit)? = null, leading: (@Composable () -> Unit)? = null, actions: @Composable RowScope.() -> Unit = {}) {
    TopAppBar(
        title = { Text(title, fontWeight = FontWeight.SemiBold) },
        navigationIcon = {
            if (onBack != null) IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Back") }
            else leading?.invoke()
        },
        actions = actions,
    )
}

fun shareFile(context: Context, file: File, mime: String = "text/plain") {
    val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
    val send = Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    context.startActivity(Intent.createChooser(send, file.name))
}

fun f0(v: Double) = "%.0f".format(v)
fun f1(v: Double) = "%.1f".format(v)

/** Quits the app after a confirmation: disconnects, removes the ongoing notification, closes. */
@Composable
fun ExitAppRow(model: io.github.shotnine.energican.model.AppModel) {
    val activity = androidx.compose.ui.platform.LocalContext.current as? android.app.Activity
    var confirm by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
    ActionRow("Exit energiCAN", color = Palette.hot) { confirm = true }
    if (confirm && activity != null) {
        Confirm("Exit energiCAN?", "This disconnects from the bike and removes the ongoing notification. Charging on the bike isn't affected.",
            "Exit", destructive = true, onDismiss = { confirm = false }) {
            confirm = false
            model.scope.launch { model.quit(activity) }
        }
    }
}
