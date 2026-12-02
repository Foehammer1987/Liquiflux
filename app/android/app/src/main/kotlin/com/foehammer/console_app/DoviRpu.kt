package com.foehammer.console_app

/**
 * One decoded Dolby Vision RPU: the active header, reshaping (mapping) and colour metadata,
 * as FFmpeg's AVDOVIMetadata (libavutil/dovi_meta.h). Fixed-point values keep FFmpeg's
 * numerators/denominators; the `*D` properties give them as doubles for the shader.
 */
data class DoviRpu(
    val header: Header,
    val mapping: Mapping,
    val color: Color,
    /** Dynamic L1 extension block of this RPU, if present. */
    val l1: L1?,
) {
    data class Header(
        val rpuType: Int,
        val rpuFormat: Int,
        val vdrRpuProfile: Int,
        val vdrRpuLevel: Int,
        val chromaResamplingExplicitFilterFlag: Boolean,
        val coefDataType: Int,
        val coefLog2Denom: Int,
        val vdrRpuNormalizedIdc: Int,
        val blVideoFullRangeFlag: Boolean,
        val blBitDepth: Int,
        val elBitDepth: Int,
        val vdrBitDepth: Int,
        val spatialResamplingFilterFlag: Boolean,
        val elSpatialResamplingFilterFlag: Boolean,
        val disableResidualFlag: Boolean,
        val extMappingIdc0_4: Int,
        val extMappingIdc5_7: Int,
        // Not in AVDOVIRpuDataHeader; per-RPU flags and the profile FFmpeg uses while parsing.
        val dmCompression: Int,
        val vdrDmMetadataPresent: Boolean,
        val usePrevVdrRpu: Boolean,
        val profile: Int,
    )

    data class Mapping(
        val vdrRpuId: Int,
        val mappingColorSpace: Int,
        val mappingChromaFormatIdc: Int,
        val curves: List<Curve>,
        val nlqMethodIdc: Int,
        val nlqPivots: List<Int>,
        val numXPartitions: Long,
        val numYPartitions: Long,
        val nlq: List<Nlq>,
    )

    /** One component's reshaping curve: pieces[i] maps base-layer codes pivots[i]..pivots[i+1]. */
    data class Curve(val pivots: List<Int>, val pieces: List<Piece>, val blBitDepth: Int) {
        val numPivots get() = pivots.size
        /** Pivots normalised to 0..1 as libplacebo does: pivot / (2^bl_bit_depth - 1). */
        val pivotsD get() = pivots.map { it.toDouble() / ((1 shl blBitDepth) - 1) }
    }

    /** One piece; coefficients are fixed point over 2^coefLog2Denom (FFmpeg's int64 fields). */
    data class Piece(
        val mappingIdc: Int,
        val polyOrder: Int,
        val polyCoef: List<Long>,
        val mmrOrder: Int,
        val mmrConstant: Long,
        val mmrCoef: List<List<Long>>,
        val coefLog2Denom: Int,
    ) {
        private val scale get() = 1.0 / (1L shl coefLog2Denom).toDouble()
        val polyCoefD get() = polyCoef.map { it * scale }
        val mmrConstantD get() = mmrConstant * scale
        val mmrCoefD get() = mmrCoef.map { o -> o.map { it * scale } }
    }

    data class Nlq(
        val nlqOffset: Int,
        val vdrInMax: Long,
        val linearDeadzoneSlope: Long,
        val linearDeadzoneThreshold: Long,
    )

    /** AVRational without reduction, as FFmpeg's av_make_q. */
    data class Q(val num: Long, val den: Long) {
        val d get() = if (den == 0L) 0.0 else num.toDouble() / den
    }

    data class Color(
        val dmMetadataId: Int,
        val sceneRefreshFlag: Int,
        val yccToRgbMatrix: List<Q>,
        val yccToRgbOffset: List<Q>,
        val rgbToLmsMatrix: List<Q>,
        val signalEotf: Int,
        val signalEotfParam0: Int,
        val signalEotfParam1: Int,
        val signalEotfParam2: Long,
        val signalBitDepth: Int,
        val signalColorSpace: Int,
        val signalChromaFormat: Int,
        val signalFullRangeFlag: Int,
        val sourceMinPq: Int,
        val sourceMaxPq: Int,
        val sourceDiagonal: Int,
    ) {
        val yccToRgbMatrixD get() = yccToRgbMatrix.map { it.d }
        val yccToRgbOffsetD get() = yccToRgbOffset.map { it.d }
        val rgbToLmsMatrixD get() = rgbToLmsMatrix.map { it.d }
    }

    data class L1(val minPq: Int, val maxPq: Int, val avgPq: Int)

    companion object {
        const val MAPPING_POLYNOMIAL = 0
        const val MAPPING_MMR = 1
        const val NLQ_NONE = -1
        const val NLQ_LINEAR_DZ = 0

        private fun q(den: Long, vararg n: Long) = n.map { Q(it, den) }

        /** ff_dovi_color_default: used when an RPU carries no DM metadata. */
        val COLOR_DEFAULT = Color(
            0, 0,
            q(8192, 9575, 0, 14742, 9575, 1754, 4383, 9575, 17372, 0),
            listOf(Q(1, 4), Q(2, 1), Q(2, 1)),
            q(16384, 5845, 9702, 837, 2568, 12256, 1561, 0, 679, 15705),
            39322, 15867, 228, 1383604, 14, 0, 0, 1, 62, 3696, 42,
        )

        /** The zeroed struct FFmpeg allocates when compressed DM arrives before any full one. */
        internal val COLOR_ZERO = Color(
            0, 0, q(8192, 0, 0, 0, 0, 0, 0, 0, 0, 0), q(1 shl 28, 0, 0, 0),
            q(16384, 0, 0, 0, 0, 0, 0, 0, 0, 0), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
        )
    }
}

