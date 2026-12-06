package com.hk1box.remote

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.HapticFeedbackConstants
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

private object Palette {
    val bg = Color(0xFF0E1014)
    val surface = Color(0xFF181B22)
    val surfaceHi = Color(0xFF232733)
    val pressed = Color(0xFF2E3442)
    val line = Color(0xFF2A2F3A)
    val text = Color(0xFFE8EAED)
    val muted = Color(0xFF8A93A6)
    val accent = Color(0xFF7DD3C0)
    val accentDim = Color(0xFF1E3A36)
    val danger = Color(0xFFFF6B6B)
    val dangerDim = Color(0xFF3A1E22)
}

enum class Mode { IR, BT }

/**
 * UI-facing wrapper: sends through the current link (infrared or Bluetooth) and keeps the
 * "last sent" line on the main thread. The chosen mode is remembered.
 */
class RemoteState(context: Context, val ir: IrRemote, val bt: BtRemote) {
    private val prefs = context.getSharedPreferences("remote", Context.MODE_PRIVATE)
    var mode by mutableStateOf(
        if (prefs.getString("mode", null) == Mode.BT.name) Mode.BT else Mode.IR
    )
        private set
    var last by mutableStateOf("")
        private set
    private val main = Handler(Looper.getMainLooper())
    private val link: RemoteLink get() = if (mode == Mode.BT) bt else ir

    fun select(m: Mode) {
        if (m == mode) return
        link.release()
        mode = m
        last = ""
        prefs.edit().putString("mode", m.name).apply()
    }

    fun press(key: RemoteKey, repeat: Boolean) {
        val bt = mode == Mode.BT
        link.press(key, repeat) { ok ->
            val text = when {
                !ok && bt -> "未连接盒子"
                !ok -> "发送失败"
                bt -> "已发送 ${key.label}"
                else -> "已发送 ${key.label} · 0x%02X".format(key.ir)
            }
            main.post { last = text }
        }
    }

    fun release() = link.release()
}

private val LocalRemote = staticCompositionLocalOf<RemoteState> { error("no remote") }

class MainActivity : ComponentActivity() {
    private lateinit var state: RemoteState

    private val askPermissions =
        registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
            state.bt.start()
        }
    private val askEnable =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {
            state.bt.start()
        }
    private val askDiscoverable =
        registerForActivityResult(ActivityResultContracts.StartActivityForResult()) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        state = RemoteState(this, IrRemote(this), BtRemote.get(this))
        val actions = BtActions(
            grant = {
                askPermissions.launch(
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) arrayOf(
                        Manifest.permission.BLUETOOTH_CONNECT,
                        Manifest.permission.BLUETOOTH_ADVERTISE,
                    ) else emptyArray()
                )
            },
            enable = { askEnable.launch(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE)) },
            discoverable = {
                askDiscoverable.launch(
                    Intent(BluetoothAdapter.ACTION_REQUEST_DISCOVERABLE)
                        .putExtra(BluetoothAdapter.EXTRA_DISCOVERABLE_DURATION, 120)
                )
            },
        )
        setContent {
            CompositionLocalProvider(LocalRemote provides state) { RemoteScreen(state, actions) }
        }
    }

    override fun onResume() {
        super.onResume()
        if (state.mode == Mode.BT) state.bt.resume()
    }

    // No bt.stop() in onDestroy: the HID registration (and the link to the box) outlives the
    // activity, so reopening the app does not have to register and reconnect.
}

/** Bluetooth set-up steps that need the activity (permission and system dialogs). */
class BtActions(val grant: () -> Unit, val enable: () -> Unit, val discoverable: () -> Unit)

