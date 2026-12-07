package io.github.shotnine.energican.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AddCircleOutline
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FiberManualRecord
import androidx.compose.material.icons.filled.FilterList
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.shotnine.energican.ble.Elm327
import io.github.shotnine.energican.ble.hex
import io.github.shotnine.energican.ble.nowSec
import io.github.shotnine.energican.model.AppModel
import io.github.shotnine.energican.model.FrameStore
import io.github.shotnine.energican.model.Prefs
import io.github.shotnine.energican.model.SignalDef
import io.github.shotnine.energican.model.SignalRole
import kotlinx.coroutines.launch

@Composable
fun SnifferScreen(model: AppModel, nav: Nav, onBack: (() -> Unit)? = null) {
    var editing by remember { mutableStateOf<SignalDef?>(null) }
    editing?.let { SignalEditor(model, it) { editing = null }; return }
    nav.top?.let { top ->
        if (top.startsWith("frame:")) { FrameDetail(model, top.removePrefix("frame:").toInt(), { nav.pop() }) { editing = it }; return }
    }
    val elm = model.elm
    val frames = model.frames
    val recorder = model.recorder
    val scope = rememberCoroutineScope()
    var error by remember { mutableStateOf<String?>(null) }
    var showFilter by remember { mutableStateOf(false) }
    val id = model.sniffId.value; val mask = model.sniffMask.value
    val filterLabel = if (id.isBlank()) "All IDs" else if (mask.isBlank()) "ID $id" else "$id/$mask"
    Column(Modifier.fillMaxSize()) {
        Bar("Sniffer", onBack, actions = {
            IconButton({ frames.clear() }) { Icon(Icons.Default.Delete, "Clear") }
            ConnectionButton(model)
        })
        Column(Modifier.padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Button({
                    scope.launch {
                        if (elm.isMonitoring) model.stopStreaming()
                        else try { model.startSniffing(); error = null } catch (e: Exception) { error = e.message }
                    }
                }, enabled = model.transport.isReady && elm.mode != Elm327.Mode.BUSY,
                    colors = ButtonDefaults.buttonColors(containerColor = if (elm.isMonitoring) Palette.hot else Palette.drive)) {
                    Icon(if (elm.isMonitoring) Icons.Default.Stop else Icons.Default.PlayArrow, null)
                    Text(if (elm.isMonitoring) "Stop" else "Monitor")
                }
                Spacer(Modifier.width(8.dp))
                OutlinedButton({ showFilter = true }) { Icon(Icons.Default.FilterList, null); Spacer(Modifier.width(4.dp)); Text(filterLabel) }
                Spacer(Modifier.weight(1f))
                IconButton({ if (recorder.isRecording) recorder.stop() else recorder.start() }) {
                    Icon(Icons.Default.FiberManualRecord, if (recorder.isRecording) "Stop recording" else "Record",
                        tint = if (recorder.isRecording) Palette.hot else Palette.dim)
                }
            }
            Row {
                Footnote("${f0(frames.framesPerSecond)} frames/s", modifier = Modifier.weight(1f))
                if (elm.overflowCount > 0) Footnote("${elm.overflowCount}× BUFFER FULL  ", Palette.high)
                if (recorder.isRecording) Footnote("● ${recorder.framesWritten}", Palette.hot)
            }
            error?.let { Footnote(it, Palette.high) }
            Footnote("${frames.entries.count()} IDs")
        }
        if (frames.entries.isEmpty()) {
            Footnote("Start monitoring with the ignition on. If you get BUFFER FULL, narrow the filter (for example ID 200, mask 7F0).", modifier = Modifier.padding(16.dp))
        }
        LazyColumn(Modifier.fillMaxSize()) {
            items(frames.entries, key = { it.id }) { e -> FrameRow(e) { nav.push("frame:${e.id}") } }
        }
    }
    if (showFilter) FilterDialog(model) { showFilter = false }
}

@Composable
private fun FrameRow(e: FrameStore.Entry, onClick: () -> Unit) {
    val now = nowSec()
    Row(Modifier.fillMaxWidth().clickable { onClick() }.padding(horizontal = 16.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.width(if (e.extended) 96.dp else 56.dp)) {
            Text(e.idHex, fontFamily = Mono, fontWeight = FontWeight.Bold)
            Text("${f0(e.rate)} Hz", color = Palette.dim, fontSize = 11.sp)
        }
        Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
            e.data.forEachIndexed { i, b ->
                val age = if (i < e.changedAt.size) now - e.changedAt[i] else 99.0
                Text("%02X".format(b), fontFamily = Mono, fontSize = 15.sp,
                    modifier = Modifier.background(if (age < 1) Palette.drive.copy(alpha = (0.35 * (1 - age)).toFloat()) else Color.Transparent,
                        RoundedCornerShape(3.dp)).padding(horizontal = 2.dp))
            }
        }
    }
}