/**
 * Port of FFmpeg 8.1's ff_dovi_rpu_parse (libavcodec/dovi_rpudec.c) for HEVC single-layer
 * profiles 5 and 8. Keeps DOVIContext's state across calls, since an RPU may reuse an earlier
 * mapping (use_prev_vdr_rpu) or DM metadata (dm_compression).
 *
 * @param dvProfile the configuration record's profile, or 0 to guess it from the header.
 * @param requireCrc reject RPUs whose CRC32 mismatches (FFmpeg's AV_EF_CRCCHECK|AV_EF_EXPLODE).
 */
class DoviRpuParser(private val dvProfile: Int = 0, private val requireCrc: Boolean = true) {
    private val vdr = arrayOfNulls<DoviRpu.Mapping>(MAX_DM_ID + 1)
    private var dm: DoviRpu.Color? = null

    /** Why the last [parse] returned null. */
    var lastError: String? = null
        private set

    /** ff_dovi_ctx_unref: forget all mappings and DM metadata. */
    fun reset() {
        vdr.fill(null)
        dm = null
    }

    /**
     * Parses an RPU NAL payload (after the 2-byte NAL header, emulation prevention removed,
     * starting with 0x19). Returns null on error or a non type-2 RPU; never throws on bad input.
     */
    fun parse(rpu: ByteArray): DoviRpu? {
        lastError = null
        return try {
            parseOrThrow(rpu)
        } catch (e: RpuError) {
            lastError = e.message
            if (e.reset) reset()
            null
        }
    }

    private class RpuError(msg: String, val reset: Boolean = true) : Exception(msg)

    private fun fail(msg: String, reset: Boolean = true): Nothing = throw RpuError(msg, reset)

    private fun validate(v: Long, min: Long, max: Long, name: String) {
        if (v < min || v > max) fail("RPU validation failed: $min <= $name = $v <= $max")
    }

