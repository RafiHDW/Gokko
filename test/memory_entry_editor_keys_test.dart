import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/core/models/memory_book.dart';
import 'package:glaze_flutter/features/chat/widgets/memory_entry_editor_sheet.dart';
import 'package:glaze_flutter/shared/widgets/generic_editor.dart';

void main() {
  testWidgets('memory keys are split on Chinese commas', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: MemoryEntryEditorSheet(
              entry: MemoryEntry(id: 'm', keys: ['old'], content: 'Text'),
              title: 'Entry',
            ),
          ),
        ),
      ),
    );
    final editor = tester.widget<GenericEditor>(find.byType(GenericEditor));
    var values = <String, dynamic>{};
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: GenericEditor(
              item: editor.item,
              config: editor.config,
              onChanged: (v) => values = v,
            ),
          ),
        ),
      ),
    );
    await tester.enterText(find.widgetWithText(TextField, 'old'), '魔法，港口、灯塔');
    expect(values['keys'], ['魔法', '港口', '灯塔']);
  });
}
