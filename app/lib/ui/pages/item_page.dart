import 'dart:async';

import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';

import '../../services/links.dart';
import '../../state/app_state.dart';
import '../../state/scope.dart';
import '../common.dart';
import '../detail/detail_view.dart';
import '../detail/episode_list.dart';
import '../detail/reviews.dart';
import '../nav.dart';
import '../play.dart';
import '../together/together_panel.dart';
import '../seerr_card.dart';
import '../tv_focus.dart';
import 'player_page.dart';

/// A movie, show, season or episode that's in Plex.
class ItemPage extends StatefulWidget {
  const ItemPage({super.key, required this.ratingKey});
  final String ratingKey;
  @override
  State<ItemPage> createState() => _ItemPageState();
}

class _ItemPageState extends State<ItemPage> {
  PlexItem? _item;
  PlexItem? _show;
  List<PlexItem> _seasons = const [];
  String? _seasonKey;
  List<PlexItem>? _episodes;
  String? _seasonError;
  List<PlexItem> _extras = const [];
  List<({String title, List<PlexItem> items})> _related = const [];
  SeerrResult? _seerr;
  List<SeerrResult> _suggest = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  /// [refresh] is a return to the page (from the player, after marking watched): the
  /// season you were looking at stays put and the extras aren't fetched again.
  Future<void> _load({bool refresh = false}) async {
    final app = AppScope.read(context);
    final plex = app.plex!;
    if (_error != null) setState(() => _error = null);
    try {
      final item = await plex.metadata(widget.ratingKey, full: true);
      if (item == null) throw 'This title is no longer in Plex';
      final showKey = switch (item.type) {
        'episode' => item.grandparentRatingKey,
        'season' => item.parentRatingKey,
        _ => null,
      };
      final show = showKey != null ? await plex.metadata(showKey) : null;
      var seasons = <PlexItem>[];
      String? seasonKey;
      if (item.type == 'show') {
        seasons = await plex.children(item.ratingKey);
        final next = seasons.where((s) => (s.index ?? 0) > 0 && (s.viewedLeafCount ?? 0) < (s.leafCount ?? 0)).firstOrNull;
        seasonKey = (next ?? seasons.where((s) => (s.index ?? 0) > 0).firstOrNull ?? seasons.firstOrNull)?.ratingKey;
      } else if (item.type == 'season') {
        seasonKey = item.ratingKey;
        if (showKey != null) seasons = await plex.children(showKey);
      } else if (item.type == 'episode') {
        seasonKey = item.parentRatingKey;
        if (showKey != null) seasons = await plex.children(showKey);
      }
      if (!mounted) return;
      if (refresh && _seasonKey != null && seasons.any((s) => s.ratingKey == _seasonKey)) seasonKey = _seasonKey;
      setState(() {
        _item = item;
        _show = show;
        _seasons = seasons;
      });
      if (seasonKey != null) unawaited(_loadSeason(seasonKey));
      if (!refresh) unawaited(_loadExtras(item, show));
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    }
  }

  /// Extras, related titles and Seerr suggestions load after the page is up.
  Future<void> _loadExtras(PlexItem item, PlexItem? show) async {
    final app = AppScope.read(context);
    final plex = app.plex!;
    final top = show ?? item;
    final extras = await plex.extras(top.ratingKey);
    final related = item.type == 'movie' || item.type == 'show' ? await plex.related(item.ratingKey) : const <({String title, List<PlexItem> items})>[];
    if (!mounted) return;
    setState(() {
      _extras = extras;
      _related = related;
    });
    final tmdb = top.tmdbId;
    if (app.seerrConn != Conn.ok || app.seerr == null || tmdb == null) return;
    final type = top.type == 'movie' ? 'movie' : 'tv';
    try {
      final results = await Future.wait([app.seerr!.details(type, tmdb), app.seerr!.recommendations(type, tmdb)]);
      if (!mounted) return;
      setState(() {
        _seerr = results[0] as SeerrResult;
        _suggest = (results[1] as List<SeerrResult>).where((r) => r.mediaInfo?.status != MediaStatus.available).take(20).toList();
      });
    } catch (_) {
      /* Seerr is optional here */
    }
  }

  /// The episodes showing stay until the new ones arrive: emptying the list shrank the
  /// page and threw it back to the top when you picked another season (#198).
  Future<void> _loadSeason(String key) async {
    setState(() {
      _seasonKey = key;
      _seasonError = null;
    });
    try {
      final eps = await AppScope.read(context).plex!.children(key);
      if (mounted && _seasonKey == key) setState(() => _episodes = eps);
    } catch (e) {
      // The old season's episodes must not stay under the new season's name.
      if (mounted && _seasonKey == key) {
        setState(() {
          _episodes = null;
          _seasonError = errorText(e);
        });
      }
    }
  }

  bool _starting = false;