    private fun parseOrThrow(input: ByteArray): DoviRpu? {
        if (input.size < 5) fail("RPU too short", reset = false)
        validate(input[0].toLong() and 0xFF, 25, 25, "nal_prefix")
        var end = input.size
        while (end > 1 && input[end - 1] == 0.toByte()) end-- // trailing padding zeroes
        val rpu = input.copyOfRange(1, end)
        val gb = Bits(rpu)

        val rpuType = gb.i(6)
        if (rpuType != 2) {
            lastError = "Unrecognized RPU type $rpuType, ignoring"
            return null
        }
        val rpuFormat = gb.i(11)
        val vdrRpuProfile = gb.i(4)
        val vdrRpuLevel = gb.i(4)
        if (!gb.flag()) fail("Missing RPU VDR sequence info")
        val chromaResampling = gb.flag()
        val coefDataType = gb.i(2)
        validate(coefDataType.toLong(), COEFF_FIXED.toLong(), COEFF_FLOAT.toLong(), "coef_data_type")
        val log2Denom = if (coefDataType == COEFF_FIXED) {
            gb.ue().also { validate(it, 13, 32, "coef_log2_denom") }.toInt()
        } else 32 // arbitrary, maximum precision
        val normalizedIdc = gb.i(2)
        val blFullRange = gb.flag()
        if (rpuFormat and 0x700 != 0) fail("Unsupported RPU format 0x${rpuFormat.toString(16)}")
        val blMinus8 = gb.ue()
        val elRaw = gb.ue()
        val vdrMinus8 = gb.ue()
        // ext_mapping_idc is in the upper 8 bits of el_bit_depth_minus8
        val extMappingIdc = elRaw shr 8
        val elMinus8 = elRaw and 0xFF
        validate(blMinus8, 0, 8, "bl_bit_depth_minus8")
        validate(elMinus8, 0, 8, "el_bit_depth_minus8")
        validate(extMappingIdc, 0, 0xFF, "ext_mapping_idc")
        validate(vdrMinus8, 0, 8, "vdr_bit_depth_minus8")
        val spatial = gb.flag()
        val dmCompression = gb.i(3)
        val elSpatial = gb.flag()
        val disableResidual = gb.flag()

        val vdrDmPresent = gb.flag()
        if (dmCompression > 1) fail("Dynamic metadata compression is not yet implemented", reset = false)
        if (dmCompression != 0 && !vdrDmPresent) {
            fail("Nonzero DM metadata compression method but no DM metadata present", reset = false)
        }
        val usePrev = gb.flag()
        val useNlq = !disableResidual
        val blBitDepth = blMinus8.toInt() + 8
        val header = DoviRpu.Header(
            rpuType, rpuFormat, vdrRpuProfile, vdrRpuLevel, chromaResampling, coefDataType, log2Denom,
            normalizedIdc, blFullRange, blBitDepth, elMinus8.toInt() + 8, vdrMinus8.toInt() + 8,
            spatial, elSpatial, disableResidual, (extMappingIdc and 0x1f).toInt(), (extMappingIdc shr 5).toInt(),
            dmCompression, vdrDmPresent, usePrev, 0,
        ).let { it.copy(profile = if (dvProfile != 0) dvProfile else guessProfileHevc(it)) }
        if (header.profile == 5 && useNlq) fail("Profile 5 RPUs should not use NLQ")

        val newMapping: DoviRpu.Mapping?
        val mapping: DoviRpu.Mapping
        if (usePrev) {
            var id = gb.ue().also { validate(it, 0, MAX_DM_ID.toLong(), "prev_vdr_rpu_id") }.toInt()
            if (vdr[id] == null) id = 0
            mapping = vdr[id] ?: fail("Unknown previous RPU ID: $id")
            newMapping = null
        } else {
            mapping = parseMapping(gb, header, useNlq)
            newMapping = mapping
        }

        var color = DoviRpu.COLOR_DEFAULT
        var l1: DoviRpu.L1? = null
        if (vdrDmPresent) {
            val affected = gb.ue()
            val current = gb.ue()
            validate(affected, 0, MAX_DM_ID.toLong(), "affected_dm_id")
            validate(current, 0, MAX_DM_ID.toLong(), "current_dm_id")
            if (affected != current) fail("affected/current_dm_metadata_id mismatch? $affected != $current")
            val sceneRefresh = gb.ue().toInt()
            color = if (dmCompression == 0) {
                parseColor(gb, header.profile, affected.toInt(), sceneRefresh)
            } else {
                (dm ?: DoviRpu.COLOR_ZERO).copy(dmMetadataId = affected.toInt(), sceneRefreshFlag = sceneRefresh)
            }
            val ext = ExtCounts()
            l1 = parseExtBlocks(gb, 1, dmCompression != 0, ext)
            // ue(1) + ue(0) + level + CRC32 + terminator
            if (gb.left >= 3 + 1 + 8 + 32 + 8) parseExtBlocks(gb, 2, dmCompression != 0, ext)
        }

        gb.align()
        gb.skip(32) // CRC32
        if (gb.u(8) != 0x80L) fail("Unexpected RPU format")
        if (requireCrc && crc32Mpeg2(rpu, 0, gb.pos / 8 - 1) != 0) fail("RPU CRC mismatch")

        if (newMapping != null) vdr[newMapping.vdrRpuId] = newMapping
        if (vdrDmPresent) dm = color
        return DoviRpu(header, mapping, color, l1)
    }