@Composable
private fun RemoteScreen(state: RemoteState, actions: BtActions) {
    var showDigits by remember { mutableStateOf(false) }
    Column(
        Modifier
            .fillMaxSize()
            .background(Palette.bg)
            .systemBarsPadding()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 24.dp, vertical = 16.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Header(state)
        Spacer(Modifier.height(16.dp))
        ModeSwitch(state.mode) {
            state.select(it)
            if (it == Mode.BT) state.bt.start()
        }
        if (state.mode == Mode.BT && state.bt.status != BtRemote.Status.CONNECTED) {
            Spacer(Modifier.height(16.dp))
            BtPanel(state.bt, actions)
        }
        if (state.mode == Mode.IR && !state.ir.available) {
            Spacer(Modifier.height(16.dp))
            Text(
                "这台手机没有检测到红外发射器，按键不会发出信号。",
                color = Palette.danger,
                fontSize = 13.sp,
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(Palette.dangerDim)
                    .padding(14.dp),
            )
        }
        Spacer(Modifier.height(36.dp))
        DPad()
        Spacer(Modifier.height(36.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(28.dp)) {
            LabeledRound(Glyph.Back, RemoteKey.BACK)
            LabeledRound(Glyph.Home, RemoteKey.HOME)
            LabeledRound(Glyph.Menu, RemoteKey.MENU)
        }
        Spacer(Modifier.height(28.dp))
        VolumeBar()
        Spacer(Modifier.height(24.dp))
        DigitsToggle(showDigits) { showDigits = !showDigits }
        AnimatedVisibility(
            visible = showDigits,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) { DigitPad() }
        Spacer(Modifier.height(20.dp))
        Text(
            state.last.ifEmpty { if (state.mode == Mode.BT) "蓝牙 HID" else "NEC · 厂商码 0xFE01" },
            color = Palette.muted,
            fontSize = 12.sp,
        )
    }
}

@Composable
private fun Header(state: RemoteState) {
    val (ready, statusText) = when (state.mode) {
        Mode.IR -> state.ir.available to (if (state.ir.available) "红外就绪" else "无红外发射器")
        Mode.BT -> (state.bt.status == BtRemote.Status.CONNECTED) to btStatusText(state.bt)
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text("HK1 Box", color = Palette.text, fontSize = 26.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(4.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(if (ready) Palette.accent else Palette.danger)
                )
                Spacer(Modifier.width(6.dp))
                Text(
                    statusText,
                    color = Palette.muted,
                    fontSize = 13.sp,
                )
            }
        }
        PressSurface(
            key = RemoteKey.MUTE,
            modifier = Modifier.size(48.dp), shape = CircleShape,
            base = Palette.surface, pressedColor = Palette.pressed,
        ) { GlyphIcon(Glyph.Mute, Palette.text, 22.dp) }
        Spacer(Modifier.width(12.dp))
        PressSurface(
            key = RemoteKey.POWER,
            modifier = Modifier.size(48.dp), shape = CircleShape,
            base = Palette.dangerDim, pressedColor = Palette.danger.copy(alpha = 0.35f),
        ) { GlyphIcon(Glyph.Power, Palette.danger, 22.dp) }
    }
}

