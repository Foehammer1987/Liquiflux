import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter;

import 'package:console_ui/console_ui.dart';
import 'package:console_core/console_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../main.dart' show customTitleBar;
import '../platform.dart';
import '../app_info.dart';
import '../services/links.dart';
import '../services/live_players.dart';
import '../services/network_watch.dart';
import '../services/notifier.dart';
import '../services/probe.dart';
import '../services/updater.dart';
import '../state/app_state.dart';
import '../state/scope.dart';
import 'intro.dart';
import 'nav.dart';
import 'profiles.dart';
import 'play.dart';
import 'player/player_dock.dart';
import 'notice_toast.dart';
import 'shuffle/shuffle_dialog.dart';
import 'back_key.dart';
import 'tv_focus.dart';
import 'touch.dart';
import 'tv_popups.dart';
import 'window_buttons.dart';
import 'channels/channels_page.dart';
import 'collections/collection_page.dart';
import 'collections/collections_page.dart';
import 'collections/tv_collections_page.dart';
import 'common.dart';
import 'pages/home_page.dart';
import 'pages/item_page.dart';
import 'pages/library_page.dart';
import 'pages/moods_page.dart';
import 'pages/person_page.dart';
import 'pages/player_page.dart';
import 'pages/requests_page.dart';
import 'pages/search_page.dart';
import 'pages/seerr_title_page.dart';
import 'pages/settings_page.dart';
import 'pages/trending_page.dart';

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  final _nav = GlobalKey<NavigatorState>();
  final _rail = GlobalKey<_RailState>();
  final _pages = _PageFocus();
  // On a TV the D-pad lands on the search pill as a button; Select starts typing.
  final _searchFocus = FocusNode(debugLabel: 'search field', skipTraversal: isTv);
  final _searchButton = FocusNode(debugLabel: 'search');
  // The sign-in page shown before Plex is set up. It isn't a route, so the page-focus helpers
  // (which look at the Navigator's top route) can't find it on their own.
  final _welcome = FocusScopeNode(debugLabel: 'welcome');
  final _search = TextEditingController();
  final _backdrop = BackdropController();

  /// A More page is on top of a phone or tablet: no art behind it, as when it was a tab of
  /// its own, though the page it opened over (and that page's art) is still below.
  final _plainBackdrop = ValueNotifier(false);
  Dest _top = const HomeDest();
  StreamSubscription<RequestRow>? _readySub;
  StreamSubscription<TogetherRoom>? _inviteSub;
  StreamSubscription<PlexItem>? _roomSub;
  StreamSubscription<UpdateInfo>? _updateSub;
  Timer? _updateCheck;

  /// Cards at the bottom right: requests that are ready ([RequestRow]) and invitations ([_Invite]).
  final _toasts = <Object>[];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final app = AppScope.read(context);
      _readySub = app.readyEvents.stream.listen(_ready);
      _inviteSub = app.watchTogether.invites.stream.listen(_invited);
      _roomSub = app.openParty.opens.stream.listen(_roomTitle);
      _updateSub = app.updater.found.stream.listen(_updateFound);
      // Once things have settled after launch: is there a newer Liquiflux on GitHub? Not in a
      // store build or on Apple's platforms (selfUpdates): the store updates the app, and
      // Samsung's TVs install nothing else.
      if (selfUpdates) _updateCheck = Timer(const Duration(seconds: 20), () => unawaited(app.updater.checkInBackground()));
      Notifier.instance.onAction = _onNotification;
      unawaited(Probe.atHome(context, openTitle: (key) => push(ItemDest(key))));
      // "Who's watching?" as Liquiflux opens, when asked for (it closes itself without a Home).
      // Settings are still loading on the first frame, so this waits for them.
      _whenLoaded(app, () {
        if (mounted && app.settings.plexReady && app.settings.askProfile) unawaited(_profiles(atStart: true));
      });
    });
    if (isTv) FocusManager.instance.addListener(_focusMoved);
    playerHandoff.addListener(_fromPlayer);
    if (usesTvPlayer) {
      NetworkWatch.instance.online.addListener(_networkChanged);
      NetworkWatch.instance.start();
    }
  }

  /// Runs [then] once the saved settings have loaded (straight away if they have).
  void _whenLoaded(AppState app, VoidCallback then) {
    if (app.loaded) return then();
    void check() {
      if (!app.loaded) return;
      app.removeListener(check);
      then();
    }

    app.addListener(check);
  }

  bool _networkPopup = false;

  /// Samsung TVs: the network went or came back. While it's gone a popup says so (the player
  /// closes itself first, see PlayerPage); once it's back the popup closes and Plex and Seerr
  /// are asked again straight away instead of at their next retry.
  void _networkChanged() {
    if (!mounted) return;
    final app = AppScope.read(context);
    if (NetworkWatch.instance.online.value) {
      app.networkBack();
      return;
    }
    if (_networkPopup) return;
    _networkPopup = true;
    // After the player's own route has gone, so the popup isn't what it pops.
    Timer(const Duration(milliseconds: 400), () async {
      if (!mounted || NetworkWatch.instance.online.value) {
        _networkPopup = false;
        return;
      }
      await showNetworkLost(context);
      _networkPopup = false;
    });
  }

  void _fromPlayer() {
    final d = playerHandoff.value;
    if (d == null) return;
    playerHandoff.value = null;
    push(d);
  }

  Timer? _refocus;

  /// On a TV something must always have focus. When the focused control goes away with its
  /// page (Back from search results to Home), Flutter leaves focus on a scope with nothing in
  /// it, where the D-pad either does nothing or jumps far down the page. Then the page on top
  /// takes focus again, at its first control.
  void _focusMoved() {
    _refocus?.cancel();
    if (!_lost) return;
    _refocus = Timer(const Duration(milliseconds: 400), () {
      // Not while the player or a dialog covers the shell.
      if (mounted && _lost && (ModalRoute.of(context)?.isCurrent ?? true)) _toPage();
    });
  }

  bool get _lost {
    final p = FocusManager.instance.primaryFocus;
    return p == null || (p is FocusScopeNode && p.focusedChild == null);
  }

  @override
  void dispose() {
    if (isTv) FocusManager.instance.removeListener(_focusMoved);
    _plainBackdrop.dispose();
    playerHandoff.removeListener(_fromPlayer);
    NetworkWatch.instance.online.removeListener(_networkChanged);
    _refocus?.cancel();
    _readySub?.cancel();
    _inviteSub?.cancel();
    _roomSub?.cancel();
    _updateSub?.cancel();
    _updateCheck?.cancel();
    Notifier.instance.onAction = null;
    _searchFocus.dispose();
    _searchButton.dispose();
    _welcome.dispose();
    super.dispose();
  }

  /// A request just landed: a card in the app, and a system toast too when Liquiflux
  /// isn't the window you're looking at.
  Future<void> _ready(RequestRow r) async {
    setState(
      () => _toasts
        ..removeWhere((t) => t is RequestRow && t.request.id == r.request.id)
        ..add(r),
    );
    final focused = !isDesktop || await windowManager.isFocused();
    if (focused || !mounted) return;
    final key = await AppScope.read(context).ratingKeyFor(r);
    final m = r.request.media;
    final kind = r.details?.isTv == true ? 'series' : 'movie';
    await Notifier.instance.ready(
      title: '${r.title} is ready to watch',
      body: 'The $kind you asked for is in your Plex library now.',
      payload: key != null ? 'play:$key' : 'open:${m?.mediaType ?? 'movie'}:${m?.tmdbId ?? 0}',
      posterUrl: r.details?.posterUrl(size: 'w185'),
    );
  }

  void _dismiss(Object t) => setState(() => _toasts.remove(t));

  /// The launch check found a newer Liquiflux.
  void _updateFound(UpdateInfo info) {
    if (!mounted) return;
    setState(
      () => _toasts
        ..removeWhere((t) => t is UpdateInfo)
        ..add(info),
    );
  }

  /// A friend asked us into a Watch Together room.
  Future<void> _invited(TogetherRoom room) async {
    final app = AppScope.read(context);
    final wt = app.watchTogether;
    final here = wt.playableHere(room);
    final item = here && room.ratingKey != null ? await app.plex?.metadata(room.ratingKey!).catchError((Object _) => null) : null;
    if (!mounted) return;
    final invite = _Invite(room, item);
    setState(
      () => _toasts
        ..removeWhere((t) => t is _Invite && t.room.id == room.id)
        ..add(invite),
    );
    final focused = !isDesktop || await windowManager.isFocused();
    if (focused || !mounted) return;
    final thumb = item?.thumb;
    await Notifier.instance.ready(
      title: '${room.createdBy?.title ?? 'A friend'} invited you to Watch Together',
      body: here ? room.title : '${room.title}. It’s on a Plex server Liquiflux isn’t connected to.',
      payload: 'join:${room.id}',
      posterUrl: thumb == null ? null : app.plex?.imageUrl(thumb, width: 200, height: 300),
      action: here ? 'Join' : 'Open',
    );
  }

  /// A Watch Together room (by code) is playing [item]: swap the player over to it, or open
  /// one. The room says where everyone is, so nothing asks about resuming.
  void _roomTitle(PlexItem item) {
    if (!mounted) return;
    final playing = AppScope.read(context).openParty.session;
    if (playing != null) return playing.onPlay(item);
    unawaited(openPlayer(context, (_) => PlayerPage(item: item, resume: false, choose: false)));
  }

  Future<void> _join(_Invite invite) async {
    _dismiss(invite);
    final wt = AppScope.read(context).watchTogether;
    final item = invite.item;
    if (item == null) return;
    if (await wt.join(invite.room)) {
      if (mounted) await playTitle(context, item);
    } else if (mounted && wt.error != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(wt.error!)));
    }
  }

  Future<void> _playReady(RequestRow r) async {
    _dismiss(r);
    final key = await AppScope.read(context).ratingKeyFor(r);
    if (!mounted) return;
    if (key == null) return _openReady(r);
    await _playKey(key);
  }

  void _openReady(RequestRow r) {
    _dismiss(r);
    final m = r.request.media;
    if (m != null) push(SeerrDest(m.mediaType, m.tmdbId));
  }

  Future<void> _playKey(String key) async {
    final plex = AppScope.read(context).plex;
    if (plex == null) return;
    try {
      final item = await plex.metadata(key);
      if (item != null && mounted) await playTitle(context, item);
    } catch (e) {
      debugPrint('ready play: $e');
      if (mounted) push(ItemDest(key));
    }
  }

  /// Play (or a click) on a system toast: bring the window forward and do it.
  Future<void> _onNotification(String payload) async {
    if (isDesktop) {
      await windowManager.show();
      await windowManager.focus();
    }
    final action = parseToastPayload(payload);
    if (!mounted || action == null) return;
    switch (action.kind) {
      case 'play':
        _toasts.removeWhere((t) => t is RequestRow && t.request.media?.ratingKey == action.id);
        setState(() {});
        await _playKey(action.id);
      case 'join':
        // Only a room we were actually invited to (and still show) can be joined this way.
        final invite = _toasts.whereType<_Invite>().where((t) => t.room.id == action.id).firstOrNull;
        if (invite != null) await _join(invite);
      case 'open':
        push(SeerrDest(action.mediaType!, int.parse(action.id)));
    }
  }

  /// On a TV a card takes the remote's focus as it comes in (the arrows can't reach the corner
  /// from a page), unless the player or a popup is over the pages or a text field is in use.
  bool get _cardTakesFocus {
    if (!isTv || !(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final p = FocusManager.instance.primaryFocus?.context;
    return p == null || p.widget is! EditableText;
  }

  Widget _toast(Object t) {
    final takeFocus = _cardTakesFocus;
    if (t is UpdateInfo) {
      final updater = AppScope.read(context).updater;
      return NoticeToast(
        eyebrow: 'UPDATE',
        icon: LucideIcons.download,
        title: '$appName ${t.version} is out',
        body: updater.canInstall ? 'Update now, or any time from Settings > Advanced.' : 'See what’s new and download it from GitHub.',
        primary: updater.canInstall ? 'Update' : 'What’s New',
        primaryIcon: updater.canInstall ? LucideIcons.download : LucideIcons.externalLink,
        onPrimary: () {
          _dismiss(t);
          if (updater.canInstall) {
            go(const SettingsDest(update: true));
          } else {
            unawaited(openExternal(t.pageUrl));
          }
        },
        secondary: 'Not Now',
        onSecondary: () {
          _dismiss(t);
          unawaited(updater.skip(t.version));
        },
        // Back or the X is a "Not Now" too; only timing out unseen brings it back next launch.
        onClose: () {
          _dismiss(t);
          unawaited(updater.skip(t.version));
        },
        onDismiss: () => _dismiss(t),
        takeFocus: takeFocus,
        // Longer on a TV, where the remote has further to go to reach it.
        lifetime: Duration(seconds: isTv ? 40 : 20),
      );
    }
    if (t is RequestRow) {
      final d = t.details;
      return NoticeToast(
        eyebrow: 'READY TO WATCH',
        icon: LucideIcons.circleCheck,
        title: t.title,
        body: 'The ${d?.isTv == true ? 'series' : 'movie'} you asked for is in your library now.',
        poster: d?.posterUrl(size: 'w185'),
        art: d?.backdropUrl(size: 'w300'),
        primary: 'Play',
        onPrimary: () => _playReady(t),
        secondary: 'Details',
        onSecondary: () => _openReady(t),
        onDismiss: () => _dismiss(t),
        takeFocus: takeFocus,
        // Longer on a TV, where it's read from across the room.
        lifetime: Duration(seconds: isTv ? 20 : 12),
      );
    }
    final invite = t as _Invite;
    final plex = AppScope.read(context).plex;
    final item = invite.item;
    final who = invite.room.createdBy?.title ?? 'A friend';
    return NoticeToast(
      eyebrow: 'WATCH TOGETHER',
      icon: LucideIcons.usersRound,
      title: invite.room.title,
      body: item != null ? '$who wants to watch this with you, in step.' : '$who invited you, but it’s on a Plex server Liquiflux isn’t connected to. Join from an app signed in to that server.',
      poster: item == null ? null : plex?.imageUrl(item.thumb, width: 200, height: 300),
      art: item == null ? null : plex?.imageUrl(item.art ?? item.thumb, width: 400, height: 225),
      primary: 'Join',
      primaryIcon: LucideIcons.logIn,
      onPrimary: item == null ? null : () => _join(invite),
      secondary: item == null ? null : 'Details',
      onSecondary: item == null
          ? null
          : () {
              _dismiss(invite);
              push(ItemDest(item.ratingKey));
            },
      onDismiss: () => _dismiss(invite),
        takeFocus: takeFocus,
      lifetime: const Duration(seconds: 45),
    );
  }

  /// Home (and empty Search, which shows its banner) runs to the top edge, as do title pages in Frosted
  /// Glass, under their banner; other pages leave room for the floating search and window buttons.
  Widget _pageFor(Dest d) => d is HomeDest || d is CollectionDest || (d is SearchDest && d.query.trim().isEmpty)
      ? _page(d)
      : Builder(
          // On a phone or tablet the search strip sits below the status bar, and pages below that.
          builder: (context) => (d is ItemDest || d is SeerrDest) && context.fx.glass
              ? _page(d)
              : Padding(
            padding: EdgeInsets.only(
              top: pageTop(context),
              left: d is TrendingDest || d is MoodsDest || d is CollectionsDest || d is TvCollectionsDest || d is ChannelsDest || ConsoleDensity.compactOf(context) ? 0 : Space.space4,
            ),
            child: _page(d),
          ),
        );

  Widget _page(Dest d) => switch (d) {
    HomeDest() => const HomePage(),
    TrendingDest() => const TrendingPage(),
    MoodsDest() => const MoodsPage(),
    ChannelsDest() => const ChannelsPage(),
    CollectionsDest() => const CollectionsPage(),
    // The Samsung store build has no TV Networks page (AppState.tvNetworks).
    TvCollectionsDest() || TvCollectionDest() when !AppScope.read(context).tvNetworks => const HomePage(),
    TvCollectionsDest() => const TvCollectionsPage(),
    TvCollectionDest(:final id) => TvCollectionPage(key: ValueKey('tv:$id'), id: id),
    CollectionDest(:final franchise) => CollectionPage(key: ValueKey(franchise.key), franchise: franchise),
    LibraryDest(:final sectionKey) => LibraryPage(key: ValueKey(sectionKey), sectionKey: sectionKey),
    SearchDest(:final query) => SearchPage(key: ValueKey(query), query: query),
    RequestsDest() => const RequestsPage(),
    SettingsDest(:final update) => SettingsPage(key: ValueKey('settings:$update'), update: update),
    ItemDest(:final ratingKey) => ItemPage(key: ValueKey(ratingKey), ratingKey: ratingKey),
    SeerrDest(:final mediaType, :final tmdbId) => SeerrTitlePage(key: ValueKey('$mediaType:$tmdbId'), mediaType: mediaType, tmdbId: tmdbId),
    PersonDest() => PersonPage(key: ValueKey('person:${d.name}'), person: d),
  };

  Route<void> _route(Dest d) => PageRouteBuilder(
    settings: RouteSettings(arguments: d),
    transitionDuration: const Duration(milliseconds: 150),
    pageBuilder: (_, _, _) => _pageFor(d),
    transitionsBuilder: (_, a, _, child) => FadeTransition(
      opacity: CurvedAnimation(parent: a, curve: Curves.easeOut),
      child: child,
    ),
  );

  /// The page search results were opened from, for Back to return to on a TV.
  Dest? _fromSearch;

  void go(Dest d) {
    if (isTouch && _inMore(d)) {
      _openFromMore(d);
      return;
    }
    _reset(d);
  }

  /// [d] as the only page, as a rail or bottom-bar tab is.
  void _reset(Dest d) {
    _beforeMore = null;
    _belowMore = null;
    if (d is SearchDest && _top is! SearchDest) _fromSearch = _top;
    if (d is! SearchDest) _fromSearch = null;
    setState(() => _top = d);
    if (d is! SearchDest) _search.clear();
    _nav.currentState?.pushAndRemoveUntil(_route(d), (_) => false);
  }

  /// The pages a phone or tablet opens from the More sheet. More is a menu, not a place, so
  /// they open over the page they were picked on and Back (or the iOS edge swipe) returns
  /// there. As tabs, Back from them went straight out of the app (issue #64).
  static bool _inMore(Dest d) => d is TrendingDest || d is TvCollectionsDest || d is MoodsDest || d is ChannelsDest || d is RequestsDest || d is SettingsDest;

  /// The tab shown before the first More page opened, and the route under that page.
  Dest? _beforeMore;
  Route<dynamic>? _belowMore;

  void _openFromMore(Dest d) {
    final nav = _nav.currentState;
    if (nav == null) return;
    // The search box empties while a More page shows; Back to the results puts the words back
    // ([_popped]). Where the search started is kept for Back from the results after that.
    _search.clear();
    final below = _belowMore;
    if (below != null && below.isActive) {
      // One More page at a time: a second one takes the first one's place (and anything
      // opened from it), so Back still returns to where More was first opened.
      nav.pushAndRemoveUntil(_route(d), (r) => identical(r, below));
    } else {
      _beforeMore = _top;
      _belowMore = _topRoute;
      nav.push(_route(d));
    }
    setState(() => _top = d);
  }

  /// The inner navigator's top route, kept by [_TopTracker].
  Route<dynamic>? _topRoute;

  void _routeOnTop(Route<dynamic>? r) {
    _topRoute = r;
    final args = r?.settings.arguments;
    final plain = isTouch && args is Dest && _inMore(args);
    // Navigator changes can come mid-build; the backdrop follows on the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_topRoute, r)) _plainBackdrop.value = plain;
    });
  }

  /// Back down to the page under the More pages: its tab is the current one again.
  void _popped(Route<dynamic>? to) {
    if (to == null || !identical(to, _belowMore)) return;
    final before = _beforeMore;
    _beforeMore = null;
    _belowMore = null;
    if (before == null || !mounted) return;
    if (before is SearchDest) _search.text = before.query;
    setState(() => _top = before);
  }

  void push(Dest d) => _nav.currentState?.push(_route(d));

  /// The Plex Home's profiles; after a switch every page starts again from Home, as the new
  /// user's Continue Watching, watched marks and recommendations differ.
  Future<void> _profiles({bool atStart = false}) async {
    final switched = await showProfiles(context, atStart: atStart);
    if (!mounted || !switched) return;
    // A mini player was the last user's: it stops, saving their place.
    PlayerDock.instance.close();
    go(const HomeDest());
    if (isTv) _claimFocus();
  }

  void back() => _nav.currentState?.maybePop();

  /// Esc, the remote's Back button and Android's system back: leave search, then step back
  /// through pages, then (on a TV, phone or tablet) return Home, then (on a TV) to the top of
  /// Home. False when there's nothing left to go back to.
  bool _backPressed() {
    if (_rail.currentState?.hasFocus ?? false) {
      _toPage();
      return true;
    }
    if (_searchFocus.hasFocus) {
      // On a TV, back to the search button rather than to nothing.
      isTv ? _searchButton.requestFocus() : _searchFocus.unfocus();
      return true;
    }
    if (_searchButton.hasFocus) {
      _toPage();
      return true;
    }
    final nav = _nav.currentState;
    if (nav != null && nav.canPop()) {
      nav.maybePop();
      return true;
    }
    // TVs, phones and tablets: Back from search results returns to the page the search
    // started on, and Back from any other page goes Home before it leaves the app. Phones
    // used to leave from any tab (issue #64). Plain Dart, so the same on every Android
    // version, with the Back key, the buttons bar or the gesture.
    final stepsHome = isTv || isTouch;
    if (stepsHome && _top is SearchDest && _fromSearch != null && _fromSearch is! HomeDest) {
      _reset(_fromSearch!);
      if (isTv) _claimFocus();
      return true;
    }
    if (stepsHome && _top is! HomeDest) {
      _reset(const HomeDest());
      if (isTv) _claimFocus();
      return true;
    }
    if (isTv && _backToTop()) return true;
    return false;
  }

  /// Back while browsing Home's rows on a TV: up to the top of Home, on its first control, as
  /// TV apps do. It used to leave the app straight away. Back again from there leaves.
  bool _backToTop() {
    final ctx = _pages.current?.subtreeContext;
    final p = FocusManager.instance.primaryFocus;
    if (ctx == null || !ctx.mounted || p == null || p.context == null) return false;
    final scope = FocusScope.of(ctx);
    if (!p.ancestors.contains(scope)) return false;
    final list = Scrollable.maybeOf(p.context!, axis: Axis.vertical);
    if (list == null || list.position.pixels <= 0) {
      final first = _firstIn(scope);
      if (first == null || first == p) return false;
      first.requestFocus();
      return true;
    }
    list.position.animateTo(0, duration: const Duration(milliseconds: 350), curve: Curves.easeOutCubic).then((_) {
      if (mounted && scope.hasFocus) _firstIn(scope)?.requestFocus();
    });
    return true;
  }

  /// After Back to Home on a TV: the new page takes focus at its first control, wherever focus
  /// was left. On the Shield, Back from some search results left focus on something unseen
  /// below the spotlight (Down then jumped far down the page), which neither the page's own
  /// first-focus pass nor [_focusMoved] caught. Logs where focus was, to find out what it was.
  void _claimFocus() {
    for (final ms in const [350, 1000, 2000]) {
      Timer(Duration(milliseconds: ms), () {
        final ctx = _pages.current?.subtreeContext;
        if (!mounted || ctx == null || !ctx.mounted) return;
        // Someone already went to the rail or search.
        if ((_rail.currentState?.hasFocus ?? false) || _searchFocus.hasFocus || _searchButton.hasFocus) return;
        final scope = FocusScope.of(ctx);
        final p = FocusManager.instance.primaryFocus;
        final mine = p != null && p != scope && p.context?.mounted == true && p.ancestors.contains(scope) && p.rect.top >= 0 && p.rect.bottom <= MediaQuery.sizeOf(context).height;
        String where(FocusNode? n) {
          if (n == null) return 'none';
          final r = n.rect;
          final label = n.context?.mounted == true ? n.context!.findAncestorWidgetOfExactType<Semantics>()?.properties.label : 'unmounted';
          return '${n.runtimeType} "$label" (${r.left.round()},${r.top.round()} ${r.width.round()}x${r.height.round()}) in page: ${n.ancestors.contains(scope)}';
        }
        final first = mine ? null : _firstIn(scope);
        debugPrint('focus after back ${ms}ms: ${where(p)}${mine ? ', on page' : ', claimed for ${where(first)}'}');
        first?.requestFocus();
      });
    }
  }

  /// From the rail back to the page, where focus was before.
  void _toPage() {
    // Before sign-in there is no Navigator, only the welcome page: focus its first control.
    // Without this, focus that reached the search pill (or got lost) on a TV had nowhere to go,
    // and the remote was stuck there (seen on Fire TV, 1.0.17).
    if (_welcome.context?.mounted == true) {
      (_firstIn(_welcome) ?? _welcome).requestFocus();
      return;
    }
    final ctx = _pages.current?.subtreeContext;
    if (ctx == null) return;
    final scope = FocusScope.of(ctx);
    scope.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focusFirst(scope));
  }

  /// [_toPage] when the page has a control to focus; false (and focus left alone) when it has
  /// none, such as Home with nothing loaded yet.
  bool _toPageIfAny() {
    final FocusScopeNode scope;
    if (_welcome.context?.mounted == true) {
      scope = _welcome;
    } else {
      final ctx = _pages.current?.subtreeContext;
      if (ctx == null || !ctx.mounted) return false;
      scope = FocusScope.of(ctx);
    }
    if (_firstIn(scope) == null) return false;
    _toPage();
    return true;
  }

  /// Up from the top of a page or the rail: the search pill.
  void _toSearch() => (isTv ? _searchButton : _searchFocus).requestFocus();

  /// The bottom bar's Search: the cursor in the search field, so the keyboard comes up.
  void _touchSearch() {
    _searchFocus.requestFocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.show');
  }

  /// Back from the top of Home leaves the app on Android, like any TV app. On an Apple TV,
  /// Menu there goes to the Home screen, as in every Apple TV app (tvOS keeps the app
  /// suspended where it was; there's no exit() on tvOS). A Samsung TV asks first (Samsung's
  /// Return key policy): only Yes closes the app. An LG TV asks too.
  void _back() {
    if (PlayerDock.enabled && PlayerDock.instance.back()) return;
    if (_backPressed()) return;
    if (Platform.isAndroid || isTvOS) unawaited(_leaveApp());
    if (isTizen || isWebOS) unawaited(_askToLeave());
  }

  bool _leaving = false;
  bool _asking = false;

  Future<void> _askToLeave() async {
    if (_asking || _leaving) return;
    _asking = true;
    final yes = await confirmExit(context);
    _asking = false;
    if (yes && mounted) await _leaveApp();
  }

  /// Lets go of every mpv player (a Spotlight trailer, a player still closing) before the
  /// activity finishes: one left open crashed natively in libmpv once Dart was gone. On a
  /// Samsung TV, SystemNavigator.pop is the app's exit() (ui_app_exit in flutter-tizen); on
  /// an Apple TV, flutter-tvos's goes to the Home screen and leaves the app suspended.
  Future<void> _leaveApp() async {
    if (_leaving) return;
    _leaving = true;
    await LivePlayers.releaseAll();
    debugPrint('leaving the app');
    await SystemNavigator.pop();
    _leaving = false;
  }

  void _submitSearch(String q) {
    if (q.trim().isEmpty) return;
    // On a TV the results take focus once they load.
    if (isTv) _searchFocus.unfocus();
    go(SearchDest(q.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final needsSetup = app.loaded && !app.settings.plexReady;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Shortcuts(
        shortcuts: {
          const SingleActivator(LogicalKeyboardKey.keyF, control: true): const _FocusSearchIntent(),
          const SingleActivator(LogicalKeyboardKey.slash): const _SlashSearchIntent(),
          for (final a in backActivators) a: const _BackIntent(),
        },
        child: Actions(
          actions: {
            _FocusSearchIntent: CallbackAction<_FocusSearchIntent>(onInvoke: (_) => _searchFocus.requestFocus()),
            _SlashSearchIntent: _SlashSearchAction(_searchFocus),
            _BackIntent: CallbackAction<_BackIntent>(
              onInvoke: (_) {
                // On a phone or tablet, something over the shell (Who's watching?, a sheet) while
                // the focus stayed on the page below: the Back key closes that, not the page. It
                // used to step the page back, and from a tab leave the app (issue #64). TVs and
                // desktops are left as they were (there the focus moves into what opens).
                final route = ModalRoute.of(context);
                if (isTouch && route != null && !route.isCurrent) {
                  unawaited(Navigator.of(context).maybePop());
                  return null;
                }
                _back();
                return null;
              },
            ),
          },
          child: ShellNav(
            go: go,
            push: push,
            back: back,
            child: BackdropScope(
              controller: _backdrop,
              child: Scaffold(
                body: BackdropGroup(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ListenableBuilder(
                        listenable: Listenable.merge([_backdrop, _plainBackdrop]),
                        builder: (_, _) => AmbientBackdrop(imageUrl: _plainBackdrop.value ? null : _backdrop.url),
                      ),
                      !app.loaded
                          ? const SizedBox()
                          : needsSetup
                          ? Padding(
                              // A phone or tablet has no logo bar over the welcome page (its own
                              // logo is the big one), only the status bar to keep clear of.
                              padding: isTouch ? touchSides(context).copyWith(top: MediaQuery.paddingOf(context).top + Space.space2) : const EdgeInsets.only(top: _chromeHeight),
                              child: _WelcomeFocus(scope: _welcome, child: const SettingsPage(welcome: true)),
                            )
                          : Padding(
                              // Pages end above the bottom bar on a phone or tablet, and keep clear
                              // of the camera housing and rounded corners on their side.
                              padding: isTouch ? touchSides(context).copyWith(bottom: MediaQuery.viewInsetsOf(context).bottom > 0 ? 0 : touchBarHeight + MediaQuery.paddingOf(context).bottom) : EdgeInsets.only(left: _docked(context) ? _railWidth : 0),
                              child: Actions(
                              // Left from the edge of a page opens the rail; Up from its top goes to search.
                              actions: {DirectionalFocusIntent: _EdgeAction(left: () => _rail.currentState?.enter(), up: _toSearch, empty: _toPageIfAny)},
                              child: FocusTraversalGroup(
                                policy: TvTraversalPolicy(),
                                child: BackSwipe(
                                  enabled: iosBackSwipe,
                                  canGoBack: () => _nav.currentState?.canPop() ?? false,
                                  onBack: back,
                                  child: Navigator(
                                  key: _nav,
                                  routeDirectionalTraversalEdgeBehavior: TraversalEdgeBehavior.stop,
                                  onGenerateInitialRoutes: (_, _) => [_route(_top)],
                                  observers: [
                                    pageRoutes,
                                    pageStack,
                                    _TopTracker(
                                      (d) {
                                        if (d.railId.isNotEmpty && d.railId != _top.railId) setState(() => _top = d);
                                      },
                                      onRoute: _routeOnTop,
                                      onPopTo: _popped,
                                    ),
                                    _pages,
                                  ],
                                ),
                                ),
                              ),
                            ),
                            ),
                      // No bar: search and the window buttons float over the page.
                      Positioned(
                        left: 0,
                        right: 0,
                        top: 0,
                        // No search before sign-in: there's nothing to search yet, and on a TV the pill was a
                        // focus trap above the welcome page.
                        child: _TopChrome(search: _search, searchFocus: _searchFocus, searchButton: _searchButton, onSearch: _submitSearch, toPage: _toPage, showSearch: !needsSetup, showLogo: !needsSetup, onLogo: () => go(const HomeDest())),
                      ),
                      if (_toasts.isNotEmpty)
                        Positioned(
                          right: isTouch ? Space.space3 : Space.space6,
                          left: ConsoleDensity.compactOf(context) ? Space.space3 : null,
                          bottom: isTouch ? touchBarHeight + MediaQuery.paddingOf(context).bottom + Space.space3 : Space.space6,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              // Keyed on the row itself, so a newcomer doesn't restart the others.
                              for (final t in _toasts.reversed.take(3))
                                Padding(
                                  key: ValueKey(switch (t) {
                                    RequestRow r => 'ready:${r.request.id}',
                                    UpdateInfo u => 'update:${u.version}',
                                    _ => 'invite:${(t as _Invite).room.id}',
                                  }),
                                  padding: const EdgeInsets.only(top: Space.space3),
                                  child: TweenAnimationBuilder<double>(
                                    tween: Tween(begin: 0, end: 1),
                                    duration: const Duration(milliseconds: 420),
                                    curve: Curves.easeOutCubic,
                                    builder: (_, v, child) => Opacity(
                                      opacity: v,
                                      child: Transform.translate(offset: Offset(60 * (1 - v), 0), child: child),
                                    ),
                                    child: _toast(t),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      // Like a system tab bar, it stays behind the keyboard while you type.
                      if (!needsSetup && isTouch && MediaQuery.viewInsetsOf(context).bottom == 0)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: TouchBar(app: app, current: _top.railId, go: go, search: _touchSearch, profiles: _profiles),
                        ),
                      if (!needsSetup && !isTouch)
                        Positioned(
                          left: 0,
                          top: 0,
                          bottom: 0,
                          child: _Rail(key: _rail, app: app, current: _top.railId, go: go, leave: _toPage, toSearch: _toSearch, profiles: _profiles),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The welcome (sign-in) page's focus scope. On a TV it makes sure one of its controls has
/// focus once it is on screen, as [_PageFocus] does for routed pages: the Sign In button's
/// autofocus alone wasn't always enough (Fire TV).
class _WelcomeFocus extends StatefulWidget {
  const _WelcomeFocus({required this.scope, required this.child});
  final FocusScopeNode scope;
  final Widget child;

  @override
  State<_WelcomeFocus> createState() => _WelcomeFocusState();
}

class _WelcomeFocusState extends State<_WelcomeFocus> {
  final _timers = <Timer>[];

  @override
  void initState() {
    super.initState();
    if (!isTv) return;
    for (final ms in const [200, 700, 1500, 3000]) {
      _timers.add(Timer(Duration(milliseconds: ms), () {
        if (!mounted) return;
        final p = FocusManager.instance.primaryFocus;
        // Something on the page already has focus (the user may have moved): leave it.
        if (p != null && p != widget.scope && p.ancestors.contains(widget.scope)) return;
        // A dialog or another route has focus: leave it too.
        if (p != null && !(ModalRoute.of(context)?.isCurrent ?? true)) return;
        (_firstIn(widget.scope) ?? widget.scope).requestFocus();
      }));
    }
  }

  @override
  void dispose() {
    for (final t in _timers) {
      t.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FocusScope(node: widget.scope, child: widget.child);
}

/// "/" jumps to search, except while typing, when it's just a slash (a server address, "AC/DC").
class _SlashSearchIntent extends Intent {
  const _SlashSearchIntent();
}

class _SlashSearchAction extends Action<_SlashSearchIntent> {
  _SlashSearchAction(this.node);
  final FocusNode node;

  @override
  bool isEnabled(_SlashSearchIntent intent) => FocusManager.instance.primaryFocus?.context?.findAncestorStateOfType<EditableTextState>() == null;

  @override
  Object? invoke(_SlashSearchIntent intent) {
    node.requestFocus();
    return null;
  }
}

class _FocusSearchIntent extends Intent {
  const _FocusSearchIntent();
}

class _LeaveRailIntent extends Intent {
  const _LeaveRailIntent();
}

class _BackIntent extends Intent {
  const _BackIntent();
}

/// Keeps the rail highlight right when the user goes back.
/// The first control on a page, in reading order.
///
/// The topmost control on screen (leftmost of a row), not Flutter's first focus: that returns
/// whatever the page last had focused, which after Back to Home on the Shield was sometimes a
/// card far down the page, so claiming focus "at the first control" landed it there again.
FocusNode? _firstIn(FocusScopeNode scope) {
  final ctx = scope.context;
  if (ctx == null) return null;
  final height = MediaQuery.maybeSizeOf(ctx)?.height ?? double.infinity;
  FocusNode? best;
  for (final n in scope.traversalDescendants) {
    if (n is FocusScopeNode || n.context?.mounted != true) continue;
    final r = n.rect;
    if (r.isEmpty || r.bottom <= 0 || r.right <= 0 || r.top >= height) continue;
    if (best == null || _above(r, best.rect)) best = n;
  }
  if (best != null) return best;
  final policy = FocusTraversalGroup.maybeOf(ctx) ?? ReadingOrderTraversalPolicy();
  final first = policy.findFirstFocus(scope);
  return first == scope ? null : first;
}

/// The page's main action ([MainAction]) when one is on screen: the first control inside
/// one, reading down the screen. Null when the page marks none.
FocusNode? _mainIn(FocusScopeNode scope) {
  final ctx = scope.context;
  if (ctx == null) return null;
  final height = MediaQuery.maybeSizeOf(ctx)?.height ?? double.infinity;
  FocusNode? best;
  for (final n in scope.traversalDescendants) {
    final c = n.context;
    if (n is FocusScopeNode || c == null || !c.mounted || !n.canRequestFocus) continue;
    final r = n.rect;
    if (r.isEmpty || r.bottom <= 0 || r.right <= 0 || r.top >= height) continue;
    if (best != null && !_above(r, best.rect)) continue;
    if (c.findAncestorWidgetOfExactType<MainAction>() != null) best = n;
  }
  return best;
}

/// [a] comes before [b] reading down the screen: higher up, or level with it and further left.
bool _above(Rect a, Rect b) => (a.top - b.top).abs() > 16 ? a.top < b.top : a.left < b.left;

/// Focuses the page's main action, or else its first control, when nothing in [scope] has
/// focus yet.
void _focusFirst(FocusScopeNode scope) {
  if (scope.focusedChild != null) return;
  _autoFocused = _mainIn(scope) ?? _firstIn(scope);
  _autoFocused?.requestFocus();
}

/// The control the app last put focus on by itself (not the user), so a page that loads its
/// main action later may still move focus there while nobody has pressed anything.
FocusNode? _autoFocused;

/// Keeps track of the page on top. On a TV something must always have focus, or the remote
/// does nothing visible, so each new page focuses its first control once it has loaded (pages
/// that load data get a few tries).
class _PageFocus extends NavigatorObserver {
  ModalRoute<dynamic>? current;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is ModalRoute) current = route;
    _settle(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute is ModalRoute) current = previousRoute;
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route == current && previousRoute is ModalRoute) current = previousRoute;
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute is ModalRoute && oldRoute == current) current = newRoute;
    if (newRoute != null) _settle(newRoute);
  }

  void _settle(Route<dynamic> route) {
    if (!isTv || route is! ModalRoute) return;
    FocusNode? picked;
    // From the first frames on: a press before the page had focus only gave it focus, and
    // felt ignored (seen on the Shield right after launch).
    for (final ms in const [20, 60, 120, 200, 700, 1500, 3000, 5000]) {
      Timer(Duration(milliseconds: ms), () {
        final ctx = route.subtreeContext;
        if (!route.isCurrent || ctx == null || !ctx.mounted) return;
        final scope = FocusScope.of(ctx);
        final primary = FocusManager.instance.primaryFocus;
        // Still on the control we picked (nobody has pressed anything): pick again, as the
        // page may have loaded something better placed since.
        if (primary != null && (primary == picked || primary == _autoFocused) && primary.ancestors.contains(scope)) {
          picked = _mainIn(scope) ?? _firstIn(scope) ?? primary;
          _autoFocused = picked;
          picked!.requestFocus();
          return;
        }
        // Leave the rail and search alone if the user has gone there meanwhile.
        if (primary != null && primary is! FocusScopeNode && !primary.ancestors.contains(scope)) return;
        if (scope.focusedChild != null && scope.focusedChild!.context?.mounted == true) return;
        picked = _mainIn(scope) ?? _firstIn(scope);
        _autoFocused = picked;
        picked?.requestFocus();
      });
    }
  }
}

/// Arrow keys and the D-pad as usual, but Left with nothing further left opens the rail, and
/// Up with nothing further up goes to search.
class _EdgeAction extends DirectionalFocusAction {
  _EdgeAction({required this.left, required this.up, required this.empty});
  final VoidCallback left;
  final VoidCallback up;

  /// Focuses the page's first control; false when the page has none.
  final bool Function() empty;

  @override
  void invoke(DirectionalFocusIntent intent) {
    final node = FocusManager.instance.primaryFocus;
    if (node == null) return;
    if (intent.ignoreTextFields && node.context?.widget is EditableText) return;
    // Nothing on the page has focus (it went with a page that closed): any arrow picks its
    // first control, rather than whatever lies furthest that way.
    if (node is FocusScopeNode && node.focusedChild == null) {
      // A page with nothing to focus yet (Home while Plex can't be reached) still lets Left
      // open the rail and Up reach search, so Settings is never out of reach.
      if (empty()) return;
      if (intent.direction == TraversalDirection.left) left();
      if (intent.direction == TraversalDirection.up) up();
      return;
    }
    final moved = node.focusInDirection(intent.direction);
    if (!moved && intent.direction == TraversalDirection.left) left();
    if (!moved && intent.direction == TraversalDirection.up) up();
  }
}

class _TopTracker extends NavigatorObserver {
  _TopTracker(this.onTop, {required this.onRoute, required this.onPopTo});
  final void Function(Dest) onTop;

  /// The route now on top, after every change.
  final void Function(Route<dynamic>?) onRoute;

  /// A pop uncovered this route.
  final void Function(Route<dynamic>?) onPopTo;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => onRoute(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null && newRoute.isCurrent) onRoute(newRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && previousRoute.isCurrent) onRoute(previousRoute);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    onRoute(previousRoute);
    final d = previousRoute?.settings.arguments;
    if (d is Dest) WidgetsBinding.instance.addPostFrameCallback((_) => onTop(d));
    WidgetsBinding.instance.addPostFrameCallback((_) => onPopTo(previousRoute));
  }
}

/// Height of the floating strip at the top: drag area, search and window buttons.
const _chromeHeight = chromeHeight;

class _TopChrome extends StatelessWidget {
  const _TopChrome({required this.search, required this.searchFocus, required this.searchButton, required this.onSearch, required this.toPage, this.showSearch = true, this.showLogo = true, this.onLogo});
  final bool showSearch;

  /// The small logo at the left on a phone or tablet: not over the welcome page, which has
  /// its own big one there.
  final bool showLogo;

  /// The logo at the left on a phone or tablet goes Home.
  final VoidCallback? onLogo;
  final TextEditingController search;
  final FocusNode searchFocus;
  final FocusNode searchButton;
  final ValueChanged<String> onSearch;
  final VoidCallback toPage;

  @override
  Widget build(BuildContext context) => isTouch ? _touch(context) : SizedBox(
    height: _chromeHeight + 28,
    child: Stack(
      children: [
        // A soft shade keeps the buttons readable over bright art without drawing a bar.
        if (Theme.of(context).brightness == Brightness.dark)
          const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x66000000), Color(0x00000000)]),
              ),
              child: SizedBox.expand(),
            ),
          ),
        SizedBox(
          height: _chromeHeight,
          child: Row(
            children: [
              Expanded(child: customTitleBar ? const DragToMoveArea(child: SizedBox.expand()) : const SizedBox()),
              if (showSearch) _SearchBox(controller: search, focus: searchFocus, button: searchButton, onSubmit: onSearch, toPage: toPage),
              const SizedBox(width: Space.space3),
              if (customTitleBar) const WindowButtons(height: _chromeHeight) else const SizedBox(width: Space.space3),
            ],
          ),
        ),
      ],
    ),
  );
}

extension on _TopChrome {
  /// Phones and tablets: below the status bar, the logo (Home) at the left and the search
  /// field across the rest (the whole width on a phone).
  Widget _touch(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    final sides = touchSides(context);
    final compact = ConsoleDensity.compactOf(context);
    final height = top + _chromeHeight + 28;
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          // Darkest under the status bar, so the clock and battery stay readable over a
          // title or poster scrolled up beneath them.
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black.withValues(alpha: 0.85), Colors.black.withValues(alpha: 0.6), Colors.black.withValues(alpha: 0)],
                  stops: [0, top / height, 1],
                ),
              ),
              child: const SizedBox.expand(),
            ),
          ),
          Padding(
            padding: sides.copyWith(top: top + 6),
            child: SizedBox(
              height: _chromeHeight - 6,
              child: Row(
                children: [
                  const SizedBox(width: Space.space4),
                  if (showLogo) ...[
                    GestureDetector(
                      onTap: onLogo,
                      behavior: HitTestBehavior.opaque,
                      child: const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: ConsoleLogo(height: 24, ink: LogoInk.white)),
                    ),
                    const SizedBox(width: Space.space4),
                  ],
                  const Spacer(),
                  if (this.showSearch) Flexible(flex: compact ? 6 : 1, child: _SearchBox(controller: search, focus: searchFocus, button: searchButton, onSubmit: onSearch, toPage: toPage, fill: true)),
                  const SizedBox(width: Space.space4),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Frosted, see-through search pill; it widens while you type. On a TV it is a button first:
/// the D-pad stops on it (outlined, not typing yet), Select opens the keyboard, Down goes back
/// to the page.
class _SearchBox extends StatelessWidget {
  const _SearchBox({required this.controller, required this.focus, required this.button, required this.onSubmit, required this.toPage, this.fill = false});

  /// Takes the width it's given (phones and tablets) instead of its own.
  final bool fill;
  final TextEditingController controller;
  final FocusNode focus;
  final FocusNode button;
  final ValueChanged<String> onSubmit;
  final VoidCallback toPage;

  @override
  Widget build(BuildContext context) {
    final box = _pill(context);
    if (!isTv) return box;
    return FocusPanel(
      onEdge: (d) {
        if (d == TraversalDirection.down) toPage();
      },
      child: Focusable(
        focusNode: button,
        semanticLabel: 'Search',
        onTap: isTvOS ? () => unawaited(_appleTvKeyboard()) : focus.requestFocus,
        builder: (_, _, _) => box,
      ),
    );
  }

  /// Apple TV: tvOS's own keyboard, opened by the liquiflux_tvos plugin, instead of the
  /// field's. Through flutter-tvos's keyboard the text reached the field only after the
  /// keyboard's Search key had come and gone, so nothing was searched until Back. The plugin
  /// hands back the text as the keyboard closes; it's put in the box and searched.
  Future<void> _appleTvKeyboard() async {
    String? text;
    try {
      text = await const MethodChannel('liquiflux/tvos').invokeMethod<String>('keyboard', {'text': controller.text, 'placeholder': 'Search movies and shows'});
    } catch (e) {
      debugPrint('tvos keyboard: $e');
      focus.requestFocus();
      return;
    }
    if (text == null) return;
    controller.text = text;
    if (text.trim().isNotEmpty) onSubmit(text);
  }

  Widget _pill(BuildContext context) {
    final c = context.c;
    final fx = context.fx;
    return ListenableBuilder(
      listenable: Listenable.merge([focus, button]),
      builder: (context, _) {
        final on = focus.hasFocus || button.hasPrimaryFocus;
        final pill = AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          width: fill ? null : (on ? 360 : 260),
          constraints: fill ? BoxConstraints(maxWidth: on ? 480 : 360) : null,
          height: fill ? 36 : 32,
          padding: const EdgeInsets.symmetric(horizontal: Space.space3),
          decoration: BoxDecoration(
            color: on ? Colors.black.withValues(alpha: 0.55) : Colors.black.withValues(alpha: 0.28),
            borderRadius: BorderRadius.circular(Radii.radiusFull),
            border: Border.all(color: on ? c.primary : Colors.white.withValues(alpha: 0.16)),
          ),
          child: Row(
            children: [
              Icon(LucideIcons.search, size: 16, color: Colors.white.withValues(alpha: on ? 0.9 : 0.7)),
              const SizedBox(width: Space.space2),
              Expanded(
                child: _tvKeys(
                  TextField(
                  controller: controller,
                  focusNode: focus,
                  onSubmitted: onSubmit,
                  textInputAction: TextInputAction.search,
                  style: ConsoleText.body.copyWith(color: Colors.white),
                  cursorColor: c.primary,
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'Search movies and shows',
                    hintStyle: ConsoleText.body.copyWith(color: Colors.white.withValues(alpha: 0.6)),
                    contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  ),
                ),
                ),
              ),
              // Not on a TV: the pill is one button there, and the remote's Back clears.
              if (!isTv) ClearTextButton(controller: controller, color: Colors.white.withValues(alpha: 0.7), size: fill ? 18 : 16),
            ],
          ),
        );
        // The whole pill counts as the field: a tap on its icon or edge (aiming for the text to
        // place the cursor) doesn't close the keyboard on a phone (see [KeyboardDismiss]).
        if (!fx.glass) return TextFieldTapRegion(child: pill);
        return TextFieldTapRegion(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(Radii.radiusFull),
            child: BackdropFilter.grouped(filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16), child: pill),
          ),
        );
      },
    );
  }

  /// On a TV, Enter or Select while typing searches: the keyboard (or the phone-remote bridge)
  /// may send a plain Enter rather than its Search action. Space stays a space: the search
  /// pill's button would take it as a press otherwise, and the keyboard never saw it.
  Widget _tvKeys(Widget field) {
    if (!isTv) return field;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): DoNothingAndStopPropagationTextIntent(),
        SingleActivator(LogicalKeyboardKey.enter): _SubmitSearchIntent(),
        SingleActivator(LogicalKeyboardKey.numpadEnter): _SubmitSearchIntent(),
        SingleActivator(LogicalKeyboardKey.select): _SubmitSearchIntent(),
      },
      child: Actions(
        actions: {
          _SubmitSearchIntent: CallbackAction<_SubmitSearchIntent>(
            onInvoke: (_) {
              if (controller.text.trim().isNotEmpty) onSubmit(controller.text);
              return null;
            },
          ),
        },
        child: field,
      ),
    );
  }
}

