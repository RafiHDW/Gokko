import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/llm/regex_passes.dart';
import '../../core/llm/regex_validator.dart';
import '../../core/models/preset.dart';
import '../../shared/widgets/menu_group.dart';
import '../../shared/widgets/option_sheet.dart';
import 'regex_list_controls.dart';
import 'regex_try.dart';

/// What a script changes, as one choice over [RegexPasses]' two ticks.
enum _Changes {
  shownAndSent(display: true, prompt: true),
  shown(display: true, prompt: false),
  sent(display: false, prompt: true),
  message(display: false, prompt: false);

  final bool display;
  final bool prompt;

  const _Changes({required this.display, required this.prompt});

  static _Changes of(PresetRegex script) => values.firstWhere(
    (c) => c.display == script.ticksDisplay && c.prompt == script.ticksPrompt,
  );
}

/// One regex script's fields: what it finds, what it puts there instead, a box
/// to try it in, where it applies, and everything else under Advanced.
class RegexScriptForm extends StatefulWidget {
  final PresetRegex script;
  final ValueChanged<PresetRegex> onChanged;

  const RegexScriptForm({
    super.key,
    required this.script,
    required this.onChanged,
  });

  @override
  State<RegexScriptForm> createState() => _RegexScriptFormState();
}

class _RegexScriptFormState extends State<RegexScriptForm> {
  late final _name = TextEditingController(text: _script.name);
  late final _find = TextEditingController(text: _script.regex);
  late final _replace = TextEditingController(text: _script.replacement);
  late final _trim = TextEditingController(text: _script.trimOut);
  late final _newest = TextEditingController(text: _text(_script.minDepth));
  late final _oldest = TextEditingController(text: _text(_script.maxDepth));

  PresetRegex get _script => widget.script;

  static String _text(int? value) => value?.toString() ?? '';

  @override
  void dispose() {
    for (final field in [_name, _find, _replace, _trim, _newest, _oldest]) {
      field.dispose();
    }
    super.dispose();
  }

  /// What is wrong with the pattern, in words, or null.
  String? get _patternProblem {
    final parsed = parseRegexPattern(_script.regex);
    if (parsed.pattern.isEmpty) return null;
    // Names filled in later can make up for what is missing here.
    if (_nameMode == '0') {
      try {
        RegExp(parsed.pattern);
      } on FormatException {
        return 'regex_unreadable'.tr();
      }
    }
    return classifyRegexSafety(_script.regex) == RegexSafety.pathological
        ? 'regex_too_slow'.tr()
        : null;
  }

  /// SillyTavern's own field wins over Gokko's, as it does when it runs.
  String get _nameMode => _script.substituteRegex != 0
      ? '${_script.substituteRegex}'
      : _script.macroRules;

