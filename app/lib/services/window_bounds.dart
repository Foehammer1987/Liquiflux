import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:screen_retriever/screen_retriever.dart';
import 'package:window_manager/window_manager.dart';

import 'safe_file.dart';

/// The desktop window opens where it was left: size, place and maximized are kept in
/// window.json and put back at launch (issue #196). A saved place that's on no screen any more
/// (a monitor unplugged since) is dropped, and the window opens at its default size, centred.
///
/// shortcut: Windows bounds are in the window's scale, so with monitors at different scaling the
/// window can come back a little off on the other monitor; save physical pixels if that's reported.
class WindowBounds with WindowListener, WidgetsBindingObserver {
  WindowBounds._(this._file, this._saved);

  final File _file;

  /// The last normal (not maximized, not full-screen) bounds, and whether it was maximized.
  ({Rect rect, bool maximized})? _saved;
  Timer? _debounce;
  final _queue = SaveQueue();

  /// Puts the saved bounds back, before the window is shown; then keeps them up to date.
  /// Returns whether to maximize, which only sticks once the window is shown (on Windows a
  /// hidden window's maximize was lost and the first frame stayed blank).
  static Future<bool> restore() async {
    final file = File('${(await appDataDirectory()).path}${Platform.pathSeparator}window.json');
    ({Rect rect, bool maximized})? saved;
    try {
      if (await file.exists()) saved = decode(await file.readAsString());
    } catch (e) {
      debugPrint('window bounds: $e');
    }
    try {
      if (saved != null) {
        final screens = [
          for (final d in await screenRetriever.getAllDisplays()) (d.visiblePosition ?? Offset.zero) & (d.visibleSize ?? d.size),
        ];
        if (onScreen(saved.rect, screens)) {
          await windowManager.setBounds(saved.rect);
        } else {
          debugPrint('window bounds: saved place is off every screen, using the default');
          saved = null;
        }
      }
      // The default place counts as the normal bounds until the window is moved.
      saved ??= (rect: await windowManager.getBounds(), maximized: false);
    } catch (e) {
      debugPrint('window bounds: $e');
    }
    final w = WindowBounds._(file, saved);
    windowManager.addListener(w);
    WidgetsBinding.instance.addObserver(w);
    return saved?.maximized ?? false;
  }

  /// Whether enough of [r]'s top (where the title bar is) is on one of [screens] to grab it.
  @visibleForTesting
  static bool onScreen(Rect r, List<Rect> screens) {
    final top = Rect.fromLTWH(r.left, r.top, r.width, 40);
    return screens.any((s) {
      final i = s.intersect(top);
      return i.width >= 100 && i.height >= 20;
    });
  }

  @visibleForTesting
  static ({Rect rect, bool maximized})? decode(String text) {
    final j = jsonDecode(text);
    if (j is! Map<String, Object?>) return null;
    final [x, y, w, h] = [for (final k in ['x', 'y', 'w', 'h']) j[k]];
    if (x is! num || y is! num || w is! num || h is! num || w < 100 || h < 100) return null;
    return (rect: Rect.fromLTWH(x.toDouble(), y.toDouble(), w.toDouble(), h.toDouble()), maximized: j['maximized'] == true);
  }

  @visibleForTesting
  static String encode(Rect r, bool maximized) =>
      jsonEncode({'x': r.left.round(), 'y': r.top.round(), 'w': r.width.round(), 'h': r.height.round(), 'maximized': maximized});

  // Moves and resizes come in a stream while dragging: save once it settles.
  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () => unawaited(_queue.run(_save)));
  }

  Future<void> _save() async {
    try {
      // Full screen (the player) and minimized aren't places to come back to.
      if (await windowManager.isFullScreen() || await windowManager.isMinimized()) return;
      final maximized = await windowManager.isMaximized();
      // Maximized keeps the normal bounds underneath, for un-maximizing next time.
      final rect = maximized ? _saved?.rect : await windowManager.getBounds();
      if (rect == null) return;
      final next = (rect: rect, maximized: maximized);
      if (next == _saved) return;
      _saved = next;
      await writeAtomically(_file, encode(rect, maximized));
    } catch (e) {
      debugPrint('window bounds: $e');
    }
  }

  // window_manager reports moves and resizes only from a mouse drag on Windows: snaps
  // (Win+Arrow) show up as a new view size, and a keyboard move without one is caught when the
  // window next loses focus.
  @override
  void didChangeMetrics() => _changed();

  @override
  void onWindowBlur() => _changed();

  @override
  void onWindowResize() => _changed();

  @override
  void onWindowMove() => _changed();

  @override
  void onWindowMaximize() => _changed();

  @override
  void onWindowUnmaximize() => _changed();
}
