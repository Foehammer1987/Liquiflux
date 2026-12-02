package com.foehammer.console_app

import java.nio.ByteBuffer

/** The Dolby Vision RPU (HEVC NAL unit type 62) of an access unit Android Player sends to the decoder. */
object Dv5Rpu {
    /** The RPU in an Annex-B access unit ([data] from its position to its limit), or null. */
    fun extract(data: ByteBuffer): ByteArray? {
        val b = data.duplicate()
        val end = b.limit()
        var i = b.position()
        while (i + 3 < end) {
            // Start code 00 00 01 (a 4-byte 00 00 00 01 ends the same way).
            if (b.get(i) == 0.toByte() && b.get(i + 1) == 0.toByte() && b.get(i + 2) == 1.toByte()) {
                val start = i + 3
                val type = (b.get(start).toInt() shr 1) and 0x3F
                var next = start
                while (next + 2 < end && !(b.get(next) == 0.toByte() && b.get(next + 1) == 0.toByte() && (b.get(next + 2) == 1.toByte() || b.get(next + 2) == 0.toByte()))) next++
                if (next + 2 >= end) next = end
                if (type == 62 && next - start > 2) return unescape(b, start + 2, next)
                i = next
            } else {
                i++
            }
        }
        return null
    }

    /** Drops the emulation prevention bytes (00 00 03 -> 00 00). */
    private fun unescape(b: ByteBuffer, from: Int, to: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream(to - from)
        var zeros = 0
        for (k in from until to) {
            val v = b.get(k).toInt() and 0xFF
            if (zeros >= 2 && v == 3) {
                zeros = 0
                continue
            }
            zeros = if (v == 0) zeros + 1 else 0
            out.write(v)
        }
        return out.toByteArray()
    }
}