    private fun parseMapping(gb: Bits, hdr: DoviRpu.Header, useNlq: Boolean): DoviRpu.Mapping {
        val id = gb.ue().also { validate(it, 0, MAX_DM_ID.toLong(), "vdr_rpu_id") }.toInt()
        val colorSpace = gb.ue().toInt()
        val chromaFormat = gb.ue().toInt()
        val pivots = List(3) {
            val n = gb.ue().also { validate(it, 0, MAX_PIECES - 1L, "num_pivots_minus_2") }.toInt() + 2
            var pivot = 0L
            List(n) {
                pivot += gb.u(hdr.blBitDepth)
                pivot.coerceIn(0, 0xFFFF).toInt()
            }
        }
        var nlqMethod = DoviRpu.NLQ_NONE
        var nlqPivots = listOf(0, 0)
        if (useNlq) {
            nlqMethod = gb.i(3)
            var p = 0L
            nlqPivots = List(2) { p += gb.u(hdr.blBitDepth); p.coerceIn(0, 0xFFFF).toInt() }
            validate(nlqMethod.toLong(), 0, DoviRpu.NLQ_LINEAR_DZ.toLong(), "nlq_method_idc")
        }
        val numX = gb.ue() + 1
        val numY = gb.ue() + 1
        validate(numX, 1, 0xFFFF, "num_x_partitions")
        validate(numY, 1, 0xFFFF, "num_y_partitions")

        val curves = pivots.map { p ->
            val pieces = List(p.size - 1) {
                val idc = gb.ue().also { validate(it, 0, 1, "mapping_idc") }.toInt()
                if (idc == DoviRpu.MAPPING_POLYNOMIAL) {
                    val orderMinus1 = gb.ue().also { validate(it, 0, 1, "poly_order_minus1") }.toInt()
                    if (orderMinus1 == 0 && gb.flag()) fail("Dolby Vision linear interpolation unsupported")
                    val coef = List(orderMinus1 + 2) { seCoef(gb, hdr) }
                    DoviRpu.Piece(idc, orderMinus1 + 1, coef, 0, 0, emptyList(), hdr.coefLog2Denom)
                } else {
                    val orderMinus1 = gb.i(2).also { validate(it.toLong(), 0, 2, "mmr_order_minus1") }
                    val constant = seCoef(gb, hdr)
                    val coef = List(orderMinus1 + 1) { List(7) { seCoef(gb, hdr) } }
                    DoviRpu.Piece(idc, 0, emptyList(), orderMinus1 + 1, constant, coef, hdr.coefLog2Denom)
                }
            }
            DoviRpu.Curve(p, pieces, hdr.blBitDepth)
        }
        val nlq = if (useNlq) List(3) {
            val offset = gb.i(hdr.elBitDepth)
            val inMax = ueCoef(gb, hdr)
            if (nlqMethod == DoviRpu.NLQ_LINEAR_DZ) {
                DoviRpu.Nlq(offset, inMax, ueCoef(gb, hdr), ueCoef(gb, hdr))
            } else DoviRpu.Nlq(offset, inMax, 0, 0)
        } else emptyList()
        return DoviRpu.Mapping(id, colorSpace, chromaFormat, curves, nlqMethod, nlqPivots, numX, numY, nlq)
    }