  @override
  Widget build(BuildContext context) {
    final script = _script;
    return QuietMenuGroups(
      child: ListView(
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top,
          bottom: MediaQuery.paddingOf(context).bottom + 80,
        ),
        children: [
          MenuGroup(
            items: [
              MenuSwitchItem(
                label: 'regex_use'.tr(),
                value: !script.disabled,
                onChanged: (v) =>
                    widget.onChanged(script.copyWith(disabled: !v)),
              ),
              MenuFieldItem(
                label: 'placeholder_name'.tr(),
                controller: _name,
                onChanged: (v) => widget.onChanged(script.copyWith(name: v)),
              ),
              MenuFieldItem(
                label: 'regex_find'.tr(),
                description: _patternProblem ?? 'regex_find_desc'.tr(),
                helpTerm: 'regex',
                controller: _find,
                minLines: 1,
                maxLines: 4,
                onChanged: (v) => widget.onChanged(script.copyWith(regex: v)),
              ),
              MenuFieldItem(
                label: 'regex_replace_with'.tr(),
                description: 'regex_replace_desc'.tr(),
                controller: _replace,
                minLines: 1,
                maxLines: 6,
                onChanged: (v) =>
                    widget.onChanged(script.copyWith(replacement: v)),
              ),
            ],
          ),
          RegexTry(script: script),
          MenuGroup(
            header: 'regex_affects'.tr(),
            helpTerm: 'regex-placement',
            items: [
              for (final placement in const [1, 2, 5]) _placement(placement),
              _changes(),
            ],
          ),
          MenuCollapsibleSection(
            label: 'section_advanced'.tr(),
            children: [_advanced(), _depth(), _sillyTavernOnly()],
          ),
        ],
      ),
    );
  }

  Widget _placement(int placement, {String? description}) => MenuSwitchItem(
    label: regexPlacementLabel(placement),
    description: description,
    value: _script.placement.contains(placement),
    onChanged: (on) => widget.onChanged(
      _script.copyWith(
        placement: [
          for (final p in _script.placement)
            if (p != placement) p,
          if (on) placement,
        ],
      ),
    ),
  );

  Widget _changes() {
    final current = _Changes.of(_script);
    String label(_Changes c) => switch (c) {
      _Changes.shownAndSent => 'regex_change_both',
      _Changes.shown => 'regex_alter_display',
      _Changes.sent => 'regex_alter_prompt',
      _Changes.message => 'regex_change_message',
    }.tr();
    return MenuSelectorItem(
      label: 'regex_ephemerality'.tr(),
      helpTerm: 'regex-ephemerality',
      currentValue: label(current),
      onTap: () => showOptionSheet<_Changes>(
        context,
        title: 'regex_ephemerality'.tr(),
        current: current,
        options: [
          for (final c in _Changes.values)
            GlazeOption(
              c,
              label(c),
              hint: c == _Changes.message
                  ? 'regex_ephemerality_none_hint'.tr()
                  : null,
            ),
        ],
        onSelect: (c) {
          if (c == current) return;
          // Set for SillyTavern and Gokko alike, so what the row says is what
          // runs and what an export carries.
          widget.onChanged(
            _script.withPasses(display: c.display, prompt: c.prompt),
          );
        },
      ),
    );
  }

  Widget _advanced() {
    final names = [
      GlazeOption('0', 'regex_macro_none'.tr()),
      GlazeOption('1', 'regex_macro_raw'.tr()),
      GlazeOption('2', 'regex_macro_escaped'.tr()),
    ];
    return MenuGroup(
      items: [
        MenuFieldItem(
          label: 'regex_trim_out'.tr(),
          description: 'regex_trim_out_desc'.tr(),
          helpTerm: 'regex-trimout',
          controller: _trim,
          keyboardType: TextInputType.multiline,
          minLines: 1,
          maxLines: 4,
          onChanged: (v) => widget.onChanged(_script.copyWith(trimOut: v)),
        ),
        MenuSelectorItem(
          label: 'regex_macros_find'.tr(),
          description: 'regex_macros_desc'.tr(),
          helpTerm: 'regex-macros',
          currentValue: names
              .firstWhere(
                (o) => o.value == _nameMode,
                orElse: () => names.first,
              )
              .label,
          onTap: () => showOptionSheet<String>(
            context,
            title: 'regex_macros_find'.tr(),
            current: _nameMode,
            options: names,
            onSelect: (v) => widget.onChanged(
              _script.copyWith(macroRules: v, substituteRegex: int.parse(v)),
            ),
          ),
        ),
        MenuSwitchItem(
          label: 'regex_run_on_edit'.tr(),
          description:
              (_script.usesStFlags
                      ? 'regex_run_on_edit_off'
                      : 'regex_run_on_edit_desc')
                  .tr(),
          value: _script.runOnEdit,
          onChanged: (v) => widget.onChanged(_script.copyWith(runOnEdit: v)),
        ),
        MenuSwitchItem(
          key: const Key('regex_memory_book_retrieval'),
          label: 'regex_memory_book_retrieval'.tr(),
          value: _script.memoryBookRetrieval,
          onChanged: (v) =>
              widget.onChanged(_script.copyWith(memoryBookRetrieval: v)),
        ),
      ],
    );
  }

  Widget _depth() {
    Widget field(
      String label,
      TextEditingController controller,
      PresetRegex Function(int? value) apply,
    ) => MenuFieldItem(
      label: label.tr(),
      placeholder: 'regex_unlimited_placeholder'.tr(),
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
      onChanged: (v) => widget.onChanged(apply(int.tryParse(v))),
    );
    return MenuGroup(
      header: 'regex_depth'.tr(),
      description: 'regex_depth_desc'.tr(),
      items: [
        field('regex_min_depth', _newest, (n) => _script.copyWith(minDepth: n)),
        field('regex_max_depth', _oldest, (n) => _script.copyWith(maxDepth: n)),
      ],
    );
  }

  /// Gokko has no such texts to run on; the ticks are kept for an export.
  Widget _sillyTavernOnly() => MenuGroup(
    header: 'regex_st_only'.tr(),
    description: 'regex_st_only_desc'.tr(),
    items: [_placement(3), _placement(6)],
  );
}
