package com.hk1box.remote

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

enum class Glyph { Power, Mute, Back, Home, Menu, Up, Down, Left, Right, Plus, Minus }

/** Line icons drawn on a 24x24 grid, so no icon library is needed. */
@Composable
fun GlyphIcon(glyph: Glyph, color: Color, size: Dp = 24.dp, modifier: Modifier = Modifier) {
    Canvas(modifier.size(size)) {
        val u = this.size.minDimension / 24f
        val stroke = Stroke(width = 2.2f * u, cap = StrokeCap.Round, join = StrokeJoin.Round)
        fun p(x: Float, y: Float) = Offset(x * u, y * u)
        fun line(x1: Float, y1: Float, x2: Float, y2: Float) =
            drawLine(color, p(x1, y1), p(x2, y2), stroke.width, StrokeCap.Round)
        fun poly(vararg pts: Float, close: Boolean = false) {
            val path = Path().apply {
                moveTo(pts[0] * u, pts[1] * u)
                var i = 2
                while (i < pts.size) { lineTo(pts[i] * u, pts[i + 1] * u); i += 2 }
                if (close) close()
            }
            drawPath(path, color, style = stroke)
        }
        when (glyph) {
            Glyph.Power -> {
                drawArc(color, -60f, 300f, false, p(4.5f, 4.5f), Size(15f * u, 15f * u), style = stroke)
                line(12f, 2.5f, 12f, 11f)
            }
            Glyph.Mute -> {
                speaker(color, stroke, u)
                line(16f, 9.5f, 21f, 14.5f)
                line(21f, 9.5f, 16f, 14.5f)
            }
            Glyph.Back -> {
                poly(9f, 6f, 3.5f, 11.5f, 9f, 17f)
                val path = Path().apply {
                    moveTo(3.5f * u, 11.5f * u)
                    lineTo(14.5f * u, 11.5f * u)
                    cubicTo(18.5f * u, 11.5f * u, 20.5f * u, 14f * u, 20.5f * u, 17f * u)
                    lineTo(20.5f * u, 19f * u)
                }
                drawPath(path, color, style = stroke)
            }
            Glyph.Home -> poly(3.5f, 11f, 12f, 4f, 20.5f, 11f, 20.5f, 20f, 3.5f, 20f, close = true)
            Glyph.Menu -> { line(4f, 7f, 20f, 7f); line(4f, 12f, 20f, 12f); line(4f, 17f, 20f, 17f) }
            Glyph.Up -> poly(6f, 15f, 12f, 9f, 18f, 15f)
            Glyph.Down -> poly(6f, 9f, 12f, 15f, 18f, 9f)
            Glyph.Left -> poly(15f, 6f, 9f, 12f, 15f, 18f)
            Glyph.Right -> poly(9f, 6f, 15f, 12f, 9f, 18f)
            Glyph.Plus -> { line(5f, 12f, 19f, 12f); line(12f, 5f, 12f, 19f) }
            Glyph.Minus -> line(5f, 12f, 19f, 12f)
        }
    }
}

private fun DrawScope.speaker(color: Color, stroke: Stroke, u: Float) {
    val path = Path().apply {
        moveTo(3f * u, 9.5f * u)
        lineTo(7f * u, 9.5f * u)
        lineTo(12f * u, 5f * u)
        lineTo(12f * u, 19f * u)
        lineTo(7f * u, 14.5f * u)
        lineTo(3f * u, 14.5f * u)
        close()
    }
    drawPath(path, color, style = stroke)
}
