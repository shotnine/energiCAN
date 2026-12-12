package io.github.shotnine.energican.ble

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.ArrayDeque
import java.util.UUID

/**
 * Talks to a BLE ELM327-style dongle (e.g. Veepeak OBDCheck BLE+): one characteristic to
 * write commands to, one that notifies with the replies. State is touched on the main thread only.
 * Callers must hold the Bluetooth permissions before scanning or connecting.
 */
@SuppressLint("MissingPermission")
class BleTransport(private val context: Context) {
    enum class State { UNKNOWN, POWERED_OFF, UNAUTHORIZED, UNSUPPORTED, IDLE, SCANNING, CONNECTING, DISCOVERING, READY }

    data class Discovered(val address: String, val name: String, val rssi: Int, val looksLikeOBD: Boolean)

    var state by mutableStateOf(State.UNKNOWN); private set
    val discovered = mutableStateListOf<Discovered>()
    var connectedName by mutableStateOf<String?>(null); private set
    var lastError by mutableStateOf<String?>(null)

    var onData: ((ByteArray) -> Unit)? = null
    var onReady: (() -> Unit)? = null
    var onDisconnect: (() -> Unit)? = null

    private val main = Handler(Looper.getMainLooper())
    private val manager = context.getSystemService(BluetoothManager::class.java)
    private val adapter: BluetoothAdapter? get() = manager?.adapter
    private val prefs = context.getSharedPreferences("ble", Context.MODE_PRIVATE)

    private var gatt: BluetoothGatt? = null
    private var writeChar: BluetoothGattCharacteristic? = null
    private var notifyChar: BluetoothGattCharacteristic? = null
    private var mtu = 23
    private var autoReconnect = false
    /** True from a connect until the rider disconnects: the link is wanted, through reconnects. */
    val wantsLink get() = autoReconnect
    private var scanning = false

    // GATT allows one operation at a time; queue writes until each completes.
    private val writeQueue = ArrayDeque<ByteArray>()
    private var writeBusy = false

    val isReady get() = state == State.READY
    val hasRememberedDevice get() = prefs.getString(KEY_LAST, null) != null

    fun refreshAdapterState() {
        val a = adapter
        state = when {
            a == null -> State.UNSUPPORTED
            !a.isEnabled -> State.POWERED_OFF
            state == State.UNKNOWN || state == State.POWERED_OFF || state == State.UNSUPPORTED -> State.IDLE
            else -> state
        }
    }

    fun startScan() {
        refreshAdapterState()
        val scanner = adapter?.bluetoothLeScanner ?: return
        if (state == State.POWERED_OFF) return
        discovered.clear()
        try {
            scanner.startScan(null, ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build(), scanCallback)
            scanning = true
            if (state != State.READY) state = State.SCANNING
        } catch (e: SecurityException) {
            state = State.UNAUTHORIZED
        }
    }

    fun stopScan() {
        if (scanning) runCatching { adapter?.bluetoothLeScanner?.stopScan(scanCallback) }
        scanning = false
        if (state == State.SCANNING) state = State.IDLE
    }

    fun connect(address: String) {
        val device = runCatching { adapter?.getRemoteDevice(address) }.getOrNull() ?: return
        stopScan()
        lastError = null
        autoReconnect = true
        prefs.edit().putString(KEY_LAST, address).apply()
        openGatt(device)
    }

    /** Reconnects to the last dongle used. */
    fun reconnectLast(): Boolean {
        val addr = prefs.getString(KEY_LAST, null) ?: return false
        refreshAdapterState()
        if (state == State.POWERED_OFF || state == State.UNSUPPORTED) return false
        if (state == State.READY || state == State.CONNECTING || state == State.DISCOVERING) return true
        connect(addr)
        return true
    }

    private fun openGatt(device: BluetoothDevice) {
        gatt?.close()
        state = State.CONNECTING
        gatt = try {
            device.connectGatt(context, false, callback, BluetoothDevice.TRANSPORT_LE)
        } catch (e: SecurityException) {
            state = State.UNAUTHORIZED; null
        }
    }

    fun disconnect() {
        autoReconnect = false
        gatt?.disconnect()
    }

    fun forgetDevice() {
        disconnect()
        prefs.edit().remove(KEY_LAST).apply()
    }

    fun send(text: String) = send(text.toByteArray(Charsets.US_ASCII))

    fun send(data: ByteArray) {
        if (writeChar == null || gatt == null) return
        val chunk = (mtu - 3).coerceAtLeast(20)
        var i = 0
        while (i < data.size) {
            val end = minOf(i + chunk, data.size)
            writeQueue.add(data.copyOfRange(i, end))
            i = end
        }
        pump()
    }

    private fun pump() {
        if (writeBusy) return
        val g = gatt ?: return
        val c = writeChar ?: return
        val next = writeQueue.poll() ?: return
        val type = if (c.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0)
            BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE else BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
        writeBusy = true
        val ok = if (Build.VERSION.SDK_INT >= 33) {
            g.writeCharacteristic(c, next, type) == BluetoothGatt.GATT_SUCCESS
        } else {
            @Suppress("DEPRECATION")
            run { c.writeType = type; c.value = next; g.writeCharacteristic(c) }
        }
        if (!ok) {
            // The stack was busy; try again shortly.
            writeQueue.addFirst(next)
            writeBusy = false
            main.postDelayed({ pump() }, 10)
        }
    }

