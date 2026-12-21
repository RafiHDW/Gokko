import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:glaze_flutter/features/menu/more_groups.dart';
import 'package:glaze_flutter/features/tools/tools_workspace.dart';

/// Localization is not initialized, so `tr()` returns the key itself.
void main() {
  testWidgets('Gokko Settings stands alone, then Roleplay and Application', (
    tester,
  ) async {
    ToolTile tile(String label) =>
        ToolTile(icon: Icons.star, label: label, subtitle: '', onTap: () {});
    late List<MoreGroup> groups;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            groups = moreGroups(
              context,
              roleplay: [tile('personas')],
              appearance: tile('section_appearance'),
              backups: tile('backups'),
              data: [tile('data')],
              glossary: tile('glossary'),
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(groups.map((g) => g.title), [
      null,
      'more_roleplay',
      'more_app',
      'more_data',
      'more_help',
    ]);
    expect(groups.first.rows.map((r) => r.label), ['menu_app_settings']);
    expect(groups[2].rows.map((r) => r.label), [
      'section_appearance',
      'backups',
      'menu_third_party_providers',
    ]);
  });
}
