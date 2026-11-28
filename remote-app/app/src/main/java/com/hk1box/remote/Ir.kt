package com.hk1box.remote

import android.content.Context
import android.hardware.ConsumerIrManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.concurrent.Executors

/**
 * NEC infrared encoding.
 *
 * One frame: 9 ms mark + 4.5 ms space, then 32 bits sent LSB first
 * (custom low byte, custom high byte, command, ~command), then a 560 us stop mark.
 * Bit 0 = 560 us mark + 560 us space, bit 1 = 560 us mark + 1690 us space.
 * Amlogic's driver reports the 16-bit custom code as (high byte << 8 | low byte),
 * so custom code 0xfe01 is sent as 0x01 then 0xfe.
 */
object Nec {
    const val CARRIER_HZ = 38_000

    fun frame(custom: Int, command: Int): IntArray {
        val bytes = intArrayOf(
            custom and 0xff,
            (custom shr 8) and 0xff,
            command and 0xff,
            command.inv() and 0xff,
        )
        val pattern = ArrayList<Int>(2 + 64 + 1)
        pattern += 9000
        pattern += 4500
        for (b in bytes) {
            for (bit in 0 until 8) {
                pattern += 560
                pattern += if ((b shr bit) and 1 == 1) 1690 else 560
            }
        }
        pattern += 560
        return pattern.toIntArray()
    }
}

/**
 * Remote map "amlogic-remote-2" (NEC custom code 0xfe01) as loaded by the driver from the DTB
 * (custom_maps). The vendor/etc/remote.tab2 file has different codes but is never loaded:
 * the remotecfg service for it is commented out in init.amlogic.rc.
 */
object Hk1Codes {
    const val CUSTOM = 0xfe01

    const val POWER = 0x40    // KEY_POWER
    const val MUTE = 0x41     // KEY_MUTE
    const val UP = 0x16       // KEY_UP
    const val DOWN = 0x1a     // KEY_DOWN
    const val LEFT = 0x51     // KEY_LEFT
    const val RIGHT = 0x50    // KEY_RIGHT
    const val OK = 0x13       // KEY_ENTER -> DPAD_CENTER
    const val BACK = 0x19     // KEY_BACK
    const val HOME = 0x11     // KEY_HOME
    const val MENU = 0x4c     // KEY_MENU
    const val VOL_UP = 0x18   // KEY_VOLUMEUP
    const val VOL_DOWN = 0x10 // KEY_VOLUMEDOWN

    private val DIGITS = intArrayOf(0x01, 0x4e, 0x0d, 0x0c, 0x4a, 0x09, 0x08, 0x46, 0x05, 0x04)

    /** Digit n (0..9) -> command. */
    fun digit(n: Int): Int = DIGITS[n]
}

/** Sends frames on one background thread; holding a key resends the frame after a short delay. */
class IrRemote(context: Context) {
    private val manager = context.getSystemService(ConsumerIrManager::class.java)
    val available: Boolean = manager?.hasIrEmitter() == true

    private val scope = CoroutineScope(
        SupervisorJob() + Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    )
    private var holdJob: Job? = null

    private fun transmit(command: Int): Boolean = try {
        manager?.transmit(Nec.CARRIER_HZ, Nec.frame(Hk1Codes.CUSTOM, command))
        manager != null
    } catch (e: Exception) {
        false
    }

    /** Called on finger down. [repeat] keys keep firing while held. */
    fun press(command: Int, repeat: Boolean, onResult: (Boolean) -> Unit) {
        holdJob?.cancel()
        holdJob = scope.launch {
            onResult(transmit(command))
            if (!repeat) return@launch
            delay(420)
            while (isActive) {
                transmit(command)
                delay(50) // a frame takes ~68 ms, so this repeats roughly every 120 ms
            }
        }
    }

    /** Called on finger up. */
    fun release() {
        holdJob?.cancel()
        holdJob = null
    }
}
