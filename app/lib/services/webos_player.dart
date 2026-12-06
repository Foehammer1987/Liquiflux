// The diagnostic build reads the controller's id to see how far an open got.
// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:video_player_drm/video_player.dart' as lg;

import 'avplay_player.dart' show avPlayUrl;
import 'webos_diag.dart';

/// LG's hardware player (the webOS media pipeline, through LG's `video_player_drm` plugin)
/// behind media_kit's [mk.Player] API, so the player page and [PlayerSession] work unchanged
/// on an LG TV, where there is no mpv. Made by [PlayerSession] on webOS. The Samsung twin is
/// [AvPlayPlayer].
///
/// The picture is on the TV's video plane behind the app; [WebOsVideoView] cuts the hole it
/// shows through. A subtitle track inside the file is drawn by the TV itself; a sidecar file
/// from Plex (SRT or WebVTT) is read by the app and reaches the page as text on
/// [mk.PlayerStream.subtitle], the same way mpv's do with direct output ([AppSubtitles]).
///
/// What LG's player can't do, compared with mpv: request headers (Plex's token is already in
/// every address the app plays), its own volume (the TV's volume keys do that), a picture
/// fit other than the TV's, libass styling, audio delay, and any mpv property. Those
/// settings are hidden on webOS.
class WebOsPlayer extends mk.PlatformPlayer {
  WebOsPlayer({super.configuration = const mk.PlayerConfiguration()});

  /// The controller now playing, for [WebOsVideoView]; null between files.
  final ValueNotifier<lg.VideoPlayerController?> controller = ValueNotifier(null);

  lg.VideoPlayerController? get _c => controller.value;

  /// The file's own tracks in the order LG's player lists them, matched to the ids '1',
  /// '2', … that [PlayerSession] uses (mpv numbers a file's audio and subtitle tracks from 1
  /// in the same order).
  List<Map<String, dynamic>> _audio = const [];
  List<Map<String, dynamic>> _text = const [];

  /// A sidecar subtitle file (SRT or WebVTT from Plex) read by the app, shown by position.
  List<lg.Caption>? _sidecar;
  String? _sidecarTitle;
  final _sidecarTracks = <mk.SubtitleTrack>[];

  bool _disposed = false;

  /// Each open gets a number, so a slow open that's been replaced lets go quietly.
  int _generation = 0;

