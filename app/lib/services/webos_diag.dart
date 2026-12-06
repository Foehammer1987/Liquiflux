import 'dart:async';
import 'dart:ui' show FramePhase, FrameTiming;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A test build's on-screen notes for LG TVs, where a sideloaded app's log can't be read
/// off the TV. Built in with `--dart-define=LIQUIFLUX_DIAG=true` (tools/build-webos.sh with
/// WEBOS_DIAG=1); every other build leaves it out.
class WebOsDiag {
  WebOsDiag._();

  /// Whether this build shows the diagnostic panel.
  static const bool enabled = bool.fromEnvironment('LIQUIFLUX_DIAG');

  /// What tells one test build from the next (the CI run's number), shown in the panel.
  static const String buildTag = String.fromEnvironment('LIQUIFLUX_BUILD_TAG', defaultValue: 'local');

  /// The player's last lines, newest last.
  static final ValueNotifier<List<String>> lines = ValueNotifier(const []);

  /// The canvas the TV layout was given (see TvCanvas), as text.
  static final ValueNotifier<String> canvas = ValueNotifier('');

  static const _keep = 44;

  static bool _watching = false;

  /// How the last second or so of drawing went: how many frames, how long the app and the
  /// graphics side took over each, and the shortest gap between two frames (the screen's
  /// real pace: 16.7 ms is 60 a second).
  static final ValueNotifier<String> frames = ValueNotifier('');

  static double _ms(Duration d) => d.inMicroseconds / 1000;

  static void _timings(List<FrameTiming> t) {
    if (t.isEmpty) return;
    var build = 0.0, raster = 0.0, worst = 0.0;
    double? gap;
    for (var i = 0; i < t.length; i++) {
      build += _ms(t[i].buildDuration);
      raster += _ms(t[i].rasterDuration);
      final total = _ms(t[i].totalSpan);
      if (total > worst) worst = total;
      if (i > 0) {
        final g = (t[i].timestampInMicroseconds(FramePhase.vsyncStart) - t[i - 1].timestampInMicroseconds(FramePhase.vsyncStart)) / 1000;
        if (g > 0 && (gap == null || g < gap)) gap = g;
      }
    }
    final span = (t.last.timestampInMicroseconds(FramePhase.rasterFinish) - t.first.timestampInMicroseconds(FramePhase.vsyncStart)) / 1e6;
    final text =
        '${t.length} frames in ${span.toStringAsFixed(1)}s, app ${(build / t.length).toStringAsFixed(1)} ms, graphics ${(raster / t.length).toStringAsFixed(1)} ms, '
        'worst ${worst.toStringAsFixed(0)} ms, shortest gap ${gap?.toStringAsFixed(1) ?? '?'} ms';
    // Only a busy stretch is worth showing: the panel's own repaint is a frame too.
    if (t.length >= 8) frames.value = text;
  }

  /// Notes every change of the app's lifecycle state from here on.
  static void watchLifecycle() {
    if (!enabled || _watching) return;
    _watching = true;
    WidgetsBinding.instance.addObserver(_Lifecycle());
    SchedulerBinding.instance.addTimingsCallback(_timings);
    HardwareKeyboard.instance.addHandler(_key);
    // The embedder's listener names; keyboardStatus is the one LG's keyboard plugin uses (a control).
    for (final m in const ['platformKeyActivate', 'platformKeyDeactivate', 'keyboardStatus']) {
      unawaited(_system(m));
    }
  }

  /// Notes every key as Flutter got it, to see what an LG remote's Back sends. Takes none.
  static bool _key(KeyEvent e) {
    if (e is KeyRepeatEvent) return false;
    final kind = e is KeyDownEvent ? 'down' : 'up';
    final ch = e.character == null ? '' : ' char ${e.character!.runes.map((r) => r.toRadixString(16)).join(',')}';
    log('key $kind logical 0x${e.logicalKey.keyId.toRadixString(16)} "${e.logicalKey.keyLabel}" physical 0x${e.physicalKey.usbHidUsage.toRadixString(16)}$ch');
    return false;
  }

  /// Notes the events of LG's webos/system channel named [method] (as LG's own plugins listen).
  static Future<void> _system(String method) async {
    const id = 'liquiflux_diag';
    try {
      await const MethodChannel('webos/system').invokeMethod<void>('connect', {'method': method, 'instanceId': id});
      EventChannel('webos/system/events/$method$id').receiveBroadcastStream().listen((e) => log('webos/system $method: $e'), onError: (Object e) => log('webos/system $method error: $e'));
      log('listening to webos/system $method');
    } catch (e) {
      log('webos/system $method: could not listen ($e)');
    }
  }
  static final _started = DateTime.now();

