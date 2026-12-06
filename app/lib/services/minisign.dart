import 'dart:convert';
import 'dart:typed_data';

import 'package:pinenacl/digests.dart' show Hash;
import 'package:pinenacl/ed25519.dart' show Signature, VerifyKey;

/// The trusted comment of [sig], a minisign signature file (https://jedisct1.github.io/minisign/),
/// when it signs [data] with one of [keys]; null when it doesn't, or can't be read.
///
/// [keys] are public keys as the second line of a minisign .pub file ("RW..."). Only the
/// prehashed "ED" signatures that minisign makes by default are taken.
String? minisignVerify(Uint8List data, String sig, List<String> keys) {
  try {
    final lines = const LineSplitter().convert(sig.trim());
    const trusted = 'trusted comment: ';
    if (lines.length != 4 || !lines[2].startsWith(trusted)) return null;
    final s = base64.decode(lines[1].trim());
    final global = base64.decode(lines[3].trim());
    if (s.length != 74 || global.length != 64 || s[0] != 0x45 || s[1] != 0x44) return null; // "ED"
    final keyId = s.sublist(2, 10);
    final comment = lines[2].substring(trusted.length);
    for (final k in keys) {
      final pk = base64.decode(k.trim());
      if (pk.length != 42 || pk[0] != 0x45 || pk[1] != 0x64) continue; // "Ed"
      if (!_same(pk.sublist(2, 10), keyId)) continue;
      final key = VerifyKey(Uint8List.fromList(pk.sublist(10)));
      final sig64 = Uint8List.fromList(s.sublist(10));
      if (!_verify(key, sig64, Hash.blake2b(data))) return null;
      // The global signature binds the trusted comment to this signature.
      if (!_verify(key, Uint8List.fromList(global), Uint8List.fromList([...sig64, ...utf8.encode(comment)]))) return null;
      return comment;
    }
  } catch (_) {}
  return null;
}

bool _verify(VerifyKey key, Uint8List sig, Uint8List message) {
  try {
    return key.verify(signature: Signature(sig), message: message);
  } catch (_) {
    return false; // pinenacl throws on a bad signature
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
