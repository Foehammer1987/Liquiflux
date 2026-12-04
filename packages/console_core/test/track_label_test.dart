import 'package:console_core/console_core.dart';
import 'package:test/test.dart';

void main() {
  PlexStream audio(Map<String, dynamic> j) => PlexStream.fromJson({'streamType': 2, 'id': 1, ...j});

  test('a named track keeps Plex\'s long label', () {
    expect(audio({'extendedDisplayTitle': 'Commentary (English AC3 5.1)', 'displayTitle': 'English (AC3 5.1)'}).label, 'Commentary (English AC3 5.1)');
    expect(audio({'extendedDisplayTitle': '(Forced) English (AC3 5.1)', 'displayTitle': 'English (AC3 5.1)'}).label, '(Forced) English (AC3 5.1)');
  });

  test('a track with no name falls back to the short label, then the details (#157)', () {
    expect(audio({'extendedDisplayTitle': ' (English AC3 5.1)', 'displayTitle': 'English (AC3 5.1)'}).label, 'English (AC3 5.1)');
    expect(audio({'extendedDisplayTitle': ' (English AC3 5.1)'}).label, 'English AC3 5.1');
  });

  test('blank names fall back to language, then codec', () {
    expect(audio({'title': '', 'language': 'English', 'codec': 'ac3'}).label, 'English');
    expect(audio({'title': ' ', 'codec': 'ac3'}).label, 'AC3');
  });
}
