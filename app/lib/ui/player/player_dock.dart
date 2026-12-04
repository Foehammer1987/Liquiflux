import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../platform.dart';
import '../touch.dart' show touchBarHeight;
import 'video_plane.dart';

/// Where the player lives on a desktop: on its own layer over the whole app, so it can shrink
/// into a corner (the mini player) and keep playing while the library is browsed behind it.
///
/// The layer has a navigator of its own. The player pages go there instead of on the app's
/// navigator, so the app under them stays mounted as it was: a full-window player just hides
/// it, the mini player shows it again. On a TV the player still opens on the app's navigator
/// (see [playerRoute]); nothing here runs there.
class PlayerDock extends ChangeNotifier {
  PlayerDock._();
  static final instance = PlayerDock._();

  /// Desktops and Android phones and tablets: a TV has no pointer to browse with while a
  /// corner of the screen plays. (On a phone it's the player's picture-in-picture button: the
  /// system's own PiP, over other apps, is for leaving Liquiflux.)
  static bool get enabled => isDesktop || (isTouch && Platform.isAndroid);

  final navigatorKey = GlobalKey<NavigatorState>(debugLabel: 'player dock');
  late final observer = _DockObserver(this);

  /// The pages over the dock's empty first one: the player, and anything it opened.
  final _routes = <Route<dynamic>>[];

  /// A player is open, full window or mini.
  bool get active => _routes.isNotEmpty;

  /// The player is in its corner.
  bool get mini => _mini && active;
  bool _mini = false;

  /// Which corner the mini player sits in; dragging it moves it to the nearest one.
  Alignment corner = Alignment.bottomRight;

  /// The page on top has finished coming in, so the app under it can stop being drawn.
  bool get settled => _settled;
  bool _settled = false;

  /// Plays in the dock: the player [builder] makes replaces any player already open there,
  /// which saves its place and stops as if it had been closed. Completes when it closes.
  Future<void> open(WidgetBuilder builder) async {
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    _setMini(false);
    await nav.pushAndRemoveUntil<void>(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 250),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (context, _, _) => builder(context),
        transitionsBuilder: (_, a, _, child) => FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
          child: child,
        ),
      ),
      (r) => r.isFirst,
    );
  }

  /// Back while the player fills the window closes it. Android's Back goes to the app's own
  /// navigator, past this one, and from a tab left the app. False in the corner or with nothing
  /// open: Back is the app's then.
  bool back() {
    if (!active || mini) return false;
    unawaited(navigatorKey.currentState?.maybePop());
    return true;
  }

  /// Shrinks the player into its corner.
  void minimize() {
    if (active) _setMini(true);
  }

  /// Puts the mini player in [to], one of the four corners.
  void moveTo(Alignment to) {
    corner = to;
    notifyListeners();
  }

  /// Back to full window.
  void expand() => _setMini(false);

  /// Closes the player (and anything it opened), saving its place as Back would.
  void close() => navigatorKey.currentState?.popUntil((r) => r.isFirst);

  void _setMini(bool on) {
    if (_mini == on) return;
    _mini = on;
    notifyListeners();
  }

  void _changed() {
    if (!active) _mini = false;
    final top = _routes.lastOrNull;
    final animation = top is ModalRoute ? top.animation : null;
    _settled = active && (animation == null || animation.isCompleted);
    if (!_settled && animation != null) {
      void onStatus(AnimationStatus s) {
        if (s.isAnimating) return;
        animation.removeStatusListener(onStatus);
        if (_routes.lastOrNull == top) _changed();
      }

      animation.addStatusListener(onStatus);
    }
    notifyListeners();
  }
}

class _DockObserver extends NavigatorObserver {
  _DockObserver(this.dock);
  final PlayerDock dock;

  // The dock's own empty page is the only one pushed with nothing under it.
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) return;
    dock._routes.add(route);
    dock._changed();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (dock._routes.remove(route)) dock._changed();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (dock._routes.remove(route)) dock._changed();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final i = dock._routes.indexOf(oldRoute!);
    if (i < 0) return;
    dock._routes[i] = newRoute!;
    dock._changed();
  }
}

/// The app with the player's layer over it (see [PlayerDock]).
class PlayerDockHost extends StatefulWidget {
  /// The picture is on a plane behind the app (Android), not drawn by it: the app leaves a hole
  /// where the mini player is. Tests turn it on.
  @visibleForTesting
  static bool planeBehind = Platform.isAndroid;

  const PlayerDockHost({super.key, required this.child});

  /// The app: its navigator and everything on it.
  final Widget child;

  @override
  State<PlayerDockHost> createState() => _PlayerDockHostState();

