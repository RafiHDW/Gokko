import 'dart:io';

import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../../core/constants/build_channel.dart';

class SyncConfig {
  static String? _dropboxAppKey;
  static String? _gdriveClientId;
  static String? _gdriveClientSecret;
  static String? _gdriveIosClientId;

  static Future<void> load() async {
    if (!dotenv.isInitialized) {
      await dotenv.load(fileName: '.env', isOptional: true);
    }
    _dropboxAppKey = dotenv.env['DROPBOX_APP_KEY'];
    _gdriveClientId = dotenv.env['GDRIVE_CLIENT_ID'];
    _gdriveClientSecret = dotenv.env['GDRIVE_CLIENT_SECRET'];
    _gdriveIosClientId = dotenv.env['GDRIVE_IOS_CLIENT_ID'];
  }

  static String? get dropboxAppKey => _dropboxAppKey;

  /// Registered with Dropbox too, once per channel.
  static String get dropboxRedirectNative => '$signInScheme://oauth/dropbox';

  /// Dropbox only returns to an address registered with it, port included, so
  /// `http://localhost:<port>` is registered for each of these. See "Dropbox"
  /// in docs/RELEASE_CHANNELS.md before changing one.
  static const dropboxDesktopPorts = [47811, 47812, 47813];

  static String? get gdriveClientId => _gdriveClientId;
  static String? get gdriveClientSecret => _gdriveClientSecret;
  static String get gdriveRedirectNative {
    if (Platform.isIOS && _gdriveIosClientId != null) {
      return 'com.googleusercontent.apps.${_gdriveIosClientId!.split('-').first}:/oauth2redirect';
    }
    return '$signInScheme://oauth/gdrive';
  }

  static bool canStartSyncAuth(String provider) {
    switch (provider) {
      case 'dropbox':
        return _dropboxAppKey != null && _dropboxAppKey!.isNotEmpty;
      case 'gdrive':
        return _gdriveClientId != null && _gdriveClientId!.isNotEmpty;
      default:
        return false;
    }
  }

  static bool hasAnySyncProviderConfigured() =>
      canStartSyncAuth('dropbox') || canStartSyncAuth('gdrive');
}
