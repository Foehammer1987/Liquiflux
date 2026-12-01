import 'dart:convert';
import 'dart:ffi';

typedef _GetN = Int32 Function(Pointer<Uint8> key, Pointer<Pointer<Uint8>> value);
typedef _Get = int Function(Pointer<Uint8> key, Pointer<Pointer<Uint8>> value);
typedef _MallocN = Pointer<Void> Function(IntPtr size);
typedef _Malloc = Pointer<Void> Function(int size);
typedef _FreeN = Void Function(Pointer<Void> p);
typedef _Free = void Function(Pointer<Void> p);

/// The Samsung TV's Tizen platform version from its system-info library, e.g. "6.0" on a 2021
/// set and "9.0" on a 2025 one; null when it can't be read. Call only on Tizen.
String? readTizenPlatformVersion() {
  try {
    final get = DynamicLibrary.open('libcapi-system-info.so.0').lookupFunction<_GetN, _Get>('system_info_get_platform_string');
    final libc = DynamicLibrary.process();
    final malloc = libc.lookupFunction<_MallocN, _Malloc>('malloc');
    final free = libc.lookupFunction<_FreeN, _Free>('free');
    final key = utf8.encode('http://tizen.org/feature/platform.version');
    final k = malloc(key.length + 1).cast<Uint8>();
    final out = malloc(sizeOf<Pointer<Uint8>>()).cast<Pointer<Uint8>>();
    try {
      k.asTypedList(key.length + 1)
        ..setAll(0, key)
        ..[key.length] = 0;
      out.value = nullptr;
      if (get(k, out) != 0 || out.value == nullptr) return null;
      final v = out.value;
      var n = 0;
      while (v[n] != 0) {
        n++;
      }
      final s = utf8.decode(v.asTypedList(n));
      free(v.cast());
      return s;
    } finally {
      free(k.cast());
      free(out.cast());
    }
  } catch (_) {
    return null;
  }
}
