package com.pcbnchill.teslamidi

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.media.midi.MidiDevice
import android.media.midi.MidiDeviceInfo
import android.media.midi.MidiManager
import android.media.midi.MidiOutputPort
import android.media.midi.MidiReceiver
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid

/**
 * Live MIDI input (M3): USB and virtual devices through MidiManager, and
 * Bluetooth LE MIDI devices found by a scan and opened by the OS (which
 * decodes BLE MIDI into plain MIDI bytes). Raw bytes go to Dart, which
 * parses them. UNVERIFIED on a device until the user's live test.
 */
class MidiInput(
    private val activity: Activity,
    private val onBytes: (ByteArray) -> Unit,
    private val onChange: () -> Unit,
) {
    companion object {
        /** Bluetooth LE MIDI service (MIDI over BLE specification). */
        val BLE_MIDI_SERVICE: ParcelUuid =
            ParcelUuid.fromString("03B80E5A-EDE8-4B33-A751-6CE34EC4C700")
        const val PERMISSION_REQUEST = 4101
        const val SCAN_MILLIS = 10_000L
    }

    private val handler = Handler(Looper.getMainLooper())
    private val manager: MidiManager? =
        if (activity.packageManager.hasSystemFeature(PackageManager.FEATURE_MIDI)) {
            activity.getSystemService(Context.MIDI_SERVICE) as MidiManager?
        } else {
            null
        }
    private var device: MidiDevice? = null
    private var port: MidiOutputPort? = null
    var openId: String? = null
        private set
    private val found = LinkedHashMap<String, BluetoothDevice>()
    var scanning = false
        private set
    private var pendingScan = false

    /** Incremented by every open and close: a late open result is closed. */
    private var openToken = 0
    private val stopScanLater = Runnable { stopScan() }

    private val receiver = object : MidiReceiver() {
        override fun onSend(msg: ByteArray, offset: Int, count: Int, timestamp: Long) {
            val copy = msg.copyOfRange(offset, offset + count)
            handler.post { onBytes(copy) }
        }
    }

    private val deviceCallback = object : MidiManager.DeviceCallback() {
        override fun onDeviceAdded(info: MidiDeviceInfo) = onChange()
        override fun onDeviceRemoved(info: MidiDeviceInfo) {
            if (openId == info.id.toString()) close()
            onChange()
        }
    }

    fun register() {
        @Suppress("DEPRECATION")
        manager?.registerDeviceCallback(deviceCallback, handler)
    }

    fun unregister() {
        manager?.unregisterDeviceCallback(deviceCallback)
        stopScan()
        close()
    }

    val available: Boolean get() = manager != null

    @Suppress("DEPRECATION")
    private fun infos(): List<MidiDeviceInfo> {
        val m = manager ?: return emptyList()
        val all = if (Build.VERSION.SDK_INT >= 33) {
            m.getDevicesForTransport(MidiManager.TRANSPORT_MIDI_BYTE_STREAM).toList()
        } else {
            m.devices.toList()
        }
        // We read from the device's output ports.
        return all.filter { it.outputPortCount > 0 }
    }

    private fun nameOf(info: MidiDeviceInfo): String {
        val p = info.properties
        return p.getString(MidiDeviceInfo.PROPERTY_NAME)
            ?: p.getString(MidiDeviceInfo.PROPERTY_PRODUCT)
            ?: "MIDI device ${info.id}"
    }

    /** Devices as maps for Dart: id, name, kind (usb / bluetooth / virtual), open. */
    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION") // getParcelable(key): the typed one is API 33+
    fun list(): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        // A BLE device opened by the OS shows up as a MIDI device too: list
        // it once.
        val opened = mutableSetOf<String>()
        for (info in infos()) {
            if (info.type == MidiDeviceInfo.TYPE_BLUETOOTH) {
                val bt = info.properties.getParcelable<BluetoothDevice>(
                    MidiDeviceInfo.PROPERTY_BLUETOOTH_DEVICE,
                )
                bt?.address?.let { opened.add(it) }
            }
        }
        for (info in infos()) {
            val kind = when (info.type) {
                MidiDeviceInfo.TYPE_USB -> "usb"
                MidiDeviceInfo.TYPE_BLUETOOTH -> "bluetooth"
                else -> "virtual"
            }
            val id = info.id.toString()
            out.add(mapOf("id" to id, "name" to nameOf(info), "kind" to kind, "open" to (id == openId)))
        }
        for ((address, dev) in found) {
            if (address in opened) continue
            val id = "ble:$address"
            val name = try { dev.name } catch (_: SecurityException) { null } ?: address
            out.add(mapOf("id" to id, "name" to name, "kind" to "bluetooth", "open" to (id == openId)))
        }
        return out
    }

    /** Opens [id] and starts forwarding its bytes. Result: null or an error text. */
    fun open(id: String, done: (String?) -> Unit) {
        val m = manager ?: return done("This phone has no MIDI support.")
        close()
        val token = ++openToken
        val listener = MidiManager.OnDeviceOpenedListener { d ->
            if (token != openToken) {
                // Closed or another device opened meanwhile: never keep it.
                d?.close()
                done(null)
                return@OnDeviceOpenedListener
            }
            if (d == null) {
                done("Could not open the device.")
                return@OnDeviceOpenedListener
            }
            val p = d.openOutputPort(0)
            if (p == null) {
                d.close()
                done("The device has no output to read from.")
                return@OnDeviceOpenedListener
            }
            p.connect(receiver)
            device = d
            port = p
            openId = id
            onChange()
            done(null)
        }
        if (id.startsWith("ble:")) {
            val dev = found[id.removePrefix("ble:")] ?: return done("Scan again: the device was not found.")
            if (!hasBlePermission()) return done("Allow Bluetooth access first (Scan).")
            stopScan()
            m.openBluetoothDevice(dev, listener, handler)
        } else {
            val info = infos().firstOrNull { it.id.toString() == id }
                ?: return done("The device is gone.")
            m.openDevice(info, listener, handler)
        }
    }

    fun close() {
        openToken++
        try { port?.disconnect(receiver) } catch (_: Exception) {}
        try { port?.close() } catch (_: Exception) {}
        try { device?.close() } catch (_: Exception) {}
        port = null
        device = null
        if (openId != null) {
            openId = null
            onChange()
        }
    }

    // ---- Bluetooth LE scan ----

    private fun blePermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= 31) {
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }

    private fun hasBlePermission() = blePermissions().all {
        activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    /** Starts a scan (asks for permission first). Result: null or an error text. */
    fun scan(): String? {
        if (!activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) {
            return "This phone has no Bluetooth LE."
        }
        if (!hasBlePermission()) {
            pendingScan = true
            activity.requestPermissions(blePermissions(), PERMISSION_REQUEST)
            return null
        }
        return startScan()
    }

    fun onPermissionResult(granted: Boolean) {
        if (pendingScan) {
            pendingScan = false
            if (granted) startScan()
        }
        onChange()
    }

    private val scanCallback = object : ScanCallback() {
        override fun onScanFailed(errorCode: Int) {
            handler.removeCallbacks(stopScanLater)
            scanning = false
            onChange()
        }

        @SuppressLint("MissingPermission")
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val dev = result.device ?: return
            if (found.put(dev.address, dev) == null) onChange()
        }
    }

    @SuppressLint("MissingPermission")
    private fun startScan(): String? {
        val bt = activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?
        val scanner = bt?.adapter?.bluetoothLeScanner ?: return "Turn Bluetooth on."
        if (scanning) return null
        // A new scan lists only what it finds (the open device stays).
        val keep = openId?.removePrefix("ble:")
        found.keys.retainAll { it == keep }
        val filter = ScanFilter.Builder().setServiceUuid(BLE_MIDI_SERVICE).build()
        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY).build()
        try {
            scanner.startScan(listOf(filter), settings, scanCallback)
        } catch (e: SecurityException) {
            return "Allow Bluetooth access to scan."
        }
        scanning = true
        onChange()
        handler.removeCallbacks(stopScanLater)
        handler.postDelayed(stopScanLater, SCAN_MILLIS)
        return null
    }

    @SuppressLint("MissingPermission")
    fun stopScan() {
        handler.removeCallbacks(stopScanLater)
        if (!scanning) return
        val bt = activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?
        try { bt?.adapter?.bluetoothLeScanner?.stopScan(scanCallback) } catch (_: Exception) {}
        scanning = false
        onChange()
    }
}
