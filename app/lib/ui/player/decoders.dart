import 'dart:io' show Platform;

import '../../platform.dart';

/// What the player on a platform decodes itself, by Plex's codec names. A track it can't
/// decode goes through Plex instead: sound alone is converted with the picture sent as it is
/// (PlayerSession.soundNeedsServer), a picture it can't decode is converted whole.
///
/// Null means "whatever mpv's FFmpeg decodes", which on Linux (the system's libmpv) and on a
/// Mac, iPhone or iPad (media_kit's "full" libmpv, [apple]) is every codec Plex serves. Our
/// own libmpv builds on Windows and Android are built with a list of decoders instead
/// ([mediaKit]). Samsung TVs have their own rules (PlayerSession.directNeedsServer).
class PlayerDecoders {
  const PlayerDecoders({this.audio, this.video, this.audioFamilies = const {}, this.videoFamilies = const {}});

  /// Every codec (mpv with FFmpeg's full set).
  static const all = PlayerDecoders();

  /// Codecs decoded, by exact name; null for all of them.
  final Set<String>? audio;
  final Set<String>? video;

  /// Name prefixes decoded as a family (FFmpeg's `--enable-decoder='aac*'`): any codec
  /// starting with one of these.
  final Set<String> audioFamilies;
  final Set<String> videoFamilies;

  /// Whether a track in [codec] plays here. An unnamed codec is given the benefit of the doubt.
  bool playsAudio(String? codec) => _plays(codec, audio, audioFamilies);
  bool playsVideo(String? codec) => _plays(codec, video, videoFamilies);

  static bool _plays(String? codec, Set<String>? exact, Set<String> families) {
    if (exact == null || codec == null || codec.isEmpty) return true;
    final c = codec.toLowerCase();
    return exact.contains(c) || families.any(c.startsWith);
  }

  /// Mac, iPhone, iPad: media_kit's libmpv-darwin-build in its "full" flavor (since 1.1.27,
  /// MPV_XCFRAMEWORKS_FLAVOR=full in packages/media_kit_libs_macos_video and _ios_video),
  /// whose FFmpeg is configured with `--enable-decoders`: every decoder, TrueHD, MLP, Cook
  /// and VC-1 included. Up to 1.1.26 the "default" flavor had a list without TrueHD, MLP,
  /// Cook or VC-1. Still LGPL, the same as before. It has no muxers at all (`--disable-all`,
  /// demuxers only), so no spdif muxer and no Passthrough there.
  static const apple = all;

  /// Windows and Android: our own builds of media_kit's libmpv recipes (since 1.1.27, issue
  /// #79): forgeadmin/libmpv-win32-video-cmake (media_kit's 2024-10-21 recipe, through
  /// packages/media_kit_libs_windows_video) and forgeadmin/libmpv-android-video-build (v1.1.7,
  /// through packages/media_kit_libs_android_video). Both FFmpegs are configured with
  /// `--disable-decoders` and a list: media_kit's (ac3, eac3, dca, flac, alac, opus, vorbis,
  /// wavpack, tta, tak, shorten, ralf; the aac*, mp1-3*, pcm*, wma*, atrac*, dsd*, gsm*, mpc*,
  /// ra* families) plus Dolby TrueHD and MLP, which we add along with the spdif muxer for
  /// Passthrough. Up to 1.1.26 media_kit's own builds lacked TrueHD and MLP, so a TrueHD
  /// track sent as it is played silently on Windows and a Galaxy S25 (issue #75). Not in it:
  /// RealAudio Cook. VC-1 is in: FFmpeg builds it for WMV3 (ff_vc1_decoder is in libmpv.so).
  static const mediaKit = PlayerDecoders(
    audio: {
      'aac', 'ac3', 'eac3', 'dca', 'dca-ma', 'dts', 'dts-hd', 'flac', 'alac', 'als', 'ape', 'opus', 'vorbis', 'wavpack', 'tta', 'tak', 'shorten', 'ralf', //
      'mp1', 'mp2', 'mp3', 'pcm', 'truehd', 'mlp',
    },
    audioFamilies: {'aac', 'mp1', 'mp2', 'mp3', 'pcm', 'wma', 'atrac', 'dsd', 'gsm', 'mpc', 'ra_'},
    video: {'h264', 'hevc', 'av1', 'vc1', 'mpeg1video', 'mpeg2video', 'mpeg4', 'msmpeg4v1', 'msmpeg4v2', 'msmpeg4v3', 'msmpeg4', 'h263', 'flv', 'flv1', 'vp8', 'vp9', 'wmv1', 'wmv2', 'wmv3', 'theora', 'mjpeg'},
    videoFamilies: {'vp6'},
  );

  /// This platform's player: [apple] on a Mac, iPhone or iPad, [mediaKit] on Windows and
  /// Android (mpv on all of them), [all] on Linux and for players that aren't mpv. ([apple]
  /// is [all] now; it stays its own name so the next libmpv change has one place to go.)
  static PlayerDecoders forPlatform({required bool apple, bool mediaKit = false}) => apple ? PlayerDecoders.apple : (mediaKit ? PlayerDecoders.mediaKit : PlayerDecoders.all);

  static final current = forPlatform(apple: isApple && playerIsMpv, mediaKit: playerIsMpv && (Platform.isWindows || Platform.isAndroid));
}
