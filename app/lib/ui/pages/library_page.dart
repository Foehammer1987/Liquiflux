import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/scope.dart';
import '../common.dart';
import '../tv_focus.dart';

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key, required this.sectionKey});
  final String sectionKey;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

/// Each library's sort and filters, kept while the app runs so going back to it finds them
/// as you left them. Keyed by server, Plex Home user and library: library numbers repeat
/// across servers, and another user's filters aren't yours.
final _remembered = <String, LibraryFilter>{};

class _LibraryPageState extends State<LibraryPage> {
  static const _page = 120;

  /// The dropdowns' names, by [LibraryFilter.fields].
  static const _names = {'genre': 'Genre', 'decade': 'Decade', 'contentRating': 'Rated', 'resolution': 'Quality'};

  late final String _memoryKey = () {
    final app = AppScope.read(context);
    return '${app.server?.machineIdentifier ?? app.settings.plexMachineId}|${app.settings.profileKey}|${widget.sectionKey}';
  }();

  late LibraryFilter _filter = _remembered[_memoryKey] ?? const LibraryFilter();

  /// What the server lists for each filter in this library. A filter with nothing to pick
  /// (no 4K files, a server that doesn't list one) gets no dropdown.
  final _values = <String, List<FilterValue>>{};

  /// Around the first poster, for Down from the sort buttons to land there.
  final _firstCell = FocusNode(debugLabel: 'first poster', canRequestFocus: false, skipTraversal: true);

  @override
  void dispose() {
    _firstCell.dispose();
    super.dispose();
  }

