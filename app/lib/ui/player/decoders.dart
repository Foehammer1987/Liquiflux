import 'dart:io' show Platform;

import '../../platform.dart';

/// What the player on a platform decodes itself, by Plex's codec names. A track it can't
/// decode goes through Plex instead: sound alone is converted with the picture sent as it is
/// (PlayerSession.soundNeedsServer), a picture it can't decode is converted whole.
///
/// Null means "whatever mpv's FFmpeg decodes", which on Linux (the system's libmpv) is every
/// codec Plex serves. media_kit's own libmpv on Windows, Android, Mac, iPhone and iPad is
/// built with a list of decoders instead ([mediaKit], [apple]). Samsung TVs have their own
/// rules (PlayerSession.directNeedsServer).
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

  /// Mac, iPhone, iPad: media_kit's libmpv-darwin-build, whose FFmpeg is built with a list
  /// of decoders (read from Avcodec.framework's configure line in the Mac and iOS builds of
  /// media_kit_libs 1.1.x, the same for both). Not in it: Dolby TrueHD and MLP (common on 4K
  /// films), RealAudio Cook, and VC-1 video.
  static const apple = PlayerDecoders(
    // --enable-decoder=ac3, eac3, dca (DTS and DTS-HD), flac, alac, als, ape, opus, vorbis,
    // wavpack, tta, tak, shorten, ralf; and the aac*, mp1*/mp2*/mp3*, pcm*, wma*, atrac*,
    // dsd*, gsm*, mpc*, ra* families.
    audio: {
      'aac', 'ac3', 'eac3', 'dca', 'dca-ma', 'dts', 'dts-hd', 'flac', 'alac', 'als', 'ape', 'opus', 'vorbis', 'wavpack', 'tta', 'tak', 'shorten', 'ralf', //
      'mp1', 'mp2', 'mp3', 'pcm',
    },
    audioFamilies: {'aac', 'mp1', 'mp2', 'mp3', 'pcm', 'wma', 'atrac', 'dsd', 'gsm', 'mpc', 'ra_'},
    // --enable-decoder=h264, hevc, av1 (and libdav1d), mpeg1video, mpeg2video, mpeg4,
    // msmpeg4v1-3, h263, flv, vp6, vp8, vp9, wmv1-3, theora, mjpeg.
    video: {'h264', 'hevc', 'av1', 'mpeg1video', 'mpeg2video', 'mpeg4', 'msmpeg4v1', 'msmpeg4v2', 'msmpeg4v3', 'msmpeg4', 'h263', 'flv', 'flv1', 'vp8', 'vp9', 'wmv1', 'wmv2', 'wmv3', 'theora', 'mjpeg'},
    videoFamilies: {'vp6'},
  );

  /// Windows and Android: media_kit's libmpv-win32-video-build (2023-09-24, from
  /// media_kit_libs_windows_video 1.0.11) and libmpv-android-video-build (v1.1.7, from
  /// media_kit_libs_android_video 1.3.8). Both FFmpegs are configured with `--disable-decoders`
  /// and the same list as [apple] (read from the configure line inside libmpv-2.dll and
  /// libmpv.so, and from libmpv.so's decoder symbols). So no Dolby TrueHD or MLP there either:
  /// a TrueHD track sent as it is played silently on Windows and a Galaxy S25 (issue #75).
  /// Unlike [apple], VC-1 is in: FFmpeg builds it for WMV3 (ff_vc1_decoder is in libmpv.so).
  static const mediaKit = PlayerDecoders(
    audio: {
      'aac', 'ac3', 'eac3', 'dca', 'dca-ma', 'dts', 'dts-hd', 'flac', 'alac', 'als', 'ape', 'opus', 'vorbis', 'wavpack', 'tta', 'tak', 'shorten', 'ralf', //
      'mp1', 'mp2', 'mp3', 'pcm',
    },
    audioFamilies: {'aac', 'mp1', 'mp2', 'mp3', 'pcm', 'wma', 'atrac', 'dsd', 'gsm', 'mpc', 'ra_'},
    video: {'h264', 'hevc', 'av1', 'vc1', 'mpeg1video', 'mpeg2video', 'mpeg4', 'msmpeg4v1', 'msmpeg4v2', 'msmpeg4v3', 'msmpeg4', 'h263', 'flv', 'flv1', 'vp8', 'vp9', 'wmv1', 'wmv2', 'wmv3', 'theora', 'mjpeg'},
    videoFamilies: {'vp6'},
  );

  /// This platform's player: [apple] on a Mac, iPhone or iPad, [mediaKit] on Windows and
  /// Android (mpv on all of them), [all] on Linux and for players that aren't mpv.
  static PlayerDecoders forPlatform({required bool apple, bool mediaKit = false}) => apple ? PlayerDecoders.apple : (mediaKit ? PlayerDecoders.mediaKit : PlayerDecoders.all);

  static final current = forPlatform(apple: isApple && playerIsMpv, mediaKit: playerIsMpv && (Platform.isWindows || Platform.isAndroid));
}
