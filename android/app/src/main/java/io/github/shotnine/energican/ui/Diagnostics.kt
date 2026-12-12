package io.github.shotnine.energican.ui

import io.github.shotnine.energican.model.Diagnostics
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Error
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import io.github.shotnine.energican.model.AppModel
import kotlinx.coroutines.launch

@Composable
fun DiagnosticsScreen(model: AppModel, nav: Nav, onBack: (() -> Unit)? = null) {
    if (nav.top == "terminal") { TerminalScreen(model) { nav.pop() }; return }
    if (nav.top == "faultcodes") { FaultCodesScreen { nav.pop() }; return }
    val diag = model.diagnostics
    val ready = model.transport.isReady
    val scope = rememberCoroutineScope()
    Column(Modifier.fillMaxSize()) {
        Bar("Diagnostics", onBack) { ConnectionButton(model) }
        Column(Modifier.verticalScroll(rememberScrollState()).padding(bottom = 24.dp)) {
            Group("Dongle check", "Checks the firmware version, CAN extended addressing (ATCEA) support, and whether the dongle keeps up with 0x200 traffic. Turn the ignition on first.") {
                ActionRow("Test dongle", enabled = ready && !diag.running) { scope.launch { diag.runDongleCheck() } }
                diag.checks.forEach { c ->
                    Row(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
                        Icon(when (c.passed) { true -> Icons.Default.CheckCircle; false -> Icons.Default.Cancel; null -> Icons.Default.Error }, null,
                            tint = when (c.passed) { true -> Palette.drive; false -> Palette.hot; null -> Palette.yellow })
                        Spacer(Modifier.width(10.dp))
                        Column { Text(c.name); Footnote(c.detail) }
                    }
                }
            }
            Group("Fault codes (experimental)", "Read-only. Stored codes are history: a healthy bike can list dozens, so a code here doesn't mean something is wrong now. Read OBD-II codes uses header 7DF and no extended address. UDS codes are shown raw.") {
                HexField("Request header", diag.requestHeader.value, Modifier.padding(horizontal = 12.dp)) { diag.requestHeader.value = it }
                HexField("Extended address (optional)", diag.extendedAddress.value, Modifier.padding(horizontal = 12.dp)) { diag.extendedAddress.value = it }
                Row(Modifier.fillMaxWidth().padding(12.dp)) {
                    OutlinedButton({ scope.launch { diag.readObdCodes() } }, enabled = ready && !diag.running) { Text("Read OBD-II codes") }
                    Spacer(Modifier.weight(1f))
                    OutlinedButton({ scope.launch { diag.readUdsCodes() } }, enabled = ready && !diag.running) { Text("Read UDS codes") }
                }
                if (diag.running) CircularProgressIndicator(Modifier.padding(16.dp))
                diag.message?.let { Footnote(it, modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) }
                diag.dtcs.forEach { d ->
                    if (d.source == Diagnostics.OBD) FaultCodeRow(d.code)
                    else Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
                        Text(d.code, fontFamily = Mono, fontWeight = FontWeight.Bold)
                        Footnote("${d.status} · ${d.source}")
                    }
                }
                ValueRow("Look up a fault code", "›") { nav.push("faultcodes") }
            }
            Group("Terminal") { ValueRow("ELM327 terminal", "›") { nav.push("terminal") } }
        }
    }
}

@Composable
private fun TerminalScreen(model: AppModel, onBack: () -> Unit) {
    val elm = model.elm
    var input by remember { mutableStateOf("") }
    var menu by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val list = rememberLazyListState()
    LaunchedEffect(elm.terminal.size) { if (elm.terminal.isNotEmpty()) list.scrollToItem(elm.terminal.size - 1) }
    fun send(cmd: String = input) {
        val c = cmd.trim()
        if (c.isEmpty()) return
        input = ""
        scope.launch { elm.sendRaw(c) }
    }
    Column(Modifier.fillMaxSize()) {
        Bar("Terminal", onBack) {
            IconButton({ menu = true }) { Icon(Icons.Default.MoreVert, "Commands") }
            DropdownMenu(menu, { menu = false }) {
                listOf("ATI", "AT@1", "ATRV", "ATDP", "ATCEA F1", "ATCEA", "ATCS").forEach { c ->
                    DropdownMenuItem(text = { Text(c, fontFamily = Mono) }, onClick = { menu = false; send(c) })
                }
                HorizontalDivider()
                DropdownMenuItem(text = { Text("Clear", color = Palette.hot) }, onClick = { menu = false; elm.clearTerminal() })
            }
        }
        SelectionContainer(Modifier.weight(1f)) {
            LazyColumn(Modifier.fillMaxSize().padding(8.dp), state = list) {
                itemsIndexed(elm.terminal) { _, line ->
                    Text(line, fontFamily = Mono, fontSize = 12.sp,
                        color = if (line.startsWith(">")) Palette.drive else if (line.startsWith("!")) Palette.high else Color.White)
                }
            }
        }
        HorizontalDivider()
        Row(Modifier.padding(12.dp), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(input, { input = it }, Modifier.weight(1f), placeholder = { Text("AT command") }, singleLine = true,
                textStyle = androidx.compose.ui.text.TextStyle(fontFamily = Mono),
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters, autoCorrectEnabled = false, imeAction = ImeAction.Send),
                keyboardActions = KeyboardActions(onSend = { send() }))
            Spacer(Modifier.width(8.dp))
            Button({ send() }, enabled = input.isNotBlank() && model.transport.isReady) { Text("Send") }
        }
    }
}
