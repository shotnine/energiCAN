package io.github.shotnine.energican.ble

fun ByteArray.hex(sep: String = " "): String = joinToString(sep) { "%02X".format(it.toInt() and 0xFF) }
fun List<Int>.hex(sep: String = " "): String = joinToString(sep) { "%02X".format(it) }

fun nowSec(): Double = System.currentTimeMillis() / 1000.0

/** One CAN frame. Data bytes are 0..255 ints. */
data class CanFrame(val id: Int, val extended: Boolean, val data: List<Int>, val time: Double) {
    val idHex: String get() = format(id, extended)

    companion object {
        fun format(id: Int, extended: Boolean) = if (extended) "%08X".format(id) else "%03X".format(id)

        /**
         * Parses one ELM327 monitor line (ATH1, ATS0). Standard frames: 3 hex ID digits + data,
         * so the length is odd. Extended frames: 8 ID digits + data, so the length is even.
         */
        fun parse(raw: String, time: Double): CanFrame? {
            val line = raw.replace(" ", "")
            if (line.length < 3 || !line.all { it.isDigit() || it.uppercaseChar() in 'A'..'F' }) return null
            val extended = line.length % 2 == 0
            val idLen = if (extended) 8 else 3
            if (line.length < idLen) return null
            val id = line.substring(0, idLen).toLongOrNull(16)?.toInt() ?: return null
            val data = ArrayList<Int>()
            var i = idLen
            while (i + 1 < line.length) {
                data += line.substring(i, i + 2).toIntOrNull(16) ?: return null
                i += 2
            }
            if (data.size > 8) return null
            return CanFrame(id, extended, data, time)
        }
    }
}

/** Receive filter for monitor mode. The bike sends ~1300 frames/s, far more than BLE carries. */
data class CanFilter(val id: String = "", val mask: String = "") {
    val isEmpty: Boolean get() = id.isBlank()

    fun passes(canId: Int): Boolean {
        val i = id.trim().toIntOrNull(16) ?: return true
        val m = mask.trim().toIntOrNull(16) ?: 0x7FF
        return (canId and m) == (i and m)
    }

    companion object {
        /** Splits IDs into filters that each pass at most [maxPass] distinct IDs. */
        fun groups(ids: Collection<Int>, maxPass: Int = 4): List<CanFilter> {
            val out = ArrayList<CanFilter>()
            var current = ArrayList<Int>()
            for (id in ids.toSortedSet()) {
                val trial = current + id
                if (current.isEmpty() || passCount(trial) <= maxPass) {
                    current = ArrayList(trial)
                } else {
                    out += covering(current)
                    current = arrayListOf(id)
                }
            }
            if (current.isNotEmpty()) out += covering(current)
            return out
        }

        fun passCount(ids: List<Int>): Int {
            val first = ids.firstOrNull() ?: return 0
            var differing = 0
            for (id in ids) differing = differing or (id xor first)
            return 1 shl Integer.bitCount(differing and 0x7FF)
        }

        /** One ID/mask that passes every given ID (and maybe a few others). */
        fun covering(ids: List<Int>): CanFilter {
            val first = ids.firstOrNull() ?: return CanFilter()
            if (ids.size == 1) return CanFilter("%03X".format(first), "")
            var differing = 0
            for (id in ids) differing = differing or (id xor first)
            val mask = differing.inv() and 0x7FF
            return CanFilter("%03X".format(first and mask), "%03X".format(mask))
        }
    }
}

data class TxFrame(val id: Int, val data: List<Int>)

class ElmException(message: String) : Exception(message) {
    companion object {
        fun notConnected() = ElmException("Dongle is not connected.")
        fun timeout(c: String) = ElmException("No reply to $c.")
        fun unsupported(c: String) = ElmException("Dongle answered '?' to $c.")
        fun busError(m: String) = ElmException("CAN bus error while sending: $m")
    }
}
