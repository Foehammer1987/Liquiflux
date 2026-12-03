// Every screen and overlay the golden tests draw, at every size and in both looks (Frosted
// Glass as stored pictures, Flat checked only). Each one fails on a layout overflow or text
// cut off without an ellipsis (expectScreen), so a screen that doesn't fit a size fails CI
// without anyone comparing pictures. A new page or overlay gets a line in [screens].
import 'dart:async';

import 'package:console_app/platform.dart';
import 'package:console_app/state/app_state.dart';
import 'package:console_app/ui/channels/channel_editor.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/poster_menu.dart';
import 'package:console_app/ui/profiles.dart';
import 'package:console_app/ui/settings/licenses_view.dart';
import 'package:console_app/ui/shuffle/shuffle_dialog.dart';
import 'package:console_app/ui/together/together_panel.dart';
import 'package:console_core/console_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../tv_harness.dart';
import 'golden_harness.dart';

/// Opens the app at one size, in one look; returns when Home is up.
typedef OpenApp = Future<void> Function(WidgetTester t, {void Function(AppState)? before});

/// One size the app is drawn at: its name in the pictures' file names and how to open it.
typedef ScreenSize = ({String name, OpenApp open});

/// The two looks (Settings > Appearance). Only Frosted Glass is stored as pictures; Flat is
/// checked for fit at every size (fewer pictures in git, his call).
const looks = {'glass': true, 'flat': false};

final _film = PlexItem(ratingKey: '1', key: '/library/metadata/1', type: 'movie', title: 'Film 1', year: 1991, duration: 6000000, thumb: '/library/metadata/1/thumb/1', art: '/library/metadata/1/art/1');

final _saga = Franchise(
  name: 'Long Saga Collection',
  overview: 'A long film series.',
  parts: [
    for (var i = 1; i <= 6; i++)
      FranchisePart(
        title: 'Saga $i',
        plex: PlexItem(ratingKey: '$i', key: '/library/metadata/$i', type: 'movie', title: 'Film $i', year: 1990 + i, duration: 6000000, thumb: '/library/metadata/$i/thumb/1', audienceRating: 6 + (i % 4) / 2),
      ),
  ],
);

/// A context inside the shell, for opening dialogs and sheets.
BuildContext _inShell(WidgetTester t) => t.element(find.descendant(of: find.byType(ShellNav), matching: find.byType(Navigator)).first);

Future<void> Function(WidgetTester) _page(Dest d) => (t) => goldenGo(t, d);

Future<void> Function(WidgetTester) _dialog(Future<void> Function(BuildContext) show) => (t) async {
  unawaited(show(_inShell(t)));
  await goldenSettle(t);
};

/// Settings with its [n]th section open (0 is the one it opens on). A TV walks the categories
/// with Down, as a remote does; touch and desktop tap the section's name.
Future<void> Function(WidgetTester) _settings(String label, int n) => (t) async {
  await goldenGo(t, const SettingsDest());
  if (isTv) {
    for (var i = 0; i < n; i++) {
      await press(t, LogicalKeyboardKey.arrowDown);
    }
  } else if (n > 0) {
    await t.tap(find.text(label).first);
  }
  await goldenSettle(t);
};

/// The settings sections in the order each layout lists them (TV and desktop share tabs).
List<String> get _settingsSections => isTouch
    ? ['Plex', 'Add-ons', 'Tracking', 'Playback', 'Audio & Subtitles', 'Video', 'Appearance', 'Notifications', 'Advanced', 'About']
    : ['Servers', 'Playback', 'Audio & Subtitles', 'Video', 'Appearance', 'Notifications', 'Tracking', 'Advanced'];

String _slug(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '_');

/// Every screen and overlay, by the name its pictures get.
Map<String, Future<void> Function(WidgetTester)> get screens => {
  'home': (t) async {},
  'movies': _page(const LibraryDest('1')),
  'shows': _page(const LibraryDest('2')),
  'movie': _page(const ItemDest('1')),
  'show': _page(const ItemDest('201')),
  'person': _page(const PersonDest(name: 'Actor 1', plexTagId: 7001)),
  'search': _page(const SearchDest('Film')),
  'trending': _page(const TrendingDest()),
  'moods': _page(const MoodsDest()),
  'channels': _page(const ChannelsDest()),
  'collections': _page(const CollectionsDest()),
  'collection': _page(CollectionDest(_saga)),
  'tv_networks': _page(const TvCollectionsDest()),
  'tv_network': _page(const TvCollectionDest('saturday')),
  'requests': _page(const RequestsDest()),
  'seerr_title': _page(const SeerrDest('movie', 5001)),
  for (final (i, s) in _settingsSections.indexed) 'settings_${_slug(s)}': _settings(s, i),
  'profiles': _dialog((c) => showProfiles(c)),
  'shuffle': _dialog(showShuffle),
  if (isTouch) 'poster_menu': _dialog((c) => showPosterMenu(c, _film)),
  'watch_together': _dialog((c) => showTogether(c, _film)),
  'channel_editor': _dialog((c) => showChannelEditor(c)),
  'licenses': _dialog(showLicenses),
};

/// One test per screen, size and look; Frosted Glass is drawn to goldens/SIZE_SCREEN.png.
void screenTests(List<ScreenSize> sizes, {required bool skip}) {
  goldenSetUp();
  for (final size in sizes) {
    for (final look in looks.entries) {
      group('${size.name} ${look.key}', () {
        for (final s in screens.entries) {
          testWidgets(s.key, (t) async {
            await size.open(t, before: (a) => a.settings = a.settings.copyWith(glass: look.value));
            await s.value(t);
            await expectScreen(t, '${size.name}_${s.key}', picture: look.value);
          }, skip: skip);
        }
      });
    }
  }
}
