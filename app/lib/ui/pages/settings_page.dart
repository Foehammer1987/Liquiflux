import 'dart:async';
import 'dart:io' show Platform;

import 'package:console_core/console_core.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_info.dart';
import '../../platform.dart';
import '../../services/display_match.dart';
import '../../services/links.dart';
import '../../services/settings_store.dart';
import '../../state/app_state.dart';
import '../../state/scope.dart';
import '../back_key.dart';
import '../common.dart';
import '../nav.dart';
import '../player/player_dock.dart';
import '../profiles.dart';
import '../settings/focus_handle.dart';
import '../settings/licenses_view.dart';
import '../settings/plex_link_code.dart';
import '../settings/qr_view.dart';
import '../settings/settings_field.dart';
import '../settings/tracking_panel.dart';
import '../settings/updates_panel.dart';
import '../shell.dart' show isWindows;
import '../tv_focus.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.welcome = false, this.update = false});
  final bool welcome;

  /// Open on Advanced and start the update (the update card's Update).
  final bool update;
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _plexUrl = TextEditingController();
  final _plexToken = TextEditingController();
  final _seerrUrl = TextEditingController();
  final _seerrKey = TextEditingController();
  final _trakt = TextEditingController();
  final _region = TextEditingController();
  final _riptide = TextEditingController();
  String? _discoveryMsg;
  String? _riptideMsg;
  bool _savingRiptide = false;
  String? _advancedMsg;
  bool _usePlexLogin = true;
  bool _manualPlex = false;
  bool _savingPlex = false;
  bool _savingSeerr = false;
  String? _plexMsg;
  Tone _plexTone = Tone.neutral;
  String? _seerrMsg;
  Tone _seerrTone = Tone.neutral;

  set _plexStatus((String, Tone) r) {
    _plexMsg = r.$1;
    _plexTone = r.$2;
  }

  set _seerrStatus((String, Tone) r) {
    _seerrMsg = r.$1;
    _seerrTone = r.$2;
  }

  // Sign in with Plex
  bool _signingIn = false;
  bool _cancelSignIn = false;
  List<PlexServerResource>? _servers;

  // The TV's link code: shown while [_linking], with [_tick] counting down its time left.
  bool _linking = false;
  PlexPin? _pin;
  bool _codeExpired = false;
  Timer? _tick;

  /// Bumped by each sign-in, a new code or Cancel, so an older sign-in still polling
  /// knows to stop and leave the page alone.
  int _attempt = 0;

  // Where the remote's focus goes as the sign-in controls come and go on a TV.
  final _signInFocus = FocusHandle();
  final _linkFocus = FocusHandle();
  final _serverFocus = FocusHandle();

  // A TV's layout: the categories down the left, each with its own focus node so Left from
  // the settings can come back to the one that's open, and the settings beside them.
  final _categoryNodes = {for (final t in _Tab.values) t: FocusNode(debugLabel: 'Settings category ${t.label}')};
  final _paneFocus = FocusHandle();
  final _paneScroll = ScrollController();

  /// The setting that had focus when Left went back to the categories.
  FocusNode? _leftFrom;

  late _Tab _tab = widget.update ? _Tab.advanced : _Tab.general;
  final _mpv = TextEditingController();

  bool _seeded = false;

  @override
  void dispose() {
    for (final c in [_plexUrl, _plexToken, _seerrUrl, _seerrKey, _trakt, _region, _riptide, _mpv]) {
      c.dispose();
    }
    _tick?.cancel();
    for (final h in [_signInFocus, _linkFocus, _serverFocus, _paneFocus]) {
      h.dispose();
    }
    for (final n in _categoryNodes.values) {
      n.dispose();
    }
    _paneScroll.dispose();
    _sectionScroll.dispose();
    super.dispose();
  }

  /// Fills the fields once from what's saved; later rebuilds leave the user's edits alone.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_seeded) return;
    _seeded = true;
    final s = AppScope.read(context).settings;
    if (_plexUrl.text.isEmpty) _plexUrl.text = s.plexUrl;
    if (_trakt.text.isEmpty) _trakt.text = s.traktClientId;
    if (_region.text.isEmpty) _region.text = s.region;
    if (_riptide.text.isEmpty) _riptide.text = s.riptideUrl;
    if (_seerrUrl.text.isEmpty) _seerrUrl.text = s.seerrUrl;
    _usePlexLogin = s.seerrApiKey.isEmpty && s.seerrUsePlexLogin;
    if (_mpv.text.isEmpty) _mpv.text = s.playback.mpvOptions;
  }

  /// Signing in with a code for plex.tv/link on a computer or phone (Use a Link Code), as a
  /// TV always does: handy when the browser is on another device.
  bool _withCode = false;

  /// The link-code sign-in: always on a TV, and on request elsewhere.
  bool get _codeFlow => isTv || _withCode;

  /// Signs in with Plex. On a desktop the user approves in the browser; a TV may have no
  /// browser, so it shows a short code to enter at plex.tv/link on a phone or computer
  /// ([code] asks for that anywhere).
  Future<void> _signIn({bool code = false}) async {
    final app = AppScope.read(context);
    _withCode = code;
    final auth = PlexAuth(clientId: app.settings.clientId, product: appName);
    final attempt = ++_attempt;
    bool current() => mounted && attempt == _attempt;
    final firstCode = !_linking;
    setState(() {
      _signingIn = true;
      _cancelSignIn = false;
      if (_codeFlow) {
        _linking = true;
        _pin = null;
        _codeExpired = false;
        _plexMsg = null;
      } else {
        _plexStatus = ('Approve $appName in the browser window that just opened', Tone.neutral);
      }
    });
    if (_codeFlow && firstCode) _linkFocus.focus();
    try {
      final pin = await auth.createPin(strong: !_codeFlow);
      if (!current()) return;
      var timeout = const Duration(minutes: 5);
      if (_codeFlow) {
        timeout = pin.expiresAt?.difference(DateTime.now()) ?? const Duration(minutes: 15);
        setState(() => _pin = pin);
        _tick?.cancel();
        _tick = Timer.periodic(const Duration(seconds: 1), (_) {
          if (mounted) setState(() {});
        });
      } else {
        await openExternal(auth.authUrl(pin));
      }
      final token = await auth.waitForToken(pin, timeout: timeout, cancelled: () => _cancelSignIn || !current());
      if (!current()) return;
      if (token == null && _codeFlow && !_cancelSignIn) {
        // The code ran out: leave it up, crossed out, next to Get a New Code.
        _tick?.cancel();
        setState(() {
          _codeExpired = true;
          _signingIn = false;
        });
        return;
      }
      if (token == null) throw 'Sign-in was cancelled or timed out';
      if (_codeFlow) _endLink(status: ('Signed in. Finding your servers', Tone.neutral));
      _accountToken = token;
      final servers = await auth.servers(token);
      if (servers.isEmpty) throw 'No Plex servers found on this account';
      if (!current()) return;
      setState(() {
        _servers = servers..sort((a, b) => (b.owned ? 1 : 0).compareTo(a.owned ? 1 : 0));
        _plexStatus = (servers.length == 1 ? 'Connecting to ${servers.first.name}' : 'Choose a server', Tone.neutral);
      });
      if (servers.length == 1) {
        await _useServer(servers.first);
      } else if (isTv) {
        _serverFocus.focus();
      }
    } catch (e) {
      if (!current()) return;
      if (_codeFlow) {
        _endLink(status: (errorText(e), Tone.danger));
      } else {
        setState(() => _plexStatus = (errorText(e), Tone.danger));
      }
    } finally {
      auth.close();
      if (current() && !_codeExpired) setState(() => _signingIn = false);
    }
  }

  /// Puts the TV's link code away and hands the remote back to the sign-in button. Any
  /// sign-in still waiting on the old code gives up.
  void _endLink({(String, Tone)? status}) {
    _tick?.cancel();
    _withCode = false;
    setState(() {
      _linking = false;
      _pin = null;
      _codeExpired = false;
      _plexMsg = status?.$1;
      _plexTone = status?.$2 ?? Tone.neutral;
    });
    _signInFocus.focus();
  }

  void _cancelLink() {
    _attempt++;
    _signingIn = false;
    _endLink();
  }

  /// The plex.tv token from the last sign-in on this page, kept with the server's own token
  /// so the Riptide server can check the account with plex.tv.
  String _accountToken = '';

  Future<void> _useServer(PlexServerResource s) async {
    final app = AppScope.read(context);
    setState(() => _plexStatus = ('Finding the best connection to ${s.name}', Tone.neutral));
    final probe = PlexAuth(clientId: app.settings.clientId, product: appName);
    final url = await probe.firstReachable(s).whenComplete(probe.close);
    if (!mounted) return;
    if (url == null) {
      setState(() => _plexStatus = ("Couldn't reach ${s.name}. Is it running and on this network?", Tone.danger));
      return;
    }
    _plexUrl.text = url;
    // A new sign-in starts as the account that signed in, not whichever Home user was in use.
    app.forgetHome();
    await app.update(app.settings.backToOwner().copyWith(plexUrl: url, plexToken: s.accessToken, plexAccountToken: _accountToken, plexServerName: s.name, plexMachineId: s.machineIdentifier));
    if (!mounted) return;
    setState(() {
      _servers = null;
      _plexStatus = app.plexConn == Conn.ok ? ('Connected to ${app.server?.name}', Tone.success) : (app.plexError ?? 'Could not connect', Tone.danger);
    });
    if (isTv) _signInFocus.focus();
  }

  /// [action], or nothing while [busy]. A TV keeps the button focusable (a greyed-out one
  /// would drop the remote's focus); elsewhere it greys out.
  VoidCallback? _unlessBusy(bool busy, VoidCallback action) => !busy ? action : (isTv ? () {} : null);

  Future<void> _saveManualPlex() async {
    final app = AppScope.read(context);
    final url = tidyServerUrl(_plexUrl.text);
    final problem = serverUrlProblem(url);
    if (problem != null) {
      setState(() => _plexStatus = (problem, Tone.danger));
      return;
    }
    _plexUrl.text = url;
    setState(() => _savingPlex = true);
    // A pasted token replaces the sign-in; whatever account token the old one came with no longer belongs to it.
    final pasted = _plexToken.text.trim();
    // A new address or token is learned afresh: the server's id is kept on the first launch that reaches it.
    final fresh = pasted.isNotEmpty || url != app.settings.plexUrl;
    if (pasted.isNotEmpty) app.forgetHome();
    await app.update((pasted.isNotEmpty ? app.settings.backToOwner() : app.settings).copyWith(plexUrl: url, plexToken: pasted.isNotEmpty ? pasted : null, plexAccountToken: pasted.isNotEmpty ? '' : null, plexMachineId: fresh ? '' : null));
    _plexToken.clear();
    if (!mounted) return;
    setState(() {
      _savingPlex = false;
      _plexStatus = app.plexConn == Conn.ok ? ('Connected to ${app.server?.name} (${app.server?.shortVersion})', Tone.success) : (app.plexError ?? 'Could not connect', Tone.danger);
    });
  }

  /// Turns Seerr on or off. Off keeps the address and sign-in for next time, but nothing
  /// asks Seerr anything and every row, page and button it adds goes away.
  Future<void> _setSeerr(AppState app, bool on) async {
    setState(() => _seerrMsg = null);
    await app.update(app.settings.copyWith(seerrEnabled: on));
  }

  Future<void> _saveRiptide() async {
    final app = AppScope.read(context);
    final riptide = _riptide.text.trim();
    if (riptide.isNotEmpty && !isWebUrl(riptide)) {
      setState(() => _riptideMsg = 'The Riptide server needs an http:// or https:// address');
      return;
    }
    setState(() => _savingRiptide = true);
    await app.setRiptide(url: riptide);
    var msg = riptide.isEmpty ? 'Saved. Add an address to use it' : 'Saved';
    final server = riptide.isEmpty || app.plex == null ? null : RiptideServer.shared(riptide, app.settings.riptideSignInToken);
    if (server != null) {
      if (mounted) setState(() => _riptideMsg = 'Checking Riptide...');
      try {
        msg = await server.check() ? 'Saved, signed in to Riptide' : (sendsCredentialsInClear(riptide) ? 'Saved, but Riptide outside your network needs https' : 'Saved (plain file server)');
      } on ApiException catch (e) {
        msg = 'Saved, but Riptide: ${e.message}';
      }
    }
    if (mounted) {
      setState(() {
        _savingRiptide = false;
        _riptideMsg = msg;
      });
    }
  }

  Future<void> _saveSeerr() async {
    final app = AppScope.read(context);
    final url = tidyServerUrl(_seerrUrl.text);
    final problem = serverUrlProblem(url);
    if (problem != null) {
      setState(() => _seerrStatus = (problem, Tone.danger));
      return;
    }
    _seerrUrl.text = url;
    setState(() => _savingSeerr = true);
    await app.update(app.settings.copyWith(seerrUrl: url, seerrApiKey: _usePlexLogin ? '' : (_seerrKey.text.trim().isNotEmpty ? _seerrKey.text.trim() : null), seerrUsePlexLogin: _usePlexLogin));
    _seerrKey.clear();
    if (!mounted) return;
    setState(() {
      _savingSeerr = false;
      _seerrStatus = app.seerrConn == Conn.ok ? ('Connected as ${app.seerrUser}', Tone.success) : (app.seerrError ?? 'Could not connect', Tone.danger);
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final c = context.c;
    final s = app.settings;
    if (isTv && !widget.welcome) return _tvLayout(app, c, s);
    if (isTouch && !widget.welcome) return _touchLayout(app, c, s);
    return PageBody(
      maxWidth: 760,
      padding: const EdgeInsets.all(Space.space6),
      children: [
        if (widget.welcome)
          Row(
            children: [
              const ConsoleLogo(height: 56, ink: LogoInk.blue),
              const SizedBox(width: Space.space4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Welcome', style: ConsoleText.display.copyWith(color: c.text100)),
                    Text('Sign in with Plex to get started. Add-ons like Seerr can be turned on in Settings later.', style: ConsoleText.body.copyWith(color: c.text200)),
                  ],
                ),
              ),
            ],
          )
        else ...[
          Text(
            'Settings',
            style: ConsoleText.display.copyWith(fontSize: 32, fontWeight: FontWeight.w800, color: c.text100),
          ),
          ConsoleSegmented<_Tab>(options: [for (final t in _Tab.values) if (t != _Tab.notifications || s.seerrEnabled) (t, t.label)], value: _tab, onChanged: (t) => setState(() => _tab = t)),
        ],
        if (widget.welcome)
          ..._general(app, c, s, welcome: true)
        else
          ..._tabContent(app, c, s),
      ],
    );
  }

  List<Widget> _tabContent(AppState app, ConsoleColors c, Settings s) => switch (_tab) {
    _Tab.general => _general(app, c, s),
    _Tab.playback => _playback(app, s.playback),
    _Tab.audio => _audioSubs(app, s.playback),
    _Tab.video => _video(app, s.playback),
    _Tab.appearance => [..._appearance(app, s), ..._sidebar(app)],
    _Tab.notifications => s.seerrEnabled ? _notifications(app, s) : const [],
    _Tab.tracking => [TrackingPanels(app: app)],
    _Tab.advanced => _advanced(app, c, s.playback),
  };

  /// Settings on a TV: the categories in a column on the left and the open one's settings in
  /// a single column beside it, so the remote only ever moves along one line. Up and Down
  /// walk the categories (the one in focus opens) or the settings; Right or Select enters
  /// the settings, Left comes back to the category, and Left again opens the rail.
  ///
  /// The tabs across the top wrapped onto two lines on a TV, and the settings' controls sat
  /// at the far right in different widths, so Down hopped from line to line and passed over
  /// most of them.
  Widget _tvLayout(AppState app, ConsoleColors c, Settings s) {
    final tabs = [
      for (final t in _Tab.values)
        if (t != _Tab.notifications || s.seerrEnabled) t,
    ];
    // Seerr was turned off while its Notifications were open.
    final open = tabs.contains(_tab) ? _tab : _Tab.general;
    // Back to the setting Left came from, or the first one.
    void enter() {
      final back = _leftFrom;
      back != null && _paneFocus.holds(back) ? back.requestFocus() : _paneFocus.focusNow();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.space6, Space.space6, Space.space6, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 248,
            child: FocusPanel(
              // Left and Up leave the column as they leave any page: to the rail, to search.
              onEdge: (d) => switch (d) {
                TraversalDirection.right => enter(),
                TraversalDirection.down => null,
                _ => Actions.maybeInvoke(context, DirectionalFocusIntent(d)),
              },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: Space.space3, bottom: Space.space4),
                    child: Text(
                      'Settings',
                      style: ConsoleText.display.copyWith(fontSize: 32, fontWeight: FontWeight.w800, color: c.text100),
                    ),
                  ),
                  for (final t in tabs)
                    _Category(
                      label: t.label,
                      open: t == open,
                      autofocus: t == open,
                      focusNode: _categoryNodes[t]!,
                      onFocus: () {
                        if (_tab == t) return;
                        setState(() => _tab = t);
                        _leftFrom = null;
                        if (_paneScroll.hasClients) _paneScroll.jumpTo(0);
                      },
                      onTap: enter,
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(width: Space.space6),
          Expanded(
            // Back inside the settings returns to their category, as Left does; Back again
            // from the categories is the shell's (Home). It used to go straight to Home.
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (_, e) {
                // Only built on a TV (see build), but this is TV behaviour, so say so.
                if (!isTv || !isBackPress(e)) return KeyEventResult.ignored;
                if (e is KeyDownEvent) {
                  _leftFrom = FocusManager.instance.primaryFocus;
                  _categoryNodes[open]!.requestFocus();
                }
                return KeyEventResult.handled;
              },
              child: FocusPanel(
                onEdge: (d) {
                  if (d != TraversalDirection.left) return;
                  _leftFrom = FocusManager.instance.primaryFocus;
                  _categoryNodes[open]!.requestFocus();
                },
                child: _paneFocus.wrap(
                  // The settings take focus without the page gliding each one to the middle:
                  // it stays still until focus nears its top or bottom ([FocusReveal]).
                  FocusTraversalGroup(
                    policy: TvTraversalPolicy(requestFocusCallback: _focusOnly),
                    child: FocusReveal(
                      child: PageBody(
                        maxWidth: 880,
                        controller: _paneScroll,
                        padding: const EdgeInsets.only(bottom: Space.space6),
                        children: (_tab == open ? _tabContent(app, c, s) : _general(app, c, s)),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The section open on a phone or tablet, or null for the list of sections (a phone only:
  /// a tablet always has one open beside the list).
  _Section? _section;
  final _sectionScroll = ScrollController();

  List<_Section> _sections(Settings s) => [
    for (final x in _Section.values)
      if (x != _Section.notifications || s.seerrEnabled) x,
  ];

  List<Widget> _sectionContent(_Section x, AppState app, ConsoleColors c, Settings s) => switch (x) {
    _Section.plex => [..._general(app, c, s, welcome: true), ..._plexHome(app, c, s), ..._account(app, c, s)],
    _Section.addons => _addons(app, c, s),
    _Section.tracking => [TrackingPanels(app: app)],
    _Section.playback => _playback(app, s.playback),
    _Section.audio => _audioSubs(app, s.playback),
    _Section.video => _video(app, s.playback),
    _Section.appearance => [..._appearance(app, s), ..._sidebar(app)],
    _Section.notifications => s.seerrEnabled ? _notifications(app, s) : const [],
    _Section.advanced => _advancedOnly(app, c, s.playback),
    _Section.about => _about(c),
  };

  /// What a section's line in the list says under its name: how it's set now where that fits
  /// in a few words, otherwise what's in it.
  String _summary(_Section x, AppState app, Settings s) => switch (x) {
    _Section.plex => !s.plexReady ? 'Not signed in' : app.profile != null ? '${_serverName(app, s)} · ${app.profile!.name}' : _serverName(app, s),
    _Section.addons => [
      'Seerr ${!s.seerrEnabled ? 'off' : app.seerrConn == Conn.ok ? 'on' : 'not connected'}',
      'Riptide ${s.riptideEnabled ? 'on' : 'off'}',
    ].join(' · '),
    _ => x.contents,
  };

  String _serverName(AppState app, Settings s) => s.plexServerName.isNotEmpty ? s.plexServerName : (app.server?.name ?? 'Plex');

  void _openSection(_Section x) {
    if (_sectionScroll.hasClients) _sectionScroll.jumpTo(0);
    setState(() => _section = x);
  }

  /// Settings on a phone or tablet. A phone lists the sections in groups, each line with how
  /// it's set now, and a section opens over the whole width; Back (the key, the gesture, the
  /// arrow at the top or the iOS edge swipe) returns to the list. A tablet keeps the list on
  /// the left with the open section beside it, as a TV does.
  ///
  /// The tabs across the top took three lines on a phone, and each setting's name was
  /// squeezed into whatever its control left over, so words broke in the middle (issue #67).
  Widget _touchLayout(AppState app, ConsoleColors c, Settings s) {
    final sections = _sections(s);
    final compact = ConsoleDensity.compactOf(context);
    final open = _section != null && sections.contains(_section) ? _section : null;
    if (!compact) {
      final shown = open ?? _Section.plex;
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 300,
            child: _sectionList(app, c, s, sections, selected: shown),
          ),
          Expanded(
            child: PageBody(
              key: ValueKey(shown),
              maxWidth: 760,
              controller: _sectionScroll,
              padding: const EdgeInsets.fromLTRB(Space.space2, Space.space6, Space.space6, Space.space6),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: Space.space1, top: 6),
                  child: Text(shown.label, style: ConsoleText.titleLg.copyWith(fontSize: 24, fontWeight: FontWeight.w800, color: c.text100)),
                ),
                ..._sectionContent(shown, app, c, s),
              ],
            ),
          ),
        ],
      );
    }
    return PopScope(
      // Back from a section goes to the list; from the list, the page goes as any page does.
      canPop: open == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _section != null) setState(() => _section = null);
      },
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 180),
        // Each page fills the screen from the top, however short it is.
        layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(
            position: Tween(begin: Offset(child.key == const ValueKey('list') ? -0.04 : 0.04, 0), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOut)),
            child: child,
          ),
        ),
        child: open == null
            ? KeyedSubtree(key: const ValueKey('list'), child: _sectionList(app, c, s, sections))
            : PageBody(
                key: ValueKey(open),
                controller: _sectionScroll,
                padding: const EdgeInsets.fromLTRB(Space.space4, Space.space3, Space.space4, Space.space6),
                children: [
                  _SectionTop(title: open.label, onBack: () => setState(() => _section = null)),
                  ..._sectionContent(open, app, c, s),
                ],
              ),
      ),
    );
  }

  /// The sections in their groups. On a tablet, [selected] is lit as the one beside the list.
  Widget _sectionList(AppState app, ConsoleColors c, Settings s, List<_Section> sections, {_Section? selected}) {
    final groups = <String, List<_Section>>{};
    for (final x in sections) {
      (groups[x.group] ??= []).add(x);
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(Space.space4, Space.space6, Space.space4, Space.space6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: Space.space1, bottom: Space.space2),
            child: Text('Settings', style: ConsoleText.display.copyWith(fontSize: 32, fontWeight: FontWeight.w800, color: c.text100)),
          ),
          for (final g in groups.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.space1, Space.space4, Space.space1, Space.space2),
              child: Text(g.key.toUpperCase(), style: ConsoleText.caption.copyWith(color: c.text300, fontWeight: FontWeight.w700, letterSpacing: 1.2)),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: c.surface100.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(Radii.radiusLg),
                border: Border.all(color: c.border100),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(Radii.radiusLg),
                child: Column(
                  children: [
                    for (final (i, x) in g.value.indexed)
                      _SectionLine(
                        section: x,
                        summary: _summary(x, app, s),
                        selected: x == selected,
                        divider: i < g.value.length - 1,
                        onTap: () => _openSection(x),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: Space.space4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.space1),
            child: Text('$appName $shownVersion', style: ConsoleText.caption.copyWith(color: c.text300)),
          ),
        ],
      ),
    );
  }

  static void _focusOnly(FocusNode node, {ScrollPositionAlignmentPolicy? alignmentPolicy, double? alignment, Duration? duration, Curve? curve}) => node.requestFocus();

  List<Widget> _general(AppState app, ConsoleColors c, Settings s, {bool welcome = false}) => [
    ConsolePanel(
      title: 'Plex Media Server',
      meta: app.plexConn == Conn.ok ? StatusDot(app.server?.name ?? 'Connected', tone: Tone.success, style: ConsoleText.small) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_codeFlow && _linking)
            _linkFocus.wrap(PlexLinkCode(code: _pin?.code, left: _pin?.expiresAt?.difference(DateTime.now()), expired: _codeExpired, onNewCode: () => _signIn(code: true), onCancel: _cancelLink))
          else
            _signInFocus.wrap(
              _wrap(
                spacing: Space.space2,
                [
                  ConsoleButton(
                    label: _signingIn ? 'Waiting for Plex' : (s.plexReady ? 'Sign In Again' : 'Sign In with Plex'),
                    kind: ButtonKind.primary,
                    // A remote needs focus somewhere to start; on a computer a focus ring on
                    // a page nobody has typed on yet looks like a glitch (Tab still gets here).
                    autofocus: widget.welcome && !isDesktop,
                    onPressed: _unlessBusy(_signingIn, _signIn),
                  ),
                  if (_signingIn && !isTv) ConsoleButton(label: 'Cancel', onPressed: () => setState(() => _cancelSignIn = true)),
                  // The browser may be on another device: a code for plex.tv/link, as on a TV.
                  if (!isTv && !_signingIn) ConsoleButton(label: 'Use a Link Code', kind: ButtonKind.tertiary, onPressed: () => unawaited(_signIn(code: true))),
                  ConsoleButton(label: _manualPlex ? 'Hide Manual Setup' : 'Enter Address Manually', kind: ButtonKind.tertiary, onPressed: () => setState(() => _manualPlex = !_manualPlex)),
                ],
              ),
            ),
          if (_plexMsg != null) ...[const SizedBox(height: Space.space3), StatusDot(_plexMsg!, tone: _plexTone)],
          if (!app.credentialsSaved) ...[
            const SizedBox(height: Space.space3),
            _Warning(
              Platform.isAndroid
                  ? "This device's Android Keystore couldn't be used to keep sign-ins in, so $appName only remembers them until it closes (they are never saved in plain text). "
                        'Restarting the device and signing in again usually fixes it.'
                  : usesTvPlayer
                  ? "This TV's secure storage couldn't be used to keep sign-ins in, so $appName only remembers them until it closes (they are never saved in plain text). "
                        'Turning the TV off and on and signing in again usually fixes it.'
                  : Platform.isLinux
                  ? 'This computer has no keyring to keep sign-ins in, so $appName only remembers them until it closes (they are never saved in plain text). '
                        'Install and unlock GNOME Keyring or KWallet, then sign in again.'
                  : "$appName couldn't save your sign-in in this computer's secure storage, so it only remembers it until it closes (it is never saved in plain text). "
                        'Quitting and opening $appName again, then signing in again, usually fixes it.',
            ),
          ],
          if (s.plexReady && sendsCredentialsInClear(s.plexUrl)) ...[
            const SizedBox(height: Space.space3),
            const _Warning('This server is reached over plain http across the internet, so your Plex token travels unencrypted. Sign in again to pick its secure address, or use https.'),
          ],
          if (_servers != null && _servers!.length > 1) ...[
            const SizedBox(height: Space.space3),
            _serverFocus.wrap(
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final srv in _servers!)
                    Padding(
                      padding: const EdgeInsets.only(bottom: Space.space2),
                      child: ConsoleButton(label: '${srv.name}${srv.owned ? '' : ' (shared)'}', icon: LucideIcons.server, onPressed: () => _useServer(srv)),
                    ),
                ],
              ),
            ),
          ],
          if (_manualPlex) ...[
            const SizedBox(height: Space.space4),
            SettingsField(label: 'Server Address', controller: _plexUrl, mono: true, hint: 'http://192.168.1.10:32400', help: 'Include the port. Plex uses 32400 by default.'),
            const SizedBox(height: Space.space3),
            SettingsField(
              label: 'Plex Token',
              controller: _plexToken,
              obscure: true,
              mono: true,
              hint: s.plexToken.isNotEmpty ? 'Saved. Leave blank to keep it' : 'X-Plex-Token',
              help: 'In Plex Web, open any item, choose Get Info, then View XML. The token is the X-Plex-Token value in the address.',
              onSubmitted: (_) => _saveManualPlex(),
            ),
            const SizedBox(height: Space.space3),
            _wrap([ConsoleButton(label: _savingPlex ? 'Saving' : 'Save and Test', kind: ButtonKind.primary, onPressed: _unlessBusy(_savingPlex, _saveManualPlex))]),
          ],
        ],
      ),
    ),
    if (!welcome) ..._plexHome(app, c, s),
    if (!welcome) ..._addons(app, c, s),
    if (!welcome) ..._account(app, c, s),
  ];

  /// The Plex Home's profiles, when the account has more than one person.
  List<Widget> _plexHome(AppState app, ConsoleColors c, Settings s) => [
    if ((app.homeList?.length ?? 0) > 1)
      ConsolePanel(
        title: 'Plex Home',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _besideOrBelow(
              Row(
                children: [
                  if (app.profile != null) ...[ProfileAvatar(user: app.profile, size: 40), const SizedBox(width: Space.space3)],
                  Expanded(
                    child: Text(
                      app.profile == null ? 'Switch between the people in your Plex Home.' : 'Watching as ${app.profile!.name}. Each person has their own Continue Watching, watched marks, thumbs and Trakt/AniList sign-ins.',
                      style: ConsoleText.body.copyWith(color: c.text200),
                    ),
                  ),
                ],
              ),
              ConsoleButton(
                label: 'Switch Profile',
                icon: LucideIcons.usersRound,
                onPressed: () async {
                  final nav = ShellNav.of(context);
                  if (await showProfiles(context)) nav.go(const HomeDest());
                },
              ),
            ),
            const SizedBox(height: Space.space3),
            _Row(
              label: "Ask Who's Watching",
              help: 'Show the profiles each time $appName opens.',
              control: ConsoleSwitch(value: s.askProfile, onChanged: (v) => app.tweak((x) => x.copyWith(askProfile: v))),
              last: true,
            ),
          ],
        ),
      ),
  ];

  /// Seerr, Discovery and the Riptide server: the add-ons that need a server of their own.
  List<Widget> _addons(AppState app, ConsoleColors c, Settings s) => [
      ConsolePanel(
        title: 'Seerr',
        meta: app.seerrConn == Conn.ok ? StatusDot(app.seerrUser ?? 'Connected', tone: Tone.success, style: ConsoleText.small) : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Row(
              label: 'Use Seerr',
              help: "Request titles that aren't in your library, and see Trending and suggestions. Needs your own Seerr, Overseerr or Jellyseerr server.",
              control: ConsoleSwitch(value: s.seerrEnabled, onChanged: (v) => _setSeerr(app, v)),
              last: !s.seerrEnabled,
            ),
            if (s.seerrEnabled) ...[
              const SizedBox(height: Space.space3),
              SettingsField(label: 'Seerr Address', controller: _seerrUrl, mono: true, hint: 'http://seerr.local:5055', help: 'Works with Seerr, Overseerr and Jellyseerr.'),
              const SizedBox(height: Space.space3),
              ..._choice(
                label: 'Sign In',
                help: _usePlexLogin
                    ? 'Requests are filed under your own Seerr user and follow its approval rules.'
                    : 'Requests are filed under the API key owner, usually the admin, so they are approved automatically.',
                control: ConsoleSegmented<bool>(options: const [(true, 'My Plex Account'), (false, 'API Key')], value: _usePlexLogin, onChanged: (v) => setState(() => _usePlexLogin = v)),
              ),
              if (!_usePlexLogin) ...[
                const SizedBox(height: Space.space3),
                SettingsField(
                  label: 'API Key',
                  controller: _seerrKey,
                  obscure: true,
                  mono: true,
                  hint: s.seerrApiKey.isNotEmpty ? 'Saved. Leave blank to keep it' : 'From Seerr, Settings, General',
                  onSubmitted: (_) => _saveSeerr(),
                ),
              ],
              const SizedBox(height: Space.space3),
              _wrap(
                [
                  ConsoleButton(label: _savingSeerr ? 'Saving' : 'Save and Test', kind: ButtonKind.primary, onPressed: _usePlexLogin && !s.plexReady ? null : _unlessBusy(_savingSeerr, _saveSeerr)),
                  if (_seerrMsg != null) StatusDot(_seerrMsg!, tone: _seerrTone),
                  if (_usePlexLogin && !s.plexReady) muted(context, 'Sign in with Plex first.'),
                ],
              ),
              if (s.seerrReady && sendsCredentialsInClear(s.seerrUrl)) ...[
                const SizedBox(height: Space.space3),
                _Warning('Seerr is reached over plain http across the internet, so your ${s.seerrApiKey.isNotEmpty ? 'API key' : 'Plex sign-in'} travels unencrypted. Use an https address.'),
              ],
            ],
          ],
        ),
      ),
      // Trakt charts and the streaming region feed Trending, which comes from Seerr.
      if (s.seerrEnabled)
      ConsolePanel(
        title: 'Discovery',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsField(
              label: 'Trakt Client ID (optional)',
              controller: _trakt,
              mono: true,
              hint: 'Paste the Client ID of your Trakt app',
              help:
                  "Turns Trending's genre rows into Trakt's live charts of what people are watching now. Free: sign in at trakt.tv, make an app (any name, redirect urn:ietf:wg:oauth:2.0:oob) and copy its Client ID. Without it, rows use TMDB's daily popularity.",
            ),
            const SizedBox(height: Space.space1),
            // A TV may have no browser to open it in.
            if (isTv)
              muted(context, 'Make the app on your phone or computer at trakt.tv/oauth/applications/new.')
            else
              ConsoleLink(label: 'Make a Trakt app', trailingChevron: true, style: ConsoleText.caption, onTap: () => openExternal('https://trakt.tv/oauth/applications/new')),
            const SizedBox(height: Space.space3),
            // The region is only for the streaming services' rows, which the App Store build
            // leaves out (with the service's name in this field's help). The Samsung build's rows
            // come from Seerr, and its help names no service.
            if (app.brandRows || app.providerRows)
            SizedBox(
              width: 220,
              child: SettingsField(
                label: 'Streaming Region',
                controller: _region,
                mono: true,
                hint: 'US',
                help: brandRowsInBuild && app.brandRows ? 'Two-letter country code for the "Popular on Netflix" rows.' : 'Two-letter country code for the "Popular on" rows: the streaming services Seerr lists for that country.',
              ),
            ),
            const SizedBox(height: Space.space3),
            _wrap(
              [
                ConsoleButton(
                  label: 'Save',
                  kind: ButtonKind.primary,
                  onPressed: () async {
                    final region = _region.text.trim().toUpperCase();
                    await app.setDiscovery(traktClientId: _trakt.text.trim(), region: RegExp(r'^[A-Z]{2}$').hasMatch(region) ? region : 'US');
                    if (mounted) setState(() => _discoveryMsg = 'Saved');
                  },
                ),
                if (_discoveryMsg != null) StatusDot(_discoveryMsg!, tone: Tone.success),
              ],
            ),
          ],
        ),
      ),
      ConsolePanel(
        title: 'Riptide Server',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Row(
              label: 'Use a Riptide Server',
              help: "Pausing shows who's in the scene. Needs your own Liquiflux Riptide server. Without one, Riptide shows the whole cast from Plex.",
              control: ConsoleSwitch(
                value: s.riptideEnabled,
                onChanged: (v) {
                  setState(() => _riptideMsg = null);
                  app.setRiptide(enabled: v);
                },
              ),
              last: !s.riptideEnabled,
            ),
            if (s.riptideEnabled) ...[
              const SizedBox(height: Space.space3),
              SettingsField(
                label: 'Riptide Server Address',
                controller: _riptide,
                mono: true,
                hint: 'http://homeserver:8089',
                help: 'At home (http://homeserver:8089) or through Cloudflare Tunnel (https://...). Liquiflux signs in with your Plex account.',
              ),
              const SizedBox(height: Space.space3),
              _wrap(
                [
                  ConsoleButton(label: _savingRiptide ? 'Saving' : 'Save and Test', kind: ButtonKind.primary, onPressed: _unlessBusy(_savingRiptide, _saveRiptide)),
                  if (_riptideMsg != null) StatusDot(_riptideMsg!, tone: _riptideMsg!.startsWith('Saved') && !_riptideMsg!.contains(' but ') ? Tone.success : Tone.warning),
                ],
              ),
            ],
          ],
        ),
      ),
  ];

  List<Widget> _account(AppState app, ConsoleColors c, Settings s) => [
      if (app.settings.plexReady)
        ConsolePanel(
          title: 'Account',
          child: isTv
              ? TvSettingRow(
                  label: 'Sign Out',
                  help: 'Signed in to ${s.plexServerName.isEmpty ? (app.server?.name ?? 'Plex') : s.plexServerName}. Signing out forgets the Plex token on this device.',
                  control: ConsoleButton(label: 'Sign Out', onPressed: _confirmSignOut),
                )
              : _besideOrBelow(
                  Text(
                    'Signed in to ${s.plexServerName.isEmpty ? (app.server?.name ?? 'Plex') : s.plexServerName}. Signing out forgets the Plex token on this ${isTouch ? 'device' : 'computer'}.',
                    style: ConsoleText.body.copyWith(color: c.text200),
                  ),
                  ConsoleButton(label: 'Sign Out', icon: LucideIcons.logOut, onPressed: _confirmSignOut),
                ),
        ),
  ];

  /// [text] with [button] beside it; on a phone, the button on its own line under it, so the
  /// text keeps the width of the screen.
  Widget _besideOrBelow(Widget text, Widget button) => isTouch && ConsoleDensity.compactOf(context)
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [text, const SizedBox(height: Space.space3), button],
        )
      : Row(
          children: [
            Expanded(child: text),
            const SizedBox(width: Space.space3),
            button,
          ],
        );

  Future<void> _confirmSignOut() async {
    final app = AppScope.read(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out of Plex?'),
        content: const Text('You can sign in again any time from this page.'),
        actions: [
          TextButton(autofocus: isTv, onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sign Out')),
        ],
      ),
    );
    if (ok == true) await app.signOut();
  }

  void _set(AppState app, PlaybackPrefs p) => app.setPlayback(p);

  /// Buttons side by side with their status beside them; on a TV (past the welcome page), each
  /// button a row of its own in the settings' column, and the status on a line below.
  Widget _wrap(List<Widget> children, {double spacing = Space.space3}) => isTv && !widget.welcome
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final w in children)
              w is ConsoleButton
                  ? TvSettingRow(label: w.label, control: w)
                  : Padding(
                      padding: const EdgeInsets.symmetric(horizontal: Space.space4, vertical: Space.space1),
                      child: w,
                    ),
          ],
        )
      : Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: spacing, runSpacing: Space.space2, children: children);

  /// A choice with its name above it and its help below, as Appearance lays them out; on a
  /// TV, a row like every other setting, so it sits in the same column.
  List<Widget> _choice({required String label, String? help, required Widget control}) => isTv || isTouch
      ? [_Row(label: label, help: help, control: control, last: true)]
      : [
          Text(label, style: ConsoleText.caption.copyWith(color: context.c.text200)),
          const SizedBox(height: Space.space1),
          control,
          if (help != null) ...[const SizedBox(height: Space.space1), Text(help, style: ConsoleText.caption.copyWith(color: context.c.text300))],
        ];

  List<Widget> _playback(AppState app, PlaybackPrefs p) {
    final qualities = [for (final q in streamingQualities) (q.kbps, q.isOriginal ? 'Original (Direct Play)' : q.label)];
    return [
      ConsolePanel(
        title: 'Quality',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              label: 'On Your Network',
              help: app.plexIsLocal ? 'In use now: the server is on this network.' : 'For when the server is on the same network.',
              control: ConsoleDropdown<int>(
                options: qualities,
                value: p.localQuality,
                onChanged: (v) => _set(app, p.copyWith(localQuality: v)),
              ),
            ),
            _Row(
              label: 'Away From Home',
              help: app.plexIsLocal ? 'For when the server is reached over the internet.' : 'In use now: the server is reached over the internet.',
              control: ConsoleDropdown<int>(
                options: qualities,
                value: p.remoteQuality,
                onChanged: (v) => _set(app, p.copyWith(remoteQuality: v)),
              ),
            ),
            _Row(
              label: 'Allow Direct Play',
              help: 'Play the file untouched when the player can, which is almost always.',
              control: ConsoleSwitch(
                value: p.allowDirectPlay,
                onChanged: (v) => _set(app, p.copyWith(allowDirectPlay: v)),
              ),
            ),
            _Row(
              label: 'Allow Direct Stream',
              help: 'When converting, keep the original video if only the audio or container needs work.',
              control: ConsoleSwitch(
                value: p.allowDirectStream,
                onChanged: (v) => _set(app, p.copyWith(allowDirectStream: v)),
              ),
              last: true,
            ),
          ],
        ),
      ),
      // Phones and tablets only: a TV or computer has no touch screen to swipe on.
      if (isTouch)
        ConsolePanel(
          title: 'Touch',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Row(
                label: 'Player Gestures',
                help: 'Swipe up or down on the right of the picture for volume and on the left for brightness, sideways to skip through, and pinch to fill the screen or fit it.',
                control: ConsoleSwitch(
                  value: p.gestures,
                  onChanged: (v) => _set(app, p.copyWith(gestures: v)),
                ),
                last: defaultTargetPlatform != TargetPlatform.android,
              ),
              // Android only (MainActivity hears the screen go off); an iPhone stops by itself.
              // defaultTargetPlatform is Platform.isAndroid on a device and can be set in tests.
              if (defaultTargetPlatform == TargetPlatform.android)
                _Row(
                  label: 'Pause When the Screen Is Off',
                  help: 'Pause when the screen turns off or locks; press play to carry on. Off keeps the sound playing.',
                  control: ConsoleSwitch(
                    value: p.pauseScreenOff,
                    onChanged: (v) => _set(app, p.copyWith(pauseScreenOff: v)),
                  ),
                  last: true,
                ),
            ],
          ),
        ),
      ConsolePanel(
        title: 'Skipping',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              label: 'Skip Back',
              control: ConsoleDropdown<int>(
                width: 140,
                options: const [(5, '5 seconds'), (10, '10 seconds'), (15, '15 seconds'), (30, '30 seconds')],
                value: p.skipBack,
                onChanged: (v) => _set(app, p.copyWith(skipBack: v)),
              ),
            ),
            _Row(
              label: 'Skip Forward',
              control: ConsoleDropdown<int>(
                width: 140,
                options: const [(10, '10 seconds'), (15, '15 seconds'), (30, '30 seconds'), (60, '1 minute')],
                value: p.skipForward,
                onChanged: (v) => _set(app, p.copyWith(skipForward: v)),
              ),
            ),
            _Row(
              label: 'Skip Intro',
              help: 'Uses the intro markers your Plex server finds in TV episodes.',
              control: ConsoleSegmented<SkipMode>(
                options: [for (final m in SkipMode.values) (m, m.label)],
                value: p.skipIntro,
                onChanged: (v) => _set(app, p.copyWith(skipIntro: v)),
              ),
            ),
            _Row(
              label: 'Skip Credits',
              help: 'At the final credits of an episode you get Up Next instead.',
              control: ConsoleSegmented<SkipMode>(
                options: [for (final m in SkipMode.values) (m, m.label)],
                value: p.skipCredits,
                onChanged: (v) => _set(app, p.copyWith(skipCredits: v)),
              ),
              last: true,
            ),
          ],
        ),
      ),
      ConsolePanel(
        title: 'Partly Watched',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              label: 'When You Come Back',
              help: 'Playing something you stopped part-way through. The Resume and Play from Start buttons on a title’s page always do what they say.',
              control: ConsoleSegmented<ResumeMode>(
                options: [for (final m in ResumeMode.values) (m, m.label)],
                value: p.resumeMode,
                onChanged: (v) => _set(app, p.copyWith(resumeMode: v)),
              ),
              last: true,
            ),
          ],
        ),
      ),
      ConsolePanel(
        title: 'Up Next',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              label: 'Play the Next Episode',
              help: 'Starts the next episode on its own when the credits roll.',
              control: ConsoleSwitch(
                value: p.autoPlayNext,
                onChanged: (v) => _set(app, p.copyWith(autoPlayNext: v)),
              ),
            ),
            _Row(
              label: 'Countdown',
              control: ConsoleDropdown<int>(
                width: 140,
                options: const [(5, '5 seconds'), (10, '10 seconds'), (15, '15 seconds'), (30, '30 seconds')],
                value: p.countdown,
                onChanged: (v) => _set(app, p.copyWith(countdown: v)),
              ),
              last: true,
            ),
          ],
        ),
      ),
      ConsolePanel(
        title: 'While Paused',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              label: 'Pause Screen',
              help: 'After a few seconds paused, show the title, its story and who’s in it.',
              control: ConsoleSwitch(
                value: app.settings.pauseScreen,
                onChanged: (v) => app.tweak((s) => s.copyWith(pauseScreen: v)),
              ),
              last: true,
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _audioSubs(AppState app, PlaybackPrefs p) {
    final langs = [('', 'Same as the file'), for (final (code, name) in playbackLanguages) (code, name)];
    return [
      ConsolePanel(
        title: 'Languages',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              label: 'Audio Language',
              help: 'Picked when a file has it. Commentary tracks are passed over.',
              control: ConsoleDropdown<String>(
                options: langs,
                value: p.audioLanguage,
                onChanged: (v) => _set(app, p.copyWith(audioLanguage: v)),
              ),
            ),
            _Row(
              label: 'Subtitles',
              help: switch (p.subtitleMode) {
                SubtitleMode.plex => 'Follows the choice saved on your Plex server for each file.',
                SubtitleMode.off => 'Never on unless you pick a track while watching.',
                SubtitleMode.forced => 'Only signs and lines in another language.',
                SubtitleMode.foreign => 'On when the audio is not in your subtitle language, otherwise forced only.',
                SubtitleMode.always => 'Always on in your subtitle language.',
              },
              control: ConsoleDropdown<SubtitleMode>(
                options: [for (final m in SubtitleMode.values) (m, m.label)],
                value: p.subtitleMode,
                onChanged: (v) => _set(app, p.copyWith(subtitleMode: v)),
              ),
            ),
            _Row(
              label: 'Subtitle Language',
              control: ConsoleDropdown<String>(
                options: [('', 'Same as the audio'), ...langs.skip(1)],
                value: p.subtitleLanguage,
                onChanged: (v) => _set(app, p.copyWith(subtitleLanguage: v)),
              ),
            ),
            _Row(
              label: 'Anime Audio',
              help: 'For shows and films tagged Anime, or in a library named Anime. English picks the dub when there is one.',
              control: ConsoleDropdown<String>(
                options: [('', 'Same as Audio Language'), ...langs.skip(1)],
                value: p.animeAudio,
                onChanged: (v) => _set(app, p.copyWith(animeAudio: v)),
              ),
            ),
            _Row(
              label: 'Remember Per Show',
              help: p.showTracks.isEmpty
                  ? 'Audio and subtitles you pick while watching an episode are used for the rest of that show.'
                  : 'Audio and subtitles you pick while watching an episode are used for the rest of that show. Saved for ${p.showTracks.length} ${p.showTracks.length == 1 ? 'show' : 'shows'}.',
              control: ConsoleButton(
                label: 'Forget All',
                kind: ButtonKind.tertiary,
                onPressed: p.showTracks.isEmpty ? null : () => _set(app, p.copyWith(showTracks: const {})),
              ),
              last: true,
            ),
          ],
        ),
      ),
      ConsolePanel(
        title: 'Subtitle Style',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Row(
              label: 'Size',
              control: ConsoleSegmented<int>(
                options: const [(75, 'Small'), (100, 'Normal'), (125, 'Large'), (150, 'Huge')],
                value: p.subtitleSize,
                onChanged: (v) => _set(app, p.copyWith(subtitleSize: v)),
              ),
            ),
            _Row(
              label: 'Colour',
              help: "Title's Colour matches each film's artwork.",
              control: ConsoleDropdown<String>(
                width: 180,
                options: const [('white', 'White'), ('yellow', 'Yellow'), ('cyan', 'Cyan'), ('green', 'Green'), ('pink', 'Pink'), ('art', "Title's Colour")],
                value: p.subtitleColor,
                onChanged: (v) => _set(app, p.copyWith(subtitleColor: v)),
              ),
            ),
            _Row(
              label: 'Background',
              control: ConsoleSegmented<String>(
                options: const [('outline', 'Outline'), ('shadow', 'Shadow'), ('box', 'Box')],
                value: p.subtitleBackground,
                onChanged: (v) => _set(app, p.copyWith(subtitleBackground: v)),
              ),
            ),
            _Row(
              label: 'Height',
              control: ConsoleDropdown<int>(
                width: 140,
                options: const [(0, 'Bottom'), (4, 'Raised 4%'), (8, 'Raised 8%'), (12, 'Raised 12%'), (20, 'Raised 20%')],
                value: const [0, 4, 8, 12, 20].contains(p.subtitleRaise) ? p.subtitleRaise : 0,
                onChanged: (v) => _set(app, p.copyWith(subtitleRaise: v)),
              ),
              last: !playerIsMpv,
            ),
            // The app draws every subtitle as plain text with Samsung's player, so there's no ASS styling to replace.
            if (playerIsMpv) _Row(
              label: 'Restyle Styled Subtitles',
              help: 'Apply this style to anime-style (ASS) subtitles too, replacing their own fonts and colours.',
              control: ConsoleSwitch(
                value: p.restyleSubtitles,
                onChanged: (v) => _set(app, p.copyWith(restyleSubtitles: v)),
              ),
              last: true,
            ),
          ],
        ),
      ),
      // Each of these is an mpv setting; Samsung's player has none of them.
      if (playerIsMpv) ConsolePanel(
        title: 'Audio',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // media_kit's libmpv for the Mac, iPhone and iPad is built without muxers, so it
            // can't wrap Dolby and DTS for a receiver (no spdif muxer, issue #79).
            if (passthroughOffered)
              _Row(
                label: 'Passthrough',
                help: 'Sends Dolby (TrueHD and Atmos too) and DTS untouched to an AV receiver or soundbar. TrueHD and DTS-HD need HDMI; optical carries only Dolby Digital and DTS. Leave off for speakers and headphones.',
                control: ConsoleSwitch(
                  value: p.passthrough,
                  onChanged: (v) => _set(app, p.copyWith(passthrough: v)),
                ),
              ),
            _Row(
              label: 'Speakers',
              control: ConsoleDropdown<String>(
                width: 180,
                options: const [('auto', 'Automatic'), ('stereo', 'Stereo'), ('5.1', '5.1 Surround'), ('7.1', '7.1 Surround')],
                value: p.audioChannels,
                onChanged: (v) => _set(app, p.copyWith(audioChannels: v)),
              ),
            ),
            _Row(
              label: 'Night Mode',
              help: 'Evens out loud effects and quiet dialogue.',
              control: ConsoleSwitch(
                value: p.nightMode,
                onChanged: (v) => _set(app, p.copyWith(nightMode: v)),
              ),
            ),
            _Row(
              label: 'Volume Boost',
              help: 'Lets the volume go up to 200% for quiet mixes.',
              control: ConsoleSwitch(
                value: p.volumeBoost,
                onChanged: (v) => _set(app, p.copyWith(volumeBoost: v)),
              ),
              last: true,
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _video(AppState app, PlaybackPrefs p) => [
    // LG's player has no picture options at all (the TV's Aspect Ratio setting is the fit).
    if (!isWebOS) ConsolePanel(
      title: 'Video',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Samsung's player always decodes in hardware and has no mpv picture options: only
          // Picture Size applies there.
          if (playerIsMpv) _Row(
            label: 'Hardware Decoding',
            help: 'Uses the graphics card to decode, which is cooler and quieter. Turn off if you see green frames or glitches.',
            control: ConsoleDropdown<String>(
              width: 200,
              options: const [('auto-safe', 'On'), ('auto-copy', 'On (Compatible)'), ('no', 'Off')],
              value: p.hwdec,
              onChanged: (v) => _set(app, p.copyWith(hwdec: v)),
            ),
          ),
          if (Platform.isAndroid)
            _Row(
              label: 'Video Output',
              help: isLowMemoryTv
                  ? 'Video Plane puts the picture on its own layer behind Liquiflux, as Plex\'s app does, which lets this TV play 4K. Direct draws it inside Liquiflux. Both leave subtitles to Liquiflux, and picture-based ones are burned in by the server. Enhanced renders with mpv for HDR tone mapping and the picture options below, but 4K is too much for this TV that way. Applies to the next title.'
                  : 'Direct has the ${isTv ? 'TV' : 'device'} draw the picture itself, which uses far less memory. Subtitles are then drawn by Liquiflux, and picture-based ones are burned in by the server. Enhanced renders with mpv for HDR tone mapping and the picture options below. Applies to the next title.',
              control: ConsoleDropdown<String>(
                width: 200,
                options: [('auto', seeThroughWindow ? 'Auto (Video Plane)' : 'Auto (Enhanced)'), if (seeThroughWindow) ('plane', 'Video Plane'), ('direct', 'Direct'), ('mpv', 'Enhanced')],
                // Video Plane needs the see-through window; elsewhere it runs as Direct.
                value: !seeThroughWindow && p.videoOutput == 'plane' ? 'direct' : p.videoOutput,
                onChanged: (v) => _set(app, p.copyWith(videoOutput: v)),
              ),
            ),
          if (Platform.isAndroid)
            _Row(
              label: 'Player',
              help: 'Android Player is ${isTv ? 'the TV\'s' : 'Android\'s'} own player: it plays Dolby Vision as Dolby Vision and draws picture-based subtitles itself, so 4K HDR titles with them aren\'t converted by the server. It needs Video Output on Auto or Video Plane. A title it can\'t open plays with mpv; mpv here plays every title with mpv. Applies to the next title on a low-memory TV, and the next time Liquiflux starts elsewhere.',
              control: ConsoleDropdown<String>(
                width: 200,
                options: const [('exo', 'Android Player'), ('mpv', 'mpv')],
                value: p.player,
                onChanged: (v) => _set(app, p.copyWith(player: v)),
              ),
            ),
          if (DisplayMatch.supported)
            _Row(
              label: 'Match Frame Rate',
              help: DisplayMatch.resolutionSupported
                  ? 'Switches the ${isTv ? 'TV' : 'screen'} to the video\'s frame rate while it plays, so films at 24 frames a second move smoothly instead of juddering. After Playback sets when it switches back. With resolution, 1080p titles also play at 1080p for the ${isTv ? 'TV' : 'screen'} to upscale. The screen goes dark for a moment as it switches.'
                  : 'Switches this monitor to the video\'s frame rate while it plays (24 Hz for most films, if the monitor offers it). After Playback sets when it switches back. The screen may go dark for a moment as it switches.',
              control: ConsoleDropdown<String>(
                width: 200,
                options: [
                  for (final m in DisplayMatchMode.values)
                    if (m != DisplayMatchMode.rateAndResolution || DisplayMatch.resolutionSupported) (m.name, m.label),
                ],
                value: DisplayMatch.effective(p.displayMatch).name,
                onChanged: (v) {
                  _set(app, p.copyWith(displayMatch: v));
                  if (DisplayMatch.effective(v) == DisplayMatchMode.off) DisplayMatch.dropHeld();
                },
              ),
            ),
          if (DisplayMatch.effective(p.displayMatch) != DisplayMatchMode.off)
            _Row(
              label: 'After Playback',
              help: 'Whether the display goes back to its own refresh rate when the player closes. Staying spares a second dark moment; the menus then move at the video\'s rate until you leave $appName or play something at another rate.',
              control: ConsoleDropdown<String>(
                width: 200,
                options: const [('stay', 'Stay'), ('back', 'Switch Back')],
                value: DisplayMatch.staysAfter(p.displayAfter) ? 'stay' : 'back',
                onChanged: (v) {
                  _set(app, p.copyWith(displayAfter: v));
                  if (!DisplayMatch.staysAfter(v)) DisplayMatch.dropHeld();
                },
              ),
            ),
          _Row(
            label: 'Picture Size',
            control: ConsoleSegmented<String>(
              options: const [('fit', 'Fit'), ('fill', 'Fill'), ('stretch', 'Stretch')],
              value: p.aspect,
              onChanged: (v) => _set(app, p.copyWith(aspect: v)),
            ),
            last: !playerIsMpv,
          ),
          if (playerIsMpv) ...[
          _Row(
            label: 'Deinterlace',
            help: 'For old TV recordings with combing on motion.',
            control: ConsoleSwitch(
              value: p.deinterlace,
              onChanged: (v) => _set(app, p.copyWith(deinterlace: v)),
            ),
          ),
          _Row(
            label: 'High Quality Scaling',
            help: 'Sharper upscaling of lower resolution video. Needs a capable graphics card.',
            control: ConsoleSwitch(
              value: p.highQualityScaling,
              onChanged: (v) => _set(app, p.copyWith(highQualityScaling: v)),
            ),
          ),
          _Row(
            label: 'Debanding',
            help: 'Smooths the steps in skies and dark gradients of heavily compressed video.',
            control: ConsoleSwitch(
              value: p.deband,
              onChanged: (v) => _set(app, p.copyWith(deband: v)),
            ),
            last: true,
          ),
          ],
        ],
      ),
    ),
  ];

  /// Settings > Appearance > Sidebar: what the rail (on a phone, the More and Library menus) lists, and the
  /// libraries' order. Kept per server and Plex Home user.
  List<Widget> _sidebar(AppState app) {
    final hidden = app.sidebarHidden;
    void show(String id, bool on) => app.setSidebar(hidden: on ? (hidden..remove(id)) : (hidden..add(id)));
    Widget page(String id, String label) => _Row(
      label: label,
      control: ConsoleSwitch(value: !hidden.contains(id), onChanged: (v) => show(id, v)),
      last: id == 'channels' && isTouch,
    );
    final libs = app.orderedSections;
    void move(int from, int to) {
      final keys = libs.map((x) => x.key).toList();
      keys.insert(to, keys.removeAt(from));
      app.setSidebar(order: keys);
    }

    Widget lib(int i) {
      final x = libs[i];
      final id = 'library:${x.key}';
      return _LibraryLine(
        key: ValueKey(id),
        index: i,
        icon: x.type == 'show' ? LucideIcons.tv : LucideIcons.clapperboard,
        title: x.title,
        on: !hidden.contains(id),
        onShow: (v) => show(id, v),
        up: i == 0 ? null : () => move(i, i - 1),
        down: i == libs.length - 1 ? null : () => move(i, i + 1),
        last: i == libs.length - 1,
      );
    }

    return [
      ConsolePanel(
        title: isTouch ? 'Menu' : 'Sidebar',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              isTouch ? 'Which pages the bottom bar and More menu list. Home, Search and Settings always stay.' : 'Which pages the sidebar lists. Home, Search and Settings always stay.',
              style: ConsoleText.caption.copyWith(color: context.c.text300),
            ),
            if (app.trendingShown) page('trending', 'Trending'),
            page('collections', 'Collections'),
            if (app.tvNetworks) page('tv-networks', 'TV Networks'),
            page('moods', 'Moods'),
            page('shuffle', 'Shuffle Play'),
            page('channels', 'Channels'),
            // Only where the rail pops out (TVs, narrow windows); phones have no edge tab.
            if (!isTouch)
              _Row(
                label: 'Pulse the Edge Tab at Launch',
                help: 'Where the sidebar pops out, the tab on the left edge pulses for a few seconds after Liquiflux opens.',
                control: ConsoleSwitch(value: app.settings.sidebarPulse, onChanged: (v) => app.tweak((s) => s.copyWith(sidebarPulse: v))),
                last: true,
              ),
          ],
        ),
      ),
      if (libs.isNotEmpty)
        ConsolePanel(
          title: isTouch ? 'Libraries' : 'Sidebar Libraries',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isTv ? 'Turn a library off to leave it out of the sidebar. Use the arrows to change the order.' : 'Turn a library off to leave it out. Drag the handle or use the arrows to change the order.',
                style: ConsoleText.caption.copyWith(color: context.c.text300),
              ),
              // No dragging on a TV: the arrows are what the remote can reach.
              if (isTv)
                _Steps(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (var i = 0; i < libs.length; i++) lib(i)]),
                )
              else
                ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  // onReorder rather than onReorderItem: the LG TV build's Flutter (3.38) has only this one.
                  // ignore: deprecated_member_use
                  onReorder: (from, to) => move(from, to > from ? to - 1 : to),
                  children: [for (var i = 0; i < libs.length; i++) lib(i)],
                ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _notifications(AppState app, Settings s) => [
    ConsolePanel(
      title: 'Ready to Watch',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Row(
            label: 'When a Request Is Ready',
            // Phones and tablets have no system notification for this yet, only the card.
            help: isTv || isTouch
                ? 'A card in the app with a Play button.'
                : isWindows
                ? 'A card in the app, or a Windows notification with a Play button when Liquiflux is in the background.'
                : 'A card in the app, or a desktop notification with a Play button when Liquiflux is in the background.',
            control: ConsoleSegmented<String>(
              options: const [('mine', 'My Requests'), ('everyone', 'Everyone’s'), ('off', 'Off')],
              value: s.notifyReady,
              onChanged: (v) => app.tweak((s) => s.copyWith(notifyReady: v)),
            ),
            last: true,
          ),
        ],
      ),
    ),
  ];

  List<Widget> _appearance(AppState app, Settings s) => [
    ConsolePanel(
      title: 'Appearance',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ..._choice(
            label: 'Theme',
            control: ConsoleSegmented<String>(options: const [('dark', 'Dark'), ('light', 'Light')], value: s.theme, onChanged: app.setTheme),
          ),
          if (!isTv && !isTouch) const SizedBox(height: Space.space4),
          ..._choice(
            label: 'Surfaces',
            help: isTv ? 'Flat is lighter on TVs with little memory.' : 'Flat is lighter on older graphics cards.',
            control: ConsoleSegmented<bool>(options: const [(true, 'Frosted Glass'), (false, 'Flat')], value: s.glass, onChanged: app.setGlass),
          ),
          if (!isTv && !isTouch) const SizedBox(height: Space.space4),
          ..._choice(
            label: 'Home Banner',
            help: 'What the big banner at the top of Home shows. Continue Watching shows your library while there’s nothing to continue.',
            control: ConsoleSegmented<String>(options: const [('continue', 'Continue Watching'), ('library', 'Whole Library'), ('mix', 'Mix')], value: s.homeBanner, onChanged: app.setHomeBanner),
          ),
          if (trailersSupported) ...[
            if (!isTv && !isTouch) const SizedBox(height: Space.space4),
            ..._choice(
              label: 'Home Trailers',
              help: homeTrailersSupported
                  ? 'Muted trailer clips behind the Home spotlight and the title you point at.'
                  : 'This device runs 32-bit Android, which leaves little memory for a second video player. Spotlight Only plays a trailer just while you’re on the spotlight’s buttons, and frees its player as soon as you move away. Experimental.',
              control: homeTrailersSupported
                  ? ConsoleSegmented<bool>(options: const [(true, 'Play'), (false, 'Off')], value: s.homeTrailers, onChanged: app.setHomeTrailers)
                  : ConsoleSegmented<bool>(options: const [(true, 'Spotlight Only'), (false, 'Off')], value: s.spotlightTrailers, onChanged: app.setSpotlightTrailers),
            ),
          ],
        ],
      ),
    ),
    ConsolePanel(
      title: 'Spoilers',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Row(
            label: 'Blur Episode Pictures',
            help: 'Stills from episodes you haven’t watched yet, in episode lists, Continue Watching and Up Next.',
            control: ConsoleSwitch(
              value: s.spoilers.images,
              onChanged: (v) => app.tweak((s) => s.copyWith(spoilers: s.spoilers.copyWith(images: v))),
            ),
          ),
          _Row(
            label: 'Hide Episode Stories',
            help: 'The synopsis of an episode you haven’t watched. Select it to read it anyway.',
            control: ConsoleSwitch(
              value: s.spoilers.summaries,
              onChanged: (v) => app.tweak((s) => s.copyWith(spoilers: s.spoilers.copyWith(summaries: v))),
            ),
          ),
          _Row(
            label: 'Hide Episode Names',
            help: 'Shows “Episode 4” until you’ve watched it, for names that give the twist away.',
            control: ConsoleSwitch(
              value: s.spoilers.titles,
              onChanged: (v) => app.tweak((s) => s.copyWith(spoilers: s.spoilers.copyWith(titles: v))),
            ),
            last: true,
          ),
        ],
      ),
    ),
  ];

  List<Widget> _advanced(AppState app, ConsoleColors c, PlaybackPrefs p) => [..._advancedOnly(app, c, p), ..._about(c)];

  List<Widget> _advancedOnly(AppState app, ConsoleColors c, PlaybackPrefs p) => [
    // A store build, or a Mac or iPhone, is updated by its store (and a Samsung TV installs
    // nothing else).
    if (selfUpdates) UpdatesPanel(updater: app.updater, start: widget.update),
    if (playerIsMpv) ConsolePanel(
      title: 'mpv Options',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SettingsField(
            label: 'Extra Options',
            controller: _mpv,
            mono: true,
            lines: 5,
            hint: 'demuxer-max-bytes=400MiB\ntone-mapping=bt.2446a',
            help: 'One name=value per line, applied when playback starts. Lines starting with # are ignored. See mpv.io/manual for names.',
          ),
          const SizedBox(height: Space.space3),
          _wrap(
            [
              ConsoleButton(
                label: 'Save',
                kind: ButtonKind.primary,
                onPressed: () async {
                  await app.setPlayback(p.copyWith(mpvOptions: _mpv.text.trim()));
                  if (mounted) setState(() => _advancedMsg = 'Saved');
                },
              ),
              if (_advancedMsg != null) StatusDot(_advancedMsg!, tone: Tone.success),
            ],
          ),
          if (mpvOptions(p.mpvOptions).blocked case final blocked when blocked.isNotEmpty) ...[
            const SizedBox(height: Space.space3),
            _Warning('Not applied, since only known-safe picture, audio, subtitle and cache options can be set here: ${blocked.join(', ')}.'),
          ],
        ],
      ),
    ),
    ConsolePanel(
      title: 'Maintenance',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Row(
            label: 'Clear Image Cache',
            help: 'Reloads posters and artwork, and their colours.',
            control: ConsoleButton(
              label: 'Clear',
              onPressed: () {
                PaintingBinding.instance.imageCache
                  ..clear()
                  ..clearLiveImages();
                ArtColor.clear();
                setState(() => _advancedMsg = 'Image cache cleared');
              },
            ),
          ),
          _Row(
            label: 'Reset Playback Settings',
            help: 'Puts quality, languages, subtitles, audio and video back to their defaults.',
            control: ConsoleButton(
              label: 'Reset',
              onPressed: () async {
                await app.setPlayback(const PlaybackPrefs());
                _mpv.clear();
                if (mounted) setState(() => _advancedMsg = 'Playback settings reset');
              },
            ),
            last: true,
          ),
        ],
      ),
    ),
    // The player's keys are a keyboard's; a remote has its own, and a phone has none (an
    // iPad or Android tablet may have one attached).
    if (!isTv && !(isTouch && ConsoleDensity.compactOf(context)))
      ConsolePanel(
        title: 'Keyboard Shortcuts',
        child: Column(
          children: [
            for (final (keys, what) in [
              ('Space or K', 'Play or pause'),
              ('← → or J L', 'Skip back or forward'),
              ('↑ ↓', 'Volume'),
              ('M', 'Mute'),
              ('F or double click', 'Full screen'),
              ('C', 'Next subtitle track'),
              ('A', 'Next audio track'),
              ('S', 'Skip intro or credits, or play Up Next'),
              ('N  /  P', 'Next or previous episode'),
              ('[  /  ]', 'Slower or faster'),
              ('0 to 9', 'Jump to 0% to 90%'),
              ('I', 'Playback info'),
              ('R (or X)', "Riptide: the cast, and who's in the scene"),
              if (PlayerDock.enabled) ('B', 'Mini player: keep playing in a corner while you browse'),
              ('Esc', 'Close panel, leave full screen, then exit'),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    SizedBox(
                      width: 170,
                      child: Text(keys, style: ConsoleText.data.copyWith(color: c.text100)),
                    ),
                    Expanded(
                      child: Text(what, style: ConsoleText.body.copyWith(color: c.text200)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
  ];

  /// The licenses, the privacy policy and the version.
  List<Widget> _about(ConsoleColors c) => [
    ConsolePanel(
      title: 'About',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Row(
            label: 'Open-Source Licenses',
            help: '$appName is built on open-source software, including mpv and FFmpeg for playback. Their licenses, and every other package\'s.',
            control: ConsoleButton(label: 'View', icon: LucideIcons.scrollText, onPressed: () => unawaited(showLicenses(context))),
          ),
          // A TV shows the address (and a QR code for a phone) instead of opening a browser.
          _Row(
            label: 'Privacy Policy',
            help: isTv || !canOpenLinks ? 'Read it on your phone or computer: $privacyPolicyUrl' : 'What $appName keeps, and where your sign-ins and history go.',
            control: isTv || !canOpenLinks
                ? ClipRRect(borderRadius: BorderRadius.circular(Radii.radiusSm), child: QrView(privacyPolicyUrl, size: 96, label: 'QR code for the privacy policy'))
                : ConsoleButton(label: 'Open', icon: LucideIcons.externalLink, onPressed: () => unawaited(openExternal(privacyPolicyUrl))),
            last: true,
          ),
        ],
      ),
    ),
    Padding(
      padding: const EdgeInsets.symmetric(horizontal: Space.space1),
      child: Text('$appName $shownVersion', style: ConsoleText.caption.copyWith(color: c.text300)),
    ),
    // Plex's trademark guidelines ask for this line wherever the Plex name is used.
    Padding(
      padding: const EdgeInsets.fromLTRB(Space.space1, Space.space1, Space.space1, 0),
      child: Text(plexAttribution, style: ConsoleText.caption.copyWith(color: c.text300)),
    ),
  ];
}

enum _Tab {
  general('Servers'),
  playback('Playback'),
  audio('Audio & Subtitles'),
  video('Video'),
  appearance('Appearance'),
  notifications('Notifications'),
  tracking('Tracking'),
  advanced('Advanced');

  const _Tab(this.label);
  final String label;
}

/// Settings' sections on a phone or tablet, in the groups the list shows them in.
enum _Section {
  plex('Plex', 'Account', LucideIcons.server, ''),
  addons('Add-ons', 'Account', LucideIcons.blocks, ''),
  tracking('Tracking', 'Account', LucideIcons.listChecks, 'Trakt and AniList'),
  playback('Playback', 'Watching', LucideIcons.play, 'Quality, skipping, Up Next'),
  audio('Audio & Subtitles', 'Watching', LucideIcons.captions, 'Languages, subtitle style, sound'),
  video('Video', 'Watching', LucideIcons.monitor, 'Decoding, picture size'),
  appearance('Appearance', 'App', LucideIcons.palette, 'Theme, Home banner, trailers, spoilers, menus'),
  notifications('Notifications', 'App', LucideIcons.bell, 'When a request is ready'),
  advanced('Advanced', 'App', LucideIcons.slidersHorizontal, 'Updates, mpv, image cache'),
  about('About', 'App', LucideIcons.info, 'Licenses, privacy policy');

  const _Section(this.label, this.group, this.icon, this.contents);
  final String label;
  final String group;
  final IconData icon;

  /// What's in it, for the list.
  final String contents;
}

/// A section's line in the list: its icon, name, how it's set (or what's in it) and a chevron.
class _SectionLine extends StatelessWidget {
  const _SectionLine({required this.section, required this.summary, required this.onTap, this.selected = false, this.divider = true});
  final _Section section;
  final String summary;
  final bool selected;
  final bool divider;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Focusable(
      onTap: onTap,
      semanticLabel: section.label,
      builder: (context, hover, focus) => Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: Space.space4, vertical: Space.space2),
        decoration: BoxDecoration(
          color: selected || focus ? c.surface300 : (hover ? c.surface200 : Colors.transparent),
          border: divider ? Border(bottom: BorderSide(color: c.border100)) : null,
        ),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: selected ? c.primary : c.surface300, borderRadius: BorderRadius.circular(9)),
              child: Icon(section.icon, size: 18, color: selected ? Colors.white : c.text100),
            ),
            const SizedBox(width: Space.space3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(section.label, style: ConsoleText.bodyStrong.copyWith(color: c.text100)),
                  if (summary.isNotEmpty) Text(summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: ConsoleText.caption.copyWith(color: c.text300)),
                ],
              ),
            ),
            // A tablet shows the section beside the list: nothing to drill into.
            if (ConsoleDensity.compactOf(context)) ...[const SizedBox(width: Space.space2), Icon(LucideIcons.chevronRight, size: 18, color: c.text300)],
          ],
        ),
      ),
    );
  }
}

