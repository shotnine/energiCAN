package io.github.shotnine.energican.model

/**
 * The ride screen's blocks in landscape, kept apart from the portrait layout: a left side that stays
 * put and a right side that scrolls. Stored as "left,blocks|right,blocks"; empty = the default.
 */
data class LandscapeLayout(val left: List<String>, val right: List<String>) {
    val stored get() = left.joinToString(",") + "|" + right.joinToString(",")

    /** Up or down within its side. */
    fun move(id: String, delta: Int): LandscapeLayout {
        fun moved(l: List<String>): List<String> {
            val i = l.indexOf(id)
            if (i < 0) return l
            val j = (i + delta).coerceIn(0, l.size - 1)
            return l.toMutableList().also { it[i] = l[j]; it[j] = id }
        }
        return LandscapeLayout(moved(left), moved(right))
    }

    fun switchSide(id: String) = when (id) {
        in left -> LandscapeLayout(left - id, addRight(right, id))
        in right -> LandscapeLayout(left + id, right - id)
        else -> this
    }

    companion object {
        const val KEY = "ride.layoutLandscape"
        const val HIDDEN_KEY = "ride.layoutHiddenLandscape"
        /** Until something is hidden or shown in landscape, it hides what portrait hides. */
        const val SAME_AS_PORTRAIT = "*"
        private val riding = setOf("modes", "indicators", "speed", "power", "powerBar")

        /** [portrait] is every block in portrait order: the starting point, and where new blocks come from. */
        fun load(stored: String, portrait: List<String>): LandscapeLayout {
            val sides = stored.split("|").map { s -> s.split(",").filter { it.isNotEmpty() } }
            if (sides.size != 2) return LandscapeLayout(portrait.filter { it in riding },
                portrait.filter { it !in riding && it != "battery" } + portrait.filter { it == "battery" })
            val left = sides[0].filter { it in portrait }.distinct()
            val right = sides[1].filter { it in portrait && it !in left }.distinct()
            return LandscapeLayout(left, portrait.filter { it !in left && it !in right }.fold(right, ::addRight))
        }

        fun hidden(stored: String, portrait: String): Set<String> =
            (if (stored == SAME_AS_PORTRAIT) portrait else stored).split(",").filter { it.isNotBlank() }.toSet()

        /** At the bottom right, but above a battery that's pinned there. */
        private fun addRight(right: List<String>, id: String) =
            if (id != "battery" && right.lastOrNull() == "battery") right.dropLast(1) + id + "battery" else right + id

        /** Splits the scrolling rows into at most [count] columns of roughly equal (estimated) height. */
        fun columns(rows: List<List<String>>, count: Int): List<List<List<String>>> {
            fun weight(row: List<String>) = if (row[0] == "cells" || row[0] == "spreadLog") 3.0 else 1.0
            val n = minOf(count, rows.size).coerceAtLeast(1)
            val share = rows.sumOf { weight(it) } / n
            val out = mutableListOf(mutableListOf<List<String>>())
            var height = 0.0
            rows.forEachIndexed { i, r ->
                val w = weight(r); val open = n - out.size   // columns still to start
                if (out.last().isNotEmpty() && open > 0 && (height + w / 2 > share || rows.size - i <= open)) {
                    out += mutableListOf<List<String>>(); height = 0.0
                }
                out.last() += r; height += w
            }
            return out
        }
    }
}
