// Golden screenshots: whole screens drawn at phone, tablet, TV and desktop sizes and compared
// with the pictures in test/golden/goldens/. A layout that moves shows up as a failed test
// with a before / after / difference picture in test/golden/failures/.
//
// The pictures are made on Linux with the pinned Flutter (the CI image), where text and
// blur come out the same every time. On other systems the tests skip themselves; set
// LIQUIFLUX_GOLDENS=1 to run them anyway.
//
//   tools/goldens.sh            compare (what CI runs)
//   tools/goldens.sh --update   redraw the pictures after a change that is meant to be seen
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:console_app/ui/nav.dart';
import 'package:console_app/ui/pages/home_page.dart';
import 'package:console_ui/console_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';


/// Whether golden tests run here at all (see the top of this file).
final bool goldensHere = Platform.isLinux || Platform.environment['LIQUIFLUX_GOLDENS'] == '1';

/// The share of pixels that may differ before a screen counts as changed. Above zero so a
/// different CPU's rounding in a blur can't fail a build; a real layout change moves far more.
const double goldenTolerance = 0.0001;

/// Call first in main(): real fonts, pictures for posters, and the forgiving comparison.
void goldenSetUp() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadFonts();
    final current = goldenFileComparator;
    if (current is LocalFileComparator && current is! _Tolerant) {
      goldenFileComparator = _Tolerant(Uri.parse('${current.basedir}golden_harness.dart'));
    }
  });
  // Flutter checks at the end of each test that this is unset again: expectScreen does that.
  setUp(() {
    debugNetworkImageHttpClientProvider = () => _FakeImages();
    // The same spotlights and rows every run.
    HomePage.random = () => Random(7);
    ArtColor.clear();
  });
  tearDownAll(() => HomePage.random = Random.new);
}

/// Redraws [view] at [ratio] device pixels per logical pixel without changing the layout,
/// so the stored pictures stay small. Call after tvApp / touchApp.
void goldenScale(WidgetTester t, {double ratio = 1}) {
  final old = t.view.devicePixelRatio;
  final f = ratio / old;
  final p = t.view.padding;
  final i = t.view.viewInsets;
  t.view.physicalSize = t.view.physicalSize * f;
  t.view.devicePixelRatio = ratio;
  t.view.padding = FakeViewPadding(left: p.left * f, top: p.top * f, right: p.right * f, bottom: p.bottom * f);
  t.view.viewInsets = FakeViewPadding(left: i.left * f, top: i.top * f, right: i.right * f, bottom: i.bottom * f);
}

/// Lets pictures decode (real time) and pages settle (test time). Then, while artwork
/// colours are still being worked out (ArtTint, such as the rail's edge tab), keeps going
/// until they're in and their 600 ms fade is done: on a busy runner the fixed rounds weren't
/// always enough, and the tab was drawn in a colour from partway through.
Future<void> goldenSettle(WidgetTester t, {int rounds = 12}) async {
  Future<void> round() async {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await t.pump(const Duration(milliseconds: 250));
  }

  final asked = ArtColor.asks;
  for (var i = 0; i < rounds; i++) {
    await round();
  }
  if (ArtColor.working == 0 && ArtColor.asks == asked) return;
  // A tint is on its way: go on until for three rounds (750 ms, past its 600 ms fade) none
  // is being worked out and none newly asked for. A cached one fades in all the same.
  var quiet = 0, seen = ArtColor.asks;
  for (var i = 0; i < 200 && quiet < 3; i++) {
    await round();
    if (ArtColor.working == 0 && ArtColor.asks == seen) {
      quiet++;
    } else {
      quiet = 0;
      seen = ArtColor.asks;
    }
  }
}

/// The shell's navigator, to open a page directly.
ShellNav shellNav(WidgetTester t) => ShellNav.of(t.element(find.descendant(of: find.byType(ShellNav), matching: find.byType(Navigator)).first));

/// Opens [d] from the top level and waits for it.
Future<void> goldenGo(WidgetTester t, Dest d) async {
  shellNav(t).go(d);
  await goldenSettle(t);
}

/// Checks that the screen fits (no layout error, no text cut off) and, with [picture],
/// compares it with goldens/[name].png.
Future<void> expectScreen(WidgetTester t, String name, {bool picture = true}) async {
  await goldenSettle(t, rounds: 4);
  final problems = [?_layoutError(t.takeException()), ...clippedText(t)];
  try {
    if (picture) await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  } finally {
    debugNetworkImageHttpClientProvider = null;
  }
  // After the picture, so a failure still leaves it in failures/ to look at.
  expect(problems, isEmpty, reason: '$name does not fit its screen');
  // Take the app down and let its timers (focus hints, row refreshes) run out, as the test
  // framework wants none left over.
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(minutes: 1));
}

/// A layout error (RenderFlex overflow, an unbounded box...) as one line, or null for none.
String? _layoutError(Object? e) {
  if (e == null) return null;
  final text = e is FlutterError ? e.message.split('\n').first : '$e';
  return 'layout: $text';
}

