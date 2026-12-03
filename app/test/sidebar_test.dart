import 'dart:io';

import 'package:console_app/services/settings_store.dart';
import 'package:console_app/state/app_state.dart';
import 'package:console_core/console_core.dart';
import 'package:flutter_test/flutter_test.dart';

import 'settings_store_test.dart' show FakeSecrets;

void main() {
  test('Settings > Appearance > Sidebar: hidden pages and library order, per server and user, kept on disk', () async {
    final dir = Directory.systemTemp.createTempSync('liquiflux-sidebar');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = SettingsStore(secrets: FakeSecrets(), folder: () async => dir);
    final app = AppState(store)
      ..settings = const Settings(clientId: 'c')
      ..server = PlexServerInfo(name: 'Home', version: '1', machineIdentifier: 'm')
      ..sections = [PlexSection(key: '1', title: 'Movies', type: 'movie'), PlexSection(key: '2', title: 'TV Shows', type: 'show'), PlexSection(key: '3', title: 'Anime', type: 'show')];
    String titles(List<PlexSection> s) => s.map((x) => x.title).join(',');

    expect(titles(app.sidebarSections), 'Movies,TV Shows,Anime');
    await app.setSidebar(order: ['3', '1', '2'], hidden: {'channels', 'library:2'});
    expect(titles(app.sidebarSections), 'Anime,Movies');
    expect(app.sidebarShows('channels'), isFalse);
    expect(app.sidebarShows('moods'), isTrue);

    // A library added on the server later goes last; one removed is dropped.
    app.sections = [...app.sections.where((s) => s.key != '1'), PlexSection(key: '4', title: 'Kids', type: 'movie')];
    expect(titles(app.orderedSections), 'Anime,TV Shows,Kids');

    // A switch flipped while the server is unreachable keeps the saved order, and a library
    // that's gone for now keeps its place for when it's back.
    final loaded = app.sections;
    app.sections = const [];
    await app.setSidebar(hidden: {'channels', 'library:2'});
    app.sections = loaded;
    expect(titles(app.orderedSections), 'Anime,TV Shows,Kids');
    await app.setSidebar(order: ['2', '3', '4']);
    app.sections = [...loaded, PlexSection(key: '1', title: 'Movies', type: 'movie')];
    expect(titles(app.orderedSections), 'TV Shows,Anime,Kids,Movies');

    // Another Plex Home user starts from the server's order with nothing hidden.
    app.settings = app.settings.copyWith(plexUserId: 'kid');
    expect(titles(app.sidebarSections), 'TV Shows,Anime,Kids,Movies');
    expect(app.sidebarShows('channels'), isTrue);

    await app.tweak((s) => s.copyWith(sidebarPulse: false));
    final back = await SettingsStore(secrets: FakeSecrets(), folder: () async => dir).load();
    expect(back.sidebarPulse, isFalse);
    expect(back.sidebar['m|'], {'hide': ['channels', 'library:2'], 'order': ['2', '3', '4', '1']});
  });
}
