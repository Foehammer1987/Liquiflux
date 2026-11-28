// House rules that the analyzer can't check. Run from the repository's top folder:
//
//   dart tools/house_rules.dart                    check (CI does this)
//   dart tools/house_rules.dart --update-baseline  accept today's findings as the baseline
//
// 1. Nothing private in the tree: LAN addresses and paths on one PC (a drive's src folder, a
//    user's home folder). These
//    are what tools/promote-to-github.ps1 refuses to push to GitHub, found here at pull-request
//    time instead of at release time. Old findings are listed per file in
//    tools/house_rules_baseline.json; a file may never have more than its baseline. Use
//    192.0.2.x, 198.51.100.x or 203.0.113.x for example addresses.
// 2. Links open only through openExternal (app/lib/services/links.dart), which allows
//    http and https and nothing else: no other file calls launchUrl.
import 'dart:convert';
import 'dart:io';

final _private = <RegExp>[
  RegExp(r'\b192\.168\.\d{1,3}\.\d{1,3}\b'),
  RegExp(r'\b10\.\d{1,3}\.\d{1,3}\.\d{1,3}\b'),
  RegExp(r'\b172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}\b'),
  RegExp(r'\b[A-Z]:[\\/]src\b', caseSensitive: false),
  RegExp(r'[\\/]Users[\\/](?!<|\$|%|Public\b|Default\b)[A-Za-z0-9._-]+', caseSensitive: false),
];

const _baselineFile = 'tools/house_rules_baseline.json';

/// Files the private-text rule skips: the scrub itself, this check, and its baseline.
const _skip = {'tools/promote-to-github.ps1', 'tools/house_rules.dart', _baselineFile};

const _textFiles = {
  'dart', 'md', 'yaml', 'yml', 'json', 'sh', 'ps1', 'mjs', 'js', 'html', 'css', 'txt', 'xml', 'gradle', 'kts', 'kt', 'java', 'swift', 'm', 'h', 'c', 'cc', 'cpp', 'cmake', 'plist', 'pbxproj', 'xcconfig', 'entitlements', 'rc', 'iss', 'cs', 'csproj', 'toml', 'properties', 'storyboard', 'xcscheme', 'podspec', 'rb', 'py', 'go', 'gitignore',
};

/// The private-looking lines of [text], as (line number, line).
List<(int, String)> privateLines(String text) {
  final out = <(int, String)>[];
  final lines = const LineSplitter().convert(text);
  for (var i = 0; i < lines.length; i++) {
    if (_private.any((p) => p.hasMatch(lines[i]))) out.add((i + 1, lines[i].trim()));
  }
  return out;
}

/// Whether [path]'s [text] calls launchUrl where it may not.
bool opensLinksItself(String path, String text) =>
    path.endsWith('.dart') && path.contains('/lib/') && path != 'app/lib/services/links.dart' && RegExp(r'\blaunchUrl(String)?\s*\(').hasMatch(text);

Future<void> main(List<String> args) async {
  final update = args.contains('--update-baseline');
  final listed = await Process.run('git', ['-c', 'core.quotepath=off', 'ls-files'], stdoutEncoding: utf8);
  if (listed.exitCode != 0) {
    stderr.writeln('house rules: git ls-files failed. Run from the repository.');
    exit(2);
  }
  final baselineSource = File(_baselineFile);
  final baseline = baselineSource.existsSync() ? (jsonDecode(baselineSource.readAsStringSync()) as Map<String, dynamic>).cast<String, int>() : <String, int>{};

  final found = <String, List<(int, String)>>{};
  final problems = <String>[];
  for (final path in const LineSplitter().convert(listed.stdout as String)) {
    final dot = path.lastIndexOf('.');
    final ext = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
    if (!_textFiles.contains(ext)) continue;
    final file = File(path);
    if (!file.existsSync()) continue;
    final String text;
    try {
      text = file.readAsStringSync();
    } on FileSystemException {
      continue; // not text after all
    }
    if (opensLinksItself(path, text)) problems.add('$path: calls launchUrl. Open links through openExternal (app/lib/services/links.dart).');
    if (_skip.contains(path)) continue;
    final hits = privateLines(text);
    if (hits.isNotEmpty) found[path] = hits;
  }

  if (update) {
    final sorted = {for (final k in found.keys.toList()..sort()) k: found[k]!.length};
    baselineSource.writeAsStringSync('${const JsonEncoder.withIndent('  ').convert(sorted)}\n');
    stdout.writeln('house rules: baseline written (${sorted.length} files, ${sorted.values.fold(0, (a, b) => a + b)} lines).');
  } else {
    for (final e in found.entries) {
      final allowed = baseline[e.key] ?? 0;
      if (e.value.length > allowed) {
        problems.add('${e.key}: ${e.value.length} private-looking line(s), baseline $allowed. A LAN address or a path on one PC must not be committed:');
        for (final (n, line) in e.value) {
          problems.add('    $n: ${line.length > 140 ? '${line.substring(0, 140)}...' : line}');
        }
      }
    }
  }

  if (problems.isEmpty) {
    if (!update) stdout.writeln('house rules: clean.');
    return;
  }
  problems.forEach(stdout.writeln);
  stdout.writeln('\nhouse rules: ${problems.where((p) => !p.startsWith('    ')).length} problem(s).');
  exit(1);
}
