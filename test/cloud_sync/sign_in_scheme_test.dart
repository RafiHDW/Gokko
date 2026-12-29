import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/constants/build_channel.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_config.dart';

/// A phone's sign-in only comes back when the address the app sends and the
/// one its platform registers are the same.
void main() {
  test('the app sends its own address', () {
    // Tests run without BUILD_CHANNEL, so this is the dev channel.
    expect(signInScheme, 'app.gokko.dev');
    expect(SyncConfig.dropboxRedirectNative, 'app.gokko.dev://oauth/dropbox');
    expect(SyncConfig.gdriveRedirectNative, 'app.gokko.dev://oauth/gdrive');
  });

  test('Android registers the application id', () {
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      contains(r'<data android:scheme="${applicationId}"/>'),
    );
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(
      gradle,
      contains(r'applicationId = "app.gokko$channelApplicationIdSuffix"'),
    );
    expect(gradle, matches(RegExp(r'"stable" -> ""\s+else -> "\.dev"')));
    expect(gradle, isNot(contains('applicationIdSuffix =')));
  });

  test('iOS registers the bundle identifier', () {
    expect(
      File('ios/Runner/Info.plist').readAsStringSync(),
      matches(
        RegExp(
          r'<key>CFBundleURLSchemes</key>\s*<array>\s*'
          r'<string>\$\(PRODUCT_BUNDLE_IDENTIFIER\)</string>',
        ),
      ),
    );
    expect(
      File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync(),
      contains(r'PRODUCT_BUNDLE_IDENTIFIER = "app.gokko$(BUNDLE_ID_SUFFIX)";'),
    );
    expect(
      File('ios/Flutter/Channel.xcconfig').readAsStringSync(),
      contains('BUNDLE_ID_SUFFIX = .dev'),
    );
  });
}