@Composable
private fun FilterDialog(model: AppModel, onClose: () -> Unit) {
    var id by remember { mutableStateOf(model.sniffId.value) }
    var mask by remember { mutableStateOf(model.sniffMask.value) }
    val scope = rememberCoroutineScope()
    AlertDialog(onDismissRequest = onClose, title = { Text("Receive filter") },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                HexField("ID (hex), empty for all", id) { id = it }
                HexField("Mask (hex), optional", mask) { mask = it }
                Footnote("Only the ID → one exact ID (ATCRA). ID + mask → every ID where the masked bits match (ATCF/ATCM). Example: 200 with mask 700 passes 200–2FF. The bike sends about 1300 frames/s, more than BLE carries, so filter to a range.")
                listOf("All IDs" to ("" to ""), "0x200 only" to ("200" to ""), "0x100–0x1FF" to ("100" to "700"), "0x200–0x2FF" to ("200" to "700"),
                    "0x300–0x3FF" to ("300" to "700"), "0x400–0x7FF" to ("400" to "400")).forEach { (label, v) ->
                    TextButton({ id = v.first; mask = v.second }) { Text(label) }
                }
            }
        },
        confirmButton = {
            TextButton({
                model.sniffId.value = id.uppercase().trim(); model.sniffMask.value = mask.uppercase().trim()
                onClose()
                if (model.elm.isMonitoring) scope.launch { runCatching { model.startSniffing() } }
            }) { Text("Apply") }
        },
        dismissButton = { TextButton(onClose) { Text("Cancel") } })
}

@Composable
fun HexField(label: String, value: String, modifier: Modifier = Modifier, onChange: (String) -> Unit) {
    OutlinedTextField(value, onChange, modifier.fillMaxWidth(), label = { Text(label) }, singleLine = true,
        textStyle = androidx.compose.ui.text.TextStyle(fontFamily = Mono),
        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false))
}

@Composable
private fun FrameDetail(model: AppModel, canId: Int, onBack: () -> Unit, edit: (SignalDef) -> Unit) {
    val e = model.frames.entries.firstOrNull { it.id == canId }
    val useF by Prefs.bool("useFahrenheit", false)
    val useMiles by Prefs.bool("useMiles", false)
    Column(Modifier.fillMaxSize()) {
        Bar(e?.idHex ?: "%03X".format(canId), onBack)
        if (e == null) { Footnote("No frames for this ID yet.", modifier = Modifier.padding(16.dp)); return }
        LazyColumn {
            item {
                Group("Latest") {
                    ValueRow("Data", e.data.hex())
                    ValueRow("Count", "${e.count}")
                    ValueRow("Rate", "%.1f Hz".format(e.rate))
                }
                Group("Bytes") {
                    e.data.forEachIndexed { i, b ->
                        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("[$i]", color = Palette.dim, fontFamily = Mono, modifier = Modifier.width(36.dp))
                            Text("%02X".format(b), fontFamily = Mono, fontWeight = FontWeight.Bold, modifier = Modifier.width(32.dp))
                            Text("$b", fontFamily = Mono, modifier = Modifier.width(40.dp))
                            Text(Integer.toBinaryString(b).padStart(8, '0'), color = Palette.dim, fontFamily = Mono, modifier = Modifier.weight(1f))
                            IconButton({ edit(SignalDef(name = "${e.idHex} byte $i", canId = e.idHex, startByte = i, length = 1)) }) {
                                Icon(Icons.Default.AddCircleOutline, "Create signal", tint = Palette.drive)
                            }
                        }
                    }
                }
                Group("16-bit pairs (big-endian / little-endian)") {
                    for (i in 0 until maxOf(0, e.data.size - 1)) {
                        val be = (e.data[i] shl 8) or e.data[i + 1]; val le = (e.data[i + 1] shl 8) or e.data[i]
                        Row(Modifier.padding(horizontal = 16.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text("[$i–${i + 1}]", color = Palette.dim, fontFamily = Mono, modifier = Modifier.width(64.dp))
                            Text("$be", fontFamily = Mono, modifier = Modifier.weight(1f))
                            Text("$le", color = Palette.dim, fontFamily = Mono, modifier = Modifier.weight(1f))
                            IconButton({ edit(SignalDef(name = "${e.idHex} [$i-${i + 1}]", canId = e.idHex, startByte = i, length = 2)) }) {
                                Icon(Icons.Default.AddCircleOutline, "Create signal", tint = Palette.drive)
                            }
                        }
                    }
                }
                val existing = model.signals.signals.filter { it.numericId == canId }
                if (existing.isNotEmpty()) Group("Signals on this ID") {
                    existing.forEach { def ->
                        ValueRow(def.name, model.signals.readings[def.id]?.let { def.displayString(it.value, useF, useMiles) } ?: "–") { edit(def) }
                    }
                }
            }
        }
    }
}