  @override
  Future<void> open(mk.Playable playable, {bool play = true}) async {
    final media = switch (playable) {
      final mk.Media m => m,
      final mk.Playlist p when p.medias.isNotEmpty => p.medias[p.index.clamp(0, p.medias.length - 1)],
      _ => null,
    };
    if (media == null || _disposed) return;
    final gen = ++_generation;
    await _close();
    _sidecar = null;
    _sidecarTitle = null;
    _sidecarTracks.clear();
    _lastError = null;
    _wasCompleted = false;
    // LG's player sends no request headers, so Plex's go in the address (as on Samsung TVs).
    final url = avPlayUrl(media.uri, media.httpHeaders ?? const {});
    final uri = Uri.tryParse(url);
    _set(playlist: mk.Playlist([media]), completed: false, buffering: true, position: Duration.zero, duration: Duration.zero);
    WebOsDiag.log('open #$gen ${WebOsDiag.address(url)}');
    if (uri == null) {
      _set(buffering: false);
      if (!errorController.isClosed) errorController.add('LG player: not an address it can open');
      return;
    }
    // A file is asked for once. A stream Plex converts (HLS) is asked for up to three ways:
    // on an LG C2 the TV's player took the address the other players take and then said
    // nothing more, though the TV's browser plays the same stream.
    final hls = uri.path.endsWith('.m3u8');
    lg.VideoPlayerController? opened;
    Object? failure;
    // The ways to ask the TV for the stream, in order; the first that opens plays. A file
    // has one. A stream Plex converts has two: straight from Plex, then through the app's
    // own relay, the way it first played on an LG C2 (the relay also shows the diagnostic
    // panel what the TV's player asks for).
    final ways = <({String name, bool relay, lg.VideoFormat? hint, String? payload, bool dash})>[
      if (!hls) (name: 'file', relay: false, hint: null, payload: null, dash: false),
      if (hls) ...[
        (name: 'hls', relay: false, hint: lg.VideoFormat.hls, payload: null, dash: false),
        (name: 'relay+hls', relay: true, hint: lg.VideoFormat.hls, payload: null, dash: false),
      ],
    ];
    for (final way in ways) {
      var at = uri;
      if (way.dash) {
        at = uri.replace(path: uri.path.replaceFirst(RegExp(r'start\.m3u8$'), 'start.mpd'), queryParameters: {...uri.queryParameters, 'protocol': 'dash'});
      }
      if (gen != _generation || _disposed) return;
      final limit = hls ? _streamLimit : _openLimit;
      final tag = '#$gen ${way.name}';
      HttpServer? relay;
      if (way.relay) {
        try {
          relay = await _relay(at, tag);
          at = Uri(scheme: 'http', host: '127.0.0.1', port: relay.port, path: at.path, query: at.hasQuery ? at.query : null);
        } catch (e) {
          WebOsDiag.log('$tag: no relay: ${_short(e)}');
          continue;
        }
      }
      final c = lg.VideoPlayerController.network(at, formatHint: way.hint, httpHeaders: way.payload == null ? const {} : {'payload': way.payload!});
      Timer? stage;
      if (WebOsDiag.enabled) {
        c.addListener(() => _diagValue(tag, c.value));
        stage = _diagStage(tag, c);
      }
      try {
        // The TV sometimes never answers for a stream it won't play; without a limit the
        // player would show its spinner for ever instead of trying another way.
        await c.initialize().timeout(limit);
        WebOsDiag.log('$tag OPENED: ${c.value.size.width.round()}x${c.value.size.height.round()} ${c.value.duration.inSeconds}s');
        stage?.cancel();
        opened = c;
        _relayServer = relay;
        break;
      } catch (e) {
        failure = e;
        WebOsDiag.log('$tag FAILED: ${e is TimeoutException ? 'silent for ${limit.inSeconds}s' : _short(e)}');
        stage?.cancel();
        await _dispose(c);
        unawaited(relay?.close(force: true));
        if (gen != _generation || _disposed) return;
      }
    }
    final c = opened;
    if (c == null) {
      _set(buffering: false);
      if (!errorController.isClosed) errorController.add('LG player could not open the stream: ${_short(failure ?? 'no answer')}');
      return;
    }
    if (gen != _generation || _disposed) {
      await _dispose(c);
      return;
    }
    controller.value = c;
    c.addListener(_changed);
    // The TV draws a subtitle track of its own choosing unless told not to; the session
    // picks one (or none) right after the tracks arrive.
    await c.setSubtitleEnabled(false).catchError((Object e) => debugPrint('webos subtitles: ${_short(e)}'));
    final start = media.start;
    if (start != null && start > Duration.zero) {
      WebOsDiag.log('#$gen seeking to ${start.inSeconds}s');
      await c.seekTo(start);
    }
    _audio = c.value.audioTracks ?? const [];
    _text = c.value.subtitleTracks ?? const [];
    _emitTracks();
    _set(duration: c.value.duration, videoParams: mk.VideoParams(w: c.value.size.width.round(), h: c.value.size.height.round()));
    if (play) await c.play();
    WebOsDiag.log('#$gen play() returned');
    _changed();
  }

  void _emitTracks() {
    final video = _c?.value.size;
    _set(
      tracks: mk.Tracks(
        video: [
          mk.VideoTrack.auto(),
          mk.VideoTrack.no(),
          if (video != null && video.width > 0) mk.VideoTrack('1', null, null, w: video.width.round(), h: video.height.round()),
        ],
        audio: [
          mk.AudioTrack.auto(),
          mk.AudioTrack.no(),
          for (final (i, a) in _audio.indexed) mk.AudioTrack('${i + 1}', null, _language(a)),
        ],
        subtitle: [
          mk.SubtitleTrack.auto(),
          mk.SubtitleTrack.no(),
          for (final (i, t) in _text.indexed) mk.SubtitleTrack('${i + 1}', null, _language(t)),
          ..._sidecarTracks,
        ],
      ),
    );
  }

