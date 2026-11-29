// Chapter names from a file's own tags (issue #63): Whiplash showed "绗?01 绔?" in the player
// bar, which is "第 01 章" saved as UTF-8 and read as GBK on the way into Plex.
import 'package:console_core/console_core.dart';
import 'package:test/test.dart';

PlexChapter chapter(Object? tag, {int? index = 1}) => PlexChapter.fromJson({'tag': tag, 'index': index, 'startTimeOffset': 0, 'endTimeOffset': 1000});

void main() {
  group('readableTag', () {
    test('plain names in any script stay as they are', () {
      for (final s in ['Chapter 1', 'Opening Credits', 'Fletcher’s Band', 'Café', '第 01 章', '第1章 はじめに', '1장', 'Глава 3', 'What now？', 'Who? Me?', 'なぜか?', '누구?', 'なぜ? 本当に', 'Part 2: 誰?']) {
        expect(readableTag(s), s, reason: s);
      }
    });

    test('UTF-8 read as GBK, with lost bytes turned into "?", is past saving', () {
      expect(readableTag('绗?01 绔?'), '');
      expect(readableTag('绗?1绔?'), '');
      expect(readableTag('绗?竴'), '', reason: 'a "?" inside a word');
    });

    test('the replacement character and private-use codes are past saving', () {
      expect(readableTag('Chapter �1'), '');
      expect(readableTag(''), '');
    });

    test('UTF-8 read as Latin-1 or Windows-1252 is put back', () {
      expect(readableTag('CafÃ©'), 'Café');
      expect(readableTag('Fletcherâ€™s Band'), 'Fletcher’s Band');
      expect(readableTag('ç¬¬ 01 ç«\u00A0'), '第 01 章');
    });

    test('Latin text that only looks like it is left alone', () {
      expect(readableTag('Ça va'), 'Ça va');
      expect(readableTag('Ã la carte'), 'Ã la carte');
    });

    test('control characters go and long names are cut', () {
      expect(readableTag('Part\n2'), 'Part 2');
      expect(readableTag('x' * 200).runes.length, 80);
      expect(readableTag(null), '');
    });
  });

  group('PlexChapter', () {
    test('a garbled tag falls back to "Chapter N"', () {
      final c = chapter('绗?01 绔?', index: 1);
      expect(c.title, '');
      expect(c.label, 'Chapter 1');
    });

    test('a readable tag is its own label', () {
      expect(chapter('The Audition').label, 'The Audition');
    });

    test('no name and no number gives no label', () {
      expect(chapter(null, index: null).label, '');
      expect(chapter(42, index: null).label, '');
    });
  });
}
