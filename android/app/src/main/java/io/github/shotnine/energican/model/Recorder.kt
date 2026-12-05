package io.github.shotnine.energican.model

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import io.github.shotnine.energican.ble.CanFrame
import java.io.File
import java.io.FileWriter
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/** Writes every monitored frame to files/Logs/can-<date>.csv (time,id,ext,data). */
class Recorder(private val context: Context) {
    var isRecording by mutableStateOf(false); private set
    var framesWritten by mutableIntStateOf(0); private set
    var currentFile by mutableStateOf<File?>(null); private set

    private var writer: FileWriter? = null
    private val buffer = StringBuilder()
    private var pendingCount = 0

    val logsDirectory: File get() = File(context.filesDir, "Logs").apply { mkdirs() }

    fun start(note: String = "") {
        if (isRecording) return
        val name = "can-" + SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(Date()) + ".csv"
        val f = File(logsDirectory, name)
        val w = runCatching { FileWriter(f) }.getOrNull() ?: return
        w.write("# energiCAN log\n")
        if (note.isNotEmpty()) w.write("# $note\n")
        w.write("time,id,ext,data\n")
        writer = w
        currentFile = f
        framesWritten = 0
        pendingCount = 0
        isRecording = true
    }

    fun record(f: CanFrame) {
        if (!isRecording) return
        buffer.append("%.4f,".format(Locale.US, f.time)).append(f.idHex).append(if (f.extended) ",1," else ",0,")
        f.data.forEach { buffer.append("%02X".format(it)) }
        buffer.append('\n')
        pendingCount++
    }

    fun flush() {
        val w = writer ?: return
        if (buffer.isEmpty()) return
        runCatching { w.write(buffer.toString()); w.flush() }
        buffer.setLength(0)
        framesWritten += pendingCount
        pendingCount = 0
    }

    fun stop() {
        flush()
        runCatching { writer?.close() }
        writer = null
        isRecording = false
    }

    fun allLogs(): List<File> =
        (logsDirectory.listFiles() ?: emptyArray()).filter { it.extension == "csv" }.sortedByDescending { it.name }
}
