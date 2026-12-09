package io.github.shotnine.energican.ble

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.cancellation.CancellationException

/** Command / response driver for ELM327-compatible adapters. All calls on the main thread. */
class Elm327(val transport: BleTransport, private val scope: CoroutineScope) {
    enum class Mode { OFFLINE, IDLE, BUSY, MONITORING }

    var mode by mutableStateOf(Mode.OFFLINE); private set
    var adapterInfo by mutableStateOf(""); private set
    var initError by mutableStateOf<String?>(null); private set
    var overflowCount by mutableIntStateOf(0); private set
    val terminal = mutableStateListOf<String>()
    var currentFilter by mutableStateOf(CanFilter()); private set

    var onFrame: ((CanFrame) -> Unit)? = null
    var onInitialized: (() -> Unit)? = null

    private val rx = StringBuilder()
    private val collected = ArrayList<String>()
    private var pending: CompletableDeferred<List<String>>? = null
    private var commandInFlight = false
    private var stoppingMonitor = false
    private var wantMonitor = false
    private var rotationJob: Job? = null
    /** Raw-frame mode is known to be set, and the filter the adapter holds, so switches can skip commands. */
    private var rawFramesSet = false
    private var adapterFilter: Pair<String, String>? = null

    val isMonitoring get() = mode == Mode.MONITORING

    init {
        transport.onData = { receive(it) }
        transport.onReady = { scope.launch { initialize() } }
        transport.onDisconnect = {
            mode = Mode.OFFLINE
            wantMonitor = false
            rawFramesSet = false
            adapterFilter = null
            rotationJob?.cancel()
            pending?.completeExceptionally(ElmException.notConnected())
            pending = null
        }
    }

    suspend fun initialize() {
        initError = null
        rawFramesSet = false
        adapterFilter = null
        mode = Mode.BUSY
        try {
            runCatching { command("ATZ", 5.0) }          // reset; slow on clones
            expectOK("ATE0")                              // echo off
            expectOK("ATL0")                              // no linefeeds
            expectOK("ATS0")                              // no spaces
            expectOK("ATH1")                              // show CAN IDs
            expectOK("ATSP6")                             // ISO 15765-4 CAN 11-bit 500k
            runCatching { command("ATCSM1") }             // silent monitoring: never ACK
            val info = runCatching { command("ATI").joinToString(" ") }.getOrDefault("")
            val desc = runCatching { command("AT@1").joinToString(" ") }.getOrDefault("")
            adapterInfo = listOf(info, desc).filter { it.isNotEmpty() }.joinToString(" · ")
            mode = Mode.IDLE
            onInitialized?.invoke()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            initError = e.message
            mode = Mode.IDLE
        }
    }

    /** Sends one command and returns the reply lines (without the '>' prompt). */
    suspend fun command(cmd: String, timeout: Double = 3.0): List<String> {
        if (!transport.isReady) throw ElmException.notConnected()
        if (mode == Mode.MONITORING) stopMonitor()
        while (commandInFlight) delay(20)
        if (mode == Mode.MONITORING && !commandInFlight) stopMonitor()
        commandInFlight = true
        noteStateChange(cmd)
        try {
            appendTerminal("> $cmd")
            val lines = awaitPrompt(timeout, cmd) { transport.send(cmd + "\r") }
            lines.forEach { appendTerminal(it) }
            return lines
        } finally {
            commandInFlight = false
        }
    }

    /** Commands that change the CAN formatting or receive filter invalidate what we cached. */
    private fun noteStateChange(cmd: String) {
        val c = cmd.uppercase().replace(" ", "")
        if (c.startsWith("ATCAF")) rawFramesSet = c == "ATCAF0"
        if (c.startsWith("ATZ") || c.startsWith("ATD") || c.startsWith("ATWS")) { rawFramesSet = false; adapterFilter = null }
        if (c.startsWith("ATCRA") || c.startsWith("ATCF") || c.startsWith("ATCM")) adapterFilter = null
    }

    suspend fun expectOK(cmd: String): List<String> {
        val lines = command(cmd)
        if (lines.contains("?")) throw ElmException.unsupported(cmd)
        return lines
    }

    /**
     * Sends raw 11-bit frames in order and returns frames seen on [listenId] after each.
     * The only path in the app that puts anything on the bike's bus. Monitoring is
     * stopped first; the caller restarts it.
     */
    suspend fun transmit(frames: List<TxFrame>, listenId: Int, waitMs: Int = 200): List<CanFrame> {
        stopMonitor()
        val replies = ArrayList<CanFrame>()
        expectOK("ATCAF0")
        runCatching { command("ATAR") }
        expectOK("ATCRA %03X".format(listenId))
        expectOK("ATST %02X".format((waitMs / 4).coerceIn(1, 255)))
        try {
            for (f in frames) {
                if (f.id > 0x7FF || f.data.size !in 1..8) throw ElmException.unsupported("frame ${f.id}")
                expectOK("ATSH %03X".format(f.id))
                val hex = f.data.hex("")
                appendTerminal("TX %03X ".format(f.id) + f.data.hex())
                val lines = command(hex, 3.0)
                if (lines.contains("?")) throw ElmException.unsupported(hex)
                lines.firstOrNull { it.contains("ERROR") || it.contains("BUS") }?.let { throw ElmException.busError(it) }
                val now = nowSec()
                replies += lines.mapNotNull { CanFrame.parse(it, now) }
            }
        } finally {
            restoreAfterTransmit()
        }
        return replies
    }

