package com.foehammer.console_app

import android.graphics.SurfaceTexture
import android.media.MediaFormat
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES30
import android.os.Handler
import android.os.HandlerThread
import android.util.Log
import android.view.Surface
import android.view.SurfaceHolder
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentLinkedDeque
import java.util.concurrent.CountDownLatch
import kotlin.math.pow

/**
 * Dolby Vision profile 5 where there is no Dolby Vision decoder (Galaxy S25, a TV without one).
 * The plain HEVC decoder draws into [input] (a SurfaceTexture); each frame is redrawn onto the
 * video plane's surface with libplacebo's Dolby Vision maths, from the decoder's raw YCbCr
 * (EXT_YUV_target) where the GPU has it, so nothing is clipped or rounded before reshaping:
 *
 * RPU reshaping curves (polynomial / MMR, per scene) -> ycc_to_rgb matrix and offset (L'M'S')
 * -> PQ EOTF -> fixed LMS->BT.2020 times the RPU's crosstalk matrix -> HDR10 (PQ BT.2020) on an
 * HDR screen, else BT.2390 tone mapping to 203 nits -> BT.709 -> BT.1886 (1000:1), as
 * libplacebo does for an SDR screen.
 *
 * The renderer tells [queue] which RPU goes with each frame it releases, by release time, which
 * the SurfaceTexture hands back as the frame's timestamp.
 */
class Dv5Gl(private val output: SurfaceHolder, wantHdr: Boolean, private val grabs: MutableList<Long> = mutableListOf(), private val grabDir: java.io.File? = null) : SurfaceHolder.Callback {
    private val thread = HandlerThread("dv5-gl").apply { start() }
    private val handler = Handler(thread.looper)
    private val pending = ConcurrentLinkedDeque<Triple<Long, DoviRpu?, Long>>()

    /** HDR10 out: asked for, and this GPU can write PQ BT.2020 to a 10-bit window. */
    var hdr = wantHdr
        private set
    private var display: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var context: EGLContext = EGL14.EGL_NO_CONTEXT
    private var surface: EGLSurface = EGL14.EGL_NO_SURFACE
    private var config: EGLConfig? = null
    private var program = 0
    private var oes = 0
    private var coefTex = 0
    private lateinit var texture: SurfaceTexture
    lateinit var input: Surface
        private set
    private val transform = FloatArray(16)

    /** A frame couldn't be drawn (on the GL thread, after setting up went fine); called once. */
    @Volatile var onError: ((Throwable) -> Unit)? = null
    private var failed = false
    private var shown: DoviRpu? = null
    private var frames = 0
    private var missed = 0
    private var drawNs = 0L

    init {
        val ready = CountDownLatch(1)
        var error: Throwable? = null
        handler.post {
            try {
                setUp()
            } catch (e: Throwable) {
                error = e
            }
            ready.countDown()
        }
        ready.await()
        error?.let { release(); throw it }
    }

    /** The RPU for the frame the decoder is about to release at [releaseTimeNs]. */
    fun queue(releaseTimeNs: Long, rpu: DoviRpu?, ptsUs: Long) {
        pending.addLast(Triple(releaseTimeNs, rpu, ptsUs))
        while (pending.size > 32) pending.pollFirst()
    }

