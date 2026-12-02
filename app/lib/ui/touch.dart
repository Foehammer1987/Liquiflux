import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show ImageFilter;

import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform.dart';
import '../state/app_state.dart';
import 'nav.dart';
import 'shuffle/shuffle_dialog.dart';

/// Phones and tablets ([isTouch]): the phone layout ([ConsoleDensity.compact]) when the
/// screen's short side is under [compactWidth], so a phone keeps it on its side too and a
/// tablet never gets it. Elsewhere [child] as it is.
class TouchDensity extends StatelessWidget {
  const TouchDensity({super.key, required this.child, this.touch});
  final Widget child;

  /// [isTouch] when not given (tests set it).
  final bool? touch;

  @override
  Widget build(BuildContext context) {
    if (!(touch ?? isTouch)) return child;
    // Larger Dynamic Type (iOS) or font size (Android) up to [touchMaxTextScale]: beyond it the
    // poster rows and buttons, laid out for a 10-foot screen first, would cut words off.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: touchMaxTextScale,
      child: ConsoleDensity(compact: MediaQuery.sizeOf(context).shortestSide < compactWidth, child: KeyboardDismiss(child: child)),
    );
  }
}

/// Phones and tablets: the on-screen keyboard closes when a finger lands outside the text
/// field, or drags a page, row or list, as in most iOS and Android apps. Flutter keeps the
/// keyboard up for both on a touch screen; the keyboard's Done (or Search) key was the only way
/// out, and a multi-line box (mpv's Extra Options) had none. What was typed stays.
class KeyboardDismiss extends StatelessWidget {
  const KeyboardDismiss({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Actions(
    // Every text field asks for this when a pointer goes down outside it (the field itself,
    // its selection handles and its copy/paste menu don't count).
    actions: {EditableTextTapOutsideIntent: _TapOutside()},
    child: NotificationListener<ScrollStartNotification>(onNotification: _dragged, child: child),
  );

  static bool _dragged(ScrollStartNotification n) {
    // A finger's drag, not a scroll the app made (bringing a field into view, a row following
    // focus), and not a drag inside a multi-line box, which scrolls its own text.
    if (n.dragDetails == null) return false;
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null || !_isTextField(focused)) return false;
    if (n.context?.findAncestorWidgetOfExactType<EditableText>() != null) return false;
    focused.unfocus();
    return false;
  }

  static bool _isTextField(FocusNode node) => node.context?.findAncestorWidgetOfExactType<EditableText>() != null;
}

class _TapOutside extends ContextAction<EditableTextTapOutsideIntent> {
  @override
  void invoke(EditableTextTapOutsideIntent intent, [BuildContext? context]) => intent.focusNode.unfocus();
}

/// How far a phone or tablet's larger text setting enlarges the app's text.
const touchMaxTextScale = 1.3;

/// The screen's safe insets at the left and right only: a phone on its side has the camera
/// housing (notch or Dynamic Island) and rounded corners there. Pages, the top bar and the
/// bottom bar keep clear of them; backdrops and video still reach the edges.
EdgeInsets touchSides(BuildContext context) {
  final p = MediaQuery.paddingOf(context);
  return EdgeInsets.only(left: p.left, right: p.right);
}

/// Height of the bottom bar, above the system's gesture area.
const touchBarHeight = 58.0;

/// The bottom bar of the phone and tablet layout, in place of the TV/desktop side rail
/// (which opens on hover or the D-pad, neither of which a touch screen has): Home, Search,
/// your libraries, Collections, and More for the rest of the rail.
class TouchBar extends StatelessWidget {
  const TouchBar({super.key, required this.app, required this.current, required this.go, required this.search, required this.profiles});
  final AppState app;

  /// The page shown, by its [Dest.railId].
  final String current;
  final void Function(Dest) go;

  /// Puts the cursor in the search field (the keyboard comes up).
  final VoidCallback search;

  /// Opens "Who's watching?".
  final VoidCallback profiles;

  String get _tab {
    if (current == 'home') return 'home';
    if (current == 'search') return 'search';
    if (current.startsWith('library:')) return 'library';
    if (current == 'collections') return 'collections';
    return current.isEmpty ? '' : 'more';
  }

