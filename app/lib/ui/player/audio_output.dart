/// mpv's audio output on Android, which the Passthrough setting switches (issue #79).
///
/// media_kit starts mpv on a device with [pcm] (OpenSL ES), which only takes PCM. Passthrough
/// needs [passthroughOutput], Android's AudioTrack, which can send Dolby and DTS as IEC 61937
/// to HDMI. mpv only picks up a new output on `ao-reload`, so the player switches only when the
/// output really changes ([switchTo]).
abstract final class AndroidAudioOutput {
  /// The output media_kit starts mpv with on a device.
  static const pcm = 'opensles';

  /// The output that can carry IEC 61937 (bitstreamed Dolby and DTS).
  static const passthroughOutput = 'audiotrack';

  /// The output for the Passthrough setting.
  static String forPassthrough(bool passthrough) =>
      passthrough ? passthroughOutput : pcm;

  /// The output to switch mpv to for [passthrough], or null when it already uses it.
  /// [current] is the output last set on this mpv; null means none was set yet, so mpv is
  /// still on media_kit's own ([pcm]).
  static String? switchTo({required bool passthrough, String? current}) {
    final want = forPassthrough(passthrough);
    return want == (current ?? pcm) ? null : want;
  }
}
