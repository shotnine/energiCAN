package io.github.shotnine.energican.model

/**
 * Energica's fault codes: which part of the bike each one is about and what it means, in plain words.
 * The codes and their meanings come from Energica's type-approval documentation (2022) and diagnostic
 * data, as documented by the cool-eva project. [lamp] is null where no source says.
 */
data class FaultCode(val code: String, val area: String, val lamp: Boolean?, val meaning: String) {
    sealed interface Reply {
        data object Silent : Reply
        data class Refused(val code: Int) : Reply
        /** [missing] is how many the bike promised that didn't arrive. */
        data class Codes(val codes: List<String>, val missing: Int) : Reply
    }

    companion object {
        val all: List<FaultCode> by lazy {
            TABLE.trimIndent().trim().lines().map { l ->
                val f = l.split("|")
                FaultCode(f[0], f[1], when (f[2]) { "1" -> true; "0" -> false; else -> null }, f[3])
            }
        }
        val areas: List<String> by lazy { all.map { it.area }.distinct() }
        private val byCode by lazy { all.associateBy { it.code } }
        fun find(code: String): FaultCode? = byCode[code.uppercase()]

        /** Every word typed has to appear in the code, the area or the meaning. */
        fun search(text: String): List<FaultCode> {
            val words = text.lowercase().split(Regex("\\s+")).filter { it.isNotEmpty() }
            return all.filter { c ->
                val hay = "${c.code} ${c.area} ${c.meaning}".lowercase()
                words.all { it in hay }
            }
        }

        /** The two-byte form the bike sends, as a scan tool prints it: 0x0562 → P0562, 0xC111 → U0111. */
        fun format(a: Int, b: Int) = "PCBU"[a shr 6] + "%01X%01X%02X".format((a shr 4) and 3, a and 0xF, b)

        /**
         * Stored codes (OBD-II mode 03) from the dongle's reply: 43, how many, then two bytes each. Long replies
         * come as a length line and numbered lines. What's left in the last frame is padding, not codes.
         */
        fun stored(lines: List<String>): Reply {
            val bytes = ArrayList<Int>()
            for (raw in lines) {
                var line = raw.replace(" ", "")
                if (':' in line) line = line.substringAfter(':')
                else if (line.length % 2 == 1) continue   // the length line
                if (!line.all { it in '0'..'9' || it in 'A'..'F' || it in 'a'..'f' }) continue   // NO DATA, SEARCHING… and so on
                line.chunked(2).filter { it.length == 2 }.mapTo(bytes) { it.toInt(16) }
            }
            if (bytes.size >= 3 && bytes[0] == 0x7F && bytes[1] == 0x03) return Reply.Refused(bytes[2])
            if (bytes.size < 2 || bytes[0] != 0x43) return Reply.Silent
            val pairs = bytes.drop(2).take(bytes[1] * 2).chunked(2).filter { it.size == 2 }
            return Reply.Codes(pairs.filter { it[0] != 0 || it[1] != 0 }.map { format(it[0], it[1]) }.distinct(),
                maxOf(0, bytes[1] - pairs.size))
        }

        // code | area | warning lamp | meaning
        private const val TABLE = """
        P0562|12 V and electronics|0|The main controller's supply voltage is too low.
        P0563|12 V and electronics|0|The main controller's supply voltage is too high.
        P0A08|12 V and electronics|0|The 12 V power supply (DC/DC converter) is too hot.
        P0A09|12 V and electronics|0|The 12 V power supply's output is too low.
        P0A10|12 V and electronics|0|The 12 V power supply's output is too high.
        P1028|12 V and electronics|0|Something on the 12 V circuit is drawing an abnormal load.
        P1029|12 V and electronics|0|The odometer's memory couldn't be read or written.
        P0632|12 V and electronics|0|The odometer hasn't been programmed.
        B1018|12 V and electronics|0|Flash storage is nearly full.
        P0605|12 V and electronics|0|Flash storage couldn't be read or written.
        P1000|Battery|0|The battery pack's voltage is too low.
        P1001|Battery|0|The battery pack's voltage is too high.
        P1002|Battery|0|The battery pack is too cold.
        P1003|Battery|0|The battery pack is too hot.
        P0514|Battery|1|A battery temperature reading failed.
        P0516|Battery|1|A battery temperature sensor is short-circuited.
        P0517|Battery|1|A battery temperature sensor has an open circuit.
        P1004|Battery|0|The battery management system reports a cell voltage that's too low.
        P1005|Battery|1|A battery voltage reading failed.
        P1006|Battery|1|A battery voltage reading failed, together with a low cell voltage alarm.
        P1007|Battery|0|The battery management system reports a cell voltage that's too high.
        P1008|Battery|1|The battery management system is misreading a voltage.
        P1009|Battery|1|The battery management system is misreading a voltage, together with a high cell voltage alarm.
        P1064|Battery|0|The battery pack voltage readings don't agree with each other.
        U0113|Battery|0|The battery management system has locked up.
        U0114|Battery|0|The battery management system's data doesn't agree with itself.
        P1030|Battery|0|The main controller reports a cell voltage that's too low.
        P1044|Battery|1|The main controller reports a cell voltage that's too high.
        P1046|Battery|0|The battery pack's cells are out of balance.
        P1047|Battery|0|The battery's charging temperature alarm: too cold to charge.
        U0412|Battery|0|The battery management system sent a status error.
        P1050|Battery|?|A battery statistics record, part 1.
        P1051|Battery|?|A battery statistics record, part 2.
        P1052|Battery|?|A battery statistics record, part 3.
        P1010|High voltage|0|The positive high-voltage contactor is short-circuited.
        P1011|High voltage|0|The positive high-voltage contactor has an open circuit.
        P1012|High voltage|0|The positive high-voltage contactor is welded shut.
        P1013|High voltage|0|The positive high-voltage contactor has a fault.
        P1018|High voltage|0|The negative high-voltage contactor is short-circuited.
        P1019|High voltage|0|The negative high-voltage contactor has an open circuit.
        P1020|High voltage|0|The negative high-voltage contactor is welded shut.
        P1021|High voltage|0|The negative high-voltage contactor has a fault.
        P1025|High voltage|0|The high-voltage start-up (precharge) sequence failed.
        P1026|High voltage|0|The start-up (precharge) sequence failed: the precharge contactor is short-circuited.
        P1027|High voltage|0|The start-up (precharge) sequence failed: the precharge contactor has an open circuit.
        C1000|High voltage|0|Current is leaking between the high-voltage circuit and the chassis.
        C1001|High voltage|0|Current is leaking between the positive high-voltage side and the chassis.
        C1002|High voltage|0|Current is leaking between the negative high-voltage side and the chassis.
        P1043|High voltage|0|The main high-voltage fuse has blown.
        P1014|Charging|0|The fast-charge contactor is short-circuited.
        P1015|Charging|0|The fast-charge contactor has an open circuit.
        P1016|Charging|0|The fast-charge contactor is welded shut.
        P1017|Charging|0|The fast-charge contactor has a fault.
        P1022|Charging|0|The charge contactor is short-circuited.
        P1023|Charging|0|The charge contactor has an open circuit.
        P1024|Charging|0|The charge contactor may be faulty.
        P2503|Charging|0|The charger stopped because its DC voltage was too low.
        P2504|Charging|0|The charger stopped because its DC voltage was too high.
        P1031|Charging|0|The charger's DC connection failed.
        P1032|Charging|0|The charger stopped because it got no instructions for a second.
        P1033|Charging|0|The charger reached its DC current limit.
        P1034|Charging|0|The charger has an internal communication error.
        P1035|Charging|0|The charger stopped because the mains voltage was too high.
        P1036|Charging|0|The charger stopped because the mains voltage was too low.
        P1037|Charging|0|The charger stopped because it was too hot.
        P1038|Charging|0|The charger stopped because it was too cold.
        P1039|Charging|0|The charger's transformer failed, so it can't supply power.
        P1040|Charging|0|The charger's fan has an open circuit.
        P1041|Charging|0|The charger's fan is short-circuited.
        P1042|Charging|0|The charger's fan is stuck.
        P1045|Charging|0|The charging inlet has a fault.
        C1003|Charging|0|The charge manager reports an unspecified error.
        C1004|Charging|0|There's a problem on the control pilot line, or the station isn't compatible.
        C1005|Charging|0|The plug lock has a problem.
        C1006|Charging|0|The charge manager and the bike lost communication.
        C1007|Charging|0|The charge manager has an internal error.
        C1008|Charging|0|The charging station did an emergency stop.
        C1009|Charging|0|The modem that talks to the fast charger has an error.
        C1010|Charging|0|The bike and the station had a protocol error.
        C1011|Charging|0|The charge manager had an application error while talking to the station.
        C1012|Charging|0|The bike and the fast charger couldn't pair (SLAC).
        C1013|Charging|0|There's an error on the AC line.
        C1014|Charging|0|The charge manager reports an unclassified error.
        C1015|Charging|0|Fast charging isn't present.
        C1018|Charging|?|The station delivered more current than the bike asked for.
        P0117|Motor and drive|1|The motor coolant temperature sensor is short-circuited.
        P0118|Motor and drive|1|The motor coolant temperature sensor has an open circuit.
        P0298|Motor and drive|1|The motor oil is too hot.
        P1049|Motor and drive|1|The motor drive (inverter) is too hot.
        U0110|Motor and drive|1|The motor drive (inverter) reports a general error.
        P0A02|Motor and drive|1|The drive's coolant temperature sensor is short-circuited.
        P0A03|Motor and drive|1|The drive's coolant temperature sensor has an open circuit.
        P0335|Motor and drive|1|The motor position sensor has an error.
        U0301|Motor and drive|0|The motor drive's configuration is wrong.
        P0A07|Motor and drive|0|The coolant pump has an open circuit. Energica's documents disagree on P0A05 and P0A07, so this could mean a stuck pump.
        P0A06|Motor and drive|0|The coolant pump is short-circuited.
        P0A05|Motor and drive|0|The coolant pump is stuck. Energica's documents disagree on P0A05 and P0A07, so this could mean an open circuit.
        P2637|Motor and drive|0|The torque feedback has an error.
        P0120|Throttle|1|The throttle sensor has an electrical fault.
        P0121|Throttle|1|The throttle sensor's readings don't make sense.
        P0500|Wheels and brakes|0|The front wheel speed sensor failed.
        P2158|Wheels and brakes|0|The rear wheel speed sensor failed.
        C0065|Wheels and brakes|0|Both wheel speed sensors failed.
        P2162|Wheels and brakes|0|The wheel speed sensors don't agree.
        U0121|Wheels and brakes|0|The ABS unit stopped responding.
        B1000|Lights and horn|0|The position lights have an open circuit.
        B1001|Lights and horn|0|The position lights are short-circuited.
        B1019|Lights and horn|?|The rear position lights have an open circuit.
        B1020|Lights and horn|?|The rear position lights are short-circuited.
        B1002|Lights and horn|0|The brake lights have an open circuit.
        B1003|Lights and horn|0|The brake lights are short-circuited.
        B1004|Lights and horn|0|The left indicator has an open circuit.
        B1005|Lights and horn|0|The left indicator is short-circuited.
        B1006|Lights and horn|0|The right indicator has an open circuit.
        B1007|Lights and horn|0|The right indicator is short-circuited.
        B1008|Lights and horn|0|The indicator controls have a fault.
        B1009|Lights and horn|0|The low beam has an open circuit.
        B1010|Lights and horn|0|The low beam is short-circuited.
        B1011|Lights and horn|0|The low beam has an undefined fault.
        B1012|Lights and horn|0|The high beam has an open circuit.
        B1013|Lights and horn|0|The high beam is short-circuited.
        B1014|Lights and horn|0|The high beam has an undefined fault.
        U0182|Lights and horn|0|The low beam or high beam module isn't responding.
        B1015|Lights and horn|0|The horn has an open circuit.
        B1016|Lights and horn|0|The horn is short-circuited.
        B1017|Lights and horn|0|The passing light was held on for more than 60 seconds.
        U0028|Communication|0|The vehicle data bus went offline.
        U0031|Communication|0|The vehicle data bus went offline on the control processor.
        U0034|Communication|0|The vehicle data bus went offline on the safety processor.
        U0037|Communication|0|The second data bus (DTB) went offline.
        U0040|Communication|0|The second data bus (DTB) went offline on the control processor.
        U0043|Communication|0|The second data bus (DTB) went offline on the safety processor.
        U0111|Communication|1|The battery management system has an internal communication problem.
        U0112|Communication|1|The battery management system's modules aren't communicating with each other.
        U0115|Communication|1|The main controller and the battery management system are set up for different batteries.
        C1016|Communication|0|The asset module reports: no run.
        C1017|Communication|0|The asset module reports: run.
        U1000|Controller self-check|0|The controller's two processors had a communication error.
        P1053|Controller self-check|0|The controller's two processors run mismatched versions.
        P0610|Controller self-check|0|A setting on the control processor is wrong.
        P1054|Controller self-check|0|A setting on the safety processor is wrong.
        P0601|Controller self-check|0|The control processor's memory failed its checksum.
        P1055|Controller self-check|0|The safety processor's memory failed its checksum.
        P1063|Controller self-check|0|The control processor's read-only memory has an error.
        P1056|Controller self-check|0|The safety processor's read-only memory has an error.
        P0603|Controller self-check|0|The control processor had a watchdog or keep-alive memory error.
        P1057|Controller self-check|0|The control processor restarted the safety processor.
        P1058|Controller self-check|0|The safety processor restarted the control processor.
        P2641|Controller self-check|1|The second torque feedback signal failed its safety check.
        P1059|Controller self-check|0|The control processor's KILIS memory has an error.
        P1060|Controller self-check|0|The safety processor's KILIS memory has an error.
        P1061|Controller self-check|0|A safety self-check error; the details are in the controller's own log.
        P1062|Controller self-check|0|A general safety self-check error."""
    }
}
