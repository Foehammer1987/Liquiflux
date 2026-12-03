import 'dart:async';
import 'dart:math';

import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/material.dart';

import '../../services/trailers.dart';
import '../../state/app_state.dart';
import '../../state/scope.dart';
import '../common.dart';
import '../home/spotlight.dart';
import '../nav.dart';
import '../play.dart';
import '../seerr_card.dart';

/// Searches Plex and Seerr together. Plex hits come first; anything Plex lacks gets a Request button.
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.query});
  final String query;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  List<PlexItem>? _plex;
  List<SeerrResult>? _seerr;
  String? _plexError;
  String? _seerrError;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _run();
      // Keep request progress on these cards live.
      _poll = Timer.periodic(const Duration(seconds: 15), (_) {
        // Not while another page or the player covers this one.
        if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) _runSeerr();
      });
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  void _run() {
    final q = widget.query.trim();
    if (q.isEmpty) return;
    AppScope.read(context).plex
        ?.search(q)
        .then(
          (v) {
            if (mounted) setState(() => _plex = v);
          },
          onError: (Object e) {
            if (mounted) setState(() => _plexError = errorText(e));
          },
        );
    _runSeerr();
  }

  void _runSeerr() {
    final q = widget.query.trim();
    final app = AppScope.read(context);
    if (q.isEmpty || app.seerrConn != Conn.ok) return;
    app.seerr!
        .search(q)
        .then(
          (v) {
            if (mounted) {
              setState(() {
                _seerr = v;
                _seerrError = null;
              });
            }
          },
          // A failed refresh keeps the results already showing.
          onError: (Object e) {
            if (mounted && _seerr == null) setState(() => _seerrError = errorText(e));
          },
        );
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final q = widget.query.trim();
    // Nothing typed yet: the Home banner, as the Home Banner setting picks it.
    if (q.isEmpty) return const _SearchBanner();
    final seerrOn = app.seerrConn == Conn.ok;
    final plexItems = _plex ?? const <PlexItem>[];
    final noPlexHits = _plex != null && plexItems.isEmpty;
    final requestable = _seerr != null && _plex != null ? requestableResults(_seerr!, plexItems) : null;

    final library = ConsolePanel(
      title: 'In Your Library',
      meta: _plex != null ? muted(context, '${plexItems.length} ${plexItems.length == 1 ? 'Result' : 'Results'}') : null,
      child: _plexError != null
          ? ErrorNote(_plexError!)
          : _plex == null
          ? const LoadingNote(label: 'Searching Plex')
          : plexItems.isEmpty
          ? EmptyState(title: 'No matches for “$q” in Plex', body: seerrOn ? 'You can request it above.' : null)
          : PosterGrid(
              children: [for (var i = 0; i < plexItems.length; i++) PlexPoster(item: plexItems[i], autofocus: i == 0)],
            ),
    );

    final Widget? request = seerrOn
        ? ConsolePanel(
            title: noPlexHits ? 'Not in Your Library' : 'Request Something Else',
            meta: requestable != null ? muted(context, '${requestable.length} ${requestable.length == 1 ? 'Result' : 'Results'}') : null,
            child: _seerrError != null
                ? ErrorNote(_seerrError!)
                : requestable == null
                ? const LoadingNote(label: 'Searching Seerr')
                : requestable.isEmpty
                ? EmptyState(title: 'Nothing to request', body: 'Seerr found no other matches for “$q”.')
                : PosterGrid(
                    children: [for (final r in requestable) SeerrCard(key: ValueKey('${r.mediaType}:${r.id}'), item: r, onRequested: _runSeerr)],
                  ),
          )
        // Seerr turned on but not answering. Turned off, search is Plex alone and says nothing of it.
        : noPlexHits && app.settings.seerrEnabled
        ? ConsolePanel(
            title: 'Request It',
            child: EmptyState(
              title: "Seerr isn't connected",
              body: "Check the Seerr address and sign-in in Settings to request titles that aren't in Plex.",
              action: ConsoleButton(label: 'Open Settings', onPressed: () => ShellNav.of(context).go(const SettingsDest())),
            ),
          )
        : null;

    // Frosted Glass: results read like Home rows over the backdrop, no boxes (as title pages).
    return OpenPanels(child: PageBody(children: [if (noPlexHits) ?request, library, if (!noPlexHits) ?request]));
  }
}

/// The Home banner on an empty Search page.
class _SearchBanner extends StatefulWidget {
  const _SearchBanner();
  @override
  State<_SearchBanner> createState() => _SearchBannerState();
}

class _SearchBannerState extends State<_SearchBanner> {
  final _preview = ValueNotifier<PlexItem?>(null);
  List<PlexItem> _items = const [];
  String? _note;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _preview.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final app = AppScope.read(context);
    final plex = app.plex;
    if (plex == null) return;
    try {
      final r = await Future.wait([app.library().then((l) => [for (final s in l.bySection) ...s.take(80)]), plex.onDeck(size: 20)]);
      final picks = pickBanner(app.settings.homeBanner, r[1], r[0], count: 7);
      // Full metadata adds the clear logo and every rating.
      final full = await Future.wait(picks.map((p) => plex.metadata(p.ratingKey).catchError((Object _) => null)));
      if (!mounted) return;
      setState(() {
        _items = [for (var i = 0; i < picks.length; i++) full[i] ?? picks[i]];
        if (_items.isEmpty) _note = 'Nothing to show yet. Movies and shows you add to Plex appear here.';
      });
    } catch (e) {
      debugPrint('search banner: $e');
      if (mounted) setState(() => _note = 'Couldn’t read your libraries. Check the server in Settings.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final plex = app.plex;
    if (plex == null) return const SizedBox();
    return LayoutBuilder(
      builder: (context, box) {
        final page = box.biggest;
        final compact = ConsoleDensity.compactOf(context);
        final height = (compact ? (page.width < page.height ? min(page.width * 1.3, page.height * 0.78) : page.height * 0.86) : (page.height * 0.74).clamp(440.0, 820.0)).roundToDouble();
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Spotlight(
                items: _items,
                preview: _preview,
                height: height,
                active: ModalRoute.of(context)?.isCurrent ?? true,
                plex: plex,
                // shortcut: no trailers on Search (Home has them), so a second clip player never runs here; add if asked.
                trailers: Trailers(plex: plex),
                trailersOn: false,
                onPlay: (item) => playTitle(context, item),
                onInfo: (item) => ShellNav.of(context).push(ItemDest(item.ratingKey)),
                emptyNote: _note,
              ),
            ],
          ),
        );
      },
    );
  }
}
