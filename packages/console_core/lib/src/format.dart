/// Display formatting shared by every app.
library;

import 'dart:convert' show utf8;

String formatDuration(int? ms) {
  if (ms == null || ms <= 0) return '';
  final m = (ms / 60000).round();
  final h = m ~/ 60;
  return h > 0 ? '${h}h ${m % 60}m' : '${m}m';
}

String formatBytes(num n) {
  if (n <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var i = 0;
  var v = n.toDouble();
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return '${v.toStringAsFixed(i >= 3 ? 2 : 0)} ${units[i]}';
}

/// "18m", "2h 5m", "1d 3h" from now until [t].
String? formatTimeUntil(DateTime? t, {DateTime? now}) {
  if (t == null) return null;
  final ms = t.difference(now ?? DateTime.now()).inMilliseconds;
  if (ms <= 60000) return 'under 1m';
  final m = (ms / 60000).round();
  final d = m ~/ 1440;
  final h = (m % 1440) ~/ 60;
  if (d > 0) return '${d}d ${h}h';
  if (h > 0) return '${h}h ${m % 60}m';
  return '${m}m';
}

/// "7:42 PM" today, "Tue 7:42 PM" otherwise.
String formatClock(DateTime t, {DateTime? now}) {
  final local = t.toLocal();
  final n = (now ?? DateTime.now()).toLocal();
  final h12 = local.hour % 12 == 0 ? 12 : local.hour % 12;
  final clock = '$h12:${local.minute.toString().padLeft(2, '0')} ${local.hour < 12 ? 'AM' : 'PM'}';
  final sameDay = local.year == n.year && local.month == n.month && local.day == n.day;
  if (sameDay) return clock;
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${days[local.weekday - 1]} $clock';
}

String formatAgo(DateTime t, {DateTime? now}) {
  final s = (now ?? DateTime.now()).difference(t).inSeconds;
  if (s < 60) return 'Just now';
  if (s < 3600) return '${s ~/ 60}m ago';
  if (s < 86400) return '${s ~/ 3600}h ago';
  return '${s ~/ 86400}d ago';
}

String yearOf(String? iso) => iso != null && iso.length >= 4 ? iso.substring(0, 4) : '';

/// "September 22, 2011"
String formatDate(DateTime d) {
  const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

/// "Nov 18, 2026"
String formatShortDate(DateTime d) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

// Line breaks, other control characters, bidi overrides and zero-width marks: nothing a
// name needs, and a way to spoof or break the text around it.
final _unprintable = RegExp(r'[\p{Cc}\p{Zl}\p{Zp}\u200B\u200E\u200F\u202A-\u202E\u2066-\u2069\uFEFF]+', unicode: true);

/// Text from someone else (a room member's name, a room's title) made safe to show: one
/// line, no control characters, at most [max] characters; [fallback] when nothing is left.
String cleanLabel(String? s, {int max = 60, String fallback = ''}) {
  if (s == null) return fallback;
  // Long input is cut before the clean-up so a huge string costs no more than a short one.
  final head = s.length > max * 4 ? s.substring(0, max * 4) : s;
  final t = head.replaceAll(_unprintable, ' ').replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  if (t.isEmpty) return fallback;
  final runes = t.runes;
  return runes.length <= max ? t : '${String.fromCharCodes(runes.take(max - 1)).trimRight()}…';
}

// Windows-1252's letters in 0x80-0x9F, back to their byte, for text that was UTF-8 read as
// Windows-1252 ("â€™" for "’"). Everything else in that encoding is the Latin-1 byte itself.
const _cp1252 = {
  0x20AC: 0x80, 0x201A: 0x82, 0x0192: 0x83, 0x201E: 0x84, 0x2026: 0x85, 0x2020: 0x86, 0x2021: 0x87,
  0x02C6: 0x88, 0x2030: 0x89, 0x0160: 0x8A, 0x2039: 0x8B, 0x0152: 0x8C, 0x017D: 0x8E, 0x2018: 0x91,
  0x2019: 0x92, 0x201C: 0x93, 0x201D: 0x94, 0x2022: 0x95, 0x2013: 0x96, 0x2014: 0x97, 0x02DC: 0x98,
  0x2122: 0x99, 0x0161: 0x9A, 0x203A: 0x9B, 0x0153: 0x9C, 0x017E: 0x9E, 0x0178: 0x9F,
};

// A UTF-8 lead byte read as Latin-1 or Windows-1252 (Ã, Â, â, ð…) followed by what was a
// continuation byte: the mark of UTF-8 decoded with the wrong character set.
final _latinMojibake = RegExp('[\u00C2-\u00F4][\u0080-\u00BF\u0152\u0153\u0160\u0161\u0178\u017D\u017E\u0192\u02C6\u02DC\u2013\u2014\u2018-\u201E\u2020-\u2022\u2026\u2030\u2039\u203A\u20AC\u2122]');

// Han, kana or Hangul next to a plain "?": what's left when UTF-8 is read as GBK, Big5 or
// Shift-JIS and the bytes that don't fit become "?" ("第 01 章" shows as "绗?01 绔?"). One
// "?" after a word is ordinary ("なぜ?", "누구?"), so it takes two of them, or one inside a
// word.
const _cjk = r'[\u3040-\u30FF\u3400-\u4DBF\u4E00-\u9FFF\uAC00-\uD7AF\uF900-\uFAFF]';
final _cjkQuestion = RegExp('$_cjk\\?|\\?$_cjk');
final _cjkQuestionInside = RegExp('$_cjk\\?$_cjk');

// The replacement character, and the private-use area (where GBK's unassigned codes land).
final _broken = RegExp(r'[\uFFFD\uE000-\uF8FF]');

/// A name read from a file's own tags (a chapter title), made safe to show: UTF-8 that
/// was decoded as Latin-1 or Windows-1252 is put back, and text that is past saving (the
/// replacement character, or UTF-8 read as GBK or Big5 with "?" where bytes were lost)
/// gives ''. Then [cleanLabel] with [max].
String readableTag(String? s, {int max = 80}) {
  if (s == null) return '';
  var t = s;
  if (_latinMojibake.hasMatch(t)) t = _undoLatinMojibake(t) ?? t;
  if (_broken.hasMatch(t) || _cjkQuestion.allMatches(t).length >= 2 || _cjkQuestionInside.hasMatch(t)) return '';
  return cleanLabel(t, max: max);
}

String? _undoLatinMojibake(String s) {
  final bytes = <int>[];
  for (final r in s.runes) {
    final b = r <= 0xFF ? r : _cp1252[r];
    if (b == null) return null;
    bytes.add(b);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  }
}
