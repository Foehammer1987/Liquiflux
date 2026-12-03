import 'dart:async';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';

import '../../platform.dart';
import '../../state/app_state.dart';
import '../../state/scope.dart';
import '../nav.dart';
import '../pages/home_page.dart';
import '../play.dart';

/// The filters last used, so Shuffle opens the way you left it.
ShuffleFilter _last = const ShuffleFilter();

/// Shuffle Play: a slot machine of your posters that lands on something to watch.
Future<void> showShuffle(BuildContext context) {
  final app = AppScope.read(context);
  final nav = ShellNav.of(context);
  final host = context;
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close Shuffle',
    barrierColor: Colors.black.withValues(alpha: 0.55),
    transitionDuration: const Duration(milliseconds: 260),
    transitionBuilder: (context, a, _, child) => BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 14 * a.value, sigmaY: 14 * a.value),
      child: FadeTransition(
        opacity: a,
        child: ScaleTransition(
          scale: Tween(begin: 0.96, end: 1.0).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
          child: child,
        ),
      ),
    ),
    pageBuilder: (context, _, _) => Center(
      child: _Shuffle(app: app, nav: nav, host: host),
    ),
  );
}

class _Shuffle extends StatefulWidget {
  const _Shuffle({required this.app, required this.nav, required this.host});
  final AppState app;
  final ShellNav nav;

  /// The page that opened Shuffle; it starts the player once the dialog is gone.
  final BuildContext host;
  @override
  State<_Shuffle> createState() => _ShuffleState();
}

class _ShuffleState extends State<_Shuffle> {
  final _rng = HomePage.random();
  ShuffleFilter _filter = _last;
  List<PlexItem> _pool = const [];
  List<String> _genres = const [];
  PlexItem? _pick;

  /// The poster on the reel while it spins.
  PlexItem? _reel;
  bool _spinning = false;
  bool _loading = true;

