import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/cloud_sync/sync_models.dart';
import 'package:glaze_flutter/features/cloud_sync/widgets/sync_sheet_widgets.dart';

void main() {
  Future<void> pump(WidgetTester tester, bool Function(SyncProvider) offered) =>
      tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SyncConnectView(
                connecting: null,
                available: offered,
                onConnect: (_) {},
              ),
            ),
          ),
        ),
      );

  testWidgets('a build without any cloud says so in one line', (tester) async {
    await pump(tester, (_) => false);
    expect(find.text('sync_no_providers_configured'), findsOneWidget);
    expect(find.text('Dropbox'), findsNothing);
    expect(find.text('Google Drive'), findsNothing);
  });

  testWidgets('one available cloud keeps both rows', (tester) async {
    await pump(tester, (p) => p == SyncProvider.dropbox);
    expect(find.text('sync_no_providers_configured'), findsNothing);
    expect(find.text('Dropbox'), findsOneWidget);
    expect(find.text('Google Drive'), findsOneWidget);
    expect(find.text('sync_provider_missing'), findsOneWidget);
  });
}
