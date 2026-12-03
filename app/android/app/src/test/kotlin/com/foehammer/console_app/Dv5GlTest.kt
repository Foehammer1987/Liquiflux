package com.foehammer.console_app

import org.junit.Assert.assertEquals
import org.junit.Test
import kotlin.math.pow

/** The CPU half of Dv5Gl's maths on a real RPU: neutral grey must come out neutral. */
class Dv5GlTest {
    private fun pqEotf(e: Double): Double {
        val p = e.coerceAtLeast(0.0).pow(1 / 78.84375)
        return ((p - 0.8359375).coerceAtLeast(0.0) / (18.8515625 - 18.6875 * p)).pow(1 / 0.1593017578125)
    }

    @Test
    fun greyStaysGrey() {
        val raw = javaClass.getResource("/dv5-rpus.txt")!!.readText().lines().first { it.isNotBlank() }.trim().substringAfterLast(" ")
        val rpu = DoviRpuParser().parse(ByteArray(raw.length / 2) { raw.substring(it * 2, it * 2 + 2).toInt(16).toByte() })!!
        // I at mid level, no chroma, reshaped as the shader does (all pieces polynomial here).
        val sig = doubleArrayOf(0.5, 0.5, 0.5)
        val c = DoubleArray(3) { i ->
            val curve = rpu.mapping.curves[i]
            val piv = curve.pivotsD
            val piece = (1 until piv.size - 1).count { sig[i] >= piv[it] }
            val k = curve.pieces[piece].polyCoefD
            (k[0] + k[1] * sig[i] + k.getOrElse(2) { 0.0 } * sig[i] * sig[i]).coerceIn(piv.first(), piv.last())
        }
        val m = rpu.color.yccToRgbMatrixD
        val off = rpu.color.yccToRgbOffsetD
        val lmsp = DoubleArray(3) { r -> (0..2).sumOf { m[r * 3 + it] * (c[it] - off[it]) } }
        val lms = lmsp.map { pqEotf(it) }
        val l2r = Dv5Gl.mul(Dv5Gl.DOVI_LMS2RGB, rpu.color.rgbToLmsMatrixD)
        val rgb = DoubleArray(3) { r -> (0..2).sumOf { l2r[r * 3 + it] * lms[it] } }
        println("grey: reshaped ${c.toList()}, nits ${rgb.map { it * 10000 }}")
        assertEquals(rgb[0], rgb[1], rgb[0] * 0.02)
        assertEquals(rgb[0], rgb[2], rgb[0] * 0.02)
    }

    /** The driver's RGB undone: BT.709 limited range (the 2019 Shield's decoder) and full range. */
    @Test
    fun toYuvUndoesTheDriversConversion() {
        val (m, off) = Dv5Gl.toYuv(android.media.MediaFormat.COLOR_STANDARD_BT709, android.media.MediaFormat.COLOR_RANGE_LIMITED)
        val expected = listOf(0.2126 * 219 / 255, 0.7152 * 219 / 255, 0.0722 * 219 / 255, -0.1146 * 224 / 255, -0.3854 * 224 / 255, 0.5 * 224 / 255, 0.5 * 224 / 255, -0.4542 * 224 / 255, -0.0458 * 224 / 255)
        for (k in 0 until 9) assertEquals(expected[k], m[k].toDouble(), 1e-4)
        assertEquals(16.0 / 255, off[0].toDouble(), 1e-6)
        // White in full range: Y 1, no chroma.
        val (f, fo) = Dv5Gl.toYuv(android.media.MediaFormat.COLOR_STANDARD_BT2020, android.media.MediaFormat.COLOR_RANGE_FULL)
        assertEquals(1.0, (f[0] + f[1] + f[2]).toDouble(), 1e-6)
        assertEquals(0.0, (f[3] + f[4] + f[5]).toDouble(), 1e-6)
        assertEquals(0f, fo[0])
    }
}