/// The top of an open section on a phone: a back arrow to the list and the section's name.
class _SectionTop extends StatelessWidget {
  const _SectionTop({required this.title, required this.onBack});
  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Focusable(
          key: const ValueKey('settings-back'),
          onTap: onBack,
          semanticLabel: 'Back to Settings',
          builder: (context, hover, focus) => Container(
            height: 40,
            padding: const EdgeInsets.only(right: Space.space3),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(LucideIcons.chevronLeft, size: 22, color: c.primary),
                Text('Settings', style: ConsoleText.body.copyWith(fontSize: 16, color: c.primary)),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: Space.space1),
          child: Text(title, style: ConsoleText.display.copyWith(fontSize: 30, fontWeight: FontWeight.w800, color: c.text100)),
        ),
      ],
    );
  }
}

/// A setting on a phone or tablet. Its name has the width of the row, less a switch or a
/// short value, and its help runs underneath across the whole row. A dropdown or a
/// segmented control shows its choice with a chevron and lists the choices in a sheet from
/// the bottom of the screen ([pickChoiceSheet]); a button sits under the help.
class TouchSettingRow extends StatelessWidget {
  const TouchSettingRow({super.key, required this.label, required this.control, this.help, this.last = false});
  final String label;
  final String? help;
  final Widget control;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ctl = control;
    final width = MediaQuery.sizeOf(context).width;
    Widget? trailing;
    Widget? below;
    VoidCallback? tap;
    void choice(List<String> labels, int selected, void Function(int) pick) {
      tap = () async {
        final i = await pickChoiceSheet(context, title: label, options: labels, selected: selected);
        if (i != null && i != selected) pick(i);
      };
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: width * 0.38),
            child: Text(selected < 0 ? '' : labels[selected], maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: ConsoleText.body.copyWith(color: c.text200)),
          ),
          const SizedBox(width: Space.space1),
          Icon(LucideIcons.chevronRight, size: 16, color: c.text300),
        ],
      );
    }

    if (ctl is ConsoleSwitch) {
      final change = ctl.onChanged;
      tap = change == null ? null : () => change(!ctl.value);
      trailing = ExcludeSemantics(child: ExcludeFocus(child: IgnorePointer(child: ctl)));
    } else if (ctl is ConsoleDropdown) {
      choice(ctl.labels, ctl.selected, ctl.pick);
    } else if (ctl is ConsoleSegmented) {
      choice(ctl.labels, ctl.selected, ctl.pick);
    } else {
      below = ctl;
    }
    Widget row(bool focus) => Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(vertical: Space.space3),
      // A keyboard on a tablet lights the row it's on; a finger never does.
      decoration: BoxDecoration(
        color: focus ? c.surface300 : null,
        border: last ? null : Border(bottom: BorderSide(color: c.border100)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(child: Text(label, style: ConsoleText.bodyStrong.copyWith(color: c.text100))),
              if (trailing != null) ...[const SizedBox(width: Space.space3), trailing!],
            ],
          ),
          if (help != null) ...[const SizedBox(height: 2), Text(help!, style: ConsoleText.caption.copyWith(color: c.text300))],
          if (below != null) ...[const SizedBox(height: Space.space2), Align(alignment: Alignment.centerLeft, child: below)],
        ],
      ),
    );
    final t = tap;
    if (below != null) return row(false);
    if (t == null) return Opacity(opacity: 0.5, child: row(false));
    // One stop for a keyboard or switch access, read out with its switch's state.
    return Semantics(
      toggled: ctl is ConsoleSwitch ? ctl.value : null,
      value: ctl is ConsoleDropdown ? _chosen(ctl.labels, ctl.selected) : ctl is ConsoleSegmented ? _chosen(ctl.labels, ctl.selected) : null,
      child: Focusable(onTap: t, builder: (context, hover, focus) => row(focus)),
    );
  }

  static String _chosen(List<String> labels, int selected) => selected < 0 ? '' : labels[selected];
}