  /// The mini player's size in a window [area] big: a quarter of the width, within reason, 16:9.
  static Size miniSize(Size area) {
    final w = (area.width * 0.26).clamp(300.0, 480.0).clamp(0.0, area.width - 2 * margin);
    return Size(w, w * 9 / 16);
  }

  /// Space between the mini player and the window's edges; more at the top, clear of the
  /// title bar, the search box and a title page's Back link.
  static const margin = 24.0;
  static const topMargin = 96.0;

  /// The mini player's place in [corner] of a window [area] big, inside [clear]: the system bars
  /// and a phone's bottom bar ([miniClear]).
  static Rect miniRect(Size area, Alignment corner, [EdgeInsets clear = EdgeInsets.zero]) {
    final s = miniSize(clear.deflateSize(area));
    final left = corner.x < 0 ? clear.left + margin : area.width - clear.right - margin - s.width;
    final top = corner.y < 0 ? clear.top + topMargin : area.height - clear.bottom - margin - s.height;
    return Offset(left, top) & s;
  }

  /// What the mini player keeps clear of: the system's bars and cutout (Android's 3-button
  /// navigation sat over it) and, on a phone or tablet, the app's bottom bar, or the keyboard
  /// while it is up (the shell hides the bar behind it).
  static EdgeInsets miniClear(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    if (!isTouch) return pad;
    return pad.copyWith(bottom: keyboard > 0 ? keyboard : pad.bottom + touchBarHeight);
  }

  /// The corner nearest to where a mini player at [rect], thrown at [velocity], comes to rest.
  static Alignment nearestCorner(Size area, Rect rect, Offset velocity) {
    // A flick carries it a little further, so a quick throw towards a corner gets there.
    final c = rect.center + velocity * 0.12;
    return Alignment(c.dx < area.width / 2 ? -1 : 1, c.dy < area.height / 2 ? -1 : 1);
  }
}

/// Everything but [hole], a rounded rectangle: where the app is drawn around the mini player.
@visibleForTesting
class MiniHole extends CustomClipper<Path> {
  const MiniHole(this.hole, this.radius);
  final Rect hole;
  final double radius;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addRRect(RRect.fromRectAndRadius(hole, Radius.circular(radius)));

  @override
  bool shouldReclip(MiniHole old) => old.hole != hole || old.radius != radius;
}

class _PlayerDockHostState extends State<PlayerDockHost> {
  final _dock = PlayerDock.instance;
  final _appScope = FocusScopeNode(debugLabel: 'app under the player');

  /// What had the keyboard in the app as the player opened, for it to have it back.
  FocusNode? _appFocus;
  bool _wasActive = false;
  bool _wasMini = false;

  /// The mini player is being dragged this far from its corner.
  Offset? _drag;

  /// The player's frame is moving between full window and its corner.
  bool _moving = false;

  /// The mini player is gliding into a corner after a drag.
  bool _glide = false;

  /// The player closed from its corner: the frame stays there while it fades out.
  bool _restInCorner = false;

  /// The player's frame, for the video plane (Android: the picture is a view under the app).
  final _frame = GlobalKey(debugLabel: 'player frame');

  /// Where the plane was last put: null is the whole window.
  Rect? _planeAt;

