package com.foehammer.console_app

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ExoPlaneTest {
    @Test
    fun retriesOnlyAfterStartOrOnNetworkErrors() {
        val decoderInit = 4001 // ERROR_CODE_DECODER_INIT_FAILED
        val ioNetwork = 2001 // ERROR_CODE_IO_NETWORK_CONNECTION_FAILED
        assertFalse(ExoPlane.shouldRetry(0, decoderInit, 0)) // decoder error at open: mpv at once
        assertTrue(ExoPlane.shouldRetry(0, ioNetwork, 0))
        assertTrue(ExoPlane.shouldRetry(60_000, decoderInit, 2))
        assertFalse(ExoPlane.shouldRetry(60_000, ioNetwork, 3))
        assertTrue(ExoPlane.shouldRetry(0, 5002, 0)) // ERROR_CODE_AUDIO_TRACK_WRITE_FAILED at open
        assertTrue(ExoPlane.shouldRetry(0, decoderInit, 1, afterAudio = true)) // the try after it, while the output settles
        assertFalse(ExoPlane.shouldRetry(0, decoderInit, 1)) // after a network retry: mpv at once
    }
}
