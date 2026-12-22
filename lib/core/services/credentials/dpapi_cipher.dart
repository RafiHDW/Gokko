import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'secret_box.dart';

final class _Blob extends Struct {
  @Uint32()
  external int length;
  external Pointer<Uint8> data;
}

typedef _CryptNative =
    Int32 Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_Blob>,
    );
typedef _Crypt =
    int Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_Blob>,
    );

/// Windows Data Protection: Windows itself keeps the key, tied to the
/// signed-in account. Another account or computer cannot open the result.
class DpapiCipher implements SecretCipher {
  static const _noPrompt = 0x1;

  static final _crypt32 = DynamicLibrary.open('crypt32.dll');
  static final _protect = _crypt32.lookupFunction<_CryptNative, _Crypt>(
    'CryptProtectData',
  );
  static final _unprotect = _crypt32.lookupFunction<_CryptNative, _Crypt>(
    'CryptUnprotectData',
  );
  static final _localFree = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Pointer<Void> Function(Pointer<Void>),
        Pointer<Void> Function(Pointer<Void>)
      >('LocalFree');

  @override
  String get tag => 'w1';

  @override
  Uint8List seal(Uint8List plain) => _run(_protect, plain);

  @override
  Uint8List open(Uint8List sealed) => _run(_unprotect, sealed);

  static Uint8List _run(_Crypt crypt, Uint8List input) => using((arena) {
    final bytes = arena<Uint8>(input.isEmpty ? 1 : input.length);
    bytes.asTypedList(input.length).setAll(0, input);
    final source = arena<_Blob>();
    source.ref
      ..length = input.length
      ..data = bytes;
    final result = arena<_Blob>();
    final ok = crypt(
      source,
      nullptr,
      nullptr,
      nullptr,
      nullptr,
      _noPrompt,
      result,
    );
    bytes.asTypedList(input.length).fillRange(0, input.length, 0);
    if (ok == 0) throw StateError('Windows data protection refused');
    final out = result.ref.data.asTypedList(result.ref.length);
    final copy = Uint8List.fromList(out);
    out.fillRange(0, out.length, 0);
    _localFree(result.ref.data.cast());
    return copy;
  });
}