    private fun parseColor(gb: Bits, profile: Int, dmId: Int, sceneRefresh: Int): DoviRpu.Color {
        val ycc = List(9) { DoviRpu.Q(gb.s(16).toLong(), 1L shl 13) }
        val offsets = List(3) {
            var den = if (profile == 4) 1L shl 30 else 1L shl 28
            var offset = gb.u(32)
            if (offset > Int.MAX_VALUE) { // FFmpeg keeps it inside an AVRational
                offset = offset shr 1
                den = den shr 1
            }
            DoviRpu.Q(offset, den)
        }
        val lms = List(9) { DoviRpu.Q(gb.s(16).toLong(), 1L shl 14) }
        val eotf = gb.i(16)
        val p0 = gb.i(16)
        val p1 = gb.i(16)
        val p2 = gb.u(32)
        val bitDepth = gb.i(5).also { validate(it.toLong(), 8, 16, "signal_bit_depth") }
        return DoviRpu.Color(
            dmId, sceneRefresh, ycc, offsets, lms, eotf, p0, p1, p2, bitDepth,
            gb.i(2), gb.i(2), gb.i(2), gb.i(12), gb.i(12), gb.i(10),
        )
    }

    private class ExtCounts(var static: Int = 0, var dynamic: Int = 0)

    /** Walks the extension blocks by their lengths; only L1 is kept. */
    private fun parseExtBlocks(gb: Bits, ver: Int, compression: Boolean, ext: ExtCounts): DoviRpu.L1? {
        var l1: DoviRpu.L1? = null
        val count = gb.ue()
        gb.align()
        for (n in 0 until count) {
            val length = gb.ue().toInt()
            val level = gb.i(8)
            val start = gb.pos
            if (level in STATIC_LEVELS) {
                // Static blocks in a compressed RPU are parsed into a dummy, so they don't count.
                if (!compression && ++ext.static > 7) fail("Too many static extension blocks")
            } else if (++ext.dynamic > 25) fail("Too many dynamic extension blocks")
            if (ver == 1 && level == 1) {
                l1 = DoviRpu.L1(gb.i(12), gb.i(12), gb.i(12))
            } else {
                gb.skip(minOf(extBits(ver, level, length), gb.left)) // bits FFmpeg reads for this level
            }
            val parsed = gb.pos - start
            if (parsed > length * 8) fail("Extension block level $level overflows its length $length")
            gb.skip(length * 8 - parsed)
        }
        return l1
    }

    private fun seCoef(gb: Bits, hdr: DoviRpu.Header): Long = when (hdr.coefDataType) {
        COEFF_FIXED -> {
            val ipart = gb.se()
            val fpart = gb.u(hdr.coefLog2Denom)
            ipart * (1L shl hdr.coefLog2Denom) or fpart
        }
        else -> (Float.fromBits(gb.u(32).toInt()) * (1L shl hdr.coefLog2Denom).toFloat()).toLong()
    }