  /// [choose] lets the resume setting decide (an episode's play button); the Resume and
  /// Play from Start buttons have already chosen.
  Future<void> _play(String ratingKey, {bool resume = true, bool choose = false}) async {
    // A double-click would otherwise open two players.
    if (_starting) return;
    _starting = true;
    try {
      final plex = AppScope.read(context).plex!;
      final full = await plex.metadata(ratingKey); // need Media/Part for direct play
      if (full == null || !mounted) return;
      await _playItem(full, resume: resume, choose: choose);
    } catch (e) {
      if (mounted) ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Couldn’t start playback: ${errorText(e)}')));
    } finally {
      _starting = false;
    }
  }

  Future<void> _playItem(PlexItem full, {bool resume = true, bool choose = false}) async {
    await openPlayer(context, (_) => PlayerPage(item: full, resume: resume, choose: choose));
    if (mounted) unawaited(_load(refresh: true)); // refresh watch state
  }

  Future<void> _toggleWatched(PlexItem item, bool watched) async {
    final app = AppScope.read(context);
    final plex = app.plex!;
    watched ? await plex.markUnwatched(item) : await plex.markWatched(item);
    // Marked watched by hand: Trakt's history and AniList hear about it too.
    if (!watched) unawaited(app.scrobbler.markedWatched(plex, item, server: app.server?.machineIdentifier ?? ''));
    if (mounted) unawaited(_load(refresh: true));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (_error != null) return titleNote(context, ErrorNote(_error!, onRetry: () => _load()));
    final item = _item;
    if (item == null) return titleNote(context, const LoadingNote());

    final plex = app.plex!;
    final base = TitleDetail.fromPlex(
      item,
      show: _show,
      image: (p, w, h) => plex.imageUrl(p, width: w, height: h),
    );
    final plexExtras = [for (final e in _extras) Extra(title: e.title, kind: extraKind(e.subtype), imageUrl: plex.imageUrl(e.thumb, width: 480, height: 270), durationMs: e.duration, plexItem: e)];
    // Plex has no trailers? Fall back to the ones Seerr (TMDB) lists.
    final extras = plexExtras.isNotEmpty ? plexExtras : (_seerr != null ? seerrExtras(_seerr!) : const <Extra>[]);
    final spoilers = app.settings.spoilers;
    final detail = base.copyWith(
      extras: extras,
      tagline: item.type == 'movie' || item.type == 'show' ? (base.tagline ?? _seerr?.tagline) : null,
      subtitle: spoilers.hideTitle(item) ? spoilers.titleOf(item) : null,
    );

    final next = _episodes?.where((e) => !e.isWatched).firstOrNull ?? _episodes?.firstOrNull;
    final playTarget = item.isPlayable ? item : next;
    final resumeMs = playTarget?.viewOffset ?? 0;
    final playLabel = resumeMs > 0
        ? (item.isPlayable ? 'Resume' : 'Resume ${next!.episodeCode}')
        : item.isPlayable
        ? 'Play'
        : next != null
        ? 'Play ${next.episodeCode}'
        : 'Play';
    final watched = item.isPlayable ? item.isWatched : (item.leafCount != null && item.leafCount! > 0 && item.viewedLeafCount == item.leafCount);
    final trailer = _extras.where((e) => e.subtype == 'trailer').firstOrNull;
    final webTrailer = trailer == null ? extras.where((e) => e.url != null && e.kind == 'Trailer').firstOrNull : null;
    final left = item.isPlayable && resumeMs > 0 && item.duration != null ? '${formatDuration(item.duration! - resumeMs)} left' : null;

    final actions = <Widget>[
      if (playTarget != null)
        MainAction(
          child: ConsoleButton(label: playLabel, icon: LucideIcons.play, kind: ButtonKind.primary, size: ButtonSize.lg, autofocus: true, onPressed: () => _play(playTarget.ratingKey)),
        ),
      if (resumeMs > 0 && playTarget != null)
        ConsoleButton(label: 'Play from Start', icon: LucideIcons.rotateCcw, size: ButtonSize.lg, iconOnly: true, onPressed: () => _play(playTarget.ratingKey, resume: false)),
      if (playTarget != null)
        ConsoleButton(
          label: 'Watch Together',
          icon: LucideIcons.usersRound,
          size: ButtonSize.lg,
          iconOnly: true,
          onPressed: () async {
            final full = await plex.metadata(playTarget.ratingKey);
            if (full != null && context.mounted) await showTogether(context, full);
            if (mounted) unawaited(_load(refresh: true));
          },
        ),
      if (trailer != null) ConsoleButton(label: 'Play Trailer', icon: LucideIcons.clapperboard, size: ButtonSize.lg, iconOnly: true, onPressed: () => _playItem(trailer, resume: false)),
      if (webTrailer != null && canOpenLinks) ConsoleButton(label: 'Watch Trailer', icon: LucideIcons.clapperboard, size: ButtonSize.lg, iconOnly: true, onPressed: () => openExternal(webTrailer.url)),
      ConsoleButton(
        label: watched ? 'Mark as Unwatched' : 'Mark as Watched',
        icon: watched ? LucideIcons.checkCheck : LucideIcons.check,
        size: ButtonSize.lg,
        iconOnly: true,
        onPressed: () => _toggleWatched(item, watched),
      ),
      if (app.server != null && canOpenLinks)
        ConsoleButton(
          label: 'Open in Plex',
          icon: LucideIcons.externalLink,
          size: ButtonSize.lg,
          iconOnly: true,
          onPressed: () => openExternal(plex.webUrl(app.server!.machineIdentifier, item.ratingKey)),
        ),
    ];

    final seasonChoices = [for (final s in _seasons) (s.ratingKey, s.index == 0 ? 'Specials' : 'Season ${s.index}')];
    // A phone: the seasons get a line of their own that scrolls sideways, under the heading
    // and its count, instead of wrapping the count onto a line by itself.
    final compact = ConsoleDensity.compactOf(context);
    ConsoleSegmented<String> seasonPicker() => ConsoleSegmented<String>(options: seasonChoices, value: _seasonKey ?? '', onChanged: _loadSeason);
    final phonePicker = compact && seasonChoices.length > 1 ? seasonPicker() : null;
    final episodes = item.type == 'movie'
        ? null
        : ConsolePanel(
            title: item.type == 'episode' ? 'More Episodes' : 'Episodes',
            meta: _episodes != null ? muted(context, '${_episodes!.length}') : null,
            trailing: seasonChoices.length > 1 && !compact ? seasonPicker() : null,
            child: _seasonError != null
                ? _withSeasons(phonePicker, ErrorNote(_seasonError!, onRetry: () => _loadSeason(_seasonKey!)))
                : _episodes == null
                ? const LoadingNote()
                : _withSeasons(
                    phonePicker,
                    EpisodeList(
                      episodes: _episodes!,
                      current: item.type == 'episode' ? item.ratingKey : null,
                      spoilers: spoilers,
                      imageUrl: (e) => plex.imageUrl(e.thumb, width: 320, height: 180),
                      onOpen: (e) => ShellNav.of(context).push(ItemDest(e.ratingKey)),
                      onPlay: (e) => _play(e.ratingKey, choose: true),
                    ),
                  ),
          );

    return TitleDetailView(
      detail: detail,
      actions: actions,
      artProgress: item.isPlayable ? item.watchProgress : null,
      blurArt: spoilers.hideImage(item),
      hideSummary: spoilers.hideSummary(item),
      artCaption: left,
      onPlayExtra: (e) => _playItem(e, resume: false),
      // A season is its episodes; elsewhere Cast & Crew comes first, as in Plex.
      sections: [if (item.type == 'season') ?episodes],
      moreSections: [
        if (item.type != 'season') ?episodes,
        if (item.reviews.isNotEmpty)
          ConsolePanel(
            title: 'Reviews',
            meta: muted(context, '${item.reviews.length}'),
            child: ReviewRow(reviews: item.reviews),
          ),
        for (final hub in _related.take(2))
          ConsolePanel(
            title: hub.title,
            padding: const EdgeInsets.fromLTRB(Space.space2, Space.space2, Space.space2, Space.space3),
            child: PosterRow(children: [for (final r in hub.items) PlexPoster(item: r)]),
          ),
        if (_suggest.isNotEmpty)
          ConsolePanel(
            title: 'Not in Your Library',
            meta: muted(context, 'Similar titles you can request'),
            padding: const EdgeInsets.fromLTRB(Space.space2, Space.space2, Space.space2, Space.space3),
            child: PosterRow(
              children: [for (final r in _suggest) SeerrCard(key: ValueKey('${r.mediaType}:${r.id}'), item: r)],
            ),
          ),
      ],
    );
  }

