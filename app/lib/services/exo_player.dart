import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../app_info.dart';
import 'probe.dart';

/// Android's own player (Media3 ExoPlayer, ExoPlane.kt) behind media_kit's [mk.Player] API,
/// the way [AvPlayPlayer] is on a Samsung TV. Chosen with Settings > Video > Player (or the
/// probe's `player=exo`) where the picture is on the video plane: it draws on the plane's
/// surface, so the 4K memory work there still applies. Its decoder choice opens Dolby Vision
/// as Dolby Vision, and it draws text and PGS subtitles itself over the picture, so nothing
/// reaches [mk.PlayerStream.subtitle].
///
/// A title it can't play (it fails to open, or the chosen audio has no decoder here) reports
/// an error starting with [unplayable]; PlayerSession then plays it with mpv.
class ExoPlayer extends mk.PlatformPlayer {
  ExoPlayer({super.configuration = const mk.PlayerConfiguration(), this.passthrough = false}) {
    _channel.setMethodCallHandler(_onCall);
    _live[_id] = this;
  }

  /// Send Dolby and DTS untouched (Settings' Passthrough); off decodes them to PCM. Read at each
  /// [open]: the session turns it off for an output that can't take the bitstream (#179).
  bool passthrough;

  /// The next title is Dolby Vision profile 5 with no Dolby Vision decoder here: decoded as
  /// HEVC and coloured from its Dolby Vision metadata (Dv5Gl.kt), HDR10 out on an HDR screen.
  bool dv5 = false;

  static const _channel = MethodChannel('liquiflux/exo');
  static const unplayable = 'Android player can’t play this title';

  /// In [unplayable]'s message when Dolby Vision profile 5's renderer (Dv5Gl.kt) couldn't start.
  static const dv5Failed = 'Dolby Vision renderer';

  /// Whether this device has a Dolby Vision decoder (a Galaxy S25 has none) and a screen that
  /// shows Dolby Vision. Asked per title: the TV or receiver on the HDMI can change.
  /// The probe's `nodv` answers no, to try the no-decoder path on a device that has one.
  static Future<bool> get dolbyVision => Probe.has('nodv')
      ? Future.value(false)
      : _channel.invokeMethod<bool>('dolbyVision').then((v) => v ?? true, onError: (Object _) => true);

  /// Whether ExoPlayer plays each audio track here, in file order (decoder or Passthrough).
  List<bool> get audioSupported => [for (final a in _audio) a['supported'] == true];
  static var _next = 0;
  static final _live = <int, ExoPlayer>{};
  final int _id = ++_next;
  bool _disposed = false;

  /// Track groups as ExoPlayer lists them, by kind, in file order: ids '1', '2', … as mpv's.
  List<Map<Object?, Object?>> _audio = const [];
  List<Map<Object?, Object?>> _text = const [];
  List<Map<Object?, Object?>> _groups = const [];

  /// Subtitle files added by address, with the label each was given.
  final _sidecars = <String, String>{};

  static Future<void> _onCall(MethodCall call) async {
    if (call.method != 'event') return;
    final e = (call.arguments as Map).cast<Object?, Object?>();
    _live[e['id']]?._event(e);
  }

