import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/features/catalog/catalog_models.dart';
import 'package:glaze_flutter/features/catalog/widgets/catalog_filter_sheet.dart';

import 'helpers/scripted_catalog_http.dart';

void main() {
  testWidgets('closing the filters keeps the DataCat time window', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    ScriptedCatalogHttp((_) => (status: 200, body: '{}'.codeUnits));
    CatalogFilters? applied;
    const filters = CatalogFilters(sort: 'fresh', window: 'week');
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CatalogFilterSheet(
              filters: filters,
              provider: CatalogProvider.datacat,
              onApply: (value) => applied = value,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
    expect(applied, isNull, reason: 'nothing was changed');
  });
}