  void _library(BuildContext context) {
    final sections = app.sidebarSections;
    if (sections.length == 1) return go(LibraryDest(sections.first.key));
    _sheet(context, 'Your Library', [
      for (final s in sections)
        _SheetItem(s.type == 'show' ? LucideIcons.tv : LucideIcons.clapperboard, s.title, () => go(LibraryDest(s.key)), on: current == 'library:${s.key}'),
    ]);
  }

  void _more(BuildContext context) {
    final who = app.profile;
    _sheet(context, 'More', [
      if (app.trendingShown && app.sidebarShows('trending')) _SheetItem(LucideIcons.flame, 'Trending', () => go(const TrendingDest()), on: current == 'trending'),
      // Not in the Samsung store build (AppState.tvNetworks); kept here for the same rule.
      if (app.tvNetworks && app.sidebarShows('tv-networks')) _SheetItem(LucideIcons.satelliteDish, 'TV Networks', () => go(const TvCollectionsDest()), on: current == 'tv-networks'),
      if (app.sidebarShows('moods')) _SheetItem(LucideIcons.sparkles, 'Moods', () => go(const MoodsDest()), on: current == 'moods'),
      if (app.sidebarShows('shuffle')) _SheetItem(LucideIcons.shuffle, 'Shuffle Play', () => showShuffle(context)),
      if (app.sidebarShows('channels')) _SheetItem(LucideIcons.radioTower, 'Channels', () => go(const ChannelsDest()), on: current == 'channels'),
      if (app.settings.seerrReady) _SheetItem(LucideIcons.download, 'Requests', () => go(const RequestsDest()), on: current == 'requests', badge: app.activeRequestCount),
      if ((app.homeList?.length ?? 0) > 1) _SheetItem(LucideIcons.usersRound, who == null ? 'Switch Profile' : 'Switch Profile (${who.name})', profiles),
      _SheetItem(LucideIcons.settings, 'Settings', () => go(const SettingsDest()), on: current == 'settings', alert: app.plexConn == Conn.failed),
    ]);
  }