/// A phone's or tablet's list of choices for one setting, in a sheet from the bottom with
/// [selected] ticked. The option's place, or null when it was closed.
Future<int?> pickChoiceSheet(BuildContext context, {required String title, required List<String> options, required int selected}) async {
  // A long list (languages) opens with the ticked choice in view.
  final scroll = ScrollController(initialScrollOffset: selected <= 2 ? 0 : (selected - 2) * _sheetRow);
  try {
    return await _choiceSheet(context, title: title, options: options, selected: selected, scroll: scroll);
  } finally {
    scroll.dispose();
  }
}

const _sheetRow = 52.0;

Future<int?> _choiceSheet(BuildContext context, {required String title, required List<String> options, required int selected, required ScrollController scroll}) => showModalBottomSheet<int>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  backgroundColor: Colors.transparent,
  barrierColor: Colors.black.withValues(alpha: 0.5),
  builder: (context) {
    final c = context.c;
    final bottom = MediaQuery.paddingOf(context).bottom;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75, maxWidth: 560),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: c.surface100,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border(top: BorderSide(color: c.border200)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: Space.space2),
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: c.border200, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.space5, Space.space3, Space.space5, Space.space2),
              child: Text(title, style: ConsoleText.titleLg.copyWith(color: c.text100)),
            ),
            Flexible(
              child: SingleChildScrollView(
                controller: scroll,
                padding: EdgeInsets.fromLTRB(Space.space3, 0, Space.space3, Space.space3 + bottom),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final (i, o) in options.indexed)
                      Focusable(
                        semanticLabel: o,
                        onTap: () => Navigator.pop(context, i),
                        builder: (context, hover, focus) => Container(
                          height: _sheetRow,
                          padding: const EdgeInsets.symmetric(horizontal: Space.space3),
                          decoration: BoxDecoration(color: i == selected ? c.surface300 : (focus || hover ? c.surface200 : Colors.transparent), borderRadius: BorderRadius.circular(Radii.radiusMd)),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(o, maxLines: 1, overflow: TextOverflow.ellipsis, style: ConsoleText.body.copyWith(fontSize: 16, color: i == selected ? c.text100 : c.text200, fontWeight: i == selected ? FontWeight.w600 : FontWeight.w400)),
                              ),
                              if (i == selected) Icon(LucideIcons.check, size: 20, color: c.primary),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  },
);

