// Dev builds are not published anywhere, so they do not look for updates.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/constants/build_channel.dart';
import 'package:glaze_flutter/core/services/update_check_coordinator.dart';
import 'package:glaze_flutter/features/menu/about_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoNetwork extends HttpOverrides {
  int clients = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    clients++;
    throw const SocketException('no network in this test');
  }
}

void main() {
  setUp(() {
    // Tests run as a dev build.
    expect(isStableChannel, isFalse);
    SharedPreferences.setMockInitialValues({'onboarding_complete': true});
  });

  test('the check at the start asks nobody', () async {
    final network = _NoNetwork();
    await HttpOverrides.runWithHttpOverrides(
      () => checkAndShowUpdateOnStartup(),
      network,
    );
    expect(network.clients, 0);
  });

  testWidgets('About offers no check', (tester) async {
    tester.view.physicalSize = const Size(1000, 6000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: AboutScreen())),
    );
    await tester.pump();
    expect(find.text('about_community_header'), findsOneWidget);
    expect(find.text('update_check_button'), findsNothing);
  });
}
