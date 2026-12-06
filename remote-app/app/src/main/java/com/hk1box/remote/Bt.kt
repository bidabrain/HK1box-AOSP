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
 *
 * One instance per process ([get]): the HID registration outlives the activity, so closing and
 * reopening the app keeps (or quickly restores) the link. The system allows one HID device app
 * at a time and may still hold a registration from an earlier instance of this app, so every
 * registration first clears ours, and a lost registration is retried.
 */
@SuppressLint("MissingPermission") // every entry point checks hasPermission() first
class BtRemote private constructor(private val context: Context) : RemoteLink {
    enum class Status { UNSUPPORTED, OFF, NO_PERMISSION, STARTING, FAILED, WAITING, CONNECTING, CONNECTED }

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
    @Volatile private var registered = false
    /** Between our unregister/register calls: a "not registered" callback is expected then. */
    @Volatile private var registering = false
    /** Box to connect to as soon as the app is registered (user tap or saved box). */
    @Volatile private var pending: BluetoothDevice? = null
    private var attempts = 0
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

    /** Activity resumed: start, or reconnect the saved box if the link dropped meanwhile. */
    fun resume() {
        if (!started) { start(); return }
        refreshBonded()
        if (registered && host == null && status == Status.WAITING) {
            prefs.getString(KEY_HOST, null)
                ?.let { addr -> adapter?.bondedDevices?.firstOrNull { it.address == addr } }
                ?.let { connect(it) }
        }
    }

    fun stop() {
        if (!started) return
        started = false
        release()
        main.removeCallbacksAndMessages(null)
        hid?.let {
            it.unregisterApp()
            adapter?.closeProfileProxy(BluetoothProfile.HID_DEVICE, it)
        }
        hid = null
        host = null
        registered = false
    }

    /** "Retry" button: drop everything and start over. */
    fun restart() {
        stop()
        attempts = 0
        start()
    }

    fun refreshBonded() {
        if (!hasPermission()) return
        bonded = adapter?.bondedDevices.orEmpty()
            .sortedByDescending { it.address == prefs.getString(KEY_HOST, null) }
    }

    /** Connect to a paired box chosen by the user. */
    fun connect(device: BluetoothDevice) {
        status = Status.CONNECTING
        hostName = device.name ?: device.address
        val h = hid
        if (h == null || !registered) {
            // not registered (yet): connect once registration is back
            pending = device
            if (h != null) io.execute { register(h) }
            return
        }
        io.execute {
            if (!h.connect(device)) {
                // the system lost our registration: register again, then connect
                pending = device
                registered = false
                register(h)
            }
        }
    }

    /** Register the HID app, clearing a registration this app may still hold. Runs on [io]. */
    private fun register(h: BluetoothHidDevice) {
        registering = true
        runCatching { h.unregisterApp() }
        val sdp = BluetoothHidDeviceAppSdpSettings(
            "HK1 遥控", "HK1 Box remote", "HK1",
            BluetoothHidDevice.SUBCLASS1_COMBO, DESCRIPTOR,
        )
        if (!h.registerApp(sdp, null, null, io, callback)) {
            registering = false
            retryRegister()
        }
    }

    /** Registration failed or was lost: try again a few times, then show the retry button. */
    private fun retryRegister() {
        if (!started) return
        if (++attempts > MAX_ATTEMPTS) {
            ui { status = Status.FAILED }
            return
        }
        main.postDelayed({
            hid?.let { h -> io.execute { if (!registered && !registering) register(h) } }
        }, 1000L * attempts)
    }

    private val serviceListener = object : BluetoothProfile.ServiceListener {
        override fun onServiceConnected(profile: Int, proxy: BluetoothProfile) {
            val h = proxy as BluetoothHidDevice
            hid = h
            io.execute { register(h) }
        }

        override fun onServiceDisconnected(profile: Int) {
            // Bluetooth turned off or its service restarted: start() again when it is back
            hid = null
            host = null
            registered = false
            started = false
            ui { status = if (adapter?.isEnabled == true) Status.STARTING else Status.OFF }
        }
    }

    private val callback = object : BluetoothHidDevice.Callback() {
        override fun onAppStatusChanged(pluggedDevice: BluetoothDevice?, registered: Boolean) {
            if (!registered && registering) return   // our own unregister before registering
            registering = false
            this@BtRemote.registered = registered
            if (!registered) {
                // our registration is gone (another app took it, or the stack reset)
                host = null
                if (started) {
                    ui { status = Status.STARTING }
                    retryRegister()
                }
                return
            }
            attempts = 0
            val target = pending ?: pluggedDevice ?: prefs.getString(KEY_HOST, null)
                ?.let { addr -> adapter?.bondedDevices?.firstOrNull { it.address == addr } }
            pending = null
            if (target == null) {
                ui { status = Status.WAITING }
                return
            }
            ui { status = Status.CONNECTING; hostName = target.name ?: target.address }
            if (hid?.connect(target) != true) ui { status = Status.WAITING }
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

    companion object {
        @SuppressLint("StaticFieldLeak") // application context only
        @Volatile private var instance: BtRemote? = null

        fun get(context: Context): BtRemote =
            instance ?: synchronized(this) {
                instance ?: BtRemote(context.applicationContext).also { instance = it }
            }

        private const val MAX_ATTEMPTS = 3
        private const val KEY_HOST = "host"
        private const val ID_KEYBOARD: Byte = 1
        private const val ID_CONSUMER: Byte = 2

        /** Report 1: boot-style keyboard (modifiers, reserved, 6 keys). Report 2: one 16-bit consumer usage. */
        private val DESCRIPTOR = byteArrayOf(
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
