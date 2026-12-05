package io.github.shotnine.energican.model

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.CanFilter
import io.github.shotnine.energican.ble.Elm327
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

/** Read-only diagnostic requests. Nothing here writes to or clears anything on the bike. */
class Diagnostics(private val elm: Elm327, private val frames: FrameStore) {
    data class Dtc(val code: String, val status: String, val source: String)
    data class DongleCheck(val name: String, val passed: Boolean?, val detail: String)

    var dtcs by mutableStateOf<List<Dtc>>(emptyList()); private set
    var checks by mutableStateOf<List<DongleCheck>>(emptyList()); private set
    var running by mutableStateOf(false); private set
    var message by mutableStateOf<String?>(null)

    val requestHeader = Prefs.string("diag.header", "7DF")
    val extendedAddress = Prefs.string("diag.cea", "")

    private suspend fun cmd(c: String) = runCatching { elm.command(c) }.getOrNull()

    suspend fun runDongleCheck() {
        running = true
        checks = emptyList()
        try {
            elm.stopMonitor()
            val ati = cmd("ATI")?.joinToString(" ") ?: ""
            val version = Regex("""v?(\d+\.\d+)""").find(ati)?.groupValues?.get(1) ?: "?"
            val num = version.toDoubleOrNull() ?: 0.0
            val isSTN = ati.uppercase().contains("STN")
            checks = checks + DongleCheck("Version (ATI)",
                if (isSTN || (num >= 1.4 && num < 2.0)) true else if (num >= 2.0) null else false,
                if (ati.isEmpty()) "No reply" else ati + if (num >= 2.0) " (versions labelled 2.x are often clones; check the next items)" else "")
            val at1 = cmd("AT@1")?.joinToString(" ") ?: ""
            checks = checks + DongleCheck("Device description (AT@1)", !(at1.isEmpty() || at1 == "?"), at1.ifEmpty { "No reply" })
            val cea = cmd("ATCEA F1") ?: emptyList()
            val ceaOK = cea.contains("OK")
            checks = checks + DongleCheck("CAN extended addressing (ATCEA F1)", ceaOK,
                if (ceaOK) "Supported" else "Not supported (reply: ${cea.joinToString(" ")})")
            cmd("ATCEA")
            frames.clear()
            try {
                elm.startMonitor(CanFilter("200", ""))
                delay(3000)
                frames.publish()
                val count = frames.entries.firstOrNull { it.id == 0x200 }?.count ?: 0
                val overflows = elm.overflowCount
                elm.stopMonitor()
                checks = checks + DongleCheck("Monitor 0x200 for 3 s (ignition on)", count > 0 && overflows == 0,
                    "$count frames, $overflows × BUFFER FULL" + if (count == 0) " · is the ignition on?" else "")
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                checks = checks + DongleCheck("Monitor test", false, e.message ?: "failed")
            }
        } finally {
            running = false
        }
    }

    suspend fun readObdCodes() = withIsoTp {
        val bytes = payload(elm.command("03", 6.0))
        val out = ArrayList<Dtc>()
        val start = bytes.indexOf(0x43)
        if (start >= 0) {
            var i = start + 1
            if ((bytes.size - i) % 2 == 1) i++
            while (i + 1 < bytes.size) {
                val a = bytes[i]; val b = bytes[i + 1]
                if (a != 0 || b != 0) out += Dtc(obdCode(a, b), "stored", "OBD 03")
                i += 2
            }
        }
        out
    }

    suspend fun readUdsCodes() = withIsoTp {
        val bytes = payload(elm.command("1902FF", 6.0))
        val out = ArrayList<Dtc>()
        val idx = find(listOf(0x59, 0x02), bytes)
        if (idx != null) {
            var i = idx + 3
            while (i + 3 < bytes.size) {
                out += Dtc("%02X%02X%02X".format(bytes[i], bytes[i + 1], bytes[i + 2]), udsStatus(bytes[i + 3]), "UDS 19 02")
                i += 4
            }
        } else {
            val neg = find(listOf(0x7F, 0x19), bytes)
            if (neg != null && neg + 2 < bytes.size) throw Exception("ECU refused the request (NRC 0x%02X)".format(bytes[neg + 2]))
        }
        out
    }

    private suspend fun withIsoTp(body: suspend () -> List<Dtc>) {
        running = true
        message = null
        try {
            elm.stopMonitor()
            elm.expectOK("ATCAF1")
            elm.expectOK("ATH0")
            elm.expectOK("ATSH ${requestHeader.value}")
            val cea = extendedAddress.value.trim()
            if (cea.isNotEmpty()) elm.expectOK("ATCEA $cea")
            val result = body()
            dtcs = result
            message = if (result.isEmpty()) "No fault codes reported." else null
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            message = e.message
        } finally {
            cmd("ATCEA"); cmd("ATH1"); cmd("ATCAF0")
            running = false
        }
    }

    companion object {
        fun payload(lines: List<String>): List<Int> {
            val bytes = ArrayList<Int>()
            for (raw in lines) {
                var line = raw.replace(" ", "")
                if (line == "NODATA" || line.contains("ERROR") || line == "?" || line.startsWith("SEARCHING")) continue
                val colon = line.indexOf(':')
                if (colon >= 0) line = line.substring(colon + 1) else if (line.length == 3) continue
                var i = 0
                while (i + 2 <= line.length) { line.substring(i, i + 2).toIntOrNull(16)?.let { bytes += it }; i += 2 }
            }
            return bytes
        }

        fun find(pattern: List<Int>, bytes: List<Int>): Int? {
            if (bytes.size < pattern.size) return null
            for (i in 0..bytes.size - pattern.size) if (bytes.subList(i, i + pattern.size) == pattern) return i
            return null
        }

        fun obdCode(a: Int, b: Int) = listOf("P", "C", "B", "U")[a shr 6] + "%01X%01X%02X".format((a shr 4) and 3, a and 0xF, b)

        fun udsStatus(s: Int): String {
            val parts = ArrayList<String>()
            if (s and 0x01 != 0) parts += "failing now"
            if (s and 0x08 != 0) parts += "confirmed"
            if (s and 0x04 != 0) parts += "pending"
            if (s and 0x80 != 0) parts += "warning lamp"
            return if (parts.isEmpty()) "status 0x%02X".format(s) else parts.joinToString(", ")
        }
    }
}
