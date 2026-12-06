import 'dart:async';
import 'dart:math';

import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';

import '../../platform.dart';
import '../../services/probe.dart';
import '../../services/trailers.dart';
import '../../state/app_state.dart';
import '../../state/scope.dart';
import '../common.dart';
import '../home/rows.dart';
import '../home/spotlight.dart';
import '../home/taste_rows.dart';
import '../nav.dart';
import '../seerr_card.dart';
import '../play.dart';
import '../player/player_dock.dart';

/// Netflix-style Home: a full-bleed spotlight of well-rated titles with trailer clips,
/// then rows. Pointing at any title in a row previews it in the spotlight.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  /// Where Home's picks (spotlights, Top 10, moods), the Moods page and Shuffle get their dice. Screenshot tests swap in
  /// a seeded one so the same titles come up every run.
  static Random Function() random = Random.new;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with RouteAware {
  /// Continue Watching and the banner as Home last had them, per Plex sign-in: a tab switch rebuilds Home, and
  /// Continue Watching can take a second or two to answer (#199).
  static final _last = Expando<({List<PlexItem> onDeck, List<PlexItem> spot, String? spotFrom})>();

  final _preview = ValueNotifier<PlexItem?>(null);
  final _scroll = ScrollController();
  Trailers? _trailers;
  List<PlexItem> _spot = const [];
  /// The Home Banner setting and Continue Watching the banner was picked from, to re-pick when either changes.
  String? _spotFrom;
  List<PlexItem> _top = const [];
  List<PlexItem> _mostWatched = const [];
  DateTime? _mostWatchedAt;
  List<PlexItem>? _onDeck;
  List<PlexItem>? _recent;
  List<PlexItem> _pool = const [];
  List<PlexItem> _all = const [];
  List<MoodRow> _moods = const [];
  List<SeerrResult> _trending = const [];
  List<SeerrResult> _missing = const [];
  LibraryIndex? _library;
  bool _rerolling = false;

  /// Why there's no spotlight, once the library has been read and has nothing to feature
  /// (or couldn't be read). Null while it's still loading.
  String? _spotNote;
  bool _covered = false;
  bool _started = false;
  bool _seerrStarted = false;
  bool _heroOnScreen = true;
  Timer? _refresh;
  ModalRoute<void>? _route;

  /// The player (or anything else) open over the whole shell, however it was started.
  bool _rootCovered = false;
  late final _rootCover = RouteCover((on) {
    if (!mounted) return;
    setState(() => _rootCovered = on);
    if (!on) _loadRows();
  });
  ModalRoute<dynamic>? _rootRoute;
  final _rng = HomePage.random();

  /// On a desktop the player has its own layer (see [PlayerDock]), so it doesn't cover Home
  /// as a page would: no trailers while it's open, even when it's in its corner.
  bool get _dockBusy => PlayerDock.enabled && PlayerDock.instance.active;
  bool _wasDockFull = false;

  void _dockChanged() {
    if (!mounted) return;
    final dock = PlayerDock.instance;
    final full = dock.active && !dock.mini;
    setState(() {});
    // Back from a full-window player (closed or in its corner): progress has moved on.
    if (_wasDockFull && !full) _loadRows();
    _wasDockFull = full;
  }

  @override
  void initState() {
    super.initState();
    if (PlayerDock.enabled) PlayerDock.instance.addListener(_dockChanged);
    _scroll.addListener(_onScroll);
    // Not while covered: coming back reloads anyway.
    _refresh = Timer.periodic(const Duration(minutes: 2), (_) {
      if (!_covered && !_rootCovered && !(_dockBusy && !PlayerDock.instance.mini)) _loadRows();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final r = ModalRoute.of(context);
    if (r != _route && r is ModalRoute<void>) {
      if (_route != null) pageRoutes.unsubscribe(this);
      _route = r;
      pageRoutes.subscribe(this, r);
    }
    // The route holding the shell's own navigator, on the app's top-level one.
    final root = ModalRoute.of(Navigator.of(context).context);
    if (root != null && root != _rootRoute) {
      if (_rootRoute != null) rootRoutes.unsubscribe(_rootCover);
      _rootRoute = root;
      rootRoutes.subscribe(_rootCover, root);
    }
  }

  @override
  void dispose() {
    pageRoutes.unsubscribe(this);
    rootRoutes.unsubscribe(_rootCover);
    if (PlayerDock.enabled) PlayerDock.instance.removeListener(_dockChanged);
    _refresh?.cancel();
    _scroll.dispose();
    _preview.dispose();
    super.dispose();
  }

  @override
  void didPushNext() => setState(() => _covered = true);

  @override
  void didPopNext() {
    setState(() => _covered = false);
    _loadRows();
  }

  void _onScroll() {
    final on = _scroll.offset < 260;
    if (on != _heroOnScreen) setState(() => _heroOnScreen = on);
  }

  Future<void> _load() async {
    final app = AppScope.read(context);
    final plex = app.plex;
    if (plex == null) return;
    unawaited(_loadRows());
    // The best-rated titles in every library feed the spotlight and Top 10; mood rows draw on all of it.
    try {
      // Whole libraries, best-rated first, with TMDB ids so "Not in Your Library" can check against them.
      final lib = await app.library();
      final pool = [for (final l in lib.bySection) ...l.take(80)];
      final library = lib.index;
      if (!mounted) return;
      setState(() {
        _pool = pool;
        _all = [for (final l in lib.bySection) ...l];
        _library = library;
      });
      if (_seerrStarted) unawaited(_loadSeerrRows());
      // Back on Home with the banner it had: keep it (re-rolling would flash in 'mix'), only Top in Your Library is new.
      if (_spot.isNotEmpty && _spotFrom == _bannerFrom) {
        setState(() => _top = pickTop(_pool, avoid: {for (final s in _spot) s.ratingKey}, random: _rng));
      } else {
        await _reroll();
      }
      _pickMoods();
    } catch (e) {
      debugPrint('home: $e');
      if (mounted && _spot.isEmpty) setState(() => _spotNote = 'Couldn’t read your libraries. Check the server in Settings.');
    }
  }

  /// A fresh spotlight, steering clear of the titles showing now. [top] re-picks Top in Your
  /// Library with it; not when only Continue Watching moved (after every play).
  Future<void> _reroll({bool top = true}) async {
    final plex = AppScope.read(context).plex;
    final mode = AppScope.read(context).settings.homeBanner;
    // Not before Continue Watching answers, or a library pick flashes up first (#199); its answer re-rolls.
    if (plex == null || _rerolling || (mode != 'library' && _onDeck == null)) return;
    final from = _bannerFrom;
    final picks = pickBanner(mode, _onDeck ?? const [], [..._pool, ...?_recent], count: 7, random: _rng, avoid: {for (final s in _spot) s.ratingKey});
    if (picks.isEmpty) {
      // The library has been read and there's nothing in it to feature (yet).
      if (_spot.isEmpty && _spotNote == null) setState(() => _spotNote = 'Nothing to show yet. Movies and shows you add to Plex appear here.');
      return;
    }
    setState(() => _rerolling = true);
    // Full metadata adds the clear logo and every rating.
    final full = await Future.wait(picks.map((p) => plex.metadata(p.ratingKey).catchError((Object _) => null)));
    if (!mounted) return;
    setState(() {
      _spot = [for (var i = 0; i < picks.length; i++) full[i] ?? picks[i]];
      _spotNote = null;
      // Top in Your Library re-rolls with it and never repeats a spotlight title.
      if (top || _top.isEmpty) _top = pickTop(_pool, avoid: {for (final s in _spot) s.ratingKey}, random: _rng);
      _rerolling = false;
      _spotFrom = from;
    });
    _remember(plex);
    // Continue Watching (or the setting) changed while this one loaded.
    if (_bannerFrom != from) unawaited(_reroll(top: false));
  }

  void _remember(PlexClient plex) {
    if (_onDeck != null) _last[plex] = (onDeck: _onDeck!, spot: _spot, spotFrom: _spotFrom);
  }

  String get _bannerFrom {
    final mode = AppScope.read(context).settings.homeBanner;
    return mode == 'library' ? mode : '$mode ${_onDeck?.map((i) => i.ratingKey).join(',') ?? ''}';
  }

  /// Four mood rows, different from the last visit's where the library allows, and clear of
  /// the spotlight and Top 10 titles.
  void _pickMoods() {
    if (!mounted || _all.isEmpty) return;
    final picked = homeMoods(_all, random: _rng, recent: _lastMoods, avoid: {for (final t in [..._spot, ..._top, ..._mostWatched]) t.ratingKey});
    _lastMoods = {for (final m in picked) m.name};
    setState(() => _moods = picked);
  }

  /// Trending and Top 10 Not in Your Library, both checked against what Plex has.
  Future<void> _loadSeerrRows() async {
    final seerr = AppScope.read(context).seerr;
    final library = _library;
    if (seerr == null || library == null) return;
    try {
      final r = await Future.wait([seerr.trending(), seerr.topRated('movie'), seerr.topRated('tv')]);
      // Seerr was turned off (or changed) while these loaded.
      if (!mounted || !identical(seerr, AppScope.read(context).seerr)) return;
      setState(() {
        _trending = r[0].where((t) => !library.owns(t)).take(20).toList();
        _missing = topMissing([...r[1], ...r[2]], library);
      });
    } catch (e) {
      debugPrint('home seerr rows: $e');
    }
  }

  Future<void> _loadRows() async {
    final plex = AppScope.read(context).plex;
    if (plex == null) return;
    try {
      final r = await Future.wait([plex.onDeck(size: 20), plex.recentlyAdded(size: 30)]);
      if (mounted) {
        setState(() {
          _onDeck = r[0];
          _recent = r[1];
        });
        _remember(plex);
      }
      // The spotlight gave up on an empty library; recently added titles came in since.
      if (mounted && _spot.isEmpty && _spotNote != null && r[1].isNotEmpty) {
        unawaited(_reroll());
      } else if (mounted && _bannerFrom != _spotFrom && (r[0].isNotEmpty || _library != null)) {
        // The Home Banner setting changed, Continue Watching did and the banner shows it, or the banner was waiting for it.
        unawaited(_reroll(top: false));
      }
    } catch (e) {
      debugPrint('home rows: $e');
      // Continue Watching couldn't be read: the banner goes on without it.
      if (mounted && _onDeck == null) {
        setState(() => _onDeck = const []);
        if (_library != null) unawaited(_reroll());
      }
    }
    unawaited(_loadMostWatched());
  }

  /// "Top 10 on" plus the server name: what every account on the server watched most this week (the last
  /// 30 days when the week is quiet). Rankings move slowly, so at most every 10 minutes.
  Future<void> _loadMostWatched() async {
    final plex = AppScope.read(context).plex;
    final at = _mostWatchedAt;
    if (plex == null || (at != null && DateTime.now().difference(at) < const Duration(minutes: 10))) return;
    _mostWatchedAt = DateTime.now();
    try {
      var keys = mostWatched(await plex.history(since: DateTime.now().subtract(const Duration(days: 7))));
      if (keys.length < 5) keys = mostWatched(await plex.history(since: DateTime.now().subtract(const Duration(days: 30))));
      // Full metadata for the art and rating; a title deleted since it was watched drops out.
      final items = await Future.wait(keys.map((k) => plex.metadata(k).catchError((Object _) => null)));
      if (!mounted) return;
      setState(() {
        _mostWatched = items.nonNulls.toList();
        // The mood rows may have been picked first: they don't repeat a Top 10 title either.
        final top = {for (final t in _mostWatched) t.ratingKey};
        _moods = [for (final m in _moods) (name: m.name, items: [for (final i in m.items) if (!top.contains(i.ratingKey)) i])];
      });
    } catch (e) {
      // Only the server's owner can read its history; the best-rated row stays instead.
      debugPrint('home most watched: $e');
    }
  }

  /// Movies and episodes play straight away; a show plays its next episode.
  Future<void> _play(PlexItem item) async {
    setState(() => _covered = true);
    await playTitle(context, item);
    if (!mounted) return;
    setState(() => _covered = false);
    unawaited(_loadRows());
  }

  void _info(PlexItem item) => ShellNav.of(context).push(ItemDest(item.ratingKey));

  void Function(bool) _hoverFor(PlexItem item) => (on) {
    if (on) {
      _preview.value = item;
    } else if (_preview.value == item) {
      _preview.value = null;
    }
  };

  Size? _steady;

  /// The phone layout's page size without the on-screen keyboard: the keyboard (Search in the
  /// bottom bar) shrinks the page under it, and the spotlight sized from that squashed onto
  /// the search box. With the keyboard up the page keeps its size and the keyboard covers it.
  Size _steadySize(Size now) {
    // The view's own insets: the Scaffold takes the keyboard out of the page's MediaQuery.
    final keyboard = View.of(context).viewInsets.bottom > 0;
    final last = _steady;
    if (keyboard && last != null && last.width == now.width && last.height > now.height) return last;
    if (!keyboard) _steady = now;
    return now;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final plex = app.plex;
    if (plex == null) return const SizedBox();
    // Start once Plex (and later Seerr) report in; Home can open before they do.
    if (!_started && app.plexConn == Conn.ok) {
      _started = true;
      final last = _last[plex];
      if (last != null) {
        _onDeck = last.onDeck;
        // A library banner is picked afresh on each visit.
        if (app.settings.homeBanner != 'library') {
          _spot = last.spot;
          _spotFrom = last.spotFrom;
        }
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    // Seerr turned off in Settings: its rows go, and come back fresh if it's turned on again.
    if (app.seerrConn == Conn.off && _seerrStarted) {
      _seerrStarted = false;
      _trending = const [];
      _missing = const [];
    }
    if (!_seerrStarted && app.seerrConn == Conn.ok) {
      _seerrStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadSeerrRows());
    }
    final seerrOk = app.seerrConn == Conn.ok;
    // The Samsung build shows titles from outside the library only while Seerr answers.
    final outside = app.outsideRowsShown;
    if (_trailers == null || _trailers!.plex != plex || (_trailers!.seerr == null) == seerrOk) {
      _trailers = Trailers(plex: plex, seerr: seerrOk ? app.seerr : null);
    }

    return LayoutBuilder(
      builder: (context, box) {
        // A phone: the poster across the screen, as tall as it can be while the first row still
        // peeks in. Held upright with something to continue, short enough that the whole
        // Continue Watching row shows below it without scrolling.
        final compact = ConsoleDensity.compactOf(context);
        final page = compact ? _steadySize(box.biggest) : box.biggest;
        final heroH = compact
            ? (page.width < page.height
                      ? min(page.width * 1.3, (_onDeck?.isNotEmpty ?? false) ? phoneSpotlightHeight(page, MediaQuery.textScalerOf(context)) : page.height * 0.78)
                      : page.height * 0.86)
                  .roundToDouble()
            : (page.height * 0.74).clamp(440.0, 820.0).roundToDouble();
        return SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.only(bottom: Space.space10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Spotlight(
                items: _spot,
                preview: _preview,
                height: heroH,
                active: !_covered && !_rootCovered && !_dockBusy && _heroOnScreen,
                plex: plex,
                trailers: _trailers!,
                // Not on a phone: the clips would eat mobile data, and the phone spotlight has no room for them.
                trailersOn: !compact && trailersSupported && (homeTrailersSupported ? app.settings.homeTrailers : app.settings.spotlightTrailers || Probe.has('trailers')),
                focusOnly: !homeTrailersSupported,
                onPlay: _play,
                onInfo: _info,
                // The dice can't change a banner that is all Continue Watching.
                onReroll: app.settings.homeBanner == 'continue' && (_onDeck?.isNotEmpty ?? false) ? null : _reroll,
                rerolling: _rerolling,
                // Plex can't be reached, or turned the sign-in away: say so, instead of "Picking something good" for ever.
                emptyNote: _spotNote ?? (app.plexConn == Conn.failed ? (app.plexUnreachable ? unreachableNote(app.settings.plexServerName) : refusedNote(app.settings.plexServerName)) : null),
              ),
              // Rows ride up over the bottom of the spotlight.
              Transform.translate(
                offset: Offset(0, compact ? -Space.space2 : -heroH * 0.14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_onDeck?.isNotEmpty ?? false)
                      Shelf(
                        title: 'Continue Watching',
                        // Narrower on a phone: two and a bit across instead of one and a half.
                        itemWidth: compact ? phoneContinueWidth : 340,
                        children: [for (final i in _onDeck!) PlexPoster(item: i, wide: true, onHighlight: _hoverFor(i))],
                      ),
                    // Top 10 on the server takes the ranked slot when there's enough watching to rank.
                    if (_mostWatched.length >= 5) ...[
                      SizedBox(height: compact ? Space.space4 : Space.space8),
                      DistinctTints(
                        urls: [for (final t in _mostWatched) app.plex?.imageUrl(t.posterPath, width: 240, height: 360)],
                        child: Shelf(
                          key: ValueKey(_mostWatched.map((t) => t.ratingKey).join()),
                          title: 'Top 10 on ${app.server?.name ?? 'Your Server'}',
                          itemWidth: null,
                          spacing: Space.space6,
                          children: [for (final (i, t) in _mostWatched.indexed) RankedPoster.plex(context, rank: i + 1, item: t, onHighlight: _hoverFor(t))],
                        ),
                      ),
                    ] else if (_top.length >= 5) ...[
                      // Keyed by the set so a re-roll scrolls back to the start.
                      SizedBox(height: compact ? Space.space4 : Space.space8),
                      // Each number gets its own colour from its poster, clearly apart from its neighbours.
                      DistinctTints(
                        urls: [for (final t in _top) app.plex?.imageUrl(t.posterPath, width: 240, height: 360)],
                        child: Shelf(
                          key: ValueKey(_top.map((t) => t.ratingKey).join()),
                          title: 'Top in Your Library',
                          itemWidth: null,
                          spacing: Space.space6,
                          children: [for (final (i, t) in _top.indexed) RankedPoster.plex(context, rank: i + 1, item: t, onHighlight: _hoverFor(t))],
                        ),
                      ),
                    ],
                    if (outside && _missing.length >= 5) ...[
                      SizedBox(height: compact ? Space.space4 : Space.space8),
                      DistinctTints(
                        urls: [for (final t in _missing) t.posterUrl()],
                        child: Shelf(
                          title: 'Top 10 Not in Your Library',
                          itemWidth: null,
                          spacing: Space.space6,
                          children: [for (final (i, t) in _missing.indexed) RankedPoster.seerr(context, rank: i + 1, item: t)],
                        ),
                      ),
                    ],
                    // Because You Watched… (sits out until Seerr and your history are in).
                    if (app.settings.seerrEnabled && outside) TasteRows(onHighlight: (item, on) => _hoverFor(item)(on)),
                    if (_recent?.isNotEmpty ?? false) ...[
                      SizedBox(height: compact ? Space.space4 : Space.space8),
                      Shelf(
                        title: 'Recently Added',
                        children: [for (final i in _recent!) PlexPoster(item: i, onHighlight: _hoverFor(i))],
                      ),
                    ],
                    // Feel-Good Comedies, Dark Sci-Fi… (more on the Moods page).
                    for (final m in _moods) ...[
                      SizedBox(height: compact ? Space.space4 : Space.space8),
                      Shelf(
                        key: ValueKey(m.name),
                        title: m.name,
                        children: [for (final i in m.items) PlexPoster(item: i, onHighlight: _hoverFor(i))],
                      ),
                    ],
                    if (outside && _trending.isNotEmpty) ...[
                      SizedBox(height: compact ? Space.space4 : Space.space8),
                      Shelf(
                        title: 'Trending, Not in Your Library',
                        children: [for (final r in _trending) SeerrCard(key: ValueKey('${r.mediaType}:${r.id}'), item: r)],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The mood rows Home showed last, so the next visit picks others.
Set<String> _lastMoods = const {};

/// Continue Watching's card width on a phone, before the phone layout's scale (0.64): about
/// 160 points, two and a half across an iPhone.
const phoneContinueWidth = 250.0;

/// The Home spotlight's height on a phone held upright when Continue Watching has something:
/// what's left above the row (its heading, a wide card and its two caption lines, at the
/// text size in use), and never shorter than a square nor taller than the poster.
@visibleForTesting
double phoneSpotlightHeight(Size page, TextScaler text) {
  final card = phoneContinueWidth * ConsoleDensity.compactScale;
  final row = text.scale(22) + 8 + card * 9 / 16 + 6 + text.scale(17) * 2 + 16;
  return (page.height - row).clamp(page.width * 0.9, page.width * 1.3);
}

/// Home's note while the Plex server doesn't answer. The connection is asked again in the
/// background (and other addresses for the server tried), so Home fills in once it does.
String unreachableNote(String serverName) {
  final name = serverName.trim().isEmpty ? 'your Plex server' : serverName.trim();
  return 'Can’t reach $name from this network. Still trying. You can also sign in to Plex again in Settings.';
}

/// Home's note when the Plex server answers but won't take the sign-in (a 401, say).
String refusedNote(String serverName) {
  final name = serverName.trim().isEmpty ? 'Your Plex server' : serverName.trim();
  return '$name didn’t accept the sign-in. Sign in to Plex again in Settings.';
}