    /**
     * The decoder's output colour standard and range (MediaFormat), which the driver's YCbCr to
     * RGB conversion follows where the shader can't read YCbCr itself; the shader undoes it.
     */
    fun source(standard: Int, range: Int) = handler.post {
        val (m, off) = toYuv(standard, range)
        GLES30.glUseProgram(program)
        GLES30.glUniformMatrix3fv(GLES30.glGetUniformLocation(program, "uToYuv"), 1, true, m, 0)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(program, "uYuvOff"), 1, off, 0)
    }

    // The plane's surface comes and goes (opening, leaving the app): frames before it are dropped.
    override fun surfaceCreated(holder: SurfaceHolder) = onGl { attach() }
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {}
    override fun surfaceDestroyed(holder: SurfaceHolder) = onGl { detach() }

    private fun onGl(block: () -> Unit) {
        val done = CountDownLatch(1)
        handler.post {
            try { block() } catch (e: Throwable) { Log.e(TAG, "surface", e) }
            done.countDown()
        }
        done.await()
    }

    private fun attach() {
        if (surface != EGL14.EGL_NO_SURFACE || !output.surface.isValid) return
        // EGL_GL_COLORSPACE_KHR = EGL_GL_COLORSPACE_BT2020_PQ_EXT: the display gets HDR10.
        val attrs = if (hdr) intArrayOf(0x309D, 0x3340, EGL14.EGL_NONE) else intArrayOf(EGL14.EGL_NONE)
        surface = EGL14.eglCreateWindowSurface(display, config, output.surface, attrs, 0)
        check(surface != EGL14.EGL_NO_SURFACE) { "eglCreateWindowSurface ${EGL14.eglGetError()}" }
    }

    private fun detach() {
        if (surface == EGL14.EGL_NO_SURFACE) return
        EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, context)
        EGL14.eglDestroySurface(display, surface)
        surface = EGL14.EGL_NO_SURFACE
    }

    private fun logStats() = Log.i(TAG, "frames $frames, no rpu match $missed, ${if (frames > 0) drawNs / frames / 1000 else 0} us/frame")

    fun release() {
        output.removeCallback(this)
        handler.post {
            logStats()
            if (::texture.isInitialized) texture.release()
            if (::input.isInitialized) input.release()
            if (display != EGL14.EGL_NO_DISPLAY) {
                EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                if (surface != EGL14.EGL_NO_SURFACE) EGL14.eglDestroySurface(display, surface)
                if (context != EGL14.EGL_NO_CONTEXT) EGL14.eglDestroyContext(display, context)
                EGL14.eglTerminate(display)
            }
            thread.quitSafely()
        }
    }

    /** An ES3 window config: 8-bit, 10-bit (RGBA1010102) or half float (RGBA16F, the 2019 Shield's only deep one). */
    private fun chooseConfig(bits: Int): EGLConfig? {
        val attrs = intArrayOf(
            EGL14.EGL_RED_SIZE, bits, EGL14.EGL_GREEN_SIZE, bits, EGL14.EGL_BLUE_SIZE, bits, EGL14.EGL_ALPHA_SIZE, when (bits) { 10 -> 2; 16 -> 16; else -> 8 },
            EGL14.EGL_RENDERABLE_TYPE, EGLExt.EGL_OPENGL_ES3_BIT_KHR, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
            // EGL_COLOR_COMPONENT_TYPE_EXT: float for 16, else fixed.
            0x3339, if (bits == 16) 0x333B else 0x333A, EGL14.EGL_NONE,
        )
        val configs = arrayOfNulls<EGLConfig>(1)
        val n = IntArray(1)
        return if (EGL14.eglChooseConfig(display, attrs, 0, configs, 0, 1, n, 0) && n[0] > 0) configs[0] else null
    }

    private fun setUp() {
        display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        val v = IntArray(2)
        check(EGL14.eglInitialize(display, v, 0, v, 1)) { "eglInitialize" }
        val eglExt = EGL14.eglQueryString(display, EGL14.EGL_EXTENSIONS) ?: ""
        if (hdr && "EGL_EXT_gl_colorspace_bt2020_pq" !in eglExt) {
            Log.i(TAG, "no EGL_EXT_gl_colorspace_bt2020_pq: SDR out")
            hdr = false
        }
        config = (if (hdr) chooseConfig(10) ?: chooseConfig(16) else null) ?: chooseConfig(8).also { if (hdr) Log.i(TAG, "no 10-bit or float window config: SDR out"); hdr = false }
        checkNotNull(config) { "no ES3 config" }
        context = EGL14.eglCreateContext(display, config, EGL14.EGL_NO_CONTEXT, intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 3, EGL14.EGL_NONE), 0)
        // No surface while the plane has none (EGL_KHR_surfaceless_context, on every Android 7+ GPU
        // seen so far): a 1x1 pbuffer would need a config the 2019 Shield has no 10-bit one for.
        check(EGL14.eglMakeCurrent(display, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, context)) { "eglMakeCurrent surfaceless ${EGL14.eglGetError()}" }
        // Without it (the 2019 Shield's Tegra X1) the driver converts to RGB first, unclamped and
        // in float there; uToYuv undoes that conversion ([source]).
        val yuvTarget = "GL_EXT_YUV_target" in (GLES30.glGetString(GLES30.GL_EXTENSIONS) ?: "")
        program = link(VERTEX, if (yuvTarget) FRAGMENT else FRAGMENT
            .replace("#extension GL_EXT_YUV_target : require\n", "")
            .replace("uniform __samplerExternal2DY2YEXT uTex;", "uniform samplerExternalOES uTex;")
            .replace("vec3 sig = texture(uTex, vUv).xyz;", "vec3 sig = uToYuv * texture(uTex, vUv).rgb + uYuvOff;"))
        GLES30.glUseProgram(program)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uTex"), 0)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uCoef"), 1)
        GLES30.glUniform1i(GLES30.glGetUniformLocation(program, "uHdr"), if (hdr) 1 else 0)
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "uDstPeakPq"), pqOetf(SDR_WHITE / 10000.0).toFloat())
        val (m, off) = toYuv(MediaFormat.COLOR_STANDARD_BT709, MediaFormat.COLOR_RANGE_LIMITED)
        GLES30.glUniformMatrix3fv(GLES30.glGetUniformLocation(program, "uToYuv"), 1, true, m, 0)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(program, "uYuvOff"), 1, off, 0)
        val tex = IntArray(2)
        GLES30.glGenTextures(2, tex, 0)
        oes = tex[0]
        coefTex = tex[1]
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oes)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_LINEAR)
        GLES30.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_LINEAR)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, coefTex)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MIN_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexParameteri(GLES30.GL_TEXTURE_2D, GLES30.GL_TEXTURE_MAG_FILTER, GLES30.GL_NEAREST)
        GLES30.glTexImage2D(GLES30.GL_TEXTURE_2D, 0, GLES30.GL_RGBA32F, COEF_W, 3, 0, GLES30.GL_RGBA, GLES30.GL_FLOAT, null)

        GLES30.glGetError().let { check(it == GLES30.GL_NO_ERROR) { "GL error $it setting up (float textures?)" } }
        texture = SurfaceTexture(oes)
        texture.setOnFrameAvailableListener({
            if (failed) return@setOnFrameAvailableListener
            try {
                draw()
            } catch (e: Throwable) {
                failed = true
                Log.e(TAG, "draw", e)
                onError?.invoke(e)
            }
        }, handler)
        input = Surface(texture)
        output.addCallback(this)
        attach()
        Log.i(TAG, "ready: ${if (hdr) "HDR10" else "SDR"} out, ${if (yuvTarget) "raw YCbCr" else "driver RGB undone"}, EGL ${v[0]}.${v[1]}")
    }

    private fun draw() {
        val t0 = System.nanoTime()
        texture.updateTexImage()
        texture.getTransformMatrix(transform)
        val ts = texture.timestamp
        // Frames the renderer released before this one and that never arrived (replaced).
        var rpu: DoviRpu? = null
        var found = false
        var pts = -1L
        while (true) {
            val head = pending.peekFirst() ?: break
            if (head.first > ts) break
            pending.pollFirst()
            if (head.first == ts) {
                rpu = head.second
                pts = head.third
                found = true
                break
            }
        }
        if (!found) missed++
        if (rpu != null && rpu !== shown) upload(rpu)
        if (shown == null || surface == EGL14.EGL_NO_SURFACE) return // nothing to colour with, or nowhere to draw
        EGL14.eglMakeCurrent(display, surface, surface, context)

        val w = IntArray(1)
        val h = IntArray(1)
        EGL14.eglQuerySurface(display, surface, EGL14.EGL_WIDTH, w, 0)
        EGL14.eglQuerySurface(display, surface, EGL14.EGL_HEIGHT, h, 0)
        GLES30.glViewport(0, 0, w[0], h[0])
        GLES30.glUseProgram(program)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE0)
        GLES30.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oes)
        GLES30.glActiveTexture(GLES30.GL_TEXTURE1)
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, coefTex)
        GLES30.glUniformMatrix4fv(GLES30.glGetUniformLocation(program, "uTransform"), 1, false, transform, 0)
        GLES30.glDrawArrays(GLES30.GL_TRIANGLE_STRIP, 0, 4)
        if (grabs.isNotEmpty() && pts >= grabs[0] && grabDir != null) grab(grabs.removeAt(0), pts, w[0], h[0])
        EGLExt.eglPresentationTimeANDROID(display, surface, ts)
        if (!EGL14.eglSwapBuffers(display, surface)) Log.w(TAG, "eglSwapBuffers ${EGL14.eglGetError()}")
        drawNs += System.nanoTime() - t0
        if (++frames % 2400 == 0) logStats()
    }

    /** The probe's dv5grab: the drawn frame (before the app's UI) as a PNG, to compare with libplacebo's. */
    private fun grab(wanted: Long, pts: Long, w: Int, h: Int) {
        val buf = ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.nativeOrder())
        GLES30.glReadPixels(0, 0, w, h, GLES30.GL_RGBA, GLES30.GL_UNSIGNED_BYTE, buf)
        val bmp = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
        bmp.copyPixelsFromBuffer(buf)
        val flipped = android.graphics.Bitmap.createBitmap(bmp, 0, 0, w, h, android.graphics.Matrix().apply { preScale(1f, -1f) }, false)
        val f = java.io.File(grabDir, "dv5-grab-$pts.png")
        f.outputStream().use { flipped.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) }
        Log.i(TAG, "grabbed $f for ${wanted}us")
    }

    /** The RPU's curves into the coefficient texture and its matrices into uniforms. */
    private fun upload(rpu: DoviRpu) {
        shown = rpu
        val data = FloatArray(COEF_W * 4 * 3)
        for ((c, curve) in rpu.mapping.curves.withIndex()) {
            val row = c * COEF_W * 4
            fun put(texel: Int, a: Double, b: Double, cc: Double, d: Double) {
                val o = row + texel * 4
                data[o] = a.toFloat(); data[o + 1] = b.toFloat(); data[o + 2] = cc.toFloat(); data[o + 3] = d.toFloat()
            }
            val piv = curve.pivotsD
            if (piv.size < 2) {
                put(0, 0.0, 1.0, 0.0, 0.0) // identity
                put(8, 1e9, 1e9, 1e9, 1e9); put(9, 1e9, 1e9, 1e9, 1e9); put(10, 0.0, 1.0, 0.0, 0.0)
                continue
            }
            // The texture has room for 8 pieces (7 inner pivots); Dolby Vision allows no more.
            for ((i, p) in curve.pieces.take(8).withIndex()) {
                if (p.mappingIdc == DoviRpu.MAPPING_POLYNOMIAL) {
                    val k = p.polyCoefD
                    put(i, k.getOrElse(0) { 0.0 }, if (p.polyOrder >= 1) k.getOrElse(1) { 0.0 } else 0.0, if (p.polyOrder >= 2) k.getOrElse(2) { 0.0 } else 0.0, 0.0)
                } else {
                    put(i, p.mmrConstantD, 0.0, 0.0, p.mmrOrder.toDouble())
                    for ((j, m) in p.mmrCoefD.withIndex().take(p.mmrOrder)) {
                        put(12 + i * 6 + j * 2, m[0], m[1], m[2], 0.0)
                        put(12 + i * 6 + j * 2 + 1, m[3], m[4], m[5], m[6])
                    }
                }
            }
            val inner = (piv.subList(1, piv.size - 1) + List(7) { 1e9 }).take(7)
            put(8, inner[0], inner[1], inner[2], inner[3])
            put(9, inner[4], inner[5], inner[6], 1e9)
            put(10, piv.first(), piv.last(), 0.0, 0.0)
        }
        GLES30.glBindTexture(GLES30.GL_TEXTURE_2D, coefTex)
        GLES30.glTexSubImage2D(GLES30.GL_TEXTURE_2D, 0, 0, 0, COEF_W, 3, GLES30.GL_RGBA, GLES30.GL_FLOAT, ByteBuffer.allocateDirect(data.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().put(data).position(0))

        val col = rpu.color
        val lms2rgb = mul(DOVI_LMS2RGB, col.rgbToLmsMatrixD)
        GLES30.glUseProgram(program)
        GLES30.glUniformMatrix3fv(GLES30.glGetUniformLocation(program, "uYcc"), 1, true, col.yccToRgbMatrixD.map { it.toFloat() }.toFloatArray(), 0)
        GLES30.glUniform3fv(GLES30.glGetUniformLocation(program, "uOff"), 1, col.yccToRgbOffsetD.map { it.toFloat() }.toFloatArray(), 0)
        GLES30.glUniformMatrix3fv(GLES30.glGetUniformLocation(program, "uLms2Rgb"), 1, true, lms2rgb.map { it.toFloat() }.toFloatArray(), 0)
        // The scene's brightest (L1 max) else the mastering display's, as 12-bit PQ.
        val peakPq = ((rpu.l1?.maxPq ?: col.sourceMaxPq).takeIf { it > 0 } ?: 3079) / 4095.0
        GLES30.glUniform1f(GLES30.glGetUniformLocation(program, "uSrcPeakPq"), peakPq.toFloat())
    }

    private fun link(vs: String, fs: String): Int {
        fun shader(type: Int, src: String): Int {
            val s = GLES30.glCreateShader(type)
            GLES30.glShaderSource(s, src)
            GLES30.glCompileShader(s)
            val ok = IntArray(1)
            GLES30.glGetShaderiv(s, GLES30.GL_COMPILE_STATUS, ok, 0)
            check(ok[0] != 0) { "shader: ${GLES30.glGetShaderInfoLog(s)}" }
            return s
        }
        val p = GLES30.glCreateProgram()
        GLES30.glAttachShader(p, shader(GLES30.GL_VERTEX_SHADER, vs))
        GLES30.glAttachShader(p, shader(GLES30.GL_FRAGMENT_SHADER, fs))
        GLES30.glLinkProgram(p)
        val ok = IntArray(1)
        GLES30.glGetProgramiv(p, GLES30.GL_LINK_STATUS, ok, 0)
        check(ok[0] != 0) { "link: ${GLES30.glGetProgramInfoLog(p)}" }
        return p
    }

    companion object {
        private const val TAG = "Dv5Gl"
        private const val COEF_W = 64
        private const val SDR_WHITE = 203.0

        /** libplacebo: Dolby Vision's LMS (BT.2020-referred HPE) to BT.2020 RGB, row-major. */
        internal val DOVI_LMS2RGB = listOf(
            3.06441879, -2.16597676, 0.10155818,
            -0.65612108, 1.78554118, -0.12943749,
            0.01736321, -0.04725154, 1.03004253,
        )

        internal fun mul(a: List<Double>, b: List<Double>) = List(9) { k ->
            val r = k / 3
            val c = k % 3
            a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c]
        }

        internal fun pqOetf(y: Double): Double {
            val p = y.coerceAtLeast(0.0).pow(0.1593017578125)
            return ((0.8359375 + 18.8515625 * p) / (1 + 18.6875 * p)).pow(78.84375)
        }

        /**
         * RGB back to the decoder's YCbCr (row-major matrix, then offset) for a MediaFormat colour
         * standard and range: BT.709 unless BT.601 or BT.2020 is named, limited unless full.
         */
        internal fun toYuv(standard: Int, range: Int): Pair<FloatArray, FloatArray> {
            val (kr, kb) = when (standard) {
                MediaFormat.COLOR_STANDARD_BT601_PAL, MediaFormat.COLOR_STANDARD_BT601_NTSC -> 0.299 to 0.114
                MediaFormat.COLOR_STANDARD_BT2020 -> 0.2627 to 0.0593
                else -> 0.2126 to 0.0722
            }
            val kg = 1 - kr - kb
            val full = range == MediaFormat.COLOR_RANGE_FULL
            val ys = if (full) 1.0 else 219.0 / 255
            val cs = if (full) 1.0 else 224.0 / 255
            val cb = 2 * (1 - kb)
            val cr = 2 * (1 - kr)
            val m = doubleArrayOf(
                kr * ys, kg * ys, kb * ys,
                -kr / cb * cs, -kg / cb * cs, (1 - kb) / cb * cs,
                (1 - kr) / cr * cs, -kg / cr * cs, -kb / cr * cs,
            )
            return m.map { it.toFloat() }.toFloatArray() to floatArrayOf(if (full) 0f else 16f / 255, 128f / 255, 128f / 255)
        }

        const val VERTEX = """#version 300 es
uniform mat4 uTransform;
out vec2 vUv;
void main() {
  vec2 p = vec2(float(gl_VertexID & 1), float(gl_VertexID >> 1));
  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);
  vUv = (uTransform * vec4(p, 0.0, 1.0)).xy;
}"""

        const val FRAGMENT = """#version 300 es
#extension GL_OES_EGL_image_external_essl3 : require
#extension GL_EXT_YUV_target : require
precision highp float;
precision highp int;
uniform __samplerExternal2DY2YEXT uTex;
uniform highp sampler2D uCoef;
uniform mat3 uToYuv;
uniform vec3 uYuvOff;
uniform mat3 uYcc;
uniform vec3 uOff;
uniform mat3 uLms2Rgb;
uniform int uHdr;
uniform float uSrcPeakPq;
uniform float uDstPeakPq;
in vec2 vUv;
out vec4 outColor;

vec3 pqEotf(vec3 e) {
  vec3 p = pow(max(e, 0.0), vec3(1.0 / 78.84375));
  return pow(max(p - 0.8359375, 0.0) / (18.8515625 - 18.6875 * p), vec3(1.0 / 0.1593017578125));
}
vec3 pqOetf(vec3 y) {
  vec3 p = pow(max(y, 0.0), vec3(0.1593017578125));
  return pow((0.8359375 + 18.8515625 * p) / (1.0 + 18.6875 * p), vec3(78.84375));
}

// libplacebo pl_shader_dovi_reshape for one component: the piece its pivots pick, then a
// polynomial in s or an MMR of all three input components; clamped to the curve's range.
float reshape(int c, float s, vec3 sig) {
  vec4 p0 = texelFetch(uCoef, ivec2(8, c), 0);
  vec4 p1 = texelFetch(uCoef, ivec2(9, c), 0);
  vec4 r = texelFetch(uCoef, ivec2(10, c), 0);
  int i = int(dot(vec4(greaterThanEqual(vec4(s), p0)), vec4(1.0)) + dot(vec4(greaterThanEqual(vec4(s), p1)), vec4(1.0)));
  vec4 k = texelFetch(uCoef, ivec2(i, c), 0);
  float o;
  if (k.w == 0.0) {
    o = (k.z * s + k.y) * s + k.x;
  } else {
    int b = 12 + i * 6;
    vec4 sx = vec4(sig.xxy * sig.yzz, sig.x * sig.y * sig.z);
    o = k.x + dot(texelFetch(uCoef, ivec2(b, c), 0).xyz, sig) + dot(texelFetch(uCoef, ivec2(b + 1, c), 0), sx);
    if (k.w >= 2.0) {
      vec3 s2 = sig * sig;
      vec4 sx2 = sx * sx;
      o += dot(texelFetch(uCoef, ivec2(b + 2, c), 0).xyz, s2) + dot(texelFetch(uCoef, ivec2(b + 3, c), 0), sx2);
      if (k.w >= 3.0) {
        o += dot(texelFetch(uCoef, ivec2(b + 4, c), 0).xyz, s2 * sig) + dot(texelFetch(uCoef, ivec2(b + 5, c), 0), sx2 * sx);
      }
    }
  }
  return clamp(o, r.x, r.y);
}

// ITU-R BT.2390 EETF on PQ values: the scene's peak rolls off into the target's.
float eetf(float e) {
  float maxLum = uDstPeakPq / uSrcPeakPq;
  if (maxLum >= 1.0) return e;
  float e1 = e / uSrcPeakPq;
  float ks = 1.5 * maxLum - 0.5;
  if (e1 > ks) {
    float t = min((e1 - ks) / (1.0 - ks), 1.0);
    float t2 = t * t, t3 = t2 * t;
    e1 = (2.0 * t3 - 3.0 * t2 + 1.0) * ks + (t3 - 2.0 * t2 + t) * (1.0 - ks) + (-2.0 * t3 + 3.0 * t2) * maxLum;
  }
  return e1 * uSrcPeakPq;
}

void main() {
  vec3 sig = texture(uTex, vUv).xyz;
  sig = clamp(sig, 0.0, 1.0);
  vec3 c = vec3(reshape(0, sig.x, sig), reshape(1, sig.y, sig), reshape(2, sig.z, sig));
  vec3 lms = pqEotf(uYcc * (c - uOff));
  vec3 rgb = max(uLms2Rgb * lms, 0.0); // BT.2020, linear, 1.0 = 10000 nits
  if (uHdr == 1) {
    outColor = vec4(pqOetf(rgb), 1.0);
    return;
  }
  float y = dot(rgb, vec3(0.2627, 0.6780, 0.0593));
  float yt = pqEotf(vec3(eetf(pqOetf(vec3(y)).x))).x;
  rgb *= y > 0.0 ? yt / y : 0.0;
  const mat3 to709 = mat3(1.6605, -0.1246, -0.0182, -0.5876, 1.1329, -0.1006, -0.0728, -0.0083, 1.1187);
  vec3 sdr = clamp(to709 * rgb * (10000.0 / 203.0), 0.0, 1.0);
  // libplacebo's BT.1886 for an SDR screen of 1000:1 contrast: black lifted to 1/1000 of white
  // in light, then encoded so that black is code 0.
  const float lb = 0.056234; // pow(0.001, 1.0 / 2.4)
  sdr = 0.001 + sdr * 0.999;
  outColor = vec4((pow(sdr, vec3(1.0 / 2.4)) - lb) / (1.0 - lb), 1.0);
}"""
    }
}
