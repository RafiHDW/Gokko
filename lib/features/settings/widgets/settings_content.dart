import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/surface_colors.dart';
import '../../../shared/widgets/content_width.dart';
import '../../../shared/widgets/group_columns.dart';
import '../../../shared/widgets/menu_group.dart';

class SettingsContent extends StatelessWidget {
  const SettingsContent({super.key, required this.child, this.maxWidth = 900});

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final inputs = theme.inputDecorationTheme;
    const radius = BorderRadius.all(Radius.circular(10));
    OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: color),
    );

    return ContentWidth(
      maxWidth: maxWidth,
      child: Theme(
        data: theme.copyWith(
          inputDecorationTheme: inputs.copyWith(
            border: border(context.surfaces.hairlineBorder),
            enabledBorder: border(context.surfaces.hairlineBorder),
            focusedBorder: border(context.cs.primary),
            errorBorder: border(context.cs.error),
            focusedErrorBorder: border(context.cs.error),
          ),
        ),
        child: QuietMenuGroups(
          child: Material(type: MaterialType.transparency, child: child),
        ),
      ),
    );
  }
}

typedef SettingsSection = ({String label, Widget child});

/// A settings page's groups as one continuous list.
///
/// Not a lazy list: a row that is linked to scrolls itself into view when it
/// mounts, and a lazy list never mounts the ones below the fold.
class SettingsSections extends StatelessWidget {
  const SettingsSections({
    super.key,
    required this.sections,
    required this.padding,
    this.controller,
    this.leading,
  });

  final List<SettingsSection> sections;
  final EdgeInsets padding;
  final ScrollController? controller;

  /// Drawn above the first section and scrolls with it.
  final Widget? leading;

  @override
  Widget build(BuildContext context) => SettingsContent(
    child: SingleChildScrollView(
      controller: controller,
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?leading,
          GroupColumns(
            children: [
              for (final section in sections)
                Padding(
                  key: ValueKey(section.label),
                  padding: const EdgeInsets.only(bottom: 4),
                  child: section.child,
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