@Composable
fun SignalEditor(model: AppModel, initial: SignalDef, onClose: () -> Unit) {
    var d by remember { mutableStateOf(initial) }
    var scaleText by remember { mutableStateOf(initial.scale.toString()) }
    var offsetText by remember { mutableStateOf(initial.offset.toString()) }
    var roleMenu by remember { mutableStateOf(false) }
    val exists = model.signals.signals.any { it.id == d.id }
    val useF by Prefs.bool("useFahrenheit", false)
    val useMiles by Prefs.bool("useMiles", false)
    androidx.activity.compose.BackHandler { onClose() }
    Column(Modifier.fillMaxSize()) {
        Bar(if (exists) "Edit signal" else "New signal", onClose) {
            TextButton({
                model.signals.upsert(d.copy(canId = d.canId.trim().uppercase(), scale = scaleText.toDoubleOrNull() ?: d.scale,
                    offset = offsetText.toDoubleOrNull() ?: d.offset))
                onClose()
            }, enabled = d.numericId != null && d.name.isNotEmpty()) { Text("Save") }
        }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 32.dp)) {
            Group {
                OutlinedTextField(d.name, { d = d.copy(name = it) }, Modifier.fillMaxWidth().padding(horizontal = 12.dp), label = { Text("Name") }, singleLine = true)
                ValueRow("Role", d.role.label) { roleMenu = true }
                DropdownMenu(roleMenu, { roleMenu = false }) {
                    SignalRole.entries.forEach { r ->
                        DropdownMenuItem(text = { Text(r.label) }, onClick = {
                            d = d.copy(role = r, unit = if (d.unit.isEmpty()) r.defaultUnit else d.unit); roleMenu = false
                        })
                    }
                }
            }
            Group("Location in frame") {
                HexField("CAN ID (hex)", d.canId, Modifier.padding(horizontal = 12.dp)) { d = d.copy(canId = it) }
                StepperRow("Start byte", "${d.startByte}", { d = d.copy(startByte = maxOf(0, d.startByte - 1)) }, { d = d.copy(startByte = minOf(7, d.startByte + 1)) })
                StepperRow("Length", "${d.length} byte${if (d.length == 1) "" else "s"}", { d = d.copy(length = maxOf(1, d.length - 1)) }, { d = d.copy(length = minOf(4, d.length + 1)) })
                SwitchRow("Big-endian (Motorola)", d.bigEndian) { d = d.copy(bigEndian = it) }
                SwitchRow("Signed", d.signed) { d = d.copy(signed = it) }
            }
            Group("Bit field (advanced)", "For values that don't fill whole bytes: the bytes are combined, shifted right, then masked to the bit length.") {
                StepperRow("Shift right", "${d.bitShift} bits", { d = d.copy(bitShift = maxOf(0, d.bitShift - 1)) }, { d = d.copy(bitShift = minOf(31, d.bitShift + 1)) })
                StepperRow("Bit length", if (d.bitLength == 0) "all" else "${d.bitLength}", { d = d.copy(bitLength = maxOf(0, d.bitLength - 1)) }, { d = d.copy(bitLength = minOf(32, d.bitLength + 1)) })
            }
            Group("Conversion", "value = raw × scale + offset. Example: a 16-bit voltage in 0.1 V steps uses scale 0.1.") {
                val num = KeyboardOptions(keyboardType = KeyboardType.Decimal)
                OutlinedTextField(scaleText, { scaleText = it; it.toDoubleOrNull()?.let { v -> d = d.copy(scale = v) } }, Modifier.fillMaxWidth().padding(horizontal = 12.dp),
                    label = { Text("Scale") }, singleLine = true, keyboardOptions = num)
                OutlinedTextField(offsetText, { offsetText = it; it.toDoubleOrNull()?.let { v -> d = d.copy(offset = v) } }, Modifier.fillMaxWidth().padding(horizontal = 12.dp),
                    label = { Text("Offset") }, singleLine = true, keyboardOptions = num)
                OutlinedTextField(d.unit, { d = d.copy(unit = it) }, Modifier.fillMaxWidth().padding(horizontal = 12.dp), label = { Text("Unit") }, singleLine = true)
                StepperRow("Decimals", "${d.decimals}", { d = d.copy(decimals = maxOf(0, d.decimals - 1)) }, { d = d.copy(decimals = minOf(4, d.decimals + 1)) })
            }
            Group("Live preview") {
                val data = d.numericId?.let { id -> model.frames.entries.firstOrNull { it.id == id }?.data }
                if (data != null) {
                    ValueRow("Frame", data.hex())
                    ValueRow("Value", d.decode(data)?.let { d.displayString(it, useF, useMiles) } ?: "out of range")
                } else Footnote("No frames for this ID yet. Start the sniffer to preview.", modifier = Modifier.padding(16.dp))
            }
            Group {
                SwitchRow("Verified against the bike's display", d.verified) { d = d.copy(verified = it) }
                OutlinedTextField(d.notes, { d = d.copy(notes = it) }, Modifier.fillMaxWidth().padding(12.dp), label = { Text("Notes") })
            }
            if (exists) Group { ActionRow("Delete signal", Palette.hot) { model.signals.remove(d); onClose() } }
        }
    }
}
