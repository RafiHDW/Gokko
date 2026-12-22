import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'aes_gcm_cipher.dart';
import 'dpapi_cipher.dart';

/// Encrypts and decrypts with a key the operating system guards.
abstract interface class SecretCipher {
  /// Marks what this cipher sealed. Never reuse one for another format.
  String get tag;

  Uint8List seal(Uint8List plain);

  /// Throws when [sealed] is not this device's.
  Uint8List open(Uint8List sealed);
}

/// Seals keys and logins before they are written to the database or the
/// preferences, and opens them after reading.
///
/// A sealed value sits where the plain one was, so a save, a delete, a copy
/// or a rolled back restore of a connection treats its key like any other
/// field. Only the key that opens it lives in the platform's secure store:
/// Windows seals for the signed-in Windows account (DPAPI); on Android the
/// data key is wrapped by a key inside the Android Keystore.
///
/// Where there is no such store, or it fails, [seal] returns the text as it
/// is: the app keeps working as it did before and tries again at the next
/// start. iOS, macOS and Linux have none here yet.
class SecretBox {
  SecretBox(this._cipher);

  static SecretBox instance = SecretBox(null);

  static const _prefix = 'gokko-key:';
  static final _token = RegExp('$_prefix([a-z0-9]+):([A-Za-z0-9_-]+)');
  static final _whole = RegExp('^$_prefix([a-z0-9]+):([A-Za-z0-9_-]+)\$');

  static const _channel = MethodChannel('app.glaze.flutter/secrets');

  final SecretCipher? _cipher;

  bool get isAvailable => _cipher != null;

  /// Prepares [instance]. Never throws.
  static Future<void> init() async {
    try {
      if (Platform.isWindows) {
        instance = SecretBox(DpapiCipher());
      } else if (Platform.isAndroid) {
        final key = await _channel
            .invokeMethod<Uint8List>('dataKey')
            .timeout(const Duration(seconds: 10));
        if (key != null) instance = SecretBox(AesGcmCipher(key));
      }
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          // The error of a cipher says nothing about the value.
          exception: error,
          stack: stackTrace,
          library: 'secrets',
          context: ErrorDescription('the secure store could not be opened'),
        ),
      );
    }
  }

  static bool isSealed(String? value) =>
      value != null && _whole.hasMatch(value);

  /// Whether [text] is or holds a sealed value.
  static bool holdsSealed(String text) =>
      text.contains(_prefix) && _token.hasMatch(text);

  /// [plain] sealed, or [plain] itself when it cannot be: a value is only
  /// replaced by one that was opened again and compared.
  String seal(String plain) {
    final cipher = _cipher;
    if (cipher == null || plain.isEmpty || isSealed(plain)) return plain;
    try {
      final bytes = cipher.seal(utf8.encode(plain));
      final sealed =
          '$_prefix${cipher.tag}:${base64Url.encode(bytes).replaceAll('=', '')}';
      return open(sealed) == plain ? sealed : plain;
    } catch (_) {
      return plain;
    }
  }

  /// What [stored] stands for: text that is not sealed as it is, and null
  /// when it was sealed on another device or its key cannot be reached now.
  String? open(String? stored) {
    if (stored == null) return null;
    final m = _whole.firstMatch(stored);
    if (m == null) return stored;
    final cipher = _cipher;
    if (cipher == null || cipher.tag != m[1]) return null;
    try {
      return utf8.decode(
        cipher.open(base64Url.decode(base64Url.normalize(m[2]!))),
      );
    } catch (_) {
      return null;
    }
  }

  /// Whether [stored] is sealed and cannot be opened.
  bool isLocked(String? stored) => isSealed(stored) && open(stored) == null;

  /// [text] with every sealed value in it opened, a JSON document included.
  /// One that cannot be opened becomes empty.
  String openText(String text) {
    if (!holdsSealed(text)) return text;
    if (isSealed(text)) return open(text) ?? '';
    return text.replaceAllMapped(_token, (m) {
      final json = jsonEncode(open(m[0]) ?? '');
      return json.substring(1, json.length - 1);
    });
  }

  /// Whether [text] holds a sealed value that cannot be opened.
  bool holdsLocked(String text) =>
      holdsSealed(text) &&
      _token.allMatches(text).any((m) => open(m[0]) == null);
}