@Composable
private fun DPad() {
    Box(
        Modifier
            .size(272.dp)
            .clip(CircleShape)
            .background(Palette.surface)
            .border(1.dp, Palette.line, CircleShape),
        contentAlignment = Alignment.Center,
    ) {
        val arrow = Modifier.size(84.dp)
        PressSurface(RemoteKey.UP, arrow.align(Alignment.TopCenter), CircleShape, repeat = true) { p ->
            GlyphIcon(Glyph.Up, if (p) Palette.accent else Palette.text, 30.dp)
        }
        PressSurface(RemoteKey.DOWN, arrow.align(Alignment.BottomCenter), CircleShape, repeat = true) { p ->
            GlyphIcon(Glyph.Down, if (p) Palette.accent else Palette.text, 30.dp)
        }
        PressSurface(RemoteKey.LEFT, arrow.align(Alignment.CenterStart), CircleShape, repeat = true) { p ->
            GlyphIcon(Glyph.Left, if (p) Palette.accent else Palette.text, 30.dp)
        }
        PressSurface(RemoteKey.RIGHT, arrow.align(Alignment.CenterEnd), CircleShape, repeat = true) { p ->
            GlyphIcon(Glyph.Right, if (p) Palette.accent else Palette.text, 30.dp)
        }
        PressSurface(
            key = RemoteKey.OK,
            modifier = Modifier
                .size(104.dp)
                .border(2.dp, Palette.accent.copy(alpha = 0.55f), CircleShape),
            shape = CircleShape,
            base = Palette.surfaceHi, pressedColor = Palette.accentDim,
        ) { p ->
            Text("OK", color = if (p) Palette.accent else Palette.text, fontSize = 20.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable
private fun LabeledRound(glyph: Glyph, key: RemoteKey) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        PressSurface(key, Modifier.size(64.dp), CircleShape, base = Palette.surface) { p ->
            GlyphIcon(glyph, if (p) Palette.accent else Palette.text, 24.dp)
        }
        Spacer(Modifier.height(8.dp))
        Text(key.label, color = Palette.muted, fontSize = 12.sp)
    }
}

@Composable
private fun VolumeBar() {
    val shape = RoundedCornerShape(32.dp)
    Row(
        Modifier
            .width(260.dp)
            .height(64.dp)
            .clip(shape)
            .background(Palette.surface),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        PressSurface(RemoteKey.VOL_DOWN, Modifier.weight(1f).height(64.dp), RectShapeLeft, repeat = true) { p ->
            GlyphIcon(Glyph.Minus, if (p) Palette.accent else Palette.text, 24.dp)
        }
        Text("音量", color = Palette.muted, fontSize = 13.sp)
        PressSurface(RemoteKey.VOL_UP, Modifier.weight(1f).height(64.dp), RectShapeRight, repeat = true) { p ->
            GlyphIcon(Glyph.Plus, if (p) Palette.accent else Palette.text, 24.dp)
        }
    }
}

private val RectShapeLeft = RoundedCornerShape(topStart = 32.dp, bottomStart = 32.dp)
private val RectShapeRight = RoundedCornerShape(topEnd = 32.dp, bottomEnd = 32.dp)

@Composable
private fun DigitsToggle(open: Boolean, onToggle: () -> Unit) {
    val rotation by animateFloatAsState(if (open) 180f else 0f, label = "chevron")
    Row(
        Modifier
            .clip(RoundedCornerShape(20.dp))
            .pointerInput(Unit) { detectTapGestures { onToggle() } }
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text("数字键", color = Palette.muted, fontSize = 13.sp)
        Spacer(Modifier.width(4.dp))
        GlyphIcon(Glyph.Down, Palette.muted, 16.dp, Modifier.graphicsLayer { rotationZ = rotation })
    }
}

@Composable
private fun DigitPad() {
    Column(
        Modifier.padding(top = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        for (row in listOf(listOf(1, 2, 3), listOf(4, 5, 6), listOf(7, 8, 9), listOf(0))) {
            Row(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                for (n in row) {
                    PressSurface(
                        RemoteKey.digit(n),
                        Modifier.size(width = 76.dp, height = 52.dp), RoundedCornerShape(16.dp),
                        base = Palette.surface,
                    ) { p ->
                        Text("$n", color = if (p) Palette.accent else Palette.text, fontSize = 20.sp)
                    }
                }
            }
        }
    }
}

/**
 * A pressable area that sends [key] on finger down and stops on finger up.
 * [repeat] keys keep sending while held.
 */
@Composable
private fun PressSurface(
    key: RemoteKey,
    modifier: Modifier,
    shape: Shape,
    repeat: Boolean = false,
    base: Color = Color.Transparent,
    pressedColor: Color = Palette.pressed,
    size: Dp? = null,
    content: @Composable BoxScope.(pressed: Boolean) -> Unit,
) {
    val remote = LocalRemote.current
    val view = LocalView.current
    var pressed by remember { mutableStateOf(false) }
    val scale by animateFloatAsState(if (pressed) 0.93f else 1f, label = "scale")
    val color by animateColorAsState(if (pressed) pressedColor else base, label = "color")
    Box(
        modifier
            .let { if (size != null) it.size(size) else it }
            .graphicsLayer { scaleX = scale; scaleY = scale }
            .clip(shape)
            .background(color)
            .pointerInput(key) {
                detectTapGestures(onPress = {
                    pressed = true
                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    remote.press(key, repeat)
                    tryAwaitRelease()
                    remote.release()
                    pressed = false
                })
            },
        contentAlignment = Alignment.Center,
    ) { content(pressed) }
}

private fun btStatusText(bt: BtRemote): String = when (bt.status) {
    BtRemote.Status.UNSUPPORTED -> "这台手机不支持蓝牙遥控"
    BtRemote.Status.OFF -> "手机蓝牙未打开"
    BtRemote.Status.NO_PERMISSION -> "需要蓝牙权限"
    BtRemote.Status.STARTING -> "蓝牙启动中…"
    BtRemote.Status.FAILED -> "蓝牙遥控启动失败"
    BtRemote.Status.WAITING -> "等待盒子连接"
    BtRemote.Status.CONNECTING -> "正在连接 ${bt.hostName ?: "盒子"}…"
    BtRemote.Status.CONNECTED -> "已连接 ${bt.hostName ?: "盒子"}"
}

/** Two-segment "红外 | 蓝牙" switch. */
@Composable
private fun ModeSwitch(mode: Mode, onSelect: (Mode) -> Unit) {
    val shape = RoundedCornerShape(22.dp)
    Row(
        Modifier
            .fillMaxWidth()
            .height(44.dp)
            .clip(shape)
            .background(Palette.surface)
            .padding(4.dp),
    ) {
        for ((m, text) in listOf(Mode.IR to "红外", Mode.BT to "蓝牙")) {
            val selected = m == mode
            val bg by animateColorAsState(if (selected) Palette.accentDim else Color.Transparent, label = "seg")
            Box(
                Modifier
                    .weight(1f)
                    .fillMaxSize()
                    .clip(RoundedCornerShape(18.dp))
                    .background(bg)
                    .pointerInput(m) { detectTapGestures { onSelect(m) } },
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text,
                    color = if (selected) Palette.accent else Palette.muted,
                    fontSize = 14.sp,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                )
            }
        }
    }
}

/** Bluetooth set-up card, shown in Bluetooth mode until the box is connected. */
@Composable
private fun BtPanel(bt: BtRemote, actions: BtActions) {
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(Palette.surface)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        when (bt.status) {
            BtRemote.Status.UNSUPPORTED -> PanelText(
                "这台手机的系统没有开放蓝牙 HID 设备功能，蓝牙模式用不了，请用红外模式。"
            )
            BtRemote.Status.NO_PERMISSION -> {
                PanelText("蓝牙模式需要\u201c附近的设备\u201d权限，用来连接盒子和让盒子搜索到手机。")
                PanelButton("授予权限", actions.grant)
            }
            BtRemote.Status.OFF -> {
                PanelText("手机蓝牙没有打开。")
                PanelButton("打开蓝牙", actions.enable)
            }
            BtRemote.Status.STARTING -> PanelText("正在启动蓝牙遥控…")
            BtRemote.Status.FAILED -> {
                PanelText("蓝牙遥控没能在手机上启动，可能被别的蓝牙键盘类 App 占用，或手机蓝牙状态异常。")
                PanelButton("重试", bt::restart)
            }
            BtRemote.Status.WAITING, BtRemote.Status.CONNECTING, BtRemote.Status.CONNECTED -> {
                if (bt.bonded.isNotEmpty()) {
                    PanelText("已配对的设备，点一下连接：")
                    for (d in bt.bonded) {
                        val name = runCatching { d.name }.getOrNull() ?: d.address
                        Row(
                            Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(Palette.surfaceHi)
                                .pointerInput(d.address) { detectTapGestures { bt.connect(d) } }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                        ) { Text(name, color = Palette.text, fontSize = 14.sp) }
                    }
                }
                PanelText(
                    "第一次使用：点下面的按钮，然后在盒子上打开\u201c设置 → 已连接的设备 → 配对新设备\u201d，" +
                        "选这台手机。配对后以后打开 App 会自动连接。"
                )
                PanelButton("让盒子搜索到本机（120 秒）", actions.discoverable)
            }
        }
    }
}

@Composable
private fun PanelText(text: String) = Text(text, color = Palette.muted, fontSize = 13.sp)

@Composable
private fun PanelButton(text: String, onClick: () -> Unit) {
    Box(
        Modifier
            .fillMaxWidth()
            .height(44.dp)
            .clip(RoundedCornerShape(22.dp))
            .background(Palette.accentDim)
            .pointerInput(text) { detectTapGestures { onClick() } },
        contentAlignment = Alignment.Center,
    ) { Text(text, color = Palette.accent, fontSize = 14.sp, fontWeight = FontWeight.SemiBold) }
}
