import 'package:console_app/app_info.dart';
import 'package:console_app/services/settings_store.dart';
import 'package:console_app/state/app_state.dart';
import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/pages/home_page.dart';
import 'package:console_app/ui/pages/trending_page.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'tv_harness.dart';

Future<void> settle(WidgetTester t, [int frames = 30]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

const trendingTip = ValueKey('rail-tip:Trending');
const outsideRows = ['Trending, Not in Your Library', 'Top 10 Not in Your Library'];

/// Words a Samsung build never shows unless Seerr gave them (the store review asks for no
/// other company's brands, and no titles from outside the library without Seerr).
const brands = ['Netflix', 'Hulu', 'Disney', 'Prime Video', 'HBO', 'Apple TV', 'Paramount', 'Peacock', 'Tudum', 'Adult Swim'];

void expectNoBrands() {
  for (final b in brands) {
    expect(find.textContaining(b), findsNothing, reason: b);
  }
}

void seerrOff(AppState s) => s
  ..settings = const Settings(clientId: 'c', plexUrl: 'http://plex.test:32400', plexToken: 'tok', seerrUrl: 'http://seerr.test', seerrApiKey: 'key')
  ..seerr = null
  ..seerrConn = Conn.off;

/// Turned on, but Seerr turned the sign-in away (or can't be reached).
void seerrNotSignedIn(AppState s) => s
  ..seerrConn = Conn.failed
  ..seerrError = 'Unauthorized (401)';

/// The Samsung store build (LIQUIFLUX_STORE=samsung): Trending, and every row of titles from
/// outside the library, only once Seerr is signed in and answering; "Popular on" rows are the
/// services Seerr lists, under Seerr's names, without the shops that rent or sell.
void main() {
  test('only the Samsung build waits for Seerr and asks it for the services', () {
    expect(trendingNeedsSeerrInBuild, storeBuild == 'samsung');
    expect(seerrProviderRowsInBuild, storeBuild == 'samsung');
  });

  testWidgets('Samsung, Seerr off: no Trending, no outside rows, no Discovery settings', (t) async {
    await tvApp(t, samsung: true, before: seerrOff);
    expect(find.text('Continue Watching'), findsWidgets);
    expect(find.byKey(trendingTip), findsNothing);
    for (final r in outsideRows) {
      expect(find.text(r), findsNothing, reason: r);
    }
    expectNoBrands();
    ShellNav.of(t.element(find.byType(HomePage))).go(const SettingsDest());
    await settle(t);
    expect(find.text('Discovery'), findsNothing);
    expect(find.text('Streaming Region'), findsNothing);
    expectNoBrands();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('Samsung, Seerr on but not signed in: no Trending, no outside rows', (t) async {
    await tvApp(t, samsung: true, before: seerrNotSignedIn);
    expect(find.byKey(trendingTip), findsNothing);
    for (final r in outsideRows) {
      expect(find.text(r), findsNothing, reason: r);
    }
    expectNoBrands();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('other builds keep offering Trending once Seerr is set up', (t) async {
    await tvApp(t, before: seerrNotSignedIn);
    expect(find.byKey(trendingTip), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('Samsung, Seerr lost after its rows loaded: they go, and Trending with them', (t) async {
    final app = await tvApp(t, samsung: true);
    expect(find.byKey(trendingTip), findsOneWidget);
    expect(find.text('Trending, Not in Your Library'), findsOneWidget);
    seerrNotSignedIn(app);
    app.notifyListeners();
    await settle(t, 10);
    expect(find.byKey(trendingTip), findsNothing);
    for (final r in outsideRows) {
      expect(find.text(r), findsNothing, reason: r);
    }
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets("Samsung, Seerr connected: Trending's service rows carry Seerr's names", (t) async {
    await tvApp(t, samsung: true);
    expect(find.byKey(trendingTip), findsOneWidget);
    expect(find.text('Trending, Not in Your Library'), findsOneWidget);
    ShellNav.of(t.element(find.byType(HomePage))).go(const TrendingDest());
    await settle(t, 40);
    expect(find.byType(TrendingPage), findsOneWidget);
    expect(find.text('On Streaming'), findsOneWidget);
    expect(find.textContaining('Netflix Top 10'), findsNothing);
    expect(find.textContaining('Top 10 Movies on'), findsNothing);
    final list = find.descendant(of: find.byType(TrendingPage), matching: find.byType(Scrollable)).first;
    // In Seerr's order (the more prominent place of a service on both lists): Brook TV (2),
    // Streamly (3), Series Only (4). Scrolling only goes down, so a row out of order fails.
    String? before;
    for (final name in ['Brook TV', 'Streamly', 'Series Only']) {
      final row = find.text('Popular on $name');
      await t.scrollUntilVisible(row, 200, scrollable: list);
      expect(row, findsOneWidget, reason: name);
      final above = before == null ? null : find.text('Popular on $before');
      if (above != null && above.evaluate().isNotEmpty) expect(t.getTopLeft(above).dy, lessThan(t.getTopLeft(row).dy), reason: '$before above $name');
      before = name;
    }
    await t.scrollUntilVisible(find.text('By Genre'), 200, scrollable: list);
    for (final shop in ['Cine Shop Store', 'Rent-a-Reel', 'No Id']) {
      expect(find.textContaining(shop, skipOffstage: false), findsNothing, reason: shop);
    }
    expectNoBrands();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('Samsung, Seerr connected: Streaming Region names no service', (t) async {
    await tvApp(t, samsung: true);
    ShellNav.of(t.element(find.byType(HomePage))).go(const SettingsDest());
    await settle(t);
    expect(find.text('Streaming Region'), findsOneWidget);
    expectNoBrands();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
  });
}
