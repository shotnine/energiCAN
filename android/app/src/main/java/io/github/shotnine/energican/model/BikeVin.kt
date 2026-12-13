package io.github.shotnine.energican.model

/**
 * What an Energica VIN says about the bike, from the maker's own filing with NHTSA (October 2022):
 * characters 1–3 are ZNN, 4 is the model and 10 the model year.
 * [model] is null when the letter isn't in the filing; [kWh] when the pack size isn't confirmed.
 */
data class BikeVin(val vin: String, val model: String?, val year: Int?, val kWh: Double?) {
    class Problem(message: String) : Exception(message)

    companion object {
        private val models = mapOf(
            'G' to ("Ego" to 13.4), 'V' to ("Eva" to 13.4), 'S' to ("Eva EsseEsse9" to 13.4),
            'P' to ("Ego+" to 21.5), 'L' to ("Ego+" to 21.5),
            'R' to ("Eva Ribelle" to 21.5), 'D' to ("Eva Ribelle" to 21.5),
            'T' to ("EsseEsse9+" to 21.5), 'Z' to ("EsseEsse9+" to 21.5),
            'F' to ("Experia" to 22.5),
            'K' to ("Experia 2" to null),
        )
        /** F = 2015 to T = 2026, V = 2027 to Z = 2031 (no I, O, Q or U). */
        private const val YEARS = "FGHJKLMNPRSTVWXYZ"

        /** Throws [Problem] with a message for the rider. */
        fun parse(text: String): BikeVin {
            val vin = text.uppercase().filter { !it.isWhitespace() && it != '-' }
            if (vin.length != 17) throw Problem("A VIN has 17 characters; this has ${vin.length}.")
            if (!vin.all { (it in 'A'..'Z' || it in '0'..'9') && it !in "IOQ" })
                throw Problem("A VIN has only letters and numbers, and never I, O or Q.")
            if (!vin.startsWith("ZNN")) throw Problem("Energica VINs start with ZNN.")
            val m = models[vin[3]]
            return BikeVin(vin, m?.first, YEARS.indexOf(vin[9]).takeIf { it >= 0 }?.let { 2015 + it }, m?.second)
        }
    }
}

/** The rider's bike: what the VIN says, kept so battery size and charge times are right. */
object BikeProfile {
    /** "" = not asked yet, "pending" = read the VIN when the bike is next live, "done". */
    const val SETUP = "bike.setup"
    const val KEEP_VIN = "bike.keepVIN"
    const val VIN = "bike.vin"
    const val MODEL = "bike.model"
    const val YEAR = "bike.year"
    /** The pack size the VIN's model has on the spec sheet (0 = not known). */
    const val PACK = "bike.packKWh"

    /** Stores what a VIN says. The VIN itself is kept only if the rider asked for that. */
    fun remember(v: BikeVin) {
        Prefs.string(MODEL, "").value = v.model ?: ""
        Prefs.int(YEAR, 0).value = v.year ?: 0
        Prefs.double(PACK, 0.0).value = v.kWh ?: 0.0
        Prefs.string(VIN, "").value = if (Prefs.bool(KEEP_VIN, false).value) v.vin else ""
        Prefs.string(SETUP, "").value = "done"
    }

    /** Riders who set up their bike or battery before this step existed aren't asked again. */
    val alreadySetUp get() = Prefs.string(MODEL, "").value.isNotEmpty() || Prefs.has(BatteryPack.KEY)
}

/** Energica models and the battery each shipped with (gross figure on the spec sheet; null = not confirmed). */
object BikeModels {
    val all: List<Pair<String, Double?>> = listOf(
        "Ego" to 13.4, "Ego+" to 21.5, "Ego+ RS" to 21.5,
        "Eva" to 13.4, "Eva EsseEsse9" to 13.4, "EsseEsse9+" to 21.5, "EsseEsse9+ RS" to 21.5,
        "Eva Ribelle" to 21.5, "Eva Ribelle RS" to 21.5,
        "Experia" to 22.5, "Experia 2" to null,
    )

    fun kWh(model: String): Double? = all.firstOrNull { it.first == model }?.second

    val years: List<Int> get() = ((java.util.Calendar.getInstance().get(java.util.Calendar.YEAR) + 1) downTo 2014).toList()

    /** Saves the bike and sets the battery size (and the charging figures scaled to it). */
    fun apply(model: String, year: Int, kWh: Double) {
        val pack = BatteryPack(model, kWh)
        Prefs.string(BikeProfile.MODEL, "").value = model
        Prefs.int(BikeProfile.YEAR, 0).value = year
        Prefs.double(BikeProfile.PACK, 0.0).value = kWh(model) ?: 0.0
        Prefs.double(BatteryPack.KEY, BatteryPack.DEFAULT_KWH).value = pack.kWh
        Prefs.double(ChargePlanner.CHARGE_ENERGY_KEY, ChargePlanner.DEFAULT_CHARGE_KWH).value = pack.chargeKWh
        Prefs.double("charge.bikeEtaWhPerPct", 163.0).value = pack.bikeEtaWh
        Prefs.string(BikeProfile.SETUP, "").value = "done"
    }
}