    private fun resetLink() {
        writeChar = null
        notifyChar = null
        connectedName = null
        writeQueue.clear()
        writeBusy = false
        mtu = 23
    }

    private fun chooseCharacteristics(g: BluetoothGatt) {
        val ordered = g.services.sortedBy { s -> PREFERRED.indexOf(s.uuid).let { if (it < 0) PREFERRED.size else it } }
        var notify: BluetoothGattCharacteristic? = null
        var write: BluetoothGattCharacteristic? = null
        for (s in ordered) {
            val n = s.characteristics.firstOrNull { it.properties and (BluetoothGattCharacteristic.PROPERTY_NOTIFY or BluetoothGattCharacteristic.PROPERTY_INDICATE) != 0 }
            val w = s.characteristics.firstOrNull { it.properties and (BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE) != 0 }
            if (n != null && w != null) { notify = n; write = w; break }
            if (notify == null) notify = n
            if (write == null) write = w
        }
        if (notify == null || write == null) {
            lastError = "This device doesn't expose a serial (notify + write) characteristic."
            disconnect()
            return
        }
        notifyChar = notify
        writeChar = write
        g.setCharacteristicNotification(notify, true)
        val cccd = notify.getDescriptor(CCCD)
        if (cccd == null) {
            state = State.READY
            onReady?.invoke()
            return
        }
        val value = if (notify.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY != 0)
            BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE else BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
        if (Build.VERSION.SDK_INT >= 33) {
            g.writeDescriptor(cccd, value)
        } else {
            @Suppress("DEPRECATION")
            run { cccd.value = value; g.writeDescriptor(cccd) }
        }
    }

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val name = result.scanRecord?.deviceName ?: runCatching { result.device.name }.getOrNull()
            if (name.isNullOrEmpty()) return
            val services = result.scanRecord?.serviceUuids?.map { it.uuid } ?: emptyList()
            val lower = name.lowercase()
            val obdish = services.any { it in PREFERRED } ||
                listOf("obd", "veepeak", "vlink", "elm", "obdlink", "ios-vlink", "ble").any { lower.contains(it) }
            val entry = Discovered(result.device.address, name, result.rssi, obdish)
            main.post {
                val i = discovered.indexOfFirst { it.address == entry.address }
                if (i >= 0) discovered[i] = entry else discovered += entry
                val sorted = discovered.sortedWith(compareBy<Discovered>({ if (it.looksLikeOBD) 0 else 1 }, { -it.rssi }))
                discovered.clear(); discovered.addAll(sorted)
            }
        }

        override fun onScanFailed(errorCode: Int) {
            main.post { lastError = "Bluetooth scan failed ($errorCode)."; scanning = false; if (state == State.SCANNING) state = State.IDLE }
        }
    }

    private val callback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            main.post {
                if (g !== gatt) return@post
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    state = State.DISCOVERING
                    connectedName = runCatching { g.device.name }.getOrNull()
                    if (!g.requestMtu(185)) g.discoverServices()
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    val wasUp = state == State.READY
                    resetLink()
                    state = State.IDLE
                    if (status != BluetoothGatt.GATT_SUCCESS) lastError = "Disconnected (status $status)."
                    onDisconnect?.invoke()
                    if (autoReconnect) {
                        // Come back automatically (e.g. ignition cycled).
                        val device = g.device
                        g.close()
                        gatt = null
                        main.postDelayed({ if (autoReconnect && gatt == null) openGatt(device) }, if (wasUp) 500 else 2000)
                    } else {
                        g.close()
                        gatt = null
                    }
                }
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, newMtu: Int, status: Int) {
            main.post {
                if (status == BluetoothGatt.GATT_SUCCESS) mtu = newMtu
                g.discoverServices()
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            main.post {
                if (g.services.isEmpty()) {
                    lastError = "No services found on this device."
                    disconnect()
                } else {
                    chooseCharacteristics(g)
                }
            }
        }

        override fun onDescriptorWrite(g: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            main.post {
                if (descriptor.uuid != CCCD) return@post
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    lastError = "Couldn't subscribe to the dongle (status $status)."
                    return@post
                }
                state = State.READY
                onReady?.invoke()
            }
        }

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) {
            main.post { writeBusy = false; pump() }
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            main.post { onData?.invoke(value) }
        }

        @Deprecated("Older Android versions")
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT >= 33) return
            @Suppress("DEPRECATION") val v = c.value ?: return
            val copy = v.copyOf()
            main.post { onData?.invoke(copy) }
        }
    }

    companion object {
        private const val KEY_LAST = "lastDevice"
        private val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        private fun short(s: String) = UUID.fromString("0000$s-0000-1000-8000-00805f9b34fb")
        /** Serial services used by common BLE OBD dongles. Veepeak BLE+ uses FFF0. */
        val PREFERRED: List<UUID> = listOf(short("fff0"), short("ffe0"), short("18f0"), UUID.fromString("e7810a71-73ae-499d-8c15-faa9aef0c3f2"))
    }
}
