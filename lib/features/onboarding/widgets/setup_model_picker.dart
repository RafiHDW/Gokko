import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/theme/ui_scale.dart';
import '../../../shared/widgets/menu_group.dart';
import '../connect/setup_model.dart';

/// Search a provider's models, or type a name it did not list.
class SetupModelPicker extends StatefulWidget {
  const SetupModelPicker({
    super.key,
    required this.models,
    required this.selected,
    required this.onPicked,
  });

  final List<SetupModel> models;
  final String selected;
  final ValueChanged<String> onPicked;

  @override
  State<SetupModelPicker> createState() => _SetupModelPickerState();
}

class _SetupModelPickerState extends State<SetupModelPicker> {
  /// Long lists are for searching, not for scrolling past.
  static const _shown = 8;

  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  void _pick(String id) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(_query.clear);
    widget.onPicked(id);
  }

  @override
  Widget build(BuildContext context) {
    final typed = _query.text.trim();
    final query = typed.toLowerCase();
    final selected = widget.models
        .where((m) => m.id == widget.selected)
        .firstOrNull;
    final found = [
      for (final model in widget.models)
        if (model.matches(query)) model,
    ];
    // Without a search the pick leads, listed or typed by hand.
    final rows = query.isNotEmpty || widget.selected.isEmpty
        ? found
        : [
            selected ?? SetupModel(id: widget.selected, name: widget.selected),
            for (final model in found)
              if (model.id != widget.selected) model,
          ];
    final hidden = rows.length - _shown;
    final listed = widget.models.any((m) => m.id.toLowerCase() == query);
    return MenuGroup(
      items: [
        MenuFieldItem(
          fieldKey: const ValueKey('setup-model'),
          label: 'onboarding_model'.tr(),
          controller: _query,
          placeholder:
              (widget.models.isEmpty
                      ? 'onboarding_model_type'
                      : 'onboarding_model_search')
                  .tr(),
          onChanged: (_) => setState(() {}),
        ),
        if (typed.isNotEmpty && !listed)
          _ModelRow(
            title: 'onboarding_model_use_typed'.tr(namedArgs: {'model': typed}),
            selected: false,
            onTap: () => _pick(typed),
          ),
        for (final model in rows.take(_shown))
          _ModelRow(
            title: model.name,
            subtitle: model.name == model.id ? null : model.id,
            selected: model.id == widget.selected,
            onTap: () => _pick(model.id),
          ),
        if (hidden > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Text(
              'onboarding_model_more'.tr(namedArgs: {'count': '$hidden'}),
              style: TextStyle(
                fontSize: 12,
                color: context.cs.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => SetupChoiceTint(
    selected: selected,
    child: MenuItem(
      label: title,
      subtitle: subtitle,
      trailing: selected
          ? Icon(Icons.check_rounded, size: 20, color: context.cs.primary)
          : null,
      onTap: onTap,
    ),
  );
}

/// The tinted row of the picked item.
class SetupChoiceTint extends StatelessWidget {
  const SetupChoiceTint({
    super.key,
    required this.selected,
    required this.child,
  });

  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    child: Stack(
      children: [
        if (selected)
          Positioned.fill(
            left: 6,
            right: 6,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: context.cs.primary.withValues(alpha: 0.14),
                borderRadius: context.glazeBorderRadius(14),
              ),
            ),
          ),
        Material(type: MaterialType.transparency, child: child),
      ],
    ),
  );
}
