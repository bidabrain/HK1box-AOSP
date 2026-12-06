package com.hk1box.remote

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothHidDevice
import android.bluetooth.BluetoothHidDeviceAppSdpSettings
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.util.concurrent.Executors

/**
 * Bluetooth mode: the phone registers as a Bluetooth HID device (keyboard + consumer control,
 * Android 9+ BluetoothHidDevice) and the box, as HID host, receives ordinary key presses.
 * Holding a key keeps it pressed in the report; the box repeats it like any keyboard.
 *
 * Pairing: make the phone discoverable, then pair it from the box (Settings > Connected
 * devices > Pair new device). The paired box is remembered and reconnected on start.
 */
@SuppressLint("MissingPermission") // every entry point checks hasPermission() first
class BtRemote(private val context: Context) : RemoteLink {
    enum class Status { UNSUPPORTED, OFF, NO_PERMISSION, STARTING, WAITING, CONNECTING, CONNECTED }

    var status by mutableStateOf(Status.STARTING)
        private set
    /** Name of the box being connected / connected. */
    var hostName by mutableStateOf<String?>(null)
        private set
    /** Paired devices the user can pick as the box. */
    var bonded by mutableStateOf<List<BluetoothDevice>>(emptyList())
        private set

    private val adapter: BluetoothAdapter? =
        context.getSystemService(BluetoothManager::class.java)?.adapter
    private val prefs = context.getSharedPreferences("bt", Context.MODE_PRIVATE)
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()

    @Volatile private var hid: BluetoothHidDevice? = null
    @Volatile private var host: BluetoothDevice? = null
    @Volatile private var held: RemoteKey? = null
    private var started = false

    private fun ui(block: () -> Unit) = main.post(block)

    fun hasPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            context.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED

    /** Register the HID app (idempotent); call again after permissions or Bluetooth change. */
    fun start() {
        if (started) return
        when {
            adapter == null -> { status = Status.UNSUPPORTED; return }
            !hasPermission() -> { status = Status.NO_PERMISSION; return }
            !adapter.isEnabled -> { status = Status.OFF; return }
        }
        refreshBonded()
        status = Status.STARTING
        started = adapter!!.getProfileProxy(context, serviceListener, BluetoothProfile.HID_DEVICE)
        if (!started) status = Status.UNSUPPORTED
    }

    fun stop() {
        if (!started) return
        started = false
        release()
        hid?.let {
            it.unregisterApp()
            adapter?.closeProfileProxy(BluetoothProfile.HID_DEVICE, it)
        }
        hid = null
        host = null
    }

    fun refreshBonded() {
        if (!hasPermission()) return
        bonded = adapter?.bondedDevices.orEmpty()
            .sortedByDescending { it.address == prefs.getString(KEY_HOST, null) }
    }

    /** Connect to a paired box chosen by the user. */
    fun connect(device: BluetoothDevice) {
        val h = hid ?: return
        status = Status.CONNECTING
        hostName = device.name ?: device.address
        io.execute { if (!h.connect(device)) ui { status = Status.WAITING } }
    }

    private val serviceListener = object : BluetoothProfile.ServiceListener {
        override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
            val h = proxy as BluetoothHidDevice
            hid = h
            val sdp = BluetoothHidDeviceAppSdpSettings(
                "HK1 遥控", "HK1 Box remote", "HK1",
                BluetoothHidDevice.SUBCLASS1_COMBO, DESCRIPTOR,
            )
            if (!h.registerApp(sdp, null, null, io, callback)) ui { status = Status.UNSUPPORTED }
        }

