import 'package:flutter/services.dart';

import 'webos_diag.dart';

/// LG TVs: asks the TV to hand the remote's Back to the app. webOS keeps Home, Back and Exit
/// for itself (Back opens LG's exit popup) unless the window's key mask asks for them: the
/// webos-shell surface's set_key_mask, which LG's embedder offers as webos/system setKeyMask.
/// Its default mask is every key but those three (0xFFFFFFF8); this adds Back (2).
///
/// Neither call is documented for Flutter: each shape is tried in turn and every answer goes
/// to the diagnostic panel. The window property is how other webOS native apps ask for Back.
Future<void> claimWebOsBack() async {
  const system = MethodChannel('webos/system');
  const mask = 0xFFFFFFFA;
  // The mask as a 32-bit signed value, as an unsigned one, then bare.
  for (final args in const <Object>[
    {'keymask': mask - 0x100000000},
    {'keymask': mask},
    mask - 0x100000000,
  ]) {
    try {
      final r = await system.invokeMethod<Object?>('setKeyMask', args);
      WebOsDiag.log('setKeyMask $args: ok $r');
      break;
    } catch (e) {
      WebOsDiag.log('setKeyMask $args: $e');
    }
  }
  try {
    final r = await system.invokeMethod<Object?>('windowProperty', {'property': '_WEBOS_ACCESS_POLICY_KEYS_BACK', 'value': 'true'});
    WebOsDiag.log('windowProperty KEYS_BACK: ok $r');
  } catch (e) {
    WebOsDiag.log('windowProperty KEYS_BACK: $e');
  }
}