class _SubmitSearchIntent extends Intent {
  const _SubmitSearchIntent();
}

/// Minimise / maximise / close for the custom Windows title bar.
/// Wider than the design system's 44px rail so the icons read at a glance.
const _railWidth = 64.0;

/// On a computer with room for it the rail stays on screen beside the page; TVs, phones,
/// tablets and narrow windows keep the pop-out.
bool _docked(BuildContext context) => !isTv && !isTouch && MediaQuery.sizeOf(context).width >= 900;

/// The sidebar hides off the left edge and slides in when the pointer reaches the edge
/// (or keyboard / remote focus moves into it), over the page rather than beside it.
class _Rail extends StatefulWidget {
  const _Rail({super.key, required this.app, required this.current, required this.go, required this.leave, required this.toSearch, required this.profiles});
  final AppState app;

  /// Opens "Who's watching?".
  final VoidCallback profiles;
  final String current;
  final void Function(Dest) go;

  /// Back to the page (Right or Back from the rail).
  final VoidCallback leave;

  /// Up from the top of the rail.
  final VoidCallback toSearch;

  @override
  State<_Rail> createState() => _RailState();
}

class _RailState extends State<_Rail> with SingleTickerProviderStateMixin {
  bool _open = false;

  /// The edge tab pulses for the first 3 seconds after launch, so it gets noticed.
  late final _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
  Timer? _pulseEnd;