  /// Down from the sort and filter dropdowns goes to the first poster: the nearest poster
  /// below one of them could be anywhere in the row (seen on a Fire TV).
  KeyEventResult _sortKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent || e.logicalKey != LogicalKeyboardKey.arrowDown) return KeyEventResult.ignored;
    final first = _firstCell.descendants.where((n) => n.canRequestFocus && !n.skipTraversal).firstOrNull;
    if (first == null) return KeyEventResult.ignored;
    _cameFrom = FocusManager.instance.primaryFocus;
    glideTo(first);
    return KeyEventResult.handled;
  }

  /// The sort button Down came from, for Up to go back to it, as everywhere else.
  FocusNode? _cameFrom;

  KeyEventResult _firstKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final back = _cameFrom;
    _cameFrom = null;
    if (e.logicalKey != LogicalKeyboardKey.arrowUp || back == null || back.context?.mounted != true) return KeyEventResult.ignored;
    glideTo(back);
    return KeyEventResult.handled;
  }
  final _items = <PlexItem>[];
  int _total = 0;
  bool _loading = false;
  String? _error;

  /// Bumped by each new load, so a slower, older one can't add its results.
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _load(reset: true);
      _loadValues();
    });
  }

  Future<void> _loadValues() async {
    final plex = AppScope.read(context).plex;
    if (plex == null) return;
    await Future.wait([
      for (final f in LibraryFilter.fields)
        plex.sectionFilterValues(widget.sectionKey, f).then((v) {
          if (mounted) setState(() => _values[f] = v);
        }, onError: (Object e) => debugPrint('library filter $f: ${errorText(e)}')),
    ]);
    // A remembered choice the server no longer lists (renamed genre, last 4K file gone) is
    // dropped, so the page never filters by something its dropdown can't show.
    var f = _filter;
    for (final field in LibraryFilter.fields) {
      final v = f.valueOf(field);
      final listed = _values[field];
      if (v != null && !(listed?.any((x) => x.key == v) ?? false)) f = f.withValue(field, null);
    }
    if (mounted) _setFilter(f);
  }

  void _setFilter(LibraryFilter f) {
    if (f == _filter) return;
    setState(() => _filter = f);
    _remembered[_memoryKey] = f;
    _load(reset: true);
  }

  bool get _shows => AppScope.read(context).sections.where((s) => s.key == widget.sectionKey).firstOrNull?.type == 'show';

  Future<void> _load({bool reset = false}) async {
    final plex = AppScope.read(context).plex;
    if (plex == null) return;
    if (!reset && _loading) return;
    final gen = ++_gen;
    setState(() {
      _loading = true;
      _error = null;
      if (reset) {
        _items.clear();
        _total = 0;
      }
    });
    try {
      final r = await plex.sectionItems(widget.sectionKey, start: _items.length, size: _page, sort: _filter.sort, filters: _filter.query(shows: _shows));
      if (!mounted || gen != _gen) return;
      setState(() {
        _items.addAll(r.items);
        _total = r.total;
      });
    } catch (e) {
      if (mounted && gen == _gen) setState(() => _error = errorText(e));
    } finally {
      if (mounted && gen == _gen) setState(() => _loading = false);
    }
  }

  static const _sorts = [('titleSort', 'Title'), ('addedAt:desc', 'Recently Added'), ('originallyAvailableAt:desc', 'Release Date'), ('audienceRating:desc', 'Rating'), ('lastViewedAt:desc', 'Recently Watched')];

  /// Sort, then a dropdown for each filter this library has, then Watched, then Clear.
  Widget _bar(BuildContext context, {required bool shows, required bool compact}) {
    final w = compact ? 160.0 : 172.0;
    final drops = <Widget>[
      ConsoleDropdown<String>(
        width: compact ? 196 : 210,
        prefix: 'Sort',
        options: [..._sorts, if (shows) ('episode.addedAt:desc', 'New Episodes')],
        value: _filter.sort,
        onChanged: (v) => _setFilter(_filter.copyWith(sort: v)),
      ),
      for (final f in LibraryFilter.fields)
        if (_values[f] case final values? when values.isNotEmpty)
          ConsoleDropdown<String>(
            width: w,
            prefix: _names[f],
            highlighted: _filter.valueOf(f) != null,
            options: [('', 'Any'), for (final v in values) (v.key, f == 'resolution' ? _quality(v) : v.title)],
            // A remembered choice the server no longer lists reads as Any.
            value: values.any((v) => v.key == _filter.valueOf(f)) ? _filter.valueOf(f)! : '',
            onChanged: (v) => _setFilter(_filter.withValue(f, v.isEmpty ? null : v)),
          ),
      ConsoleDropdown<WatchFilter>(
        width: w,
        prefix: 'Status',
        highlighted: _filter.watched != WatchFilter.all,
        options: [(WatchFilter.all, 'Any'), (WatchFilter.unwatched, shows ? 'Not finished' : 'Unwatched'), (WatchFilter.watched, shows ? 'Finished' : 'Watched')],
        value: _filter.watched,
        onChanged: (v) => _setFilter(_filter.copyWith(watched: v)),
      ),
      if (_filter.active) ConsoleButton(label: 'Clear', icon: LucideIcons.x, kind: ButtonKind.tertiary, onPressed: () => _setFilter(_filter.cleared)),
    ];
    if (compact) {
      return Row(
        children: [
          for (final (i, d) in drops.indexed) ...[if (i > 0) const SizedBox(width: Space.space2), d],
        ],
      );
    }
    return Wrap(spacing: Space.space2, runSpacing: Space.space2, crossAxisAlignment: WrapCrossAlignment.center, children: drops);
  }

  /// Plex lists resolutions as 4k, 1080, 720, 480 and sd.
  static String _quality(FilterValue v) => switch (v.key.toLowerCase()) {
    '4k' => '4K',
    '1080' => '1080p',
    '720' => '720p',
    '480' => '480p',
    'sd' => 'SD',
    _ => v.title,
  };

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final section = app.sections.where((s) => s.key == widget.sectionKey).firstOrNull;
    final noun = section?.type == 'show' ? (_total == 1 ? 'Show' : 'Shows') : (_total == 1 ? 'Title' : 'Titles');
    const pad = Space.space3;
    final compact = ConsoleDensity.compactOf(context);
    final shows = section?.type == 'show';
    final bar = Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _sortKey,
      child: _bar(context, shows: shows, compact: compact),
    );
    // A phone swipes along one line of dropdowns; wider screens wrap them.
    Widget dropdowns(EdgeInsets p) => compact ? SingleChildScrollView(scrollDirection: Axis.horizontal, padding: p, child: bar) : Padding(padding: p, child: bar);
    final glass = context.fx.glass;
    final title = section?.title ?? 'Library';
    final meta = _total > 0 || (_filter.active && !_loading) ? muted(context, '$_total $noun') : null;
    // Lines up with the poster grid's left edge.
    final side = compact ? pad : pad + Space.space4;
    return NotificationListener<ScrollNotification>(
      // The next page loads as you near the bottom.
      onNotification: (n) {
        if (n.metrics.extentAfter < 1200 && !_loading && _error == null && _items.isNotEmpty && _items.length < _total) _load();
        return false;
      },
      child: CustomScrollView(
        slivers: [
          SliverPadding(
            padding: glass ? const EdgeInsets.only(top: Space.space4) : const EdgeInsets.fromLTRB(pad, pad, pad, 0),
            sliver: SliverToBoxAdapter(
              // Glass: a page title like Collections and Moods, dropdowns on the page.
              // Flat keeps its titled panel.
              child: glass
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: side),
                          child: Wrap(
                            spacing: Space.space3,
                            crossAxisAlignment: WrapCrossAlignment.end,
                            children: [
                              Text(title, style: ConsoleText.display.copyWith(fontSize: compact ? 30 : 40, height: 1.1, fontWeight: FontWeight.w800, color: context.c.text100)),
                              if (meta != null) Padding(padding: const EdgeInsets.only(bottom: Space.space1), child: meta),
                            ],
                          ),
                        ),
                        const SizedBox(height: Space.space3),
                        dropdowns(EdgeInsets.symmetric(horizontal: side)),
                      ],
                    )
                  : ConsolePanel(
                      title: title,
                      meta: meta,
                      padding: EdgeInsets.zero,
                      child: dropdowns(const EdgeInsets.fromLTRB(Space.space4, Space.space3, Space.space4, Space.space4)),
                    ),
            ),
          ),
          if (_error != null && _items.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.all(pad),
              sliver: SliverToBoxAdapter(child: ErrorNote(_error!, onRetry: () => _load(reset: true))),
            )
          else if (_items.isEmpty && _loading)
            const SliverPadding(
              padding: EdgeInsets.all(pad),
              sliver: SliverToBoxAdapter(child: LoadingNote()),
            )
          else if (_items.isEmpty && _filter.active)
            SliverPadding(
              padding: const EdgeInsets.all(pad),
              sliver: SliverToBoxAdapter(
                child: EmptyState(
                  title: 'Nothing matches these filters',
                  body: 'Try fewer filters, or clear them to see everything.',
                  action: ConsoleButton(label: 'Clear Filters', icon: LucideIcons.x, onPressed: () => _setFilter(_filter.cleared)),
                ),
              ),
            )
          else ...[
            // Only the posters on screen are built and loaded.
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, Space.space4, side, 0),
              sliver: SliverLayoutBuilder(
                builder: (context, box) {
                  // Three across on a phone.
                  final minWidth = compact ? 96.0 : 132.0;
                  final cols = (box.crossAxisExtent / (minWidth + Space.space3)).floor().clamp(2, 12);
                  final w = (box.crossAxisExtent - Space.space3 * (cols - 1)) / cols;
                  return SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, crossAxisSpacing: Space.space3, mainAxisSpacing: Space.space4, mainAxisExtent: w * 1.5 + 50),
                    delegate: SliverChildBuilderDelegate(
                      childCount: _items.length,
                      (context, i) {
                        final poster = PlexPoster(key: ValueKey(_items[i].ratingKey), item: _items[i], autofocus: i == 0);
                        return i == 0 ? Focus(focusNode: _firstCell, onKeyEvent: _firstKey, child: poster) : poster;
                      },
                    ),
                  );
                },
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.all(Space.space6),
              sliver: SliverToBoxAdapter(
                child: Center(
                  child: _error != null
                      ? ConsoleButton(label: 'Couldn’t load more. Try Again', onPressed: () => _load())
                      : _loading
                      ? const LoadingNote()
                      : const SizedBox.shrink(),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
