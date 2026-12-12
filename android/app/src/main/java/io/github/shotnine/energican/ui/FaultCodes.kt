package io.github.shotnine.energican.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import io.github.shotnine.energican.model.FaultCode

/** One fault code in plain words, as shown after reading the bike and in the lookup. */
@Composable
fun FaultCodeRow(code: String) {
    val known = FaultCode.find(code)
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(code, Modifier.weight(1f), fontFamily = Mono, fontWeight = FontWeight.Bold)
            if (known?.lamp == true) {
                Icon(Icons.Default.Warning, null, Modifier.size(14.dp), tint = Palette.high)
                Spacer(Modifier.width(4.dp))
                Footnote("Warning lamp", color = Palette.high)
            }
        }
        Text(known?.meaning ?: "Not in Energica's list.")
        if (known != null) Footnote(known.area)
    }
}

/** Diagnostics → Look up a fault code. Works without the bike. */
@Composable
fun FaultCodesScreen(onBack: () -> Unit) {
    var text by rememberSaveable { mutableStateOf("") }
    val found = FaultCode.search(text)
    Column(Modifier.fillMaxSize()) {
        Bar("Fault codes", onBack)
        OutlinedTextField(text, { text = it }, Modifier.fillMaxWidth().padding(horizontal = 12.dp),
            placeholder = { Text("Code or word, e.g. P1046 or charger") }, singleLine = true,
            trailingIcon = { if (text.isNotEmpty()) IconButton({ text = "" }) { Icon(Icons.Default.Close, "Clear") } },
            keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, imeAction = ImeAction.Done))
        LazyColumn(Modifier.fillMaxSize()) {
            FaultCode.areas.forEach { area ->
                val codes = found.filter { it.area == area }
                if (codes.isNotEmpty()) {
                    item(area) { SectionHeader(area) }
                    items(codes, { it.code }) { FaultCodeRow(it.code) }
                }
            }
            item {
                Footnote(if (found.isEmpty()) "No code matches. Try a shorter word."
                    else "From Energica's 2022 documentation, reworded. It was checked mostly on an Eva Ribelle, so newer models such as the Experia may have codes that aren't here. A code says what the bike noticed, not which part to replace.",
                    modifier = Modifier.padding(16.dp))
            }
        }
    }
}