  void _sheet(BuildContext context, String title, List<_SheetItem> items) {
    HapticFeedback.selectionClick();
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: context.c.surface100,
      builder: (sheet) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: Space.space3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.space5, 0, Space.space5, Space.space2),
                child: Text(title, style: ConsoleText.titleLg.copyWith(color: sheet.c.text100)),
              ),
              for (final i in items)
                InkWell(
                  onTap: () {
                    Navigator.pop(sheet);
                    i.onTap();
                  },
                  child: SizedBox(
                    height: 52,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.space5),
                      child: Row(
                        children: [
                          Icon(i.icon, size: 22, color: i.on ? sheet.c.primary : sheet.c.text200),
                          const SizedBox(width: Space.space4),
                          Expanded(child: Text(i.label, style: ConsoleText.body.copyWith(fontSize: 16, color: i.on ? sheet.c.primary : sheet.c.text100))),
                          if (i.badge > 0 || i.alert) _Badge(text: i.alert ? '!' : '${i.badge}', alert: i.alert),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final fx = context.fx;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bottom = MediaQuery.paddingOf(context).bottom;
    final tab = _tab;
    final moreAlert = app.plexConn == Conn.failed;
    final moreBadge = app.settings.seerrReady ? app.activeRequestCount : 0;
    Widget item(String id, IconData icon, String label, VoidCallback onTap, {int badge = 0, bool alert = false}) {
      final on = tab == id;
      final ink = on ? c.primary : (dark ? Colors.white : c.text100).withValues(alpha: 0.7);
      return Expanded(
        child: Semantics(
          button: true,
          selected: on,
          label: label,
          excludeSemantics: true,
          child: InkResponse(
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            radius: 36,
            child: SizedBox(
              height: touchBarHeight,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(icon, size: 24, color: ink),
                      if (badge > 0 || alert) Positioned(right: -10, top: -6, child: _Badge(text: alert ? '!' : '$badge', alert: alert)),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(label, maxLines: 1, style: ConsoleText.caption.copyWith(fontSize: 11, fontWeight: on ? FontWeight.w600 : FontWeight.w500, color: ink)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final bar = Container(
      padding: touchSides(context).copyWith(bottom: bottom),
      decoration: BoxDecoration(
        color: fx.glass ? (dark ? Colors.black.withValues(alpha: 0.55) : Colors.white.withValues(alpha: 0.7)) : c.surface050.withValues(alpha: 0.97),
        border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
      ),
      child: Row(
        children: [
          item('home', LucideIcons.house, 'Home', () => go(const HomeDest())),
          item('search', LucideIcons.search, 'Search', search),
          if (app.sidebarSections.isNotEmpty) item('library', LucideIcons.clapperboard, 'Library', () => _library(context)),
          if (app.sidebarShows('collections')) item('collections', LucideIcons.layers, 'Collections', () => go(const CollectionsDest())),
          item('more', LucideIcons.menu, 'More', () => _more(context), badge: moreBadge, alert: moreAlert),
        ],
      ),
    );
    if (!fx.glass) return Material(type: MaterialType.transparency, child: bar);
    return Material(
      type: MaterialType.transparency,
      child: ClipRect(
        child: BackdropFilter(filter: ImageFilter.blur(sigmaX: fx.blur, sigmaY: fx.blur), child: bar),
      ),
    );
  }
}

class _SheetItem {
  const _SheetItem(this.icon, this.label, this.onTap, {this.on = false, this.badge = 0, this.alert = false});
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool on;
  final int badge;
  final bool alert;
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.alert});
  final String text;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      constraints: const BoxConstraints(minWidth: 16),
      height: 16,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      decoration: BoxDecoration(color: alert ? c.dangerFill : c.primaryFill, borderRadius: BorderRadius.circular(Radii.radiusFull)),
      child: Center(
        child: Text(text, style: ConsoleText.caption.copyWith(fontSize: 10, fontWeight: FontWeight.w600, color: c.onPrimary, height: 1)),
      ),
    );
  }
}

/// The left-edge swipe back is on: an iPhone or iPad (not the Android touch build).
final bool iosBackSwipe = isTouch && Platform.isIOS;

/// iPhone and iPad: a swipe in from the left edge goes back a page, as everywhere on iOS. The
/// page follows the finger and fades; let go past a third of the width (or with a flick) and
/// [onBack] runs, otherwise it springs back. Android has the system's own back gesture, so
/// this is only switched on for iOS ([enabled]).
class BackSwipe extends StatefulWidget {
  const BackSwipe({super.key, required this.enabled, required this.canGoBack, required this.onBack, required this.child});
  final bool enabled;

  /// Whether there's a page to go back to (none on a top-level page such as Home).
  final bool Function() canGoBack;
  final VoidCallback onBack;
  final Widget child;

  /// How far in from the left edge (past the safe area) a swipe has to start.
  static const edge = 24.0;

  @override
  State<BackSwipe> createState() => _BackSwipeState();
}

class _BackSwipeState extends State<BackSwipe> with SingleTickerProviderStateMixin {
  late final _offset = AnimationController(vsync: this, duration: const Duration(milliseconds: 180));
  bool _dragging = false;

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  void _start(DragStartDetails _) {
    if (!widget.canGoBack()) return;
    _offset.stop();
    _dragging = true;
  }

  void _update(DragUpdateDetails d, double width) {
    if (!_dragging || width <= 0) return;
    _offset.value = (_offset.value + d.delta.dx / width).clamp(0.0, 1.0);
  }

  void _end(DragEndDetails d) {
    if (!_dragging) return;
    _dragging = false;
    final go = _offset.value > 1 / 3 || d.velocity.pixelsPerSecond.dx > 700;
    if (go) {
      HapticFeedback.selectionClick();
      widget.onBack();
      _offset.value = 0;
    } else {
      unawaited(_offset.animateBack(0, curve: Curves.easeOut));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final inset = MediaQuery.paddingOf(context).left;
    return LayoutBuilder(
      builder: (context, box) => Stack(
        children: [
          AnimatedBuilder(
            animation: _offset,
            builder: (context, child) => _offset.value == 0
                ? child!
                : Opacity(
                    opacity: 1 - _offset.value * 0.6,
                    child: Transform.translate(offset: Offset(_offset.value * box.maxWidth, 0), child: child),
                  ),
            child: widget.child,
          ),
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: inset + BackSwipe.edge,
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragStart: _start,
              onHorizontalDragUpdate: (d) => _update(d, box.maxWidth),
              onHorizontalDragEnd: _end,
              onHorizontalDragCancel: () => _end(DragEndDetails()),
            ),
          ),
        ],
      ),
    );
  }
}