    private fun ueCoef(gb: Bits, hdr: DoviRpu.Header): Long = when (hdr.coefDataType) {
        COEFF_FIXED -> {
            val ipart = gb.ue()
            val fpart = gb.u(hdr.coefLog2Denom)
            (ipart shl hdr.coefLog2Denom) or fpart
        }
        else -> (Float.fromBits(gb.u(32).toInt()) * (1L shl hdr.coefLog2Denom).toFloat()).toLong()
    }

    /** MSB-first reader over an RBSP; reading past the end is an error rather than zeroes. */
    private class Bits(private val b: ByteArray) {
        var pos = 0
            private set
        val left get() = b.size * 8 - pos

        fun u(n: Int): Long {
            if (n > left) throw RpuError("Truncated RPU")
            var v = 0L
            repeat(n) {
                v = (v shl 1) or ((b[pos ushr 3].toInt() ushr (7 - (pos and 7))) and 1).toLong()
                pos++
            }
            return v
        }

        fun i(n: Int) = u(n).toInt()
        fun flag() = u(1) == 1L
        fun s(n: Int): Int = ((u(n) shl (64 - n)) shr (64 - n)).toInt()

        /** Exp-Golomb, up to 31 leading zeroes as get_ue_golomb_long. */
        fun ue(): Long {
            var zeros = 0
            while (u(1) == 0L) if (++zeros > 31) throw RpuError("Invalid Exp-Golomb code")
            return (1L shl zeros) - 1 + u(zeros)
        }

        fun se(): Long {
            val v = ue()
            return if (v and 1L == 1L) (v + 1) / 2 else -(v / 2)
        }

        fun align() {
            pos = (pos + 7) and 7.inv()
        }

        fun skip(n: Int) {
            if (n < 0 || n > left) throw RpuError("Truncated RPU")
            pos += n
        }
    }

    companion object {
        private const val MAX_DM_ID = 15
        private const val MAX_PIECES = 8
        private const val COEFF_FIXED = 0
        private const val COEFF_FLOAT = 1
        private val STATIC_LEVELS = setOf(6, 10, 32, 254, 255)

        /** ff_dovi_guess_profile_hevc. */
        fun guessProfileHevc(h: DoviRpu.Header): Int = when (h.vdrRpuProfile) {
            0 -> if (h.blVideoFullRangeFlag) 5 else 0
            1 -> if (h.elSpatialResamplingFilterFlag && !h.disableResidualFlag) {
                if (h.vdrBitDepth == 12) 7 else 4
            } else 8
            else -> 0
        }

        /** Bits parse_ext_v1/v2 read for a level, used to reject blocks shorter than their payload. */
        private fun extBits(ver: Int, level: Int, length: Int): Int = when (ver) {
            1 -> when (level) {
                2 -> 85; 4 -> 24; 5 -> 52; 6 -> 64; 255 -> 48; else -> 0
            }
            else -> when (level) {
                3 -> 36
                8 -> 80 + (if (length >= 12) 12 else 0) + (if (length >= 13) 12 else 0) +
                    (if (length >= 19) 48 else 0) + (if (length >= 25) 48 else 0)
                9 -> if (length >= 17) 136 else 8
                10 -> if (length >= 21) 168 else 40
                11 -> 32
                254 -> 16
                else -> 0
            }
        }

        /** CRC-32/MPEG-2 (FFmpeg's AV_CRC_32_IEEE, init -1); 0 over data plus its stored CRC. */
        internal fun crc32Mpeg2(b: ByteArray, from: Int, to: Int): Int {
            var crc = -1
            for (k in from until to) {
                crc = crc xor ((b[k].toInt() and 0xFF) shl 24)
                repeat(8) { crc = if (crc < 0) (crc shl 1) xor 0x04C11DB7 else crc shl 1 }
            }
            return crc
        }
    }
}
