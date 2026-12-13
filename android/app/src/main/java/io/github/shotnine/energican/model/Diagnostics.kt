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

    /** Added under a successful read, such as a list that was cut short. */
    private var note: String? = null

    suspend fun readObdCodes() = withIsoTp {
        when (val r = FaultCode.stored(elm.command("03", 6.0))) {
            // Silence isn't the same as "no codes", so don't report it that way.
            is FaultCode.Reply.Silent -> throw Exception("The bike didn't answer. Check the key is on, and that the request header is 7DF with no extended address.")
            is FaultCode.Reply.Refused -> throw Exception("The bike refused the request (code %02X).".format(r.code))
            is FaultCode.Reply.Codes -> {
                if (r.missing > 0) note = "The reply was cut short: ${r.missing} more codes didn't arrive. Try again."
                r.codes.map { Dtc(it, "stored", OBD) }
            }
        }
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
        message = null
        note = null
        dtcs = emptyList()
        try {
            val result = request(body)
            dtcs = result
            message = note ?: if (result.isEmpty()) "The bike reports no stored fault codes." else null
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            message = e.message
        }
    }

    /** Pauses the stream, sets up ISO-TP to the diagnostic target, runs [body], restores the monitor settings. */
    private suspend fun <T> request(body: suspend () -> T): T {
        running = true
        try {
            elm.stopMonitor()
            elm.expectOK("ATCAF1")
            elm.expectOK("ATH0")
            elm.expectOK("ATSH ${requestHeader.value}")
            val cea = extendedAddress.value.trim()
            if (cea.isNotEmpty()) elm.expectOK("ATCEA $cea")
            return body()
        } finally {
            cmd("ATCEA"); cmd("ATH1"); cmd("ATCAF0")
            running = false
        }
    }

    /** Asks for the VIN: OBD-II Mode 09 PID 02, then UDS F190. Not yet tried on an Energica. Read-only. */
    suspend fun readVin(): String = request {
        for ((c, prefix) in listOf("0902" to listOf(0x49, 0x02), "22F190" to listOf(0x62, 0xF1, 0x90))) {
            val lines = runCatching { elm.command(c, 4.0) }.getOrNull() ?: emptyList()
            vin(payload(lines), prefix)?.let { return@request it }
        }
        throw Exception("The bike didn't send its VIN. Check the key is on, or type the VIN in.")
    }

    companion object {
        const val OBD = "OBD 03"

        /** The 17 VIN characters after a reply's prefix (Mode 09 adds a count byte, 01, first). */
        fun vin(bytes: List<Int>, prefix: List<Int>): String? {
            val i = find(prefix, bytes) ?: return null
            var rest = bytes.drop(i + prefix.size)
            if (prefix.first() == 0x49 && rest.firstOrNull() == 0x01 && rest.size >= 18) rest = rest.drop(1)
            val text = rest.filter { it in 0x30..0x5A }.map { it.toChar() }.joinToString("")
            if (text.length < 17) return null
            val v = text.take(17)
            return if (v.all { it.isLetterOrDigit() }) v else null
        }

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