  /// [list], and on a phone the season picker above it.
  static Widget _withSeasons(ConsoleSegmented<String>? seasons, Widget list) => seasons == null
      ? list
      : Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SeasonStrip(picker: seasons),
            const SizedBox(height: Space.space3),
            list,
          ],
        );
}

/// A phone's season picker: one line that scrolls sideways, kept scrolled so the chosen season
/// shows (a show with many seasons put a later one off the right edge).
class _SeasonStrip extends StatefulWidget {
  const _SeasonStrip({required this.picker});
  final ConsoleSegmented<String> picker;

  @override
  State<_SeasonStrip> createState() => _SeasonStripState();
}

class _SeasonStripState extends State<_SeasonStrip> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(_SeasonStrip old) {
    super.didUpdateWidget(old);
    if (old.picker.value != widget.picker.value || old.picker.options.length != widget.picker.options.length) _reveal();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Centres the chosen season, placed by the share of the labels' length before it (the
  /// segments are as wide as their labels plus the same padding).
  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final p = widget.picker;
      final i = p.selected;
      final pos = _scroll.position;
      if (i < 0 || pos.maxScrollExtent <= 0) return;
      final weights = [for (final l in p.labels) l.length + 6];
      final total = weights.fold<int>(0, (a, b) => a + b);
      final width = pos.maxScrollExtent + pos.viewportDimension;
      final before = weights.take(i).fold<int>(0, (a, b) => a + b);
      final centre = (before + weights[i] / 2) / total * width;
      _scroll.jumpTo((centre - pos.viewportDimension / 2).clamp(0.0, pos.maxScrollExtent));
    });
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(controller: _scroll, scrollDirection: Axis.horizontal, child: widget.picker);
}