/// A setting: name and help on the left, its control on the right.
/// A caution in the warning colour that wraps onto as many lines as it needs.
class _Warning extends StatelessWidget {
  const _Warning(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Icon(LucideIcons.shieldAlert, size: 16, color: context.c.warning),
      ),
      const SizedBox(width: Space.space2),
      Expanded(
        child: Text(text, style: ConsoleText.small.copyWith(color: context.c.text100)),
      ),
    ],
  );
}

/// A library in Settings > Appearance > Sidebar: a drag handle (not on a TV), its name, up and down
/// arrows and whether the sidebar shows it.
class _LibraryLine extends StatelessWidget {
  const _LibraryLine({super.key, required this.index, required this.icon, required this.title, required this.on, required this.onShow, required this.up, required this.down, this.last = false});
  final int index;
  final IconData icon;
  final String title;
  final bool on;
  final ValueChanged<bool> onShow;
  final VoidCallback? up;
  final VoidCallback? down;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Space.space2),
      decoration: BoxDecoration(border: last ? null : Border(bottom: BorderSide(color: c.border100))),
      child: Row(
        children: [
          if (!isTv)
            ReorderableDragStartListener(
              index: index,
              child: MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Padding(padding: const EdgeInsets.all(Space.space2), child: Icon(LucideIcons.gripVertical, size: 20, color: c.text300)),
              ),
            ),
          Icon(icon, size: 20, color: on ? c.text100 : c.text300),
          const SizedBox(width: Space.space3),
          Expanded(
            child: Text(title, style: ConsoleText.bodyStrong.copyWith(color: on ? c.text100 : c.text300), overflow: TextOverflow.ellipsis),
          ),
          ConsoleButton(label: 'Move $title up', icon: LucideIcons.chevronUp, iconOnly: true, onPressed: up),
          const SizedBox(width: Space.space1),
          ConsoleButton(label: 'Move $title down', icon: LucideIcons.chevronDown, iconOnly: true, onPressed: down),
          const SizedBox(width: Space.space3),
          ConsoleSwitch(value: on, onChanged: onShow),
        ],
      ),
    );
  }
}