  /// The library couldn't be read, so there's nothing to pick from.
  bool _failed = false;
  final _recent = <String>{};
  int _spin = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final lib = await widget.app.library();
      final pool = [for (final l in lib.bySection) ...l];
      final count = <String, int>{};
      for (final i in pool) {
        for (final g in i.genres) {
          count.update(g, (v) => v + 1, ifAbsent: () => 1);
        }
      }
      if (!mounted) return;
      setState(() {
        _pool = pool;
        _genres = (count.keys.toList()..sort((a, b) => count[b]!.compareTo(count[a]!))).take(30).toList()..sort();
        _loading = false;
      });
      await _shuffle();
    } catch (e) {
      debugPrint('shuffle: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = true;
        });
      }
    }
  }

  int get _matches => shuffleCandidates(_pool, _filter).length;

  /// Spins the reel through random matches, slowing down, then lands on the pick.
  Future<void> _shuffle() async {
    final pick = pickShuffle(_pool, _filter, random: _rng, avoid: _recent);
    final id = ++_spin;
    _last = _filter;
    if (pick == null) {
      setState(() {
        _pick = null;
        _reel = null;
      });
      return;
    }
    _recent.add(pick.ratingKey);
    final reel = shuffleCandidates(_pool, _filter);
    setState(() {
      _spinning = true;
      _pick = null;
    });
    for (var k = 0; k < 14 && reel.length > 1; k++) {
      await Future<void>.delayed(Duration(milliseconds: 45 + k * k * 2));
      if (!mounted || id != _spin) return;
      setState(() => _reel = reel[_rng.nextInt(reel.length)]);
    }
    if (!mounted || id != _spin) return;
    setState(() {
      _reel = pick;
      _pick = pick;
      _spinning = false;
    });
  }

  void _set(ShuffleFilter f) {
    setState(() => _filter = f);
    _recent.clear();
    unawaited(_shuffle());
  }

  Future<void> _play() async {
    final p = _pick;
    if (p == null) return;
    Navigator.of(context).pop();
    if (widget.host.mounted) await playTitle(widget.host, p);
  }

  void _details() {
    final p = _pick;
    if (p == null) return;
    Navigator.of(context).pop();
    widget.nav.push(ItemDest(p.ratingKey));
  }

  @override
  Widget build(BuildContext context) {
    final plex = widget.app.plex;
    final shown = _reel;
    final poster = plex?.imageUrl(shown?.thumb, width: 360, height: 540);
    final art = plex?.imageUrl(_pick?.art, width: 1280, height: 720);
    return Theme(
      data: ConsoleTheme.dark(glass: widget.app.settings.glass),
      child: Builder(
        builder: (context) {
          final c = context.c;
          return ArtTint(
            url: plex?.imageUrl(_pick?.thumb, width: 240, height: 360),
            fallback: c.primary,
            builder: (context, tint) {
              final fit = ShuffleFit.of(context);
              return Material(
                type: MaterialType.transparency,
                child: Container(
                  width: fit.size.width,
                  height: fit.size.height,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    color: const Color(0xFF07080B),
                    border: Border.all(color: tint.withValues(alpha: 0.45)),
                    boxShadow: [BoxShadow(color: tint.withValues(alpha: 0.3), blurRadius: 80, spreadRadius: -10)],
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // The pick's backdrop, softly blurred behind everything.
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 700),
                        child: art == null
                            ? const SizedBox.expand()
                            : ImageFiltered(
                                key: ValueKey(art),
                                imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                                child: Opacity(
                                  opacity: 0.45,
                                  child: ArtImage(art, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox()),
                                ),
                              ),
                      ),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(center: const Alignment(-0.6, -0.2), radius: 1.3, colors: [tint.withValues(alpha: 0.25), const Color(0xCC07080B)]),
                        ),
                      ),
                      if (fit.stacked)
                        _stacked(context, tint, poster, fit)
                      else
                        Padding(
                          // Scrolling, the side runs to the card's bottom edge (the poster keeps
                          // its margin, being sized for it).
                          padding: fit.scroll ? EdgeInsets.fromLTRB(fit.pad, fit.pad, fit.pad, 0) : EdgeInsets.all(fit.pad),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _Reel(poster: poster, spinning: _spinning, tint: tint, landed: _pick != null, height: fit.reel),
                              SizedBox(width: fit.pad),
                              Expanded(
                                child: fit.scroll
                                    // Too short for everything (a phone on its side): the
                                    // details and filters scroll beside the poster.
                                    ? _FadeBottom(child: SingleChildScrollView(padding: EdgeInsets.only(bottom: fit.pad + Space.space4), child: _side(context, tint, compact: true)))
                                    : _side(context, tint),
                              ),
                            ],
                          ),
                        ),
                      Positioned(
                        right: Space.space3,
                        top: Space.space3,
                        child: ConsoleButton(label: 'Close', icon: LucideIcons.x, iconOnly: true, kind: ButtonKind.tertiary, onPressed: () => Navigator.of(context).pop()),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// A phone held upright: the poster on top, then the pick, its buttons and the filters,
  /// all the screen's width and scrolling, instead of a strip beside a 300 px poster.
  Widget _stacked(BuildContext context, Color tint, String? poster, ShuffleFit fit) {
    final c = context.c;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(fit.pad, fit.pad, fit.pad, fit.pad),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            // Clear of the Close button at the top right.
            padding: const EdgeInsets.only(right: 44),
            child: _header(context, tint),
          ),
          const SizedBox(height: Space.space4),
          Center(
            child: _Reel(poster: poster, spinning: _spinning, tint: tint, landed: _pick != null, height: fit.reel),
          ),
          const SizedBox(height: Space.space5),
          _pickInfo(context, tint, titleSize: 26),
          const SizedBox(height: Space.space4),
          ConsoleButton(label: 'Play', icon: LucideIcons.play, kind: ButtonKind.primary, size: ButtonSize.lg, expand: true, onPressed: _pick == null || _spinning ? null : _play),
          const SizedBox(height: Space.space2),
          LayoutBuilder(
            builder: (context, box) {
              final again = ConsoleButton(label: 'Shuffle Again', icon: LucideIcons.shuffle, expand: true, onPressed: _loading || _spinning ? null : _shuffle);
              final details = ConsoleButton(label: 'Details', icon: LucideIcons.info, kind: ButtonKind.tertiary, expand: true, onPressed: _pick == null || _spinning ? null : _details);
              // Side by side unless larger text would cut their labels off.
              if (box.maxWidth < MediaQuery.textScalerOf(context).scale(280)) {
                return Column(children: [again, const SizedBox(height: Space.space2), details]);
              }
              return Row(
                children: [
                  Expanded(child: again),
                  const SizedBox(width: Space.space2),
                  Expanded(child: details),
                ],
              );
            },
          ),
          const SizedBox(height: Space.space6),
          Divider(height: 1, color: c.text300.withValues(alpha: 0.2)),
          const SizedBox(height: Space.space4),
          ..._filters(context, tint, narrow: true, inline: true),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, Color tint) {
    final c = context.c;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: Space.space3,
      runSpacing: Space.space1,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(LucideIcons.shuffle, size: 18, color: tint),
            const SizedBox(width: Space.space2),
            Flexible(child: Text('Shuffle Play', maxLines: 1, overflow: TextOverflow.ellipsis, style: ConsoleText.titleLg.copyWith(color: c.text100))),
          ],
        ),
        if (!_loading) Text('$_matches to pick from', style: ConsoleText.small.copyWith(color: c.text300)),
      ],
    );
  }

  Widget _label(BuildContext context, String t) => Padding(
    padding: const EdgeInsets.only(bottom: Space.space1),
    child: Text(
      t.toUpperCase(),
      style: ConsoleText.caption.copyWith(color: context.c.text300, letterSpacing: 1.4, fontWeight: FontWeight.w600),
    ),
  );

  /// Pick from, How long, genre and Only unwatched. [narrow]: the genre list takes the
  /// width and the switch goes on its own line, its words wrapping.
  /// [inline]: the layout scrolls (a phone), so the genre checkboxes sit right here, last;
  /// otherwise a Genres button opens them over the fixed card (a TV's 960 x 540 has no room).
  List<Widget> _filters(BuildContext context, Color tint, {bool narrow = false, bool inline = false}) {
    final c = context.c;
    final unwatched = [
      ConsoleSwitch(
        value: _filter.unwatched,
        onChanged: (v) => _set(_filter.copyWith(unwatched: v)),
        color: tint,
        semanticLabel: 'Only unwatched',
      ),
      const SizedBox(width: Space.space2),
      Flexible(child: Text('Only things I haven’t finished', style: ConsoleText.body.copyWith(color: c.text200))),
    ];
    final genre = ConsoleButton(
      label: _genreSummary,
      icon: LucideIcons.listChecks,
      expand: narrow,
      kind: _filter.genres.isEmpty ? ButtonKind.secondary : ButtonKind.primary,
      onPressed: _loading || _genres.isEmpty ? null : _pickGenres,
    );
    return [
      _label(context, 'Pick from'),
      ConsoleSegmented<String>(
        options: const [('any', 'Anything'), ('movie', 'Movies'), ('show', 'Shows')],
        value: _filter.kind,
        onChanged: (v) => _set(_filter.copyWith(kind: v)),
      ),
      const SizedBox(height: Space.space3),
      _label(context, 'How long have you got'),
      ConsoleSegmented<int>(
        options: const [(0, 'Any length'), (30, 'Under 30m'), (60, 'Under 1h'), (90, 'Under 90m'), (120, 'Under 2h')],
        value: _filter.maxMinutes ?? 0,
        onChanged: (v) => _set(_filter.copyWith(maxMinutes: () => v == 0 ? null : v)),
      ),
      const SizedBox(height: Space.space3),
      if (inline) ...[
        Row(children: unwatched),
        const SizedBox(height: Space.space4),
        Row(
          children: [
            Expanded(child: _label(context, _filter.genres.isEmpty ? 'Genres (tick any)' : 'Genres (${_filter.genres.length} ticked)')),
            if (_filter.genres.isNotEmpty) ConsoleButton(label: 'Clear', kind: ButtonKind.tertiary, size: ButtonSize.sm, onPressed: () => _set(_filter.copyWith(genres: const {}))),
          ],
        ),
        const SizedBox(height: Space.space1),
        if (_loading)
          const SizedBox.shrink()
        else
          _GenreGrid(
            names: _genreNames,
            counts: _genreCounts(),
            ticked: _filter.genres,
            color: tint,
            onChanged: (g, on) => _set(_filter.copyWith(genres: on ? {..._filter.genres, g} : ({..._filter.genres}..remove(g)))),
          ),
      ] else
        Row(
          children: [
            Flexible(child: genre),
            const SizedBox(width: Space.space4),
            ...unwatched,
          ],
        ),
    ];
  }

  /// Ticked ones stay listed even when Movies or Shows leaves them with nothing.
  List<String> get _genreNames => {..._genres, ..._filter.genres}.toList()..sort();

  /// How many titles each genre has among what the other filters allow.
  Map<String, int> _genreCounts() {
    final count = <String, int>{};
    for (final i in _pool) {
      if (!_filter.acceptsAnyGenre(i)) continue;
      for (final g in i.genres) {
        count.update(g, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    return count;
  }

  /// "Genres: Any", "Genres: Comedy", "Genres: Comedy, Horror" or "Genres: Comedy +2".
  String get _genreSummary {
    final g = _filter.genres.toList()..sort();
    return 'Genres: ${switch (g.length) {
      0 => 'Any',
      1 => g.single,
      2 => '${g[0]}, ${g[1]}',
      _ => '${g[0]} +${g.length - 1}',
    }}';
  }

  /// The genre checkboxes, over the card: tick any number, and Shuffle picks from titles in
  /// any of them once it closes.
  Future<void> _pickGenres() async {
    final ticked = {..._filter.genres};
    final names = _genreNames;
    final count = _genreCounts();
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close genres',
      barrierColor: Colors.black.withValues(alpha: 0.45),
      transitionDuration: const Duration(milliseconds: 180),
      transitionBuilder: (context, a, _, child) => FadeTransition(opacity: a, child: child),
      pageBuilder: (context, _, _) => Theme(
        data: ConsoleTheme.dark(glass: widget.app.settings.glass),
        child: Center(child: _GenrePicker(names: names, counts: count, ticked: ticked)),
      ),
    );
    if (!mounted) return;
    if (ticked.length != _filter.genres.length || !ticked.containsAll(_filter.genres)) _set(_filter.copyWith(genres: ticked));
  }

  /// The pick's title, facts and overview (or why there's none).
  Widget _pickInfo(BuildContext context, Color tint, {double titleSize = 34}) {
    final c = context.c;
    final p = _pick;
    final mins = p?.duration == null ? null : (p!.duration! / 60000).round();
    final facts = p == null
        ? const <String>[]
        : [
            if (p.year != null) '${p.year}',
            if (p.type == 'show') p.cardSubtitle,
            if (mins != null) p.type == 'show' ? '${mins}m episodes' : '${mins ~/ 60}h ${mins % 60}m',
            if (scoreOf(p) > 0) '★ ${scoreOf(p).toStringAsFixed(1)}',
            ...p.genres.take(2),
          ];
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      layoutBuilder: (current, previous) => Stack(alignment: Alignment.topLeft, children: [...previous, ?current]),
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.08), end: Offset.zero).animate(a),
          child: child,
        ),
      ),
      child: _loading
          ? const LoadingNote(label: 'Reading your library')
          : p == null
          ? (_spinning
                ? SizedBox(height: titleSize < 34 ? 96 : 120)
                : Text(
                    _failed ? 'Couldn’t read your Plex library. Check the connection and try again.' : 'Nothing matches. Try a longer time or more genres.',
                    key: const ValueKey('none'),
                    style: ConsoleText.body.copyWith(color: c.text200),
                  ))
          : Column(
              key: ValueKey(p.ratingKey),
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  p.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: ConsoleText.display.copyWith(fontSize: titleSize, height: 1.1, fontWeight: FontWeight.w800, color: Colors.white),
                ),
                const SizedBox(height: Space.space2),
                Text(
                  facts.join('  ·  '),
                  style: ConsoleText.small.copyWith(color: tint, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: Space.space2),
                Text(
                  p.summary ?? '',
                  maxLines: titleSize < 34 ? 5 : 3,
                  overflow: TextOverflow.ellipsis,
                  style: ConsoleText.body.copyWith(color: c.text200, height: 1.5),
                ),
              ],
            ),
    );
  }

  /// Beside the poster: header, filters, then the pick and its buttons at the bottom.
  /// [compact]: in a scroll view (a phone on its side), the pick and buttons first.
  Widget _side(BuildContext context, Color tint, {bool compact = false}) {
    final p = _pick;
    final buttons = Wrap(
      spacing: Space.space3,
      runSpacing: Space.space2,
      children: [
        // On a TV Shuffle opens on Play (it opened with nothing in focus, and the first Down
        // went up to Close); it waits there while the reel spins.
        ConsoleButton(label: 'Play', icon: LucideIcons.play, kind: ButtonKind.primary, size: compact ? ButtonSize.md : ButtonSize.lg, autofocus: isTv, onPressed: p == null || _spinning ? null : _play),
        ConsoleButton(label: 'Shuffle Again', icon: LucideIcons.shuffle, size: compact ? ButtonSize.md : ButtonSize.lg, onPressed: _loading || _spinning ? null : _shuffle),
        ConsoleButton(label: 'Details', icon: LucideIcons.info, kind: ButtonKind.tertiary, size: compact ? ButtonSize.md : ButtonSize.lg, onPressed: p == null || _spinning ? null : _details),
      ],
    );
    final header = Padding(padding: const EdgeInsets.only(right: 40), child: _header(context, tint));
    if (compact) {
      // Short screen: the pick and its buttons first, the filters below them.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          header,
          const SizedBox(height: Space.space3),
          _pickInfo(context, tint, titleSize: 26),
          const SizedBox(height: Space.space4),
          buttons,
          const SizedBox(height: Space.space6),
          ..._filters(context, tint, inline: true),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        header,
        const SizedBox(height: Space.space4),
        ..._filters(context, tint),
        const Spacer(),
        _pickInfo(context, tint),
        const SizedBox(height: Space.space5),
        buttons,
      ],
    );
  }
}