  @override
  void initState() {
    super.initState();
    Intro.ended.value ? _startPulse() : Intro.ended.addListener(_startPulse);
  }

  /// After the logo intro, which would hide it.
  void _startPulse() {
    Intro.ended.removeListener(_startPulse);
    if (!mounted || _pulseEnd != null || !widget.app.settings.sidebarPulse) return;
    unawaited(_pulse.repeat(reverse: true));
    _pulseEnd = Timer(const Duration(seconds: 3), () => _pulse.animateTo(0, duration: const Duration(milliseconds: 250)));
  }
  bool _focused = false;
  Timer? _close;
  final _nodes = <String, FocusNode>{};
  FocusNode _node(String id) => _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'rail:$id'));

  bool get hasFocus => _focused;

  /// Opens the rail with the current page's button focused (from the D-pad).
  void enter() {
    _show();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final n = _nodes[widget.current] ?? _node('home');
      if (mounted) n.requestFocus();
    });
  }

  void _show() {
    _close?.cancel();
    if (!_open) setState(() => _open = true);
  }

  void _hideSoon() {
    _close?.cancel();
    _close = Timer(const Duration(milliseconds: 450), () {
      if (mounted && !_focused) setState(() => _open = false);
    });
  }

  @override
  void dispose() {
    _close?.cancel();
    Intro.ended.removeListener(_startPulse);
    _pulseEnd?.cancel();
    _pulse.dispose();
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  void _go(Dest d) {
    widget.go(d);
    _hideSoon();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final app = widget.app;
    final docked = _docked(context);
    final open = _open || docked;
    Widget item(String id, IconData icon, String label, Dest d, {int badge = 0, bool alert = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.space1),
      child: Focusable(
        onTap: () => _go(d),
        focusNode: _node(id),
        semanticLabel: label,
        // Ringed whenever it has focus: Flutter's focus highlight didn't show in the rail on the Shield.
        builder: (context, hover, focus) => ListenableBuilder(
          listenable: _node(id),
          builder: (context, _) {
            final ring = focus || _node(id).hasPrimaryFocus;
            return _RailTip(
              label: label,
              show: open && (hover || ring),
              child: _RailIcon(icon: icon, on: widget.current == id, hover: hover, focus: ring, badge: badge, alert: alert),
            );
          },
        ),
      ),
    );
    // A button that does something rather than going somewhere.
    Widget action(String id, IconData icon, String label, VoidCallback onTap) => Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.space1),
      child: Focusable(
        onTap: () {
          onTap();
          _hideSoon();
        },
        focusNode: _node(id),
        semanticLabel: label,
        builder: (context, hover, focus) => ListenableBuilder(
          listenable: _node(id),
          builder: (context, _) {
            final ring = focus || _node(id).hasPrimaryFocus;
            return _RailTip(
              label: label,
              show: open && (hover || ring),
              child: _RailIcon(icon: icon, on: false, hover: hover, focus: ring),
            );
          },
        ),
      ),
    );
    // Who's watching: their avatar, which opens the Plex Home's profiles.
    Widget profile() {
      final who = app.profile;
      final label = who == null ? 'Switch Profile' : 'Watching as ${who.name}. Switch Profile';
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.space1),
        child: Focusable(
            onTap: () {
              _hideSoon();
              widget.profiles();
            },
            focusNode: _node('profile'),
            semanticLabel: label,
            builder: (context, hover, focus) => ListenableBuilder(
              listenable: _node('profile'),
              builder: (context, _) {
                final ring = focus || _node('profile').hasPrimaryFocus;
                return _RailTip(
                  label: 'Switch Profile',
                  detail: who?.name,
                  show: open && (hover || ring),
                  child: SizedBox(
                    width: _railWidth,
                    height: 44,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: ring ? c.primary : (hover ? c.border300 : Colors.transparent), width: 2),
                        ),
                        child: who == null ? const Icon(LucideIcons.usersRound, size: 24) : ProfileAvatar(user: who, size: 34),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
      );
    }

    Widget rule() => Container(
      width: 24,
      height: 1,
      color: c.border200,
      margin: const EdgeInsets.symmetric(vertical: Space.space2),
    );
    final fx = context.fx;
    final dark = Theme.of(context).brightness == Brightness.dark;
    // The main group sits in the middle of the rail; Settings is on its own at the bottom.
    final main = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        item('home', LucideIcons.house, 'Home', const HomeDest()),
        // Trending and Requests come from Seerr: without one set up they'd only say so. On the
        // Samsung build Trending waits until Seerr is signed in and answering.
        if (app.trendingShown && app.sidebarShows('trending')) item('trending', LucideIcons.flame, 'Trending', const TrendingDest()),
        if (app.sidebarShows('collections')) item('collections', LucideIcons.layers, 'Collections', const CollectionsDest()),
        // Not in the Samsung store build (AppState.tvNetworks).
        if (app.tvNetworks && app.sidebarShows('tv-networks')) item('tv-networks', LucideIcons.satelliteDish, 'TV Networks', const TvCollectionsDest()),
        if (app.sidebarShows('moods')) item('moods', LucideIcons.sparkles, 'Moods', const MoodsDest()),
        if (app.sidebarShows('shuffle')) action('shuffle', LucideIcons.shuffle, 'Shuffle Play', () => showShuffle(context)),
        if (app.sidebarShows('channels')) item('channels', LucideIcons.radioTower, 'Channels', const ChannelsDest()),
        if (app.sidebarSections.isNotEmpty) rule(),
        for (final s in app.sidebarSections) item('library:${s.key}', s.type == 'show' ? LucideIcons.tv : LucideIcons.clapperboard, s.title, LibraryDest(s.key)),
        if (app.settings.seerrReady) ...[
          rule(),
          item('requests', LucideIcons.download, 'Requests', const RequestsDest(), badge: app.activeRequestCount),
        ],
      ],
    );
    final panel = Container(
      width: _railWidth,
      decoration: BoxDecoration(
        color: fx.glass ? (dark ? Colors.black.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.35)) : c.surface050.withValues(alpha: 0.92),
        border: Border(right: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
      ),
      padding: const EdgeInsets.only(top: Space.space3, bottom: Space.space3),
      child: Column(
        children: [
          SizedBox(
            height: 52,
            child: Center(
              child: Focusable(
                onTap: () => _go(const HomeDest()),
                focusNode: _node('logo'),
                semanticLabel: 'Home',
                builder: (_, hover, focus) => ListenableBuilder(
                  listenable: _node('logo'),
                  builder: (_, _) {
                    final ring = focus || _node('logo').hasPrimaryFocus;
                    return _RailTip(
                      label: 'Home',
                      show: open && (hover || ring),
                      child: Container(
                        padding: const EdgeInsets.all(Space.space1),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(Radii.radiusLg),
                          border: Border.all(color: ring ? c.primary : Colors.transparent, width: 2),
                        ),
                        child: const ConsoleLogo(height: 26),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          Expanded(
            child: Center(child: SingleChildScrollView(child: main)),
          ),
          if ((app.homeList?.length ?? 0) > 1) profile(),
          item('settings', LucideIcons.settings, 'Settings', const SettingsDest(), alert: app.plexConn == Conn.failed),
        ],
      ),
    );
    return Focus(
      skipTraversal: true,
      onFocusChange: (f) {
        _focused = f;
        f ? _show() : _hideSoon();
      },
      child: MouseRegion(
        onEnter: (_) => _show(),
        onExit: (_) => _hideSoon(),
        hitTestBehavior: HitTestBehavior.translucent,
        // While hidden, only a thin strip at the edge listens for the pointer.
        child: SizedBox(
          width: open ? _railWidth : 14,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              // A tab at the edge says the rail is there, in the colour opposite the backdrop
              // art's so it stands out on any page.
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                child: Center(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 200),
                    opacity: open ? 0 : 1,
                    child: ListenableBuilder(
                      listenable: Listenable.merge([BackdropScope.maybeOf(context), _pulse]),
                      builder: (context, _) => ArtTint(
                        url: BackdropScope.maybeOf(context)?.url,
                        fallback: c.primary,
                        builder: (context, art) {
                          final tint = art == c.primary ? art : ArtColor.lift(ArtColor.rotate(art, 180));
                          final v = _pulse.value;
                          return Transform.scale(
                            scale: 1 + 0.3 * v,
                            alignment: Alignment.centerLeft,
                            child: Container(
                              width: 14,
                              height: 56,
                              decoration: BoxDecoration(
                                color: tint.withValues(alpha: 0.9),
                                borderRadius: const BorderRadius.horizontal(right: Radius.circular(8)),
                                boxShadow: [BoxShadow(color: tint.withValues(alpha: 0.5 + 0.4 * v), blurRadius: 12 + 18 * v)],
                              ),
                              child: const Icon(LucideIcons.chevronRight, size: 14, color: Colors.white),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
              AnimatedPositioned(
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                left: open ? 0 : -_railWidth - 8,
                top: 0,
                bottom: 0,
                width: _railWidth,
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 220),
                  opacity: open ? 1 : 0,
                  // On a TV the hidden rail stays out of the D-pad's way until Left opens it.
                  child: ExcludeFocus(
                    excluding: isTv && !open,
                    child: Shortcuts(
                      shortcuts: const {SingleActivator(LogicalKeyboardKey.arrowRight): _LeaveRailIntent()},
                      child: Actions(
                        actions: {_LeaveRailIntent: CallbackAction<_LeaveRailIntent>(onInvoke: (_) => widget.leave())},
                        // Down from Settings stays on Settings, rather than leaving for the page below.
                        child: FocusPanel(
                          onEdge: (d) {
                            if (d == TraversalDirection.up) widget.toSearch();
                          },
                          child: FocusTraversalGroup(policy: TvTraversalPolicy(), child: _frost(context, panel)),
                        ),
                      ),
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
}

/// The name of a rail button, in a small label just right of the rail, while the button has
/// D-pad / keyboard focus or the pointer is over it.
///
/// It lives in the page's overlay, pinned to the button, so the rail's frosted clip can't cut
/// it off and it sits over the page. It never takes the pointer or focus.
class _RailTip extends StatefulWidget {
  const _RailTip({required this.label, required this.show, required this.child, this.detail});
  final String label;

  /// A quieter second line, e.g. who's watching.
  final String? detail;
  final bool show;
  final Widget child;

  @override
  State<_RailTip> createState() => _RailTipState();
}

class _RailTipState extends State<_RailTip> {
  final _link = LayerLink();
  final _tip = OverlayPortalController();

  @override
  void initState() {
    super.initState();
    _tip.show();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _tip,
        overlayChildBuilder: (context) => Align(
          alignment: Alignment.topLeft,
          child: CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            // Centred on the button's row, starting just past the rail's right edge.
            targetAnchor: Alignment.centerLeft,
            followerAnchor: Alignment.centerLeft,
            offset: const Offset(_railWidth + Space.space2, 0),
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: AnimatedOpacity(
                  opacity: widget.show ? 1 : 0,
                  duration: Duration(milliseconds: widget.show ? 140 : 90),
                  child: AnimatedSlide(
                    offset: widget.show ? Offset.zero : const Offset(-0.06, 0),
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    child: Container(
                      key: ValueKey('rail-tip:${widget.label}'),
                      constraints: const BoxConstraints(maxWidth: 260),
                      padding: const EdgeInsets.symmetric(horizontal: Space.space3, vertical: 6),
                      decoration: BoxDecoration(
                        color: dark ? c.surface200 : c.surface000,
                        borderRadius: BorderRadius.circular(Radii.radiusMd),
                        border: Border.all(color: c.border200),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: dark ? 0.5 : 0.18), blurRadius: 12, offset: const Offset(0, 3))],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: ConsoleText.bodyStrong.copyWith(color: c.text100)),
                          if (widget.detail != null)
                            Text(widget.detail!, maxLines: 1, overflow: TextOverflow.ellipsis, style: ConsoleText.caption.copyWith(color: c.text300)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

/// A rail button: a soft glow and an accent bar mark where you are.
class _RailIcon extends StatelessWidget {
  const _RailIcon({required this.icon, required this.on, required this.hover, required this.focus, this.badge = 0, this.alert = false});
  final int badge;

  /// A red dot, e.g. Settings when Plex can't be reached.
  final bool alert;
  final IconData icon;
  final bool on;
  final bool hover;
  final bool focus;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ink = Theme.of(context).brightness == Brightness.dark ? Colors.white : c.text100;
    return SizedBox(
      width: _railWidth,
      height: 44,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            left: 0,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              width: 3,
              height: on ? 24 : 0,
              decoration: BoxDecoration(
                color: c.primary,
                borderRadius: const BorderRadius.horizontal(right: Radius.circular(3)),
                boxShadow: [if (on) BoxShadow(color: c.primary.withValues(alpha: 0.7), blurRadius: 10)],
              ),
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(Radii.radiusLg),
              color: on ? c.primaryTint : (hover ? c.surface200 : Colors.transparent),
              border: focus ? Border.all(color: c.primary, width: 2) : null,
              boxShadow: [if (on) BoxShadow(color: c.primary.withValues(alpha: 0.25), blurRadius: 16)],
            ),
            child: AnimatedScale(
              scale: hover && !on ? 1.08 : 1,
              duration: const Duration(milliseconds: 150),
              child: Icon(icon, size: 24, color: on ? c.primary : (hover ? ink : ink.withValues(alpha: 0.75))),
            ),
          ),
          if (badge > 0 || alert)
            Positioned(
              right: 10,
              top: 4,
              child: Container(
                constraints: const BoxConstraints(minWidth: 16),
                height: 16,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(color: alert ? c.dangerFill : c.primaryFill, borderRadius: BorderRadius.circular(Radii.radiusFull)),
                child: Center(
                  child: Text(
                    alert ? '!' : '$badge',
                    style: ConsoleText.caption.copyWith(fontSize: 10, fontWeight: FontWeight.w600, color: c.onPrimary, height: 1),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Blurs the backdrop behind window chrome when glass is on.
Widget _frost(BuildContext context, Widget child) {
  final fx = context.fx;
  if (!fx.glass) return child;
  return ClipRect(
    child: BackdropFilter.grouped(
      filter: ImageFilter.blur(sigmaX: fx.blur, sigmaY: fx.blur),
      child: child,
    ),
  );
}

/// Used by pages that need the platform for copy.
bool get isWindows => Platform.isWindows;

/// A Watch Together invitation, with the title when it's on our server.
class _Invite {
  _Invite(this.room, this.item);
  final TogetherRoom room;
  final PlexItem? item;
}