/// Text that is cut off without an ellipsis: it needs more room than its box gives it
/// (TextOverflow.clip or visible). Ellipsized and faded text is cut on purpose.
List<String> clippedText(WidgetTester t) {
  final out = <String>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.hasSize && o.overflow != TextOverflow.ellipsis && o.overflow != TextOverflow.fade && _cut(o)) {
      out.add('text cut off: "${o.text.toPlainText().replaceAll('\n', ' ').trim()}"');
    }
    o.visitChildren(visit);
  }

  t.binding.rootElement?.renderObject?.visitChildren(visit);
  return out;
}

/// Whether [o]'s text needs more room than its box has.
bool _cut(RenderParagraph o) {
  if (o.didExceedMaxLines) return true;
  final oneLine = !o.softWrap || o.maxLines == 1;
  final width = oneLine ? o.getMaxIntrinsicWidth(double.infinity) : o.getMinIntrinsicWidth(double.infinity);
  final height = o.getDryLayout(BoxConstraints(maxWidth: o.size.width)).height;
  return width > o.size.width + 0.5 || height > o.size.height + 0.5;
}

// ---------------------------------------------------------------------------------------

/// Loads every font the app ships (its text fonts and both icon sets), from the same list
/// the real app reads. Tests otherwise draw every letter and icon as a box.
Future<void> _loadFonts() async {
  final manifest = jsonDecode(await rootBundle.loadString('FontManifest.json')) as List;
  for (final family in manifest.cast<Map<String, dynamic>>()) {
    final loader = FontLoader(family['family'] as String);
    for (final font in (family['fonts'] as List).cast<Map<String, dynamic>>()) {
      loader.addFont(rootBundle.load(font['asset'] as String));
    }
    await loader.load();
  }
}

class _Tolerant extends LocalFileComparator {
  _Tolerant(super.testFile);

  @override
  Future<bool> compare(Uint8List imageBytes, Uri golden) async {
    final result = await GoldenFileComparator.compareLists(imageBytes, await getGoldenBytes(golden));
    if (result.passed || result.diffPercent <= goldenTolerance) {
      result.dispose();
      return true;
    }
    final error = await generateFailureOutput(result, golden, basedir);
    result.dispose();
    throw FlutterError(error);
  }
}

// --- Posters and backdrops: every image address gets its own two-colour picture, so pages
// look like pages (and art-coloured glass has colours to pick up) without a network.

class _FakeImages implements HttpClient {
  @override
  bool autoUncompress = false;

  @override
  Future<HttpClientRequest> getUrl(Uri url) async => _Request(url);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.url);
  final Uri url;

  @override
  final HttpHeaders headers = _Headers();

  @override
  Future<HttpClientResponse> close() async => _Response(_picture(_seed(url)));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.bytes);
  final Uint8List bytes;

  @override
  int get statusCode => HttpStatus.ok;

  @override
  int get contentLength => bytes.length;

  @override
  HttpClientResponseCompressionState get compressionState => HttpClientResponseCompressionState.notCompressed;

  @override
  StreamSubscription<List<int>> listen(void Function(List<int> event)? onData, {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.value(bytes).listen(onData, onError: onError, onDone: onDone, cancelOnError: cancelOnError);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final Map<String, Uint8List> _pictures = {};

/// What makes one picture different from another: the address without sizes and tokens.
String _seed(Uri url) {
  final inner = url.queryParameters['url'];
  return inner ?? url.path;
}

/// A 16x24 PNG (400x160 for a clear logo, wide and big like Plex's), a slanted blend of two
/// colours taken from [seed].
Uint8List _picture(String seed) => _pictures.putIfAbsent(seed, () {
  var h = 0x811c9dc5;
  for (final c in seed.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  final a = HSVColor.fromAHSV(1, (h % 360).toDouble(), 0.55, 0.75).toColor();
  final b = HSVColor.fromAHSV(1, ((h >> 9) % 360).toDouble(), 0.6, 0.3).toColor();
  final logo = seed.contains('clearLogo');
  final w = logo ? 400 : 16, ht = logo ? 160 : 24;
  final raw = BytesBuilder();
  for (var y = 0; y < ht; y++) {
    raw.addByte(0);
    for (var x = 0; x < w; x++) {
      final c = Color.lerp(a, b, (x + 2 * y) / (w + 2 * ht))!;
      raw.add([(c.r * 255).round(), (c.g * 255).round(), (c.b * 255).round()]);
    }
  }
  final out = BytesBuilder()..add([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  void chunk(String type, List<int> data) {
    final body = [...ascii.encode(type), ...data];
    out
      ..add(_u32(data.length))
      ..add(body)
      ..add(_u32(_crc(body)));
  }

  chunk('IHDR', [..._u32(w), ..._u32(ht), 8, 2, 0, 0, 0]);
  chunk('IDAT', zlib.encode(raw.toBytes()));
  chunk('IEND', const []);
  return out.toBytes();
});

List<int> _u32(int v) => [(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255];

int _crc(List<int> data) {
  var c = 0xffffffff;
  for (final b in data) {
    c ^= b;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xedb88320 ^ (c >> 1) : c >> 1;
    }
  }
  return c ^ 0xffffffff;
}
