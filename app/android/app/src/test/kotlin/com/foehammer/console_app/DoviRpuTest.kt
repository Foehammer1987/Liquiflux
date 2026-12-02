package com.foehammer.console_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class DoviRpuTest {
    /** Profile 5 RPUs captured from a 4K film (see dv5-rpus.txt). */
    private val samples: List<ByteArray> by lazy {
        val text = javaClass.getResourceAsStream("/dv5-rpus.txt")!!.bufferedReader().readText()
        text.lines().filter { it.isNotBlank() }.map { line ->
            val hex = line.trim().substringAfterLast(' ')
            ByteArray(hex.length / 2) { hex.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
        }
    }

    @Test
    fun parsesProfile5Samples() {
        assertEquals(3, samples.size)
        val parser = DoviRpuParser()
        for (s in samples) {
            val rpu = parser.parse(s)
            assertNotNull(parser.lastError, rpu)
            rpu!!
            with(rpu.header) {
                assertEquals(2, rpuType)
                assertEquals(5, profile)
                assertTrue(disableResidualFlag)
                assertTrue(blVideoFullRangeFlag)
                assertTrue(coefLog2Denom in 13..32)
            }
            assertEquals(3, rpu.mapping.curves.size)
            assertEquals(DoviRpu.NLQ_NONE, rpu.mapping.nlqMethodIdc)
            for (c in rpu.mapping.curves) {
                assertTrue(c.numPivots >= 2)
                assertEquals(c.numPivots - 1, c.pieces.size)
                assertEquals(c.pivots.sorted(), c.pivots)
            }
            with(rpu.color) {
                assertTrue(yccToRgbMatrixD.any { it != 0.0 })
                assertTrue(rgbToLmsMatrixD.any { it != 0.0 })
                assertTrue(sourceMaxPq in 1..4095 && sourceMinPq < sourceMaxPq)
                assertTrue(signalBitDepth in 8..16)
            }
            val l1 = rpu.l1!!
            assertTrue(l1.minPq <= l1.avgPq && l1.avgPq <= l1.maxPq && l1.maxPq <= 4095)
        }
    }

    /** Prints the first sample's decoded values (shown in the test report's stdout). */
    @Test
    fun dumpFirstSample() {
        val r = DoviRpuParser().parse(samples[0])!!
        println("header=${r.header}")
        println("mapping cs=${r.mapping.mappingColorSpace} cf=${r.mapping.mappingChromaFormatIdc} " +
            "parts=${r.mapping.numXPartitions}x${r.mapping.numYPartitions}")
        r.mapping.curves.forEachIndexed { i, c ->
            println("curve$i pivots=${c.pivots}")
            c.pieces.forEach { p ->
                if (p.mappingIdc == DoviRpu.MAPPING_POLYNOMIAL) println("  poly order=${p.polyOrder} ${p.polyCoef} = ${p.polyCoefD}")
                else println("  mmr order=${p.mmrOrder} const=${p.mmrConstantD} coef=${p.mmrCoefD}")
            }
        }
        with(r.color) {
            println("ycc2rgb=$yccToRgbMatrixD offset=$yccToRgbOffsetD (${yccToRgbOffset})")
            println("rgb2lms=$rgbToLmsMatrixD")
            println("eotf=$signalEotf p0=$signalEotfParam0 p1=$signalEotfParam1 p2=$signalEotfParam2 depth=$signalBitDepth " +
                "cs=$signalColorSpace cf=$signalChromaFormat full=$signalFullRangeFlag " +
                "src min/max pq=$sourceMinPq/$sourceMaxPq diag=$sourceDiagonal")
        }
        println("l1=${r.l1}")
    }

    @Test
    fun truncatedOrCorruptReturnsNull() {
        val good = samples[0]
        val parser = DoviRpuParser()
        for (len in 0 until good.size - 1) {
            assertNull("len $len", parser.parse(good.copyOf(len)))
            assertNotNull(parser.lastError)
        }
        for (bit in 0 until good.size * 8) {
            val bad = good.copyOf()
            bad[bit / 8] = (bad[bit / 8].toInt() xor (0x80 ushr (bit % 8))).toByte()
            assertNull("bit $bit", parser.parse(bad))
        }
        assertNotNull(parser.parse(good)) // state recovers
        assertNull(parser.parse(ByteArray(300) { 0xff.toByte() }))
    }

    @Test
    fun randomAccessUnitsNeverThrow() {
        // What Dv5Renderer.onQueueInputBuffer does with each frame: damaged streams must not throw.
        val rnd = java.util.Random(5)
        val parser = DoviRpuParser()
        repeat(20000) {
            val body = ByteArray(rnd.nextInt(400)).also(rnd::nextBytes)
            if (rnd.nextBoolean() && body.size > 8) { // make it look like an RPU NAL
                body[0] = 0; body[1] = 0; body[2] = 1; body[3] = (62 shl 1).toByte(); body[4] = 1; body[5] = 0x19
            }
            Dv5Rpu.extract(java.nio.ByteBuffer.wrap(body))?.let { parser.parse(it) }
        }
        assertNotNull(parser.parse(samples[0]))
    }

    @Test
    fun reusesPreviousMapping() {
        val reuse = minimalRpu(usePrev = true)
        val parser = DoviRpuParser()
        assertNull(parser.parse(reuse)) // nothing to reuse yet
        assertTrue(parser.lastError!!.contains("previous RPU ID"))

        val first = parser.parse(samples[0])!!
        val next = parser.parse(reuse)!!
        assertSame(first.mapping, next.mapping)
        assertTrue(next.header.usePrevVdrRpu)
        assertFalse(next.header.vdrDmMetadataPresent)
        assertEquals(DoviRpu.COLOR_DEFAULT, next.color)
        assertNull(next.l1)
    }

    /** RPU header for profile 5 with no mapping or DM payload, CRC included. */
    private fun minimalRpu(usePrev: Boolean): ByteArray {
        val w = BitWriter()
        w.u(2, 6); w.u(0, 11); w.u(0, 4); w.u(0, 4) // rpu_type, format, profile, level
        w.u(1, 1); w.u(0, 1); w.u(0, 2); w.ue(23) // seq info, chroma filter, fixed coef, log2 denom
        w.u(1, 2); w.u(1, 1) // normalized idc, bl full range
        w.ue(2); w.ue(2); w.ue(4) // bl/el/vdr bit depth - 8
        w.u(0, 1); w.u(0, 3); w.u(0, 1); w.u(1, 1) // spatial, dm_compression, el spatial, disable residual
        w.u(0, 1); w.u(if (usePrev) 1 else 0, 1); w.ue(0) // no DM, use_prev_vdr_rpu, prev id 0
        val body = w.bytes()
        val crc = DoviRpuParser.crc32Mpeg2(body, 0, body.size)
        return byteArrayOf(0x19) + body +
            byteArrayOf((crc ushr 24).toByte(), (crc ushr 16).toByte(), (crc ushr 8).toByte(), crc.toByte(), 0x80.toByte())
    }

    private class BitWriter {
        private val bits = ArrayList<Int>()
        fun u(v: Int, n: Int) = (n - 1 downTo 0).forEach { bits += (v ushr it) and 1 }
        fun ue(v: Int) {
            val n = 32 - Integer.numberOfLeadingZeros(v + 1)
            u(0, n - 1); u(v + 1, n)
        }
        fun bytes() = ByteArray((bits.size + 7) / 8) { b ->
            (0 until 8).fold(0) { acc, k -> (acc shl 1) or bits.getOrElse(b * 8 + k) { 0 } }.toByte()
        }
    }
}