/// How big Shuffle is and how it's laid out, from the screen it's on: the 860 x 540 card
/// where it fits; on a phone held upright ([stacked]) the whole screen, poster on top; and
/// where it's too short (a phone on its side) a smaller poster with the side scrolling.
class ShuffleFit {
  const ShuffleFit({required this.size, required this.stacked, required this.reel, required this.pad, required this.scroll});
  final Size size;
  final bool stacked;

  /// The poster's height (its width is two thirds of it).
  final double reel;
  final double pad;

  /// The side beside the poster scrolls.
  final bool scroll;

  /// Below this width the poster goes on top.
  static const stackWidth = 640.0;

  static ShuffleFit of(BuildContext context) => forScreen(MediaQuery.sizeOf(context), MediaQuery.paddingOf(context));

  static ShuffleFit forScreen(Size screen, EdgeInsets safe) {
    const margin = Space.space3;
    final w = max(0.0, screen.width - safe.horizontal - 2 * margin);
    final h = max(0.0, screen.height - safe.vertical - 2 * margin);
    if (w < stackWidth) {
      // About half the screen's height for the poster, so the pick shows below it.
      final reel = min(360.0, min(h * 0.42, (w - 2 * Space.space5) * 1.5)).clamp(120.0, 450.0);
      return ShuffleFit(size: Size(w, h), stacked: true, reel: reel, pad: Space.space5, scroll: true);
    }
    // A TV's 960 x 540 (and anything that holds the card) keeps the card as it was; a
    // screen shorter or narrower than it (a phone on its side, a tablet upright) gets the
    // scrolling side.
    final roomy = screen.height - safe.vertical >= 540;
    final size = Size(min(860.0, max(w, min(860.0, screen.width - safe.horizontal))), roomy ? 540.0 : h);
    final pad = roomy ? Space.space8 : Space.space5;
    return ShuffleFit(size: size, stacked: false, reel: min(450.0, size.height - 2 * pad), pad: pad, scroll: !roomy || size.width < 860);
  }
}

