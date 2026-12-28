import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/chat/generating_sessions_provider.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_service.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_provider.dart';
import 'package:glaze_flutter/features/erase/erase_app.dart';
import 'package:glaze_flutter/features/erase/erase_everything.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/pump_localized.dart';

class _Service extends Fake implements SyncService {
  bool connected = true;
  bool busy = false;
  bool offline = false;
  int signOuts = 0;

  @override
  bool isConnected() => connected;
  @override
  bool get operationInProgress => busy;
  @override
  Future<void> disconnect() async {
    signOuts++;
    if (offline) throw StateError('offline');
    connected = false;
  }
}

void main() {
  late _Service service;
  late WidgetRef ref;
  late BuildContext context;
  late ValueNotifier<bool> onScreen;
  var erased = 0;

  setUp(() {
    erased = 0;
    onScreen = ValueNotifier(true);
    SharedPreferences.setMockInitialValues({});
    service = _Service();
  });

  Future<void> pumpHost(WidgetTester tester) => pumpLocalized(
    tester,
    ProviderScope(
      overrides: [
        syncServiceProvider.overrideWith((ref) async => service),
        syncConnectedProvider.overrideWith((ref) => true),
        syncAutoEnabledProvider.overrideWith((ref) => true),
      ],
      child: ValueListenableBuilder(
        valueListenable: onScreen,
        builder: (_, shown, _) => !shown
            ? const SizedBox()
            : Consumer(
                builder: (c, r, _) {
                  context = c;
                  ref = r;
                  return const SizedBox.expand();
                },
              ),
      ),
    ),
    locale: const Locale('en'),
  );

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('leaving the cloud', () {
    testWidgets('signs out and stops automatic sync', (tester) async {
      await pumpHost(tester);
      expect(await leaveCloud(ref), isTrue);
      expect(service.signOuts, 1);
      expect(ref.read(syncConnectedProvider), isFalse);
      expect(ref.read(syncAutoEnabledProvider), isFalse);
    });

    testWidgets('waits for a running sync', (tester) async {
      await pumpHost(tester);
      service.busy = true;
      var waits = 0;
      bool? left;
      unawaited(leaveCloud(ref, onWait: () => waits++).then((v) => left = v));
      await tester.pump(const Duration(milliseconds: 300));
      expect((waits, left, service.signOuts), (1, null, 0));

      service.busy = false;
      await tester.pump(const Duration(milliseconds: 200));
      expect((left, service.signOuts), (true, 1));
    });

    testWidgets('gives up on a sync that does not end', (tester) async {
      await pumpHost(tester);
      service.busy = true;
      expect(await leaveCloud(ref, limit: Duration.zero), isFalse);
      expect(service.signOuts, 0);
      expect(ref.read(syncAutoEnabledProvider), isTrue);
      expect(ref.read(syncConnectedProvider), isTrue);
    });

    testWidgets('works offline', (tester) async {
      await pumpHost(tester);
      service.offline = true;
      expect(await leaveCloud(ref), isTrue);
      expect(ref.read(syncConnectedProvider), isFalse);
    });
  });

  Future<void> confirm(WidgetTester tester, String word) async {
    unawaited(eraseEverything(context, ref, erase: (_) => erased++));
    await settle(tester);
    expect(find.text('Save a backup first'), findsOneWidget);
    await tester.tap(find.text('Continue without a backup'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), word);
    await tester.tap(find.text('Erase everything'));
    await settle(tester);
  }

  testWidgets('a wrong word deletes nothing', (tester) async {
    await pumpHost(tester);
    await confirm(tester, 'yes');
    expect(find.textContaining('Nothing was deleted'), findsOneWidget);
    expect((service.signOuts, erased), (0, 0));
  });

  testWidgets('the right word signs out first, however it is typed', (
    tester,
  ) async {
    await pumpHost(tester);
    await confirm(tester, ' erase ');
    expect((service.signOuts, erased), (1, 1));
  });

  testWidgets('leaving the screen while a sync ends does not stop it', (
    tester,
  ) async {
    await pumpHost(tester);
    service.busy = true;
    await confirm(tester, 'ERASE');
    expect((service.signOuts, erased), (0, 0));

    onScreen.value = false;
    await tester.pump();
    service.busy = false;
    await settle(tester);
    expect((service.signOuts, erased), (1, 1));
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a reply started while a sync ends is not cut off', (
    tester,
  ) async {
    await pumpHost(tester);
    service.busy = true;
    await confirm(tester, 'ERASE');
    ref.read(generatingSessionsProvider.notifier).mark('X_0');
    service.busy = false;
    await settle(tester);
    expect(erased, 0);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('waits for a reply being written', (tester) async {
    await pumpHost(tester);
    ref.read(generatingSessionsProvider.notifier).mark('X_0');
    unawaited(eraseEverything(context, ref));
    await settle(tester);
    expect(find.text('Save a backup first'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a library that would not go can be tried again', (tester) async {
    var retries = 0;
    await pumpLocalized(
      tester,
      EraseFailedApp(onRetry: (_) async => retries++),
      locale: const Locale('en'),
    );
    await settle(tester);
    await tester.tap(find.text('Try again'));
    expect(retries, 1);
    expect(tester.takeException(), isNull);
  });
}