        override fun onServiceDisconnected(profile: Int) {
            hid = null
            host = null
            ui { status = Status.UNSUPPORTED }
        }
    }

    private val callback = object : BluetoothHidDevice.Callback() {
        override fun onAppStatusChanged(pluggedDevice: BluetoothDevice?, registered: Boolean) {
            if (!registered) {
                if (started) ui { status = Status.WAITING }
                return
            }
            ui { status = Status.WAITING }
            val target = pluggedDevice ?: prefs.getString(KEY_HOST, null)
                ?.let { addr -> adapter?.bondedDevices?.firstOrNull { it.address == addr } }
            if (target != null) {
                ui { status = Status.CONNECTING; hostName = target.name ?: target.address }
                hid?.connect(target)
            }
        }

        override fun onConnectionStateChanged(device: BluetoothDevice, state: Int) {
            val name = device.name ?: device.address
            when (state) {
                BluetoothProfile.STATE_CONNECTED -> {
                    host = device
                    prefs.edit().putString(KEY_HOST, device.address).apply()
                    ui { status = Status.CONNECTED; hostName = name; refreshBonded() }
                }
                BluetoothProfile.STATE_CONNECTING -> ui { status = Status.CONNECTING; hostName = name }
                BluetoothProfile.STATE_DISCONNECTED -> {
                    if (host == null || host == device) {
                        host = null
                        ui { status = Status.WAITING }
                    }
                }
            }
        }

        override fun onGetReport(device: BluetoothDevice, type: Byte, id: Byte, bufferSize: Int) {
            val empty = if (id == ID_CONSUMER) ByteArray(2) else ByteArray(8)
            hid?.replyReport(device, type, id, empty)
        }

        override fun onSetReport(device: BluetoothDevice, type: Byte, id: Byte, data: ByteArray) {
            hid?.reportError(device, BluetoothHidDevice.ERROR_RSP_SUCCESS)
        }
    }

    private fun send(key: RemoteKey, down: Boolean): Boolean {
        val h = hid ?: return false
        val d = host ?: return false
        return when (key.page) {
            HidPage.KEYBOARD -> h.sendReport(
                d, ID_KEYBOARD.toInt(),
                byteArrayOf(0, 0, if (down) key.usage.toByte() else 0, 0, 0, 0, 0, 0),
            )
            HidPage.CONSUMER -> {
                val u = if (down) key.usage else 0
                h.sendReport(d, ID_CONSUMER.toInt(), byteArrayOf(u.toByte(), (u shr 8).toByte()))
            }
        }
    }

    override fun press(key: RemoteKey, repeat: Boolean, onResult: (Boolean) -> Unit) {
        io.execute {
            held?.let { send(it, false) }
            val ok = send(key, true)
            held = if (ok) key else null
            onResult(ok)
        }
    }

    override fun release() {
        io.execute {
            held?.let { send(it, false) }
            held = null
        }
    }

    private companion object {
        const val KEY_HOST = "host"
        const val ID_KEYBOARD: Byte = 1
        const val ID_CONSUMER: Byte = 2

        /** Report 1: boot-style keyboard (modifiers, reserved, 6 keys). Report 2: one 16-bit consumer usage. */
        val DESCRIPTOR = byteArrayOf(
            0x05, 0x01, 0x09, 0x06, 0xA1.toByte(), 0x01, 0x85.toByte(), ID_KEYBOARD,
            0x05, 0x07, 0x19, 0xE0.toByte(), 0x29, 0xE7.toByte(), 0x15, 0x00, 0x25, 0x01,
            0x75, 0x01, 0x95.toByte(), 0x08, 0x81.toByte(), 0x02,
            0x95.toByte(), 0x01, 0x75, 0x08, 0x81.toByte(), 0x01,
            0x95.toByte(), 0x06, 0x75, 0x08, 0x15, 0x00, 0x25, 0x65,
            0x05, 0x07, 0x19, 0x00, 0x29, 0x65, 0x81.toByte(), 0x00,
            0xC0.toByte(),
            0x05, 0x0C, 0x09, 0x01, 0xA1.toByte(), 0x01, 0x85.toByte(), ID_CONSUMER,
            0x15, 0x00, 0x26, 0xFF.toByte(), 0x03, 0x19, 0x00, 0x2A, 0xFF.toByte(), 0x03,
            0x75, 0x10, 0x95.toByte(), 0x01, 0x81.toByte(), 0x00,
            0xC0.toByte(),
        )
    }
}
