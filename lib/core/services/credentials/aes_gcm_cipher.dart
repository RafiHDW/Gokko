import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'secret_box.dart';

/// AES-256-GCM with a random nonce in front of every value. Used with a key
/// that the platform's secure store hands out at startup.
class AesGcmCipher implements SecretCipher {
  AesGcmCipher(this._key) {
    if (_key.length != 32) throw ArgumentError('expected a 256-bit key');
  }

  static const _nonceLength = 12;
  static const _tagBits = 128;

  final Uint8List _key;
  final _random = Random.secure();

  @override
  String get tag => 'a1';

  @override
  Uint8List seal(Uint8List plain) {
    final nonce = Uint8List.fromList([
      for (var i = 0; i < _nonceLength; i++) _random.nextInt(256),
    ]);
    return Uint8List.fromList([...nonce, ..._run(true, nonce, plain)]);
  }

  @override
  Uint8List open(Uint8List sealed) => _run(
    false,
    Uint8List.sublistView(sealed, 0, _nonceLength),
    Uint8List.sublistView(sealed, _nonceLength),
  );

  Uint8List _run(bool encrypt, Uint8List nonce, Uint8List input) =>
      (GCMBlockCipher(AESEngine())..init(
            encrypt,
            AEADParameters(KeyParameter(_key), _tagBits, nonce, Uint8List(0)),
          ))
          .process(input);
}