/// On a TV, Down and Up step through the library lines' arrows and switches one at a time, in
/// reading order, so the remote reaches every control; past the first or last they move on as usual.
class _Steps extends StatelessWidget {
  const _Steps({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    skipTraversal: true,
    child: Builder(
      builder: (outer) => Actions(actions: {DirectionalFocusIntent: _StepAction(Focus.of(outer), outer)}, child: child),
    ),
  );
}

class _StepAction extends Action<DirectionalFocusIntent> {
  _StepAction(this.group, this.outer);
  final FocusNode group;

  /// Above this action: where a move that leaves the lines goes.
  final BuildContext outer;

  @override
  void invoke(DirectionalFocusIntent intent) {
    final down = intent.direction == TraversalDirection.down;
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null && (down || intent.direction == TraversalDirection.up)) {
      // Row by row (controls in a row share a centre line), left to right.
      final stops = group.traversalDescendants.where((n) => n.canRequestFocus && !n.rect.isEmpty).toList()
        ..sort((a, b) {
          final dy = a.rect.center.dy - b.rect.center.dy;
          return dy.abs() > 8 ? dy.sign.toInt() : a.rect.left.compareTo(b.rect.left);
        });
      final i = stops.indexOf(focus);
      final j = down ? i + 1 : i - 1;
      if (i >= 0 && j >= 0 && j < stops.length) return stops[j].requestFocus();
    }
    Actions.maybeInvoke(outer, intent);
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.control, this.help, this.last = false});
  final String label;
  final String? help;
  final Widget control;
  final bool last;
  @override
  Widget build(BuildContext context) {
    final c = context.c;
    if (isTv) return TvSettingRow(label: label, help: help, control: control);
    if (isTouch) return TouchSettingRow(label: label, help: help, control: control, last: last);
    return Container(
      padding: const EdgeInsets.symmetric(vertical: Space.space3),
      decoration: BoxDecoration(
        border: last ? null : Border(bottom: BorderSide(color: c.border100)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: ConsoleText.bodyStrong.copyWith(color: c.text100)),
                if (help != null) Text(help!, style: ConsoleText.caption.copyWith(color: c.text300)),
              ],
            ),
          ),
          const SizedBox(width: Space.space4),
          control,
        ],
      ),
    );
  }
}