/// Shuffle's genre checkboxes. [ticked] is changed in place as boxes are ticked.
class _GenrePicker extends StatefulWidget {
  const _GenrePicker({required this.names, required this.counts, required this.ticked});
  final List<String> names;
  final Map<String, int> counts;
  final Set<String> ticked;
  @override
  State<_GenrePicker> createState() => _GenrePickerState();
}

class _GenrePickerState extends State<_GenrePicker> {
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final screen = MediaQuery.sizeOf(context);
    final safe = MediaQuery.paddingOf(context);
    final w = min(640.0, screen.width - safe.horizontal - 2 * Space.space3);
    final h = min(500.0, screen.height - safe.vertical - 2 * Space.space3);
    final n = widget.ticked.length;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: w,
        constraints: BoxConstraints(maxHeight: h),
        decoration: BoxDecoration(
          color: const Color(0xFF0C0E12),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.border200),
          boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 40)],
        ),
        padding: const EdgeInsets.all(Space.space5),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Genres', style: ConsoleText.titleLg.copyWith(color: c.text100)),
            const SizedBox(height: Space.space1),
            Text(
              n == 0 ? 'Tick as many as you like. Shuffle picks from titles in any of them.' : '$n ticked. Shuffle picks from titles in any of them.',
              style: ConsoleText.small.copyWith(color: c.text300),
            ),
            const SizedBox(height: Space.space4),
            Flexible(
              child: SingleChildScrollView(
                child: _GenreGrid(
                  names: widget.names,
                  counts: widget.counts,
                  ticked: widget.ticked,
                  autofocus: true,
                  onChanged: (g, on) => setState(() => on ? widget.ticked.add(g) : widget.ticked.remove(g)),
                ),
              ),
            ),
            const SizedBox(height: Space.space4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ConsoleButton(label: 'Clear', kind: ButtonKind.tertiary, onPressed: n == 0 ? null : () => setState(widget.ticked.clear)),
                const SizedBox(width: Space.space2),
                ConsoleButton(label: 'Done', icon: LucideIcons.check, kind: ButtonKind.primary, onPressed: () => Navigator.of(context).pop()),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Genre checkboxes with each one's count: two across on a phone, three where there's room.
class _GenreGrid extends StatelessWidget {
  const _GenreGrid({required this.names, required this.counts, required this.ticked, required this.onChanged, this.color, this.autofocus = false});
  final List<String> names;
  final Map<String, int> counts;
  final Set<String> ticked;
  final void Function(String genre, bool on) onChanged;
  final Color? color;

  /// The first box takes focus (the pop-up on a TV).
  final bool autofocus;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final cols = box.maxWidth < 420 ? 2 : 3;
      final tile = ((box.maxWidth - Space.space2 * (cols - 1)) / cols).floorToDouble();
      return Wrap(
        spacing: Space.space2,
        runSpacing: Space.space2,
        children: [
          for (final (i, g) in names.indexed)
            SizedBox(
              width: tile,
              child: ConsoleCheckTile(
                label: g,
                trailing: '${counts[g] ?? 0}',
                value: ticked.contains(g),
                color: color,
                autofocus: autofocus && i == 0,
                onChanged: (v) => onChanged(g, v),
              ),
            ),
        ],
      );
    },
  );
}

