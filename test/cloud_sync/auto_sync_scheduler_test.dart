import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/cloud_sync/services/auto_sync_scheduler.dart';

void main() {
  late List<bool> runs;
  late AutoSyncEnd end;
  late bool settings;
  Duration takes = Duration.zero;

  /// A test with a scheduler that did its first sync.
  void scheduled(
    String name,
    Future<void> Function(WidgetTester tester, AutoSyncScheduler s) body,
  ) => testWidgets(name, (tester) async {
    final s = AutoSyncScheduler(
      sync: ({required localChanges}) async {
        runs.add(localChanges);
        if (takes > Duration.zero) await Future<void>.delayed(takes);
        return end;
      },
      settingsChanged: () {
        final changed = settings;
        settings = false;
        return changed;
      },
      time: tester.binding.clock.now,
    )..start();
    await tester.pump();
    expect(runs, [true], reason: 'it compares everything first');
    runs.clear();
    await body(tester, s);
    s.dispose();
  });

  setUp(() {
    runs = [];
    end = AutoSyncEnd.done;
    settings = false;
    takes = Duration.zero;
  });

  scheduled('changes go up once, shortly after the last one', (
    tester,
    s,
  ) async {
    for (var i = 0; i < 5; i++) {
      s.changed();
      await tester.pump(const Duration(seconds: 2));
    }
    expect(runs, isEmpty);
    expect(s.hasPending, isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(runs, [true]);
    expect(s.hasPending, isFalse);
  });

  scheduled('someone who never stops typing is synced all the same', (
    tester,
    s,
  ) async {
    for (var i = 0; i < 25; i++) {
      s.changed();
      await tester.pump(const Duration(seconds: 2));
    }
    expect(runs, contains(true));
  });

  scheduled('it looks at the cloud, and at the settings', (tester, s) async {
    await tester.pump(const Duration(seconds: 45));
    expect(runs, [false]);
    settings = true;
    await tester.pump(const Duration(seconds: 45));
    expect(runs, [false, true]);
  });

  scheduled('a change during a sync gets one of its own', (tester, s) async {
    takes = const Duration(seconds: 10);
    s.changed();
    await tester.pump(const Duration(seconds: 6));
    expect(runs, [true]);
    s.changed();
    await tester.pump(const Duration(seconds: 8));
    expect(runs, [true]);
    await tester.pump(const Duration(seconds: 6));
    expect(runs, [true, true]);
    await tester.pump(const Duration(seconds: 10));
  });

  scheduled('after errors it waits longer each time, and never forgets', (
    tester,
    s,
  ) async {
    end = AutoSyncEnd.failed;
    s.changed();
    await tester.pump(const Duration(seconds: 5));
    expect(runs, hasLength(1));
    await tester.pump(const Duration(seconds: 15));
    expect(runs, hasLength(2));
    await tester.pump(const Duration(seconds: 29));
    expect(runs, hasLength(2));
    await tester.pump(const Duration(seconds: 1));
    expect(runs, [true, true, true]);

    // Coming back to the app does not wait for that.
    end = AutoSyncEnd.done;
    s.resumed();
    await tester.pump();
    expect(runs, hasLength(4));
    expect(s.hasPending, isFalse);
  });

  scheduled('leaving sends what waits, and only that', (tester, s) async {
    unawaited(s.left());
    await tester.pump();
    expect(runs, isEmpty);

    s.changed();
    var done = false;
    unawaited(s.left().then((_) => done = true));
    await tester.pump();
    expect(runs, [true]);
    expect(done, isTrue);
    await tester.pump(const Duration(minutes: 5));
    expect(runs, [true], reason: 'nothing runs while the app is away');
  });

  scheduled('stopped means stopped until the user asks', (tester, s) async {
    end = AutoSyncEnd.stopped;
    s.changed();
    await tester.pump(const Duration(seconds: 5));
    runs.clear();
    s.changed();
    await tester.pump(const Duration(minutes: 5));
    expect(runs, isEmpty);
    end = AutoSyncEnd.done;
    unawaited(s.now());
    await tester.pump();
    expect(runs, [true]);
    await tester.pump(const Duration(seconds: 45));
    expect(runs, [true, false]);
  });
}