/// A category in a TV's Settings: it opens as focus reaches it ([onFocus]), and Select moves
/// on into its settings ([onTap]).
class _Category extends StatefulWidget {
  const _Category({required this.label, required this.open, required this.focusNode, required this.onFocus, required this.onTap, this.autofocus = false});
  final bool autofocus;
  final String label;
  final bool open;
  final FocusNode focusNode;
  final VoidCallback onFocus;
  final VoidCallback onTap;

  @override
  State<_Category> createState() => _CategoryState();
}

class _CategoryState extends State<_Category> {
  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_focusChanged);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_focusChanged);
    super.dispose();
  }

  void _focusChanged() {
    if (widget.focusNode.hasPrimaryFocus) widget.onFocus();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final open = widget.open;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.space1),
      child: Focusable(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        semanticLabel: widget.label,
        reveal: false,
        onTap: widget.onTap,
        builder: (context, hover, focus) => AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: Space.space4),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(color: focus ? c.text100 : (open ? c.surface300 : Colors.transparent), borderRadius: BorderRadius.circular(Radii.radiusMd)),
          child: Text(
            widget.label,
            style: ConsoleText.body.copyWith(fontSize: 16, color: focus ? c.surface000 : (open ? c.text100 : c.text200), fontWeight: open || focus ? FontWeight.w700 : FontWeight.w400),
          ),
        ),
      ),
    );
  }
}