  Future<Object?> _call(String method, [Map<String, Object?> args = const {}]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, {...args, 'id': _id});
    } catch (e) {
      debugPrint('exo $method: ${_short(e)}');
      return null;
    }
  }

  @override
  Future<void> open(mk.Playable playable, {bool play = true}) async {
    final media = switch (playable) {
      final mk.Media m => m,
      final mk.Playlist p when p.medias.isNotEmpty => p.medias[p.index.clamp(0, p.medias.length - 1)],
      _ => null,
    };
    if (media == null || _disposed) return;
    _sidecars.clear();
    _set(playlist: mk.Playlist([media]), completed: false, buffering: true, position: Duration.zero, duration: Duration.zero);
    final args = {
      'url': media.uri,
      'headers': media.httpHeaders ?? const <String, String>{},
      'userAgent': '$appName/$appVersion (Android)',
      'startMs': media.start?.inMilliseconds ?? 0,
      'play': play,
      'passthrough': passthrough,
      'bufferBytes': configuration.bufferSize,
      'dv5': dv5,
      'dv5Sdr': Probe.has('dv5sdr'),
      'dv5Grab': Probe.value('dv5grab'),
      'id': _id,
    };
    // An open that throws (a stream this build can't read) goes to mpv like any title it can't play.
    try {
      await _channel.invokeMethod<Object?>('open', args);
    } catch (e) {
      debugPrint('exo open: ${_short(e)}');
      _error('$unplayable: open failed');
    }
  }

  void _event(Map<Object?, Object?> e) {
    if (_disposed) return;
    Duration ms(Object? v) => Duration(milliseconds: (v as num? ?? 0).toInt());
    if (e.containsKey('position')) _set(position: ms(e['position']), buffer: ms(e['buffer']));
    if (e['playing'] case final bool p) _set(playing: p);
    if (e['buffering'] case final bool b) _set(buffering: b);
    if (e['duration'] case final num d when d > 0) _set(duration: ms(d));
    if (e['completed'] == true) _set(completed: true, playing: false);
    if (e['width'] case final int w when w > 0) {
      final h = e['height'] as int? ?? 0;
      final dw = (w * ((e['ratio'] as num?) ?? 1)).round();
      _set(videoParams: mk.VideoParams(w: w, h: h, dw: dw, dh: h));
    }
    if (e['error'] case final String m) _error('$unplayable: ${_short(m)}');
    if (e['unplayable'] case final String m) _error('$unplayable: $m');
    if (e['tracks'] case final List<Object?> l) {
      final groups = _groups = l.cast<Map<Object?, Object?>>();
      _audio = fileOrder([for (final g in groups) if (g['type'] == 1) g]);
      _text = [for (final g in groups) if (g['type'] == 3 && !_sidecars.containsValue(g['label'])) g];
      _emitTracks(groups);
    }
  }

  /// ExoPlayer lists track groups renderer by renderer, so with FFmpeg's decoder on, a TrueHD
  /// track it takes comes after an AC3 track a phone's own decoder takes. Tracks here are
  /// numbered in file order (Plex's), so they're sorted by the file's track id when every one is a
  /// number (Matroska, MP4); otherwise they stay as listed. With a sidecar subtitle, Media3
  /// merges sources and prefixes each id with its source ("0:2"), so the part after the last
  /// colon is the file's.
  @visibleForTesting
  static List<Map<Object?, Object?>> fileOrder(List<Map<Object?, Object?>> groups) {
    final ids = [for (final g in groups) int.tryParse('${g['id']}'.split(':').last)];
    if (ids.contains(null)) return groups;
    final order = [for (var i = 0; i < groups.length; i++) i]..sort((a, b) => ids[a]!.compareTo(ids[b]!));
    return [for (final i in order) groups[i]];
  }

  void _emitTracks(List<Map<Object?, Object?>> groups) {
    String? s(Map<Object?, Object?> g, String k) => (g[k] as String?)?.isEmpty ?? true ? null : g[k] as String;
    final video = groups.where((g) => g['type'] == 2).firstOrNull;
    _set(
      tracks: mk.Tracks(
        video: [mk.VideoTrack.auto(), mk.VideoTrack.no(), if (video != null) mk.VideoTrack('1', null, null, w: video['width'] as int?, h: video['height'] as int?)],
        audio: [
          mk.AudioTrack.auto(),
          mk.AudioTrack.no(),
          for (final (i, a) in _audio.indexed) mk.AudioTrack('${i + 1}', s(a, 'label'), s(a, 'language'), channelscount: a['channels'] as int?, codec: s(a, 'mime')),
        ],
        subtitle: [
          mk.SubtitleTrack.auto(),
          mk.SubtitleTrack.no(),
          for (final (i, t) in _text.indexed) mk.SubtitleTrack('${i + 1}', s(t, 'label'), s(t, 'language'), codec: s(t, 'mime')),
          for (final e in _sidecars.entries) mk.SubtitleTrack(e.key, e.value, null, uri: true),
        ],
      ),
    );
  }

  void _error(String message) {
    if (!errorController.isClosed) errorController.add(message);
  }

  /// Updates [state] and sends what changed down its stream.
  void _set({
    mk.Playlist? playlist,
    bool? playing,
    bool? completed,
    Duration? position,
    Duration? duration,
    Duration? buffer,
    double? volume,
    double? rate,
    bool? buffering,
    mk.VideoParams? videoParams,
    mk.Tracks? tracks,
    mk.Track? track,
  }) {
    if (_disposed) return;
    state = state.copyWith(
      playlist: playlist,
      playing: playing,
      completed: completed,
      position: position,
      duration: duration,
      buffer: buffer,
      volume: volume,
      rate: rate,
      buffering: buffering,
      videoParams: videoParams,
      tracks: tracks,
      track: track,
      width: videoParams?.w,
      height: videoParams?.h,
    );
    void send<T>(StreamController<T> s, T? v) {
      if (v != null && !s.isClosed) s.add(v);
    }

    send(playlistController, playlist);
    send(playingController, playing);
    send(completedController, completed);
    send(positionController, position);
    send(durationController, duration);
    send(bufferController, buffer);
    send(volumeController, volume);
    send(rateController, rate);
    send(bufferingController, buffering);
    send(videoParamsController, videoParams);
    send(tracksController, tracks);
    send(trackController, track);
  }

  @override
  Future<void> play() => _call('play');

  @override
  Future<void> pause() => _call('pause');

  @override
  Future<void> playOrPause() => state.playing ? pause() : play();

  @override
  Future<void> stop() async {
    await _call('close');
    _set(playing: false, position: Duration.zero, duration: Duration.zero);
  }

  @override
  Future<void> seek(Duration duration) async {
    final to = duration < Duration.zero ? Duration.zero : duration;
    _set(position: to);
    await _call('seek', {'ms': to.inMilliseconds});
  }

  @override
  Future<void> setVolume(double volume) async {
    await _call('volume', {'volume': (volume / 100).clamp(0, 1).toDouble()});
    _set(volume: volume.clamp(0, 100).toDouble());
  }

  @override
  Future<void> setRate(double rate) async {
    await _call('rate', {'rate': rate});
    _set(rate: rate);
  }

  @override
  Future<void> setPitch(double pitch) async {}

  @override
  Future<void> setAudioDevice(mk.AudioDevice audioDevice) async {}

  @override
  Future<void> setVideoTrack(mk.VideoTrack track) async {}

  @override
  Future<void> setAudioTrack(mk.AudioTrack track) async {
    final i = int.tryParse(track.id);
    if (i == null || i < 1 || i > _audio.length) return;
    await _call('select', {'type': 1, 'group': _audio[i - 1]['group']});
    _set(track: state.track.copyWith(audio: track));
  }

  @override
  Future<void> setSubtitleTrack(mk.SubtitleTrack track) async {
    if (track.id == 'no') {
      await _call('select', {'type': 3, 'group': -1});
      _set(track: state.track.copyWith(subtitle: track));
      return;
    }
    if (track.uri || _sidecars.containsKey(track.id)) {
      final label = _sidecars[track.id];
      if (label != null) {
        await _call('select', {'type': 3, 'group': _groupLabelled(label)});
      } else {
        final mime = await _sidecarMime(track.id);
        if (mime == null) return;
        _sidecars[track.id] = track.title ?? track.id;
        await _call('sidecar', {'url': track.id, 'mime': mime, 'label': track.title ?? track.id, 'language': track.language});
      }
      _set(track: state.track.copyWith(subtitle: track));
      return;
    }
    final i = int.tryParse(track.id);
    if (i == null || i < 1 || i > _text.length) return;
    await _call('select', {'type': 3, 'group': _text[i - 1]['group']});
    _set(track: state.track.copyWith(subtitle: track));
  }

  int _groupLabelled(String label) => _groups.where((g) => g['type'] == 3 && g['label'] == label).map((g) => g['group'] as int).firstOrNull ?? -1;

  /// Plex serves a subtitle file without its type in the address; its first line tells.
  static Future<String?> _sidecarMime(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;
      final head = await res.transform(const Utf8Decoder(allowMalformed: true)).first;
      return subtitleMime(head);
    } catch (e) {
      debugPrint('exo subtitles: ${_short(e)}');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// The look of text subtitles (picture ones keep their own): [color] ARGB, [background]
  /// 'outline', 'shadow' or 'box', [size] and [bottom] as fractions of the screen's height,
  /// [restyle] also over the file's own styling (ASS colours).
  Future<void> setSubtitleStyle({required int color, required String background, required double size, required double bottom, required bool restyle}) =>
      _call('style', {'color': color, 'background': background, 'size': size, 'bottom': bottom, 'restyle': restyle});

  /// What the probe logs each second: the decoder in use and its frame counts.
  Future<Map<Object?, Object?>> stats() async => (await _call('stats') as Map<Object?, Object?>?) ?? const {};

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _live.remove(_id);
    await _call('close');
    await super.dispose();
  }

  /// Errors can carry the stream's address, which holds the Plex token.
  static String _short(Object e) => e.toString().replaceAll(RegExp(r'https?://\S+'), '<address>');
}

/// Playback Info's Colour line from ExoPlayer's [stats]: Dolby Vision (with its profile),
/// HDR10, HLG or SDR, and the bit depth.
String exoPictureLabel(Map<Object?, Object?> stats) {
  final color = stats['color'] as String? ?? '';
  final codecs = stats['codecs'] as String?;
  final kind = stats['mime'] == 'video/dolby-vision'
      ? ['Dolby Vision', ?codecs].join(' ')
      : (color.contains('ST2084') ? 'HDR10 / PQ' : (color.contains('HLG') ? 'HLG' : 'SDR'));
  final bits = RegExp(r'(\d+)bit Luma').firstMatch(color)?.group(1);
  return [kind, if (bits != null) '$bits-bit'].join(' · ');
}

/// The MIME type ExoPlayer needs for a subtitle file starting with [head]: WebVTT, SSA/ASS,
/// else SubRip (Plex's usual sidecar).
@visibleForTesting
String subtitleMime(String head) {
  // Dart's trim takes a leading byte-order mark too.
  final h = head.trimLeft();
  if (h.startsWith('WEBVTT')) return 'text/vtt';
  if (h.startsWith('[Script Info]')) return 'text/x-ssa';
  return 'application/x-subrip';
}