/// A phone on its side: the filters under the pick run past the card's bottom edge, and cut
/// off square they looked broken rather than scrollable. They fade out there instead.
class _FadeBottom extends StatelessWidget {
  const _FadeBottom({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ShaderMask(
    blendMode: BlendMode.dstIn,
    shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.white, Colors.white, Color(0x00FFFFFF)], stops: [0, 0.88, 1]).createShader(r),
    child: child,
  );
}

/// The spinning poster: flicks through titles, then settles on the pick with a bounce.
class _Reel extends StatelessWidget {
  const _Reel({required this.poster, required this.spinning, required this.tint, required this.landed, this.height = 450});
  final String? poster;

  /// Its width is two thirds of this.
  final double height;
  final bool spinning;
  final bool landed;
  final Color tint;

  @override
  Widget build(BuildContext context) => AnimatedScale(
    scale: landed ? 1 : 0.95,
    duration: const Duration(milliseconds: 420),
    curve: Curves.easeOutBack,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      width: height * 2 / 3,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(Radii.radiusLg),
        border: Border.all(color: tint.withValues(alpha: landed ? 0.8 : 0.3), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: tint.withValues(alpha: landed ? 0.5 : 0.15),
            blurRadius: landed ? 48 : 16,
          ),
        ],
        color: const Color(0xFF111318),
      ),
      clipBehavior: Clip.antiAlias,
      child: AnimatedSwitcher(
        duration: Duration(milliseconds: spinning ? 60 : 260),
        transitionBuilder: (child, a) => SlideTransition(
          position: Tween(begin: const Offset(0, -0.12), end: Offset.zero).animate(a),
          child: FadeTransition(opacity: a, child: child),
        ),
        child: poster == null
            ? Center(
                key: const ValueKey('empty'),
                child: Icon(LucideIcons.shuffle, size: 48, color: tint.withValues(alpha: 0.5)),
              )
            : ArtImage(poster!, key: ValueKey(poster), fit: BoxFit.cover, width: height * 2 / 3, height: height, gaplessPlayback: true, errorBuilder: (_, _, _) => const SizedBox()),
      ),
    ),
  );
}