/// A setting on a TV: the whole row is one stop for the remote and lights up from edge to
/// edge, with its value at the right. Select flips a switch, presses a button, or opens the
/// list of choices of a dropdown or a segmented control ([pickChoice]). The small control at
/// the far right is no stop of its own any more: a switch was a 36-pixel target, and a
/// segmented control three of them.
class TvSettingRow extends StatelessWidget {
  const TvSettingRow({super.key, required this.label, required this.control, this.help});
  final String label;
  final String? help;

  /// A [ConsoleSwitch], [ConsoleDropdown], [ConsoleSegmented] or [ConsoleButton]; anything
  /// else is shown as it is and keeps its own focus.
  final Widget control;

  @override
  Widget build(BuildContext context) {
    final c = context.c;
    final ctl = control;
    VoidCallback? tap;
    Widget Function(bool focus)? value;
    Widget choice(List<String> labels, int selected, void Function(int) pick) {
      tap = () async {
        final i = await pickChoice(context, title: label, options: labels, selected: selected);
        if (i != null && i != selected) pick(i);
      };
      return const SizedBox();
    }

    Widget shown(String text, {bool chevron = true}) => Builder(
      builder: (context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: ConsoleText.body.copyWith(fontSize: 15, color: c.text200)),
          ),
          if (chevron) ...[const SizedBox(width: Space.space1), Icon(LucideIcons.chevronRight, size: 16, color: c.text300)],
        ],
      ),
    );

    if (ctl is ConsoleSwitch) {
      final change = ctl.onChanged;
      tap = change == null ? null : () => change(!ctl.value);
      value = (_) => ExcludeFocus(child: IgnorePointer(child: ctl));
    } else if (ctl is ConsoleDropdown) {
      choice(ctl.labels, ctl.selected, ctl.pick);
      value = (_) => shown(ctl.selected < 0 ? '' : ctl.labels[ctl.selected]);
    } else if (ctl is ConsoleSegmented) {
      choice(ctl.labels, ctl.selected, ctl.pick);
      value = (_) => shown(ctl.selected < 0 ? '' : ctl.labels[ctl.selected]);
    } else if (ctl is ConsoleButton) {
      tap = ctl.onPressed;
      value = (_) => shown(ctl.label == label ? '' : ctl.label);
    }
    Widget row(bool focus, Widget trailing) => AnimatedContainer(
      duration: const Duration(milliseconds: 100),
      constraints: const BoxConstraints(minHeight: 56),
      padding: const EdgeInsets.symmetric(horizontal: Space.space4, vertical: Space.space2),
      decoration: BoxDecoration(
        color: focus ? c.surface300 : Colors.transparent,
        borderRadius: BorderRadius.circular(Radii.radiusMd),
        border: Border.all(color: focus ? c.text100 : Colors.transparent, width: 2),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(label, style: ConsoleText.bodyStrong.copyWith(fontSize: 15, color: c.text100)),
                if (help != null) Text(help!, style: ConsoleText.caption.copyWith(color: focus ? c.text200 : c.text300)),
              ],
            ),
          ),
          const SizedBox(width: Space.space4),
          trailing,
        ],
      ),
    );
    final v = value;
    // A control this row doesn't know, or one that's switched off: no stop, shown as it is.
    if (v == null) return row(false, ctl);
    if (tap == null) return Opacity(opacity: 0.5, child: row(false, v(false)));
    return Focusable(onTap: tap, semanticLabel: label, builder: (context, hover, focus) => row(focus, v(focus)));
  }
}

