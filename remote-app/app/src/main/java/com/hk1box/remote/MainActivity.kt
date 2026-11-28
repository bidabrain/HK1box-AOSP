package com.hk1box.remote

import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.HapticFeedbackConstants
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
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

/** UI-facing wrapper: sends through [IrRemote] and keeps the "last sent" line on the main thread. */
class RemoteState(private val ir: IrRemote) {
    val available get() = ir.available
    var last by mutableStateOf("")
        private set
    private val main = Handler(Looper.getMainLooper())

    fun press(command: Int, label: String, repeat: Boolean) {
        ir.press(command, repeat) { ok ->
            val text = if (ok) "已发送 $label · 0x%02X".format(command) else "发送失败"
            main.post { last = text }
        }
    }

    fun release() = ir.release()
}

private val LocalRemote = staticCompositionLocalOf<RemoteState> { error("no remote") }

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val state = RemoteState(IrRemote(this))
        setContent {
            CompositionLocalProvider(LocalRemote provides state) { RemoteScreen(state) }
        }
    }
}

@Composable
private fun RemoteScreen(state: RemoteState) {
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
        Header(state.available)
        if (!state.available) {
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
            LabeledRound(Glyph.Back, "返回", Hk1Codes.BACK)
            LabeledRound(Glyph.Home, "主页", Hk1Codes.HOME)
            LabeledRound(Glyph.Menu, "菜单", Hk1Codes.MENU)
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
            state.last.ifEmpty { "NEC · 厂商码 0xFE01" },
            color = Palette.muted,
            fontSize = 12.sp,
        )
    }
}

@Composable
private fun Header(available: Boolean) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text("HK1 Box", color = Palette.text, fontSize = 26.sp, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(4.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(
                    Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(if (available) Palette.accent else Palette.danger)
                )
                Spacer(Modifier.width(6.dp))
                Text(
                    if (available) "红外就绪" else "无红外发射器",
                    color = Palette.muted,
                    fontSize = 13.sp,
                )
            }
        }
        PressSurface(
            command = Hk1Codes.MUTE, label = "静音",
            modifier = Modifier.size(48.dp), shape = CircleShape,
            base = Palette.surface, pressedColor = Palette.pressed,
        ) { GlyphIcon(Glyph.Mute, Palette.text, 22.dp) }
        Spacer(Modifier.width(12.dp))
        PressSurface(
            command = Hk1Codes.POWER, label = "电源",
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
        PressSurface(Hk1Codes.UP, "上", arrow.align(Alignment.TopCenter), CircleShape, repeat = true) { p ->
            GlyphIcon(Glyph.Up, if (p) Palette.accent else Palette.text, 30.dp)
        }
        PressSurface(Hk1Codes.DOWN, "下", arrow.align(Alignment.BottomCenter), CircleShape, repeat = true) { p ->
            GlyphIcon(Glyph.Down, if (p) Palette.accent else Palette.text, 30.dp)
        }
        PressSurface(Hk1Codes.LEFT, "左", arrow.align(Alignment.CenterStart), CircleShape, repeat = true) { p ->
            GlyphIcon(Glyph.Left, if (p) Palette.accent else Palette.text, 30.dp)
        }
        PressSurface(Hk1Codes.RIGHT, "右", arrow.align(Alignment.CenterEnd), CircleShape, repeat = true) { p ->
            GlyphIcon(Glyph.Right, if (p) Palette.accent else Palette.text, 30.dp)
        }
        PressSurface(
            command = Hk1Codes.OK, label = "确定",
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
private fun LabeledRound(glyph: Glyph, label: String, command: Int) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        PressSurface(command, label, Modifier.size(64.dp), CircleShape, base = Palette.surface) { p ->
            GlyphIcon(glyph, if (p) Palette.accent else Palette.text, 24.dp)
        }
        Spacer(Modifier.height(8.dp))
        Text(label, color = Palette.muted, fontSize = 12.sp)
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
        PressSurface(Hk1Codes.VOL_DOWN, "音量-", Modifier.weight(1f).height(64.dp), RectShapeLeft, repeat = true) { p ->
            GlyphIcon(Glyph.Minus, if (p) Palette.accent else Palette.text, 24.dp)
        }
        Text("音量", color = Palette.muted, fontSize = 13.sp)
        PressSurface(Hk1Codes.VOL_UP, "音量+", Modifier.weight(1f).height(64.dp), RectShapeRight, repeat = true) { p ->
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
                        Hk1Codes.digit(n), "$n",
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
 * A pressable area that sends [command] on finger down and stops on finger up.
 * [repeat] keys keep sending while held.
 */
@Composable
private fun PressSurface(
    command: Int,
    label: String,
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
            .pointerInput(command) {
                detectTapGestures(onPress = {
                    pressed = true
                    view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                    remote.press(command, label, repeat)
                    tryAwaitRelease()
                    remote.release()
                    pressed = false
                })
            },
        contentAlignment = Alignment.Center,
    ) { content(pressed) }
}