  static String? _language(Map<String, dynamic> track) {
    final l = track['language'];
    return l is String && l.isNotEmpty ? l : null;
  }

  /// How long the TV gets to open a stream.
  static const _openLimit = Duration(seconds: 30);

  /// How long each way of asking for a converted stream gets.
  static const _streamLimit = Duration(seconds: 12);

  /// The relay the playing stream comes through, when it does.
  HttpServer? _relayServer;

  /// A relay on the TV itself that passes the TV player's requests on to the server
  /// [origin] is on and the answers back, noting the first few on the diagnostic panel: it
  /// shows whether the TV's player asks for anything, and what it gets.
  static Future<HttpServer> _relay(Uri origin, String tag) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..autoUncompress = false;
    var seen = 0;
    server.listen(
      (req) async {
        final n = ++seen;
        final name = req.uri.pathSegments.isEmpty ? '/' : req.uri.pathSegments.skip(req.uri.pathSegments.length > 2 ? req.uri.pathSegments.length - 2 : 0).join('/');
        try {
          final out = await client.openUrl(req.method, origin.replace(path: req.uri.path, query: req.uri.hasQuery ? req.uri.query : null));
          for (final h in const ['range', 'accept', 'user-agent', 'accept-encoding']) {
            final v = req.headers.value(h);
            if (v != null) out.headers.set(h, v);
          }
          final res = await out.close().timeout(const Duration(seconds: 30));
          req.response.statusCode = res.statusCode;
          for (final h in const ['content-type', 'content-length', 'content-encoding', 'content-range', 'accept-ranges', 'cache-control']) {
            final v = res.headers.value(h);
            if (v != null) req.response.headers.set(h, v);
          }
          if (n <= 6) WebOsDiag.log('$tag TV asked $name: ${res.statusCode} ${res.headers.value('content-type') ?? ''} ${res.headers.value('content-length') ?? '?'}b ua=${(req.headers.value('user-agent') ?? '-').split(' ').first}');
          await res.pipe(req.response);
        } catch (e) {
          if (n <= 6) WebOsDiag.log('$tag TV asked $name: relay error ${_short(e)}');
          try {
            req.response.statusCode = 502;
            await req.response.close();
          } catch (_) {}
        }
      },
      onDone: () => client.close(force: true),
    );
    return server;
  }

  /// The stream's own playlist inside Plex's master playlist at [master] (its first entry),
  /// or null when it can't be read.
  // ignore: unused_element
  static Future<Uri?> _variant(Uri master) async {
    try {
      final body = await _fetchText(master.toString());
      final line = const LineSplitter().convert(body).map((l) => l.trim()).where((l) => l.isNotEmpty && !l.startsWith('#')).firstOrNull;
      if (line == null) return null;
      final at = master.resolve(line);
      // Plex's own addresses there carry no token; the TV has no headers to send one in.
      final token = master.queryParameters['X-Plex-Token'];
      return token == null || at.queryParameters.containsKey('X-Plex-Token') ? at : at.replace(queryParameters: {...at.queryParameters, 'X-Plex-Token': token});
    } catch (e) {
      WebOsDiag.log('hls-variant: could not read the playlist: ${_short(e)}');
      return null;
    }
  }

  String _diagLast = '';

  /// Diagnostic builds: notes the moment the plugin's create call comes back (the
  /// controller gets its id then), which splits an open that hangs into its two halves.
  static Timer _diagStage(String tag, lg.VideoPlayerController c) {
    final watch = Stopwatch()..start();
    return Timer.periodic(const Duration(milliseconds: 200), (t) {
      if (c.textureId != lg.VideoPlayerController.kUninitializedTextureId) {
        WebOsDiag.log('$tag plugin create returned id ${c.textureId} after ${watch.elapsedMilliseconds} ms');
        t.cancel();
      } else if (watch.elapsed > const Duration(seconds: 40)) {
        t.cancel();
      }
    });
  }

  /// Where an open that got no answer was stuck.
  // ignore: unused_element
  static String _diagWhere(lg.VideoPlayerController c) => c.textureId == lg.VideoPlayerController.kUninitializedTextureId
      ? 'stuck BEFORE the plugin made its player (the window or the create call)'
      : 'player made (id ${c.textureId}) but the TV never reported the stream';

  /// The TV's media library's own last error, which the plugin logs but never passes on.
  // ignore: unused_element
  static String _ndlError() {
    try {
      final lib = ffi.DynamicLibrary.open('libndlmedia.so');
      final f = lib.lookupFunction<ffi.Pointer<ffi.Uint8> Function(), ffi.Pointer<ffi.Uint8> Function()>('NDL_MediaGetError');
      final p = f();
      if (p == ffi.nullptr) return '(nothing)';
      final bytes = <int>[];
      for (var i = 0; i < 300 && (p + i).value != 0; i++) {
        bytes.add((p + i).value);
      }
      return bytes.isEmpty ? '(empty)' : _short(utf8.decode(bytes, allowMalformed: true));
    } catch (e) {
      return '(could not ask: ${_short(e)})'.replaceAll('\n', ' ');
    }
  }

  /// Diagnostic builds: asks Plex for the converted stream at [base] in several ways and
  /// notes what it answers to each, then asks its decision page why. Returns the first
  /// address Plex took that the TV can use as it is (null when none, or [base] itself).
  /// Every stream this starts on the server is stopped again.
  // ignore: unused_element
  static Future<Uri?> _diagPlexTests(Uri base) async {
    final q = base.queryParameters;
    final token = q['X-Plex-Token'];
    final session = q['session'] ?? 'diag';
    Map<String, String> without(Iterable<String> keys) => {
      for (final e in q.entries)
        if (!keys.contains(e.key)) e.key: e.value,
    };
    final plexKeys = q.keys.where((k) => k.startsWith('X-Plex-') && k != 'X-Plex-Token').toList();
    const extra = 'add-transcode-target(type=videoProfile&context=streaming&protocol=hls&container=mpegts&videoCodec=h264&audioCodec=aac,ac3,eac3)';
    final tests = <(String, Map<String, String>, Map<String, String>, bool)>[
      ('as sent', {...q}, const {}, true),
      ('X-Plex as headers', without(plexKeys), {for (final k in plexKeys) k: q[k]!}, false),
      ('no directStream', {...q, 'directStream': '0', 'directStreamAudio': '0'}, const {}, true),
      ('no bitrate/resolution', without(const ['maxVideoBitrate', 'videoResolution', 'videoQuality']), const {}, true),
      ('no audio/sub ids', without(const ['audioStreamID', 'subtitleStreamID', 'subtitles', 'subtitleSize']), const {}, true),
      ('no fastSeek/location', without(const ['fastSeek', 'location']), const {}, true),
      ('offset 0', {...q, 'offset': '0'}, const {}, true),
      ('platform Chrome', {...q, 'X-Plex-Platform': 'Chrome', 'X-Plex-Device': 'Linux'}, const {}, true),
      ('platform Android', {...q, 'X-Plex-Platform': 'Android', 'X-Plex-Device': 'Android'}, const {}, true),
      ('profile extra', {...q, 'X-Plex-Client-Profile-Extra': extra}, const {}, true),
      ('hasMDE', {...q, 'hasMDE': '1'}, const {}, true),
      ('bare', {
        for (final k in const ['path', 'mediaIndex', 'partIndex', 'protocol', 'directPlay', 'directStream', 'offset', 'X-Plex-Token', 'X-Plex-Client-Identifier', 'X-Plex-Product', 'X-Plex-Platform'])
          if (q[k] != null) k: q[k]!,
      }, const {}, true),
    ];
    Uri? good;
    final answers = <String>[];
    for (final (i, (name, query, headers, usable)) in tests.indexed) {
      final id = '$session-t$i';
      final at = base.replace(queryParameters: {...query, 'session': id});
      final (status, why) = await _diagGet(at, headers);
      answers.add('$name=$status');
      if (status != 200 && i == 0) WebOsDiag.log('Plex test "$name": $status $why');
      if (status == 200) {
        if (i == 0) {
          good = base;
        } else if (usable && good == null) {
          good = at;
        }
        // Leave the one about to be played running; stop the rest.
        if (good != at && token != null) {
          unawaited(_diagGet(base.replace(path: base.path.replaceFirst(RegExp(r'start\.m3u8$'), 'stop'), queryParameters: {'session': id, 'X-Plex-Token': token}), const {}));
        }
      }
    }
    WebOsDiag.log('Plex tests: ${answers.join(', ')}');
    // Plex's own explanation.
    try {
      final at = base.replace(path: base.path.replaceFirst(RegExp(r'start\.m3u8$'), 'decision'), queryParameters: {...q, 'session': '$session-d'});
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
      try {
        final req = await client.getUrl(at);
        req.headers.set('Accept', 'application/json');
        final res = await req.close().timeout(const Duration(seconds: 12));
        final body = await res.transform(const Utf8Decoder(allowMalformed: true)).join().timeout(const Duration(seconds: 8), onTimeout: () => '');
        String text;
        try {
          final mc = (jsonDecode(body) as Map)['MediaContainer'] as Map;
          text = [
            for (final k in const ['generalDecisionCode', 'generalDecisionText', 'directPlayDecisionCode', 'directPlayDecisionText', 'transcodeDecisionCode', 'transcodeDecisionText'])
              if (mc[k] != null) '$k=${mc[k]}',
          ].join(' | ');
        } catch (_) {
          text = body.replaceAll(RegExp(r'<[^>]*>|\s+'), ' ').trim();
          if (text.length > 200) text = text.substring(0, 200);
        }
        WebOsDiag.log('Plex decision: ${res.statusCode} ${_short(text)}');
      } finally {
        client.close(force: true);
      }
    } catch (e) {
      WebOsDiag.log('Plex decision: could not ask: ${_short(e)}');
    }
    if (good != null && good != base) WebOsDiag.log('playing the way Plex took: ${WebOsDiag.address(good.toString())}');
    return good;
  }

  /// A GET's status and, when it isn't 200, the server's reason.
  static Future<(int, String)> _diagGet(Uri at, Map<String, String> headers) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(at);
      headers.forEach(req.headers.set);
      final res = await req.close().timeout(const Duration(seconds: 12));
      final body = await res.transform(const Utf8Decoder(allowMalformed: true)).join().timeout(const Duration(seconds: 8), onTimeout: () => '');
      if (res.statusCode == 200) return (200, '');
      final why = res.headers.value('x-plex-error') ?? body.replaceAll(RegExp(r'<[^>]*>|\s+'), ' ').trim();
      return (res.statusCode, _short(why.length > 120 ? why.substring(0, 120) : why));
    } catch (e) {
      return (0, _short(e));
    } finally {
      client.close(force: true);
    }
  }

  static bool _diagControlDone = false;

  /// Diagnostic builds, once per start, before the first real open: asks the TV for a video
  /// window on its own, then plays LG's own example clip (a small public MP4). Tells a TV
  /// that plays nothing from this app apart from one that won't play Plex's streams.
  // Not run since diag 138, where files played: kept for the next TV that plays nothing.
  // ignore: unused_element
  static Future<void> _diagControl() async {
    if (_diagControlDone) return;
    _diagControlDone = true;
    try {
      const windows = MethodChannel('webos/exported_windows');
      final watch = Stopwatch()..start();
      final id = await windows.invokeMethod<String>('create', <String, Object?>{}).timeout(const Duration(seconds: 6));
      WebOsDiag.log('window test: id "$id" in ${watch.elapsedMilliseconds} ms');
      if (id != null) unawaited(windows.invokeMethod<void>('dispose', {'windowId': id}).catchError((Object _) {}));
    } catch (e) {
      WebOsDiag.log('window test FAILED: ${e is TimeoutException ? 'no answer in 6s' : _short(e)}');
    }
    final c = lg.VideoPlayerController.network(Uri.parse('https://flutter.github.io/assets-for-api-docs/assets/videos/bee.mp4'));
    final stage = _diagStage('control', c);
    final watch = Stopwatch()..start();
    try {
      await c.initialize().timeout(const Duration(seconds: 20));
      WebOsDiag.log('control clip OK: ${c.value.size.width.round()}x${c.value.size.height.round()} ${c.value.duration.inSeconds}s in ${watch.elapsedMilliseconds} ms');
    } catch (e) {
      WebOsDiag.log('control clip FAILED: ${e is TimeoutException ? 'no answer in 20s' : _short(e)}');
      WebOsDiag.log('control ${_diagWhere(c)}; NDL says: ${_ndlError()}');
    }
    stage.cancel();
    await _dispose(c);
  }

  /// One line for the diagnostic panel whenever the plugin's state changes (the position
  /// in 5-second steps, so a playing video doesn't flood it).
  void _diagValue(String tag, lg.VideoPlayerValue v) {
    final line = '$tag init=${v.isInitialized} play=${v.isPlaying} buf=${v.isBuffering} done=${v.isCompleted} '
        'pos=${v.position.inSeconds ~/ 5 * 5}s dur=${v.duration.inSeconds}s size=${v.size.width.round()}x${v.size.height.round()}'
        '${v.errorDescription == null ? '' : ' ERROR ${_short(v.errorDescription!)}'}';
    if (line == _diagLast) return;
    _diagLast = line;
    WebOsDiag.log(line);
  }

  bool _wasCompleted = false;
  String? _lastError;

  /// The LG player's state, passed on as media_kit's.
  void _changed() {
    final c = _c;
    if (c == null || _disposed) return;
    final v = c.value;
    // Reported once each, not on every change after it.
    if (v.errorDescription != _lastError) {
      _lastError = v.errorDescription;
      if (_lastError != null && !errorController.isClosed) errorController.add('LG player: ${_short(_lastError!)}');
    }
    _set(
      playing: v.isPlaying,
      buffering: v.isBuffering,
      position: v.position,
      duration: v.duration > Duration.zero ? v.duration : null,
      rate: v.playbackSpeed,
      subtitle: [_captionAt(v.position)],
    );
    if (v.isCompleted && !_wasCompleted) {
      _wasCompleted = true;
      _set(completed: true, playing: false);
    } else if (!v.isCompleted) {
      _wasCompleted = false;
    }
  }

  /// The sidecar file's lines at [position]; a track inside the file is drawn by the TV.
  String _captionAt(Duration position) {
    final side = _sidecar;
    if (side == null) return '';
    return side.where((c) => position >= c.start && position < c.end).map((c) => c.text).join('\n');
  }

  /// Updates [state] and sends what changed down its stream.
  void _set({
    mk.Playlist? playlist,
    bool? playing,
    bool? completed,
    Duration? position,
    Duration? duration,
    double? volume,
    double? rate,
    bool? buffering,
    mk.VideoParams? videoParams,
    mk.Tracks? tracks,
    mk.Track? track,
    List<String>? subtitle,
  }) {
    if (_disposed) return;
    state = state.copyWith(
      playlist: playlist,
      playing: playing,
      completed: completed,
      position: position,
      duration: duration,
      volume: volume,
      rate: rate,
      buffering: buffering,
      videoParams: videoParams,
      tracks: tracks,
      track: track,
      subtitle: subtitle,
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
    send(volumeController, volume);
    send(rateController, rate);
    send(bufferingController, buffering);
    send(videoParamsController, videoParams);
    send(tracksController, tracks);
    send(trackController, track);
    send(subtitleController, subtitle);
  }

  @override
  Future<void> play() async => _c?.play();

  @override
  Future<void> pause() async => _c?.pause();

  @override
  Future<void> playOrPause() async => state.playing ? pause() : play();

  @override
  Future<void> stop() async {
    _generation++;
    await _close();
    _set(playing: false, position: Duration.zero, duration: Duration.zero);
  }

  @override
  Future<void> seek(Duration duration) async {
    final c = _c;
    if (c == null) return;
    final to = duration < Duration.zero ? Duration.zero : duration;
    await c.seekTo(to);
    _set(position: to);
  }

  /// LG's player has no volume of its own in this release (the plugin throws): the TV's
  /// volume keys are the volume. The number is kept so the app's state stays consistent.
  @override
  Future<void> setVolume(double volume) async => _set(volume: volume.clamp(0, 100).toDouble());

  /// webOS documents "Playback speed other than 1.0: Not supported"; a TV that turns the
  /// speed down leaves [state]'s rate as it was, and the session says so.
  @override
  Future<void> setRate(double rate) async {
    final c = _c;
    if (c == null) return;
    try {
      await c.setPlaybackSpeed(rate);
      _set(rate: c.value.playbackSpeed);
    } catch (e) {
      debugPrint('webos speed: ${_short(e)}');
    }
  }

  @override
  Future<void> setPitch(double pitch) async {}

  @override
  Future<void> setAudioDevice(mk.AudioDevice audioDevice) async {}

  @override
  Future<void> setVideoTrack(mk.VideoTrack track) async {}

  @override
  Future<void> setAudioTrack(mk.AudioTrack track) async {
    final c = _c;
    final i = int.tryParse(track.id);
    if (c == null || i == null || i < 1 || i > _audio.length) return;
    try {
      await c.selectAudioTrack(i - 1);
      _set(track: state.track.copyWith(audio: track));
    } catch (e) {
      debugPrint('webos audio track: ${_short(e)}');
    }
  }

  @override
  Future<void> setSubtitleTrack(mk.SubtitleTrack track) async {
    final c = _c;
    if (c == null) return;
    if (track.id == 'no') {
      _sidecar = null;
      await c.setSubtitleEnabled(false).catchError((Object _) {});
      _set(track: state.track.copyWith(subtitle: track), subtitle: const ['']);
      return;
    }
    if (track.uri) {
      await _loadSidecar(c, track);
      return;
    }
    final known = _sidecarTracks.where((t) => t.id == track.id || (track.title != null && t.title == track.title)).firstOrNull;
    if (known != null) {
      await _loadSidecar(c, known);
      return;
    }
    final i = int.tryParse(track.id);
    if (i == null || i < 1 || i > _text.length) return;
    _sidecar = null;
    try {
      await c.selectSubtitleTrack(i - 1);
      await c.setSubtitleEnabled(true);
      _set(track: state.track.copyWith(subtitle: track), subtitle: const ['']);
    } catch (e) {
      debugPrint('webos subtitle track: ${_short(e)}');
    }
  }

  /// Reads a sidecar SRT or WebVTT file from Plex; the app shows its lines by position, and
  /// the TV stops drawing the file's own track.
  Future<void> _loadSidecar(lg.VideoPlayerController c, mk.SubtitleTrack track) async {
    final url = track.id;
    if (_sidecarTitle == track.title && _sidecar != null) return;
    try {
      final body = await _fetchText(url);
      final lg.ClosedCaptionFile file = body.trimLeft().startsWith('WEBVTT') ? lg.WebVTTCaptionFile(body) : lg.SubRipCaptionFile(body);
      _sidecar = file.captions;
      _sidecarTitle = track.title;
      await c.setSubtitleEnabled(false).catchError((Object _) {});
      if (!_sidecarTracks.any((t) => t.id == url)) {
        _sidecarTracks.add(mk.SubtitleTrack(url, track.title, track.language, uri: true));
        _emitTracks();
      }
      _set(track: state.track.copyWith(subtitle: track));
      _changed();
    } catch (e) {
      debugPrint('webos subtitles: ${_short(e)}');
    }
  }

  static Future<String> _fetchText(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(url));
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        // What the server says about it (Plex gives its reason in a header or the page).
        final why = res.headers.value('x-plex-error') ?? (await res.transform(const Utf8Decoder(allowMalformed: true)).join().timeout(const Duration(seconds: 5), onTimeout: () => '')).replaceAll(RegExp(r'<[^>]*>|\s+'), ' ').trim();
        throw HttpException('HTTP ${res.statusCode}${why.isEmpty ? '' : ': ${why.length > 160 ? why.substring(0, 160) : why}'}');
      }
      return await res.transform(const Utf8Decoder(allowMalformed: true)).join();
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _close() async {
    final c = controller.value;
    controller.value = null;
    unawaited(_relayServer?.close(force: true));
    _relayServer = null;
    if (c == null) return;
    c.removeListener(_changed);
    await _dispose(c);
    _wake();
  }

  /// After the TV's player lets go of its window the app stopped drawing on an LG C2 (the
  /// page behind the player sat frozen until the TV's own exit prompt was opened and
  /// closed). Flutter draws nothing while it believes the app is hidden, so if that is what
  /// the TV told it, it is told otherwise, and a frame is asked for either way.
  static void _wake() {
    for (final ms in const [150, 600, 1500, 3000]) {
      Timer(Duration(milliseconds: ms), () {
        final b = WidgetsBinding.instance;
        final state = b.lifecycleState;
        WebOsDiag.log('after the player closed +$ms ms: lifecycle ${state?.name}, frames ${b.framesEnabled ? 'on' : 'OFF'}');
        // ignore: invalid_use_of_protected_member
        if (state != null && state != AppLifecycleState.resumed) b.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        b.scheduleForcedFrame();
      });
    }
  }

  /// Lets go of [c]'s pipeline. The plugin's dispose waits for its create call, which never
  /// answers when the TV refused the stream, so this never waits long.
  static Future<void> _dispose(lg.VideoPlayerController c) =>
      c.dispose().timeout(const Duration(seconds: 3)).catchError((Object e) => debugPrint('webos dispose: ${_short(e)}'));

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _generation++;
    await _close();
    _disposed = true;
    controller.dispose();
    await super.dispose();
  }

  /// Errors can carry the stream's address, which holds the Plex token.
  static String _short(Object e) => e.toString().replaceAll(RegExp(r'https?://\S+'), '<address>');
}