    private suspend fun restoreAfterTransmit() {
        runCatching { command("ATST 32") }
        runCatching { command("ATCRA") }
    }

    suspend fun sendRaw(text: String) {
        try { command(text, 6.0) } catch (e: CancellationException) { throw e } catch (e: Exception) { appendTerminal("! ${e.message}") }
    }

    fun clearTerminal() = terminal.clear()

    suspend fun startMonitor(filter: CanFilter) = startMonitor(listOf(filter))

    /** Monitors several filter groups in turn, [dwell] seconds each. */
    suspend fun startMonitor(filters: List<CanFilter>, dwell: Double = 0.7) = startSchedule(filters.map { it to dwell })

    /** Monitors filter groups in turn, each for its own number of seconds. [skip] is asked before each
     *  step (by index) and can pass over it for now, keeping the adapter on the current filter longer. */
    suspend fun startSchedule(schedule: List<Pair<CanFilter, Double>>, skip: ((Int) -> Boolean)? = null) {
        val first = schedule.firstOrNull() ?: return
        rotationJob?.cancel()
        rotationJob = null
        overflowCount = 0
        monitorOne(first.first)
        if (schedule.size <= 1) return
        rotationJob = scope.launch {
            var i = 0
            while (isActive) {
                delay((schedule[i].second * 1000).toLong())
                if (!isActive || mode != Mode.MONITORING) return@launch
                i = (i + 1) % schedule.size
                if (schedule[i].first == currentFilter) continue
                if (skip?.invoke(i) == true) continue
                try {
                    monitorOne(schedule[i].first)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    appendTerminal("! ${e.message}")
                    return@launch
                }
            }
        }
    }

    private suspend fun monitorOne(filter: CanFilter) {
        if (mode == Mode.MONITORING) endMonitor()
        if (!rawFramesSet) expectOK("ATCAF0")
        applyFilter(filter)
        currentFilter = filter
        wantMonitor = true
        beginMonitor()
    }

    suspend fun stopMonitor() {
        val job = rotationJob
        rotationJob = null
        job?.cancel()
        endMonitor()
    }

    private suspend fun endMonitor() {
        wantMonitor = false
        if (mode != Mode.MONITORING) return
        stoppingMonitor = true
        runCatching { awaitPrompt(2.0, "stop") { transport.send("\r") } }
        stoppingMonitor = false
        mode = Mode.IDLE
    }

    private fun beginMonitor() {
        mode = Mode.MONITORING
        rx.clear()
        appendTerminal("> ATMA")
        transport.send("ATMA\r")
    }

    private suspend fun applyFilter(f: CanFilter) {
        if (f.isEmpty) {
            runCatching { command("ATCRA") }
            runCatching { command("ATAR") }
            adapterFilter = null
            return
        }
        // Exact or masked, every filter is an ID + mask pair (exact = mask 7FF): two commands, no clearing.
        val id = f.id.trim().uppercase()
        val mask = f.mask.trim().uppercase().ifEmpty { "7FF" }
        if (adapterFilter == id to mask) return
        expectOK("ATCF $id")
        expectOK("ATCM $mask")
        adapterFilter = id to mask
    }

    // Receive path

    private fun receive(data: ByteArray) {
        for (b in data) {
            when (val c = (b.toInt() and 0xFF).toChar()) {
                '>' -> { flushLine(); handlePrompt() }
                '\r', '\n' -> flushLine()
                '\u0000' -> {}
                else -> rx.append(c)
            }
        }
    }

    private fun flushLine() {
        if (rx.isEmpty()) return
        val line = rx.toString().trim()
        rx.clear()
        if (line.isEmpty()) return
        if (mode == Mode.MONITORING && !stoppingMonitor) {
            val frame = CanFrame.parse(line, nowSec())
            when {
                frame != null -> onFrame?.invoke(frame)
                line.contains("BUFFER FULL") -> overflowCount++
                else -> appendTerminal(line)
            }
        } else {
            collected += line
        }
    }

    private fun handlePrompt() {
        if (mode == Mode.MONITORING && !stoppingMonitor) {
            // The adapter dropped out of ATMA by itself (usually BUFFER FULL).
            if (wantMonitor) transport.send("ATMA\r") else mode = Mode.IDLE
            return
        }
        val lines = collected.filter { it != "STOPPED" }
        collected.clear()
        pending?.complete(lines)
        pending = null
    }

    private suspend fun awaitPrompt(timeout: Double, label: String, send: () -> Unit): List<String> {
        collected.clear()
        val d = CompletableDeferred<List<String>>()
        pending = d
        send()
        val r = withTimeoutOrNull((timeout * 1000).toLong()) { d.await() }
        if (r == null) {
            if (pending === d) pending = null
            throw ElmException.timeout(label)
        }
        return r
    }

    private fun appendTerminal(s: String) {
        terminal += s
        if (terminal.size > 500) terminal.removeRange(0, terminal.size - 500)
    }
}
