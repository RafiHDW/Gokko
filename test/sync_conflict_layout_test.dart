import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/cloud_sync/services/sync_conflict.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/shared/widgets/glaze_action_button.dart';
import 'package:glaze_flutter/features/cloud_sync/widgets/sync_conflicts_section.dart';

void main() {
  const entry = SyncManifestEntry(
    type: 'tracker_value',
    id: 'session',
    path: '/tracker.json',
    updatedAt: 1,
    hash: 'hash',
  );
  const conflict = SyncConflict(
    key: 'tracker_value:session',
    type: 'tracker_value',
    id: 'session',
    localEntry: entry,
    cloudEntry: entry,
    name: 'Tracker values for a very long session name',
  );

  Future<void> pumpRow(
    WidgetTester tester,
    double width, [
    SyncConflict? other,
  ]) {
    return tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: SyncConflictRow(
                  conflict: other ?? conflict,
                  enabled: true,
                  onLocal: () {},
                  onCloud: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('narrow conflict row gives the name the full width', (
    tester,
  ) async {
    await pumpRow(tester, 320);

    expect(tester.takeException(), isNull);
    final nameRect = tester.getRect(
      find.byKey(const Key('sync-conflict-name')),
    );
    final firstButtonRect = tester.getRect(
      find.byType(GlazeActionButton).first,
    );
    expect(nameRect.width, greaterThan(250));
    expect(nameRect.bottom, lessThanOrEqualTo(firstButtonRect.top));
  });

  testWidgets('an item of a collection says what it is', (tester) async {
    await pumpRow(tester, 320);
    expect(find.text('sync_kind_lorebook'), findsNothing);
    await pumpRow(
      tester,
      320,
      SyncConflict(
        key: 'lorebooks:lorebooks/items/L1',
        type: 'lorebooks',
        id: 'lorebooks',
        item: 'items/L1',
        name: 'Kingdoms',
        localEntry: conflict.localEntry,
        cloudEntry: conflict.cloudEntry,
      ),
    );
    expect(find.text('Kingdoms'), findsOneWidget);
    expect(find.text('sync_kind_lorebook'), findsOneWidget);
  });

  testWidgets('wide conflict row keeps actions beside the name', (
    tester,
  ) async {
    await pumpRow(tester, 800);

    expect(tester.takeException(), isNull);
    final nameRect = tester.getRect(
      find.byKey(const Key('sync-conflict-name')),
    );
    final firstButtonRect = tester.getRect(
      find.byType(GlazeActionButton).first,
    );
    // Centred on the row, whose dates run on below the name.
    final rowRect = tester.getRect(find.byType(SyncConflictRow));
    expect(
      firstButtonRect.center.dy,
      inInclusiveRange(rowRect.top, rowRect.bottom),
    );
    expect(nameRect.right, lessThanOrEqualTo(firstButtonRect.left));
  });
}