  /// Adds a line, stamped with the seconds since the app started.
  static void log(String line) {
    if (!enabled) return;
    final t = (DateTime.now().difference(_started).inMilliseconds / 1000).toStringAsFixed(1);
    final next = [...lines.value, '$t  $line'];
    lines.value = next.length > _keep ? next.sublist(next.length - _keep) : next;
  }

  /// Notes the TV canvas's numbers once they are laid out (not during the build).
  static void noteCanvas(String text) {
    if (!enabled || canvas.value == text) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => canvas.value = text);
  }

  /// A stream address with its secrets left out: the host, the path and the names of what
  /// follows, with only the harmless values kept.
  static String address(String url) {
    final u = Uri.tryParse(url);
    if (u == null) return '(not an address, ${url.length} characters)';
    const shown = {'protocol', 'directPlay', 'directStream', 'container', 'videoCodec', 'audioCodec', 'maxVideoBitrate', 'videoResolution', 'offset', 'copyts'};
    final q = [
      for (final e in u.queryParameters.entries) shown.contains(e.key) ? '${e.key}=${e.value}' : e.key,
    ];
    final host = u.host.length > 28 ? '${u.host.substring(0, 8)}…${u.host.substring(u.host.length - 16)}' : u.host;
    return '${u.scheme}://$host:${u.port}${u.path}${q.isEmpty ? '' : ' ?${q.join(',')}'}';
  }
}

/// The diagnostic panel, over everything, in the screen's own pixels (outside the TV
/// canvas): the build, what the TV reports for its screen, and the player's last lines.
class WebOsDiagPanel extends StatelessWidget {
  const WebOsDiagPanel({super.key, required this.child});
  final Widget child;

  static String _n(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);
  static String _s(Size s) => '${_n(s.width)}x${_n(s.height)}';

  @override
  Widget build(BuildContext context) {
    if (!WebOsDiag.enabled) return child;
    WebOsDiag.watchLifecycle();
    final mq = MediaQuery.of(context);
    final view = View.of(context);
    String display;
    try {
      final d = view.display;
      display = '${_s(d.size)} dpr ${_n(d.devicePixelRatio)} ${_n(d.refreshRate)} Hz';
    } catch (e) {
      display = 'unknown ($e)';
    }
    return Stack(
      fit: StackFit.expand,
      textDirection: TextDirection.ltr,
      children: [
        child,
        Positioned(
          right: 0,
          bottom: 0,
          child: IgnorePointer(
            child: LayoutBuilder(
              builder: (context, box) => ConstrainedBox(
                constraints: BoxConstraints(maxWidth: mq.size.width * 0.6),
                child: ColoredBox(
                  color: const Color(0xD0000000),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: AnimatedBuilder(
                      animation: Listenable.merge([WebOsDiag.lines, WebOsDiag.canvas, WebOsDiag.frames]),
                      builder: (context, _) => Text(
                        [
                          'DIAG BUILD ${WebOsDiag.buildTag}',
                          'MediaQuery ${_s(mq.size)} dpr ${_n(mq.devicePixelRatio)} text ${_n(mq.textScaler.scale(10) / 10)}',
                          'View physical ${_s(view.physicalSize)} dpr ${_n(view.devicePixelRatio)}',
                          'Display $display',
                          'Padding ${mq.padding} insets ${mq.viewInsets}',
                          if (WebOsDiag.canvas.value.isNotEmpty) 'Canvas ${WebOsDiag.canvas.value}',
                          if (WebOsDiag.frames.value.isNotEmpty) 'Drawing ${WebOsDiag.frames.value}',
                          '-- log --',
                          if (WebOsDiag.lines.value.isEmpty) '(nothing played yet)',
                          ...WebOsDiag.lines.value,
                        ].join('\n'),
                        textDirection: TextDirection.ltr,
                        style: TextStyle(
                          color: const Color(0xFF7CFF7C),
                          fontSize: mq.size.height / 96,
                          height: 1.25,
                          fontFamily: 'monospace',
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // A marker in each corner of what Flutter believes is the screen: all four should
        // sit in the TV's real corners.
        for (final a in const [Alignment.topLeft, Alignment.topRight, Alignment.bottomLeft])
          Align(alignment: a, child: const IgnorePointer(child: SizedBox(width: 24, height: 24, child: ColoredBox(color: Color(0xFFFF00FF))))),
      ],
    );
  }
}

class _Lifecycle with WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => WebOsDiag.log('lifecycle -> ${state.name}');

  @override
  Future<bool> didPopRoute() async {
    WebOsDiag.log('didPopRoute (system Back)');
    return false;
  }
}
