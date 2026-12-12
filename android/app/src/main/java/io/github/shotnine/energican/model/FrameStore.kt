package io.github.shotnine.energican.model

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.CanFrame
import io.github.shotnine.energican.ble.nowSec

/** Latest payload per CAN ID, for the sniffer. Publishes a snapshot a few times per second. */
class FrameStore {
    data class Entry(
        val id: Int, val extended: Boolean, val data: List<Int>, val previous: List<Int>,
        val count: Int, val rate: Double, val lastTime: Double, val changedAt: List<Double>,
    ) {
        val idHex get() = CanFrame.format(id, extended)
    }

    var entries by mutableStateOf<List<Entry>>(emptyList()); private set
    var framesPerSecond by mutableDoubleStateOf(0.0); private set
    var totalFrames by mutableIntStateOf(0); private set

    private val table = HashMap<Int, Entry>()
    private val countsAtLastTick = HashMap<Int, Int>()
    private var totalAtLastTick = 0
    private var pendingTotal = 0
    private var lastTick = nowSec()

    fun ingest(f: CanFrame) {
        pendingTotal++
        val e = table[f.id]
        if (e != null) {
            val changed = e.changedAt.toMutableList()
            while (changed.size < f.data.size) changed += f.time
            for (i in f.data.indices) if (i >= e.data.size || e.data[i] != f.data[i]) changed[i] = f.time
            table[f.id] = e.copy(previous = e.data, data = f.data, count = e.count + 1, lastTime = f.time, changedAt = changed)
        } else {
            table[f.id] = Entry(f.id, f.extended, f.data, f.data, 1, 0.0, f.time, List(f.data.size) { 0.0 })
        }
    }

    /** `lists` false skips rebuilding the sorted list the screens show (in the background). */
    fun publish(lists: Boolean = true) {
        val now = nowSec()
        val dt = maxOf(0.05, now - lastTick)
        for ((id, e) in table.entries.toList()) {
            val before = countsAtLastTick[id] ?: 0
            val inst = (e.count - before) / dt
            table[id] = e.copy(rate = if (e.rate == 0.0) inst else e.rate * 0.7 + inst * 0.3)
            countsAtLastTick[id] = e.count
        }
        val inst = (pendingTotal - totalAtLastTick) / dt
        framesPerSecond = framesPerSecond * 0.7 + inst * 0.3
        totalAtLastTick = pendingTotal
        lastTick = now
        totalFrames = pendingTotal
        if (!lists) return
        val sorted = table.values.sortedBy { it.id }
        if (sorted != entries) entries = sorted
    }

    fun clear() {
        table.clear(); countsAtLastTick.clear()
        pendingTotal = 0; totalAtLastTick = 0
        entries = emptyList(); totalFrames = 0; framesPerSecond = 0.0
    }
}