  /// Puts the plane where the mini player is, after the frame has been laid out (each build:
  /// turning the phone rebuilds the host for the new size, so the plane follows); the whole
  /// window while the player is full or moving between the two (the app covers the rest).
  void _placePlane(bool inCorner) {
    if (!Platform.isAndroid) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _frame.currentContext?.findRenderObject() as RenderBox?;
      Rect? at;
      // Read once the frame has settled (not mid-animation): moving between full window and the
      // corner and gliding into a corner after a drag each end with a rebuild that places it.
      if (inCorner && !_moving && !_glide && box != null && box.hasSize) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final r = box.localToGlobal(Offset.zero) & box.size;
        at = Rect.fromLTWH(r.left * dpr, r.top * dpr, r.width * dpr, r.height * dpr);
      }
      if (at == _planeAt) return;
      _planeAt = at;
      unawaited(VideoPlane.rect(at));
    });
  }

  @override
  void initState() {
    super.initState();
    _dock.addListener(_changed);
  }

  @override
  void dispose() {
    _dock.removeListener(_changed);
    _appScope.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    final active = _dock.active, mini = _dock.mini;
    // The player opened over the app: remember where the keyboard was.
    if (active && !_wasActive) {
      final f = FocusManager.instance.primaryFocus;
      _appFocus = f != null && f.ancestors.contains(_appScope) ? f : null;
    }
    // Going to or from the corner moves the frame; the app shows meanwhile.
    if (active && _wasActive && mini != _wasMini) _moving = true;
    // The app has the keyboard back once the player is in its corner or gone.
    final appKeys = (_wasActive && !_wasMini) && (!active || mini);
    final wasMini = _wasMini;
    _wasActive = active;
    _wasMini = mini;
    if (!active) {
      _drag = null;
      _glide = false;
      _moving = false;
    }
    setState(() {
      if (!active && wasMini) _restInCorner = true;
      if (active) _restInCorner = false;
    });
    if (appKeys) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || (_dock.active && !_dock.mini)) return;
        final f = _appFocus;
        if (f != null && f.context?.mounted == true) {
          f.requestFocus();
        } else {
          _appScope.requestFocus();
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final area = box.biggest;
      final active = _dock.active, mini = _dock.mini;
      // The app isn't drawn under a full-window player once it has come in, as it wouldn't
      // be on a navigator either; it keeps its state.
      final hideApp = active && !mini && _dock.settled && !_moving;
      final clear = PlayerDockHost.miniClear(context);
      final corner = PlayerDockHost.miniRect(area, _dock.corner, clear);
      final inCorner = mini || (!active && _restInCorner);
      final framed = active && inCorner;
      // A texture picture (not on the plane) is drawn in the frame itself, over the app, so the
      // hole changes nothing there; it matters only where the plane is behind the app.
      final hole = framed && PlayerDockHost.planeBehind;
      final rect = !inCorner ? Offset.zero & area : (_drag == null ? corner : corner.shift(_drag!));
      if (active) _placePlane(inCorner);
      return Stack(
        children: [
          Positioned.fill(
            child: Offstage(
              offstage: hideApp,
              child: TickerMode(
                enabled: !hideApp,
                child: ExcludeFocus(
                  excluding: active && !mini,
                  // Android's picture is on a plane behind the app: the app leaves a hole where the
                  // mini player is, or its page covers the picture.
                  // No hole: Clip.none, so the app isn't clipped (and anti-aliased) every frame
                  // for nothing. The tree keeps its shape either way, so the app keeps its state.
                  child: ClipPath(
                    clipper: hole ? MiniHole(rect, 14) : null,
                    clipBehavior: hole ? Clip.antiAlias : Clip.none,
                    child: FocusScope(node: _appScope, child: widget.child),
                  ),
                ),
              ),
            ),
          ),
          AnimatedPositioned.fromRect(
            rect: rect,
            // Only between full window and the corner, and into a corner after a drag; a resized
            // window or a player opening puts it straight in place.
            duration: _moving || _glide ? const Duration(milliseconds: 320) : Duration.zero,
            curve: Curves.easeOutCubic,
            onEnd: () {
              if ((_moving || _glide) && mounted) {
                setState(() {
                  _moving = false;
                  _glide = false;
                });
              }
            },
            child: IgnorePointer(
              ignoring: !active,
              child: ExcludeFocus(
                excluding: !active || mini,
                child: GestureDetector(
                  onPanStart: mini ? (_) => setState(() => _drag = Offset.zero) : null,
                  onPanUpdate: mini ? (d) => setState(() => _drag = (_drag ?? Offset.zero) + d.delta) : null,
                  onPanEnd: mini
                      ? (d) {
                          final at = corner.shift(_drag ?? Offset.zero);
                          final to = PlayerDockHost.nearestCorner(area, at, d.velocity.pixelsPerSecond);
                          setState(() {
                            _drag = null;
                            // Dropped where it already sits, nothing animates and onEnd never
                            // comes, so it would never be placed again.
                            _glide = at != PlayerDockHost.miniRect(area, to, clear);
                            _dock.corner = to;
                          });
                        }
                      : null,
                  child: AnimatedContainer(
                    key: _frame,
                    duration: const Duration(milliseconds: 320),
                    curve: Curves.easeOutCubic,
                    clipBehavior: Clip.antiAlias,
                    // The shadow and the hairline edge only while a player is in the corner: closed,
                    // the frame stays there (so the next one doesn't fly in from full window) but
                    // draws nothing, or its outline would stay over the app.
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(inCorner ? 14 : 0),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: framed ? 0.55 : 0), blurRadius: 40, offset: const Offset(0, 16))],
                    ),
                    // A hairline edge, over the picture so it doesn't inset it.
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(inCorner ? 14 : 0),
                      border: Border.all(color: Colors.white.withValues(alpha: framed ? 0.14 : 0)),
                    ),
                    child: HeroControllerScope.none(
                      child: Navigator(
                        key: _dock.navigatorKey,
                        observers: [_dock.observer],
                        onGenerateRoute: (_) => PageRouteBuilder<void>(
                          opaque: false,
                          pageBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
