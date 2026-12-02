package com.foehammer.console_app

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.media.MediaCodecList
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Display
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.text.CueGroup
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.audio.AudioCapabilities
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import androidx.media3.exoplayer.mediacodec.MediaCodecAdapter
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.exoplayer.video.VideoRendererEventListener
import androidx.media3.decoder.DecoderInputBuffer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.ui.CaptionStyleCompat
import androidx.media3.ui.SubtitleView
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ConcurrentSkipListMap

/**
 * Android's own player (Media3 ExoPlayer) for services/exo_player.dart: it draws on the
 * [VideoPlane]'s surface behind the app, as mpv does there, and its subtitles (text and
 * PGS) in a SubtitleView over the picture. The platform's MediaCodec renderer picks the
 * decoder, Dolby Vision's included. One player at a time; each open from Dart carries an
 * owner [id], so a player closing late (the next episode is already open) lets nothing go.
 */
class ExoPlane(private val activity: Activity, private val channel: MethodChannel, private val plane: VideoPlane) : Player.Listener, AnalyticsListener {
    companion object {
        const val CHANNEL = "liquiflux/exo"
        private const val TAG = "ExoPlane"

        /** Prepare again (3 times) once the title has played, on a network/IO error (Media3's
         *  2xxx codes), or on an audio output that failed (5001/5002). [afterAudio]: the last
         *  try was for a failed audio output; on the 2019 Shield the HDMI output reports PCM only
         *  for a moment as it switches between PCM and a bitstream, so that next try can fail to
         *  find a DTS decoder (4001), and it tries again. Otherwise a decoder or format error at
         *  open goes to mpv at once. */
        fun shouldRetry(position: Long, errorCode: Int, retries: Int, afterAudio: Boolean = false) =
            retries < 3 && (position > 0 || errorCode in 2000..2999 || audioOutputFailed(errorCode) || (afterAudio && errorCode == 4001))

        fun audioOutputFailed(errorCode: Int) = errorCode == 5001 || errorCode == 5002
    }

    private val handler = Handler(Looper.getMainLooper())
    private var player: ExoPlayer? = null
    private var subtitles: SubtitleView? = null
    private var style: Map<*, *>? = null
    private var owner = 0
    private var media: MediaItem? = null
    private val sidecars = mutableListOf<MediaItem.SubtitleConfiguration>()
    private var pendingLabel: String? = null
    private var videoDecoder = ""
    private var audioDecoder = ""
    private var videoRefused = false
    private var retries = 0
    private var retryingAudio = false
    private var passthroughOn = false

    private val tick = object : Runnable {
        override fun run() {
            val p = player ?: return
            send(mapOf("position" to p.currentPosition, "buffer" to p.bufferedPosition))
            handler.postDelayed(this, 250)
        }
    }

    fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<Int>("id") ?: 0
        // The look is the app's, kept for the next player too (it is set before the first open).
        if (call.method == "style") {
            style = call.arguments as Map<*, *>
            applyStyle()
            return result.success(null)
        }
        // A Dolby Vision decoder and a screen that shows it. Some phones (Galaxy S25) have no
        // decoder, so a profile 5 title would be sound over black; a box on an HDR10 or SDR TV
        // has the decoder but nothing to show profile 5's colours on.
        if (call.method == "dolbyVision") {
            val decoder = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos.any { !it.isEncoder && it.supportedTypes.any { t -> t.equals("video/dolby-vision", true) } }
            @Suppress("DEPRECATION")
            val screen = activity.windowManager.defaultDisplay.hdrCapabilities?.supportedHdrTypes?.contains(Display.HdrCapabilities.HDR_TYPE_DOLBY_VISION) == true
            return result.success(decoder && screen)
        }
        if (call.method != "open" && id != owner) return result.success(null)
        val p = player
        when (call.method) {
            "open" -> open(id, call)
            "play" -> p?.play()
            "pause" -> p?.pause()
            "seek" -> p?.seekTo(call.argument<Number>("ms")!!.toLong())
            "volume" -> p?.volume = call.argument<Number>("volume")!!.toFloat()
            "rate" -> p?.setPlaybackSpeed(call.argument<Number>("rate")!!.toFloat())
            "select" -> select(call.argument<Int>("type")!!, call.argument<Int>("group")!!)
            "sidecar" -> sidecar(call.argument<String>("url")!!, call.argument<String>("mime")!!, call.argument<String>("label"), call.argument<String>("language"))
            "stats" -> return result.success(stats())
            "close" -> close()
            else -> return result.notImplemented()
        }
        result.success(null)
    }

    /** Colours Dolby Vision profile 5 while one plays with no Dolby Vision decoder here. */
    private var dv5Gl: Dv5Gl? = null

    private fun open(id: Int, call: MethodCall) {
        close()
        owner = id
        val headers = call.argument<Map<String, String>>("headers") ?: emptyMap()
        val passthrough = call.argument<Boolean>("passthrough") ?: false
        passthroughOn = passthrough
        Log.i(TAG, "open, passthrough $passthrough")
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent(call.argument<String>("userAgent") ?: "Liquiflux")
            .setDefaultRequestProperties(headers)
        val dv5 = call.argument<Boolean>("dv5") == true
        val renderers = object : DefaultRenderersFactory(activity) {
            override fun buildVideoRenderers(context: Context, extensionRendererMode: Int, mediaCodecSelector: MediaCodecSelector, enableDecoderFallback: Boolean, eventHandler: Handler, eventListener: VideoRendererEventListener, allowedVideoJoiningTimeMs: Long, out: java.util.ArrayList<androidx.media3.exoplayer.Renderer>) {
                if (!dv5) return super.buildVideoRenderers(context, extensionRendererMode, mediaCodecSelector, enableDecoderFallback, eventHandler, eventListener, allowedVideoJoiningTimeMs, out)
                out.add(Dv5Renderer(context, mediaCodecSelector, allowedVideoJoiningTimeMs, enableDecoderFallback, eventHandler, eventListener))
            }
            // Passthrough off: PCM only, so Dolby and DTS are decoded here instead of sent on. The
            // builder without a Context: given one, Media3 1.11 ignores setAudioCapabilities and
            // reads the HDMI sink's formats, so Passthrough off still sent the bitstream.
            @Suppress("DEPRECATION")
            override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioOutputPlaybackParams: Boolean): AudioSink? =
                if (passthrough) super.buildAudioSink(context, enableFloatOutput, enableAudioOutputPlaybackParams)
                else DefaultAudioSink.Builder().setAudioCapabilities(AudioCapabilities.DEFAULT_AUDIO_CAPABILITIES).build()
        }.setEnableDecoderFallback(true)
            // Passthrough off: a format the device has no decoder for (the Shield: AC3, E-AC3,
            // TrueHD, DTS) is decoded with the FFmpeg inside libmpv (cpp/ffmpeg), after the
            // device's own decoders, so the title stays in Android Player. Passthrough on keeps
            // the bitstream path only, as before.
            .setExtensionRendererMode(if (passthrough) DefaultRenderersFactory.EXTENSION_RENDERER_MODE_OFF else DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
        // Profile 5 goes to the plain HEVC decoder; Dv5Gl colours what it decodes.
        if (dv5) renderers.setMediaCodecSelector { mime, secure, tunneling ->
            MediaCodecSelector.DEFAULT.getDecoderInfos(if (mime == MimeTypes.VIDEO_DOLBY_VISION) MimeTypes.VIDEO_H265 else mime, secure, tunneling)
        }
        val p = ExoPlayer.Builder(activity, renderers)
            .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(activity, http), DefaultExtractorsFactory()))
            // The app's read-ahead (32 MB on a low-memory TV), not ExoPlayer's 131 MB default for video.
            .setLoadControl(DefaultLoadControl.Builder().setTargetBufferBytes(call.argument<Int>("bufferBytes") ?: C.LENGTH_UNSET).setPrioritizeTimeOverSizeThresholds(false).build())
            .setAudioAttributes(AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(), false)
            .build()
        p.addListener(this)
        p.addAnalyticsListener(this)
        // Dart shows the plane before it opens a title; without it there'd be sound over black.
        val holder = plane.holder
        if (holder == null) {
            p.release()
            send(mapOf("unplayable" to "no video plane"))
            return
        }
        if (dv5) {
            @Suppress("DEPRECATION")
            val hdr = call.argument<Boolean>("dv5Sdr") != true && activity.windowManager.defaultDisplay.hdrCapabilities?.supportedHdrTypes?.contains(Display.HdrCapabilities.HDR_TYPE_HDR10) == true
            Log.i(TAG, "dv5: HDR10 screen $hdr")
            val grabs = (call.argument<String>("dv5Grab") ?: "").split('~').mapNotNull { it.toDoubleOrNull()?.let { s -> (s * 1e6).toLong() } }.toMutableList()
            val gl = try {
                Dv5Gl(holder, hdr, grabs, activity.getExternalFilesDir(null))
            } catch (e: Throwable) {
                Log.e(TAG, "dv5 renderer", e)
                p.release()
                send(mapOf("unplayable" to "Dolby Vision renderer: ${e.message}"))
                return
            }
            // Failing later, on the GL thread: the same way out as failing to start (mpv).
            gl.onError = { e -> activity.runOnUiThread { if (dv5Gl === gl) send(mapOf("unplayable" to "Dolby Vision renderer: ${e.message}")) } }
            dv5Gl = gl
            p.setVideoSurface(gl.input)
        } else {
            p.setVideoSurfaceHolder(holder)
        }
        subtitles = SubtitleView(activity).also { plane.overlay(it) }
        applyStyle()
        media = MediaItem.fromUri(Uri.parse(call.argument<String>("url")!!))
        p.setMediaItem(media!!, call.argument<Number>("startMs")?.toLong() ?: 0L)
        p.playWhenReady = call.argument<Boolean>("play") ?: true
        p.prepare()
        player = p
        handler.post(tick)
    }

    /** The app's subtitle settings on text cues: colour, outline / shadow / box, size, height. */
    private fun applyStyle() {
        val v = subtitles ?: return
        val s = style ?: return
        val (back, edge) = when (s["background"]) {
            "box" -> 0xB0000000.toInt() to CaptionStyleCompat.EDGE_TYPE_NONE
            "shadow" -> Color.TRANSPARENT to CaptionStyleCompat.EDGE_TYPE_DROP_SHADOW
            else -> Color.TRANSPARENT to CaptionStyleCompat.EDGE_TYPE_OUTLINE
        }
        v.setStyle(CaptionStyleCompat((s["color"] as Number).toInt(), back, Color.TRANSPARENT, edge, Color.BLACK, null))
        v.setFractionalTextSize((s["size"] as Number).toFloat())
        v.setBottomPaddingFraction((s["bottom"] as Number).toFloat())
        v.setApplyEmbeddedStyles(s["restyle"] != true)
    }

    fun close() {
        handler.removeCallbacks(tick)
        player?.let {
            it.removeListener(this)
            it.release()
        }
        player = null
        dv5Gl?.release()
        dv5Gl = null
        if (subtitles != null) plane.overlay(null)
        subtitles = null
        sidecars.clear()
        pendingLabel = null
        videoDecoder = ""
        audioDecoder = ""
        videoRefused = false
        retries = 0
        retryingAudio = false
    }

    /** [group] is an index into the player's track groups; -1 turns that kind of track off. */
    private fun select(type: Int, group: Int, again: Boolean = false) {
        val p = player ?: return
        val groups = p.currentTracks.groups
        val b = p.trackSelectionParameters.buildUpon().clearOverridesOfType(type)
        if (group < 0 || group >= groups.size) {
            b.setTrackTypeDisabled(type, true)
        } else {
            val g = groups[group]
            // Nothing here decodes it (TrueHD without Passthrough, a picture subtitle Media3 can't
            // draw): Dart opens the title in mpv, where Plex converts what mpv can't.
            if (type != C.TRACK_TYPE_VIDEO && !g.isSupported) {
                // The HDMI output's formats can be missing for a moment as it switches between PCM
                // and a bitstream (2019 Shield): look once more before giving up on Passthrough.
                if (!again && passthroughOn && type == C.TRACK_TYPE_AUDIO) {
                    handler.postDelayed({ if (player === p) select(type, group, again = true) }, 1500)
                    return
                }
                send(mapOf("unplayable" to "no decoder for ${g.getTrackFormat(0).sampleMimeType}"))
                return
            }
            b.setTrackTypeDisabled(type, false).setOverrideForType(TrackSelectionOverride(g.mediaTrackGroup, 0))
        }
        p.trackSelectionParameters = b.build()
    }

    /** Adds a subtitle file; the item is prepared again with it, where it plays. */
    private fun sidecar(url: String, mime: String, label: String?, language: String?) {
        val p = player ?: return
        val item = media ?: return
        sidecars += MediaItem.SubtitleConfiguration.Builder(Uri.parse(url)).setMimeType(mime).setLabel(label).setLanguage(language).build()
        media = item.buildUpon().setSubtitleConfigurations(sidecars.toList()).build()
        pendingLabel = label
        p.setMediaItem(media!!, p.currentPosition)
        p.prepare()
    }

    private fun stats(): Map<String, Any?> {
        val p = player ?: return emptyMap()
        val v = p.videoFormat
        val c = p.videoDecoderCounters
        return mapOf(
            "videoDecoder" to videoDecoder, "audioDecoder" to audioDecoder,
            "mime" to v?.sampleMimeType, "codecs" to v?.codecs, "fps" to v?.frameRate?.toDouble(),
            "width" to v?.width, "height" to v?.height, "color" to v?.colorInfo?.toString(),
            "audio" to p.audioFormat?.sampleMimeType, "channels" to p.audioFormat?.channelCount,
            "rendered" to c?.renderedOutputBufferCount, "dropped" to c?.droppedBufferCount, "skipped" to c?.skippedOutputBufferCount,
        )
    }

    private fun send(event: Map<String, Any?>) = channel.invokeMethod("event", event + ("id" to owner))

    override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) = send(mapOf("playing" to playWhenReady))

    override fun onPlaybackStateChanged(state: Int) {
        val p = player ?: return
        when (state) {
            Player.STATE_BUFFERING -> send(mapOf("buffering" to true))
            Player.STATE_READY -> {
                retries = 0
                retryingAudio = false
                send(mapOf("buffering" to false, "duration" to p.duration))
            }
            Player.STATE_ENDED -> send(mapOf("buffering" to false, "completed" to true))
        }
    }

    override fun onPlayerError(error: PlaybackException) {
        Log.e(TAG, "error ${error.errorCodeName}", error)
        val p = player
        // Mid-title (Wi-Fi drop, server restart): ExoPlayer stops in IDLE, so prepare again where
        // it stopped, 3 times (1, 2, 4 s), before Dart reopens the title in mpv.
        if (p != null && shouldRetry(p.currentPosition, error.errorCode, retries, retryingAudio)) {
            retryingAudio = audioOutputFailed(error.errorCode) || (retryingAudio && error.errorCode == 4001)
            val wait = 1000L shl retries++
            Log.i(TAG, "retry $retries in $wait ms")
            handler.postDelayed({ if (player === p) p.prepare() }, wait)
            return
        }
        send(mapOf("error" to "${error.errorCodeName}: ${error.cause?.message ?: error.message}"))
    }

    override fun onVideoSizeChanged(videoSize: VideoSize) =
        send(mapOf("width" to videoSize.width, "height" to videoSize.height, "ratio" to videoSize.pixelWidthHeightRatio.toDouble()))

    override fun onCues(cueGroup: CueGroup) {
        subtitles?.setCues(cueGroup.cues)
    }

    override fun onTracksChanged(tracks: Tracks) {
        val list = tracks.groups.mapIndexed { i, g ->
            val f = g.getTrackFormat(0)
            mapOf(
                "group" to i, "id" to f.id, "type" to g.type, "language" to f.language, "label" to f.label, "mime" to f.sampleMimeType,
                "codecs" to f.codecs, "channels" to f.channelCount, "width" to f.width, "height" to f.height,
                "supported" to g.isSupported, "selected" to g.isSelected,
            )
        }
        send(mapOf("tracks" to list))
        Log.i(TAG, "tracks: " + list.joinToString { "${it["type"]}:${it["mime"]}#${it["id"]}${if (it["supported"] == true) "" else "(unsupported)"}${if (it["selected"] == true) "*" else ""}" })
        // No decoder takes the picture (Dolby Vision without a Dolby Vision decoder): Dart reopens the title.
        // A decoder that doesn't list the profile still counts: profile 7 opens the Shield's DV decoder that way.
        val video = tracks.groups.filter { it.type == C.TRACK_TYPE_VIDEO }
        if (!videoRefused && video.isNotEmpty() && video.none { it.isSupported(true) }) {
            videoRefused = true
            send(mapOf("unplayable" to "no decoder for ${video[0].getTrackFormat(0).sampleMimeType}"))
        }
        val want = pendingLabel ?: return
        val i = tracks.groups.indexOfFirst { it.type == C.TRACK_TYPE_TEXT && it.getTrackFormat(0).label == want }
        if (i >= 0) {
            pendingLabel = null
            select(C.TRACK_TYPE_TEXT, i)
        }
    }

    override fun onVideoDecoderInitialized(eventTime: AnalyticsListener.EventTime, decoderName: String, initializedTimestampMs: Long, initializationDurationMs: Long) {
        videoDecoder = decoderName
        Log.i(TAG, "video decoder $decoderName for ${player?.videoFormat?.sampleMimeType} ${player?.videoFormat?.codecs}")
    }

    override fun onAudioDecoderInitialized(eventTime: AnalyticsListener.EventTime, decoderName: String, initializedTimestampMs: Long, initializationDurationMs: Long) {
        audioDecoder = decoderName
        Log.i(TAG, "audio decoder $decoderName for ${player?.audioFormat?.sampleMimeType}")
    }

    /**
     * The HEVC renderer for profile 5: keeps each access unit's Dolby Vision RPU (parsed in
     * decode order, as a later RPU can build on an earlier one) by sample time, and tells [dv5Gl]
     * which one goes with each frame it releases.
     */
    private inner class Dv5Renderer(context: Context, selector: MediaCodecSelector, joiningMs: Long, fallback: Boolean, eventHandler: Handler, listener: VideoRendererEventListener) :
        MediaCodecVideoRenderer(context, selector, joiningMs, fallback, eventHandler, listener, 50) {
        private val parser = DoviRpuParser()
        private val byTime = ConcurrentSkipListMap<Long, DoviRpu>()
        private var last: DoviRpu? = null
        private var failures = 0

        override fun onQueueInputBuffer(buffer: DecoderInputBuffer) {
            super.onQueueInputBuffer(buffer)
            // A damaged RPU must never stop playback: that frame keeps the scene's last one.
            val rpu = try {
                buffer.data?.let { Dv5Rpu.extract(it) }?.let { parser.parse(it) }
            } catch (e: Exception) {
                if (failures++ < 10) Log.w(TAG, "dv5 rpu at ${buffer.timeUs}", e)
                return
            }
            if (rpu == null) {
                if (buffer.data != null && failures++ < 10) Log.w(TAG, "dv5 rpu at ${buffer.timeUs}: ${parser.lastError}")
                return
            }
            byTime[buffer.timeUs] = rpu
            while (byTime.size > 64) byTime.pollFirstEntry()
        }

        override fun onOutputFormatChanged(format: Format, mediaFormat: android.media.MediaFormat?) {
            super.onOutputFormatChanged(format, mediaFormat)
            val m = mediaFormat ?: return
            fun int(key: String) = if (m.containsKey(key)) m.getInteger(key) else 0
            dv5Gl?.source(int(android.media.MediaFormat.KEY_COLOR_STANDARD), int(android.media.MediaFormat.KEY_COLOR_RANGE))
        }

        override fun renderOutputBufferV21(codec: MediaCodecAdapter, index: Int, presentationTimeUs: Long, releaseTimeNs: Long) {
            // A frame whose RPU didn't parse keeps the scene's last one.
            val rpu = byTime[presentationTimeUs + outputStreamOffsetUs] ?: last
            last = rpu
            dv5Gl?.queue(releaseTimeNs, rpu, presentationTimeUs)
            super.renderOutputBufferV21(codec, index, presentationTimeUs, releaseTimeNs)
        }
    }
}