/// A TV's list of choices for one setting: [options] in a column with [selected] ticked and
/// in focus. Up and Down stay inside it, Select picks, Back closes it. The option's place, or
/// null when it was closed.
Future<int?> pickChoice(BuildContext context, {required String title, required List<String> options, required int selected}) => showDialog<int>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.6),
  builder: (context) {
    final c = context.c;
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 440, maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: Material(
          color: c.surface100,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: c.border200),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.space5, Space.space5, Space.space5, Space.space3),
                child: Text(title, style: ConsoleText.titleLg.copyWith(color: c.text100)),
              ),
              Flexible(
                child: FocusTraversalGroup(
                  policy: TvTraversalPolicy(requestFocusCallback: _SettingsPageState._focusOnly),
                  child: FocusReveal(
                    margin: 56,
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(Space.space3, 0, Space.space3, Space.space3),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final (i, o) in options.indexed)
                            Focusable(
                              autofocus: i == selected || (selected < 0 && i == 0),
                              semanticLabel: o,
                              onTap: () => Navigator.pop(context, i),
                              builder: (context, hover, focus) => Container(
                                height: 48,
                                padding: const EdgeInsets.symmetric(horizontal: Space.space4),
                                decoration: BoxDecoration(color: focus ? c.text100 : Colors.transparent, borderRadius: BorderRadius.circular(Radii.radiusMd)),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        o,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: ConsoleText.body.copyWith(fontSize: 15, color: focus ? c.surface000 : (i == selected ? c.text100 : c.text200), fontWeight: i == selected || focus ? FontWeight.w600 : FontWeight.w400),
                                      ),
                                    ),
                                    if (i == selected) Icon(LucideIcons.check, size: 18, color: focus ? c.surface000 : c.primary),
                                  ],
                                ),
                              ),
                            ),
                        ],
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
  },
);
