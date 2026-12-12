package io.github.shotnine.energican.model

/**
 * What an Energica VIN says about the bike, from the maker's own filing with NHTSA (October 2022):
 * characters 1–3 are ZNN, 4 is the model and 10 the model year.
 * [model] is null when the letter isn't in the filing; [kWh] when the pack size isn't confirmed.
 */
data class BikeVin(val model: String?, val year: Int?, val kWh: Double?) {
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
            return BikeVin(m?.first, YEARS.indexOf(vin[9]).takeIf { it >= 0 }?.let { 2015 + it }, m?.second)
        }
    }
}