/// Where a [WebOsPlayer]'s picture shows: a hole in the app over the TV's video plane (the
/// app's window is transparent there: `"transparent": true` in appinfo.json).
class WebOsVideoView extends StatelessWidget {
  const WebOsVideoView({super.key, required this.player});
  final WebOsPlayer player;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<lg.VideoPlayerController?>(
    valueListenable: player.controller,
    builder: (context, c, _) {
      if (c == null) return const SizedBox.expand();
      // LG's plugin tells the TV where the picture goes from its box's place on screen and
      // the box's own size. Inside the TV canvas (laid out at 1440 wide and scaled up to the
      // screen) that size is the canvas's, and the picture came out three quarters the size
      // of the screen. So the plugin's box is laid out in the screen's own pixels and scaled
      // back down to fit here.
      final scale = MediaQuery.devicePixelRatioOf(context) / View.of(context).devicePixelRatio;
      if ((scale - 1).abs() < 0.001) return SizedBox.expand(child: lg.VideoPlayer(c));
      return LayoutBuilder(
        builder: (context, box) => Transform.scale(
          scale: 1 / scale,
          alignment: Alignment.topLeft,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: box.maxWidth * scale,
            maxWidth: box.maxWidth * scale,
            minHeight: box.maxHeight * scale,
            maxHeight: box.maxHeight * scale,
            child: lg.VideoPlayer(c),
          ),
        ),
      );
    },
  );
}
