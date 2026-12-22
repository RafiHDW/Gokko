import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/llm/glaze_matcher.dart';
import '../../../core/models/lorebook.dart';
import '../../../shared/widgets/fullscreen_editor.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/option_sheet.dart';

/// One lorebook entry's fields: what it is called, what brings it in, what it
/// says, and everything else under Advanced.
///
/// Each edit goes out through [onChanged] as the whole entry; [typing] is true
/// while the user is still writing in a field.
class LorebookEntryForm extends StatefulWidget {
  final LorebookEntry entry;
  final void Function(LorebookEntry entry, {required bool typing}) onChanged;

  const LorebookEntryForm({
    super.key,
    required this.entry,
    required this.onChanged,
  });

  @override
  State<LorebookEntryForm> createState() => _LorebookEntryFormState();
}

class _LorebookEntryFormState extends State<LorebookEntryForm> {
  late LorebookEntry _entry = widget.entry;

  final _name = TextEditingController();
  final _keys = TextEditingController();
  final _secondary = TextEditingController();
  final _content = TextEditingController();
  final _order = TextEditingController();
  final _scanDepth = TextEditingController();
  final _probability = TextEditingController();
  final _sticky = TextEditingController();
  final _cooldown = TextEditingController();
  final _delay = TextEditingController();
  final _group = TextEditingController();
  final _groupWeight = TextEditingController();
  final _characters = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fill();
  }

  @override
  void didUpdateWidget(LorebookEntryForm old) {
    super.didUpdateWidget(old);
    // Anything but the echo of this form's own edit was changed elsewhere.
    if (widget.entry != _entry) {
      _entry = widget.entry;
      _fill();
    }
  }

  @override
  void dispose() {
    for (final field in [
      _name,
      _keys,
      _secondary,
      _content,
      _order,
      _scanDepth,
      _probability,
      _sticky,
      _cooldown,
      _delay,
      _group,
      _groupWeight,
      _characters,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _fill() {
    void set(TextEditingController field, Object? value) {
      final text = value?.toString() ?? '';
      if (field.text != text) field.text = text;
    }

    set(_name, _entry.comment);
    set(_keys, _entry.keys.join(', '));
    set(_secondary, _entry.secondaryKeys.join(', '));
    set(_content, _entry.content);
    set(_order, _entry.order);
    set(_scanDepth, _entry.scanDepth);
    set(_probability, _entry.probability);
    set(_sticky, _entry.sticky);
    set(_cooldown, _entry.cooldown);
    set(_delay, _entry.delay);
    set(_group, _entry.group);
    set(_groupWeight, _entry.groupProminence);
    set(_characters, _entry.characterFilter?.names.join(', '));
  }

  void _change(LorebookEntry entry, {bool typing = false}) {
    setState(() => _entry = entry);
    widget.onChanged(entry, typing: typing);
  }

  void _type(LorebookEntry entry) => _change(entry, typing: true);

  static List<String> _list(String text) => [
    for (final part in text.split(','))
      if (part.trim().isNotEmpty) part.trim(),
  ];

  /// Whether secondary words take part in the match at all.
  bool get _usesSecondary => const {0, 1, 2, 3}.contains(_entry.selectiveLogic);

  @override
  Widget build(BuildContext context) => QuietMenuGroups(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MenuGroup(
          items: [
            MenuSwitchItem(
              label: 'lore_on'.tr(),
              value: _entry.enabled,
              onChanged: (v) => _change(_entry.copyWith(enabled: v)),
            ),
            MenuFieldItem(
              label: 'placeholder_name'.tr(),
              controller: _name,
              placeholder: 'placeholder_comment'.tr(),
              onChanged: (v) => _type(_entry.copyWith(comment: v.trim())),
            ),
            if (!_entry.constant)
              MenuFieldItem(
                label: 'label_primary_keys'.tr(),
                description: 'lore_keys_desc'.tr(),
                helpTerm: 'lorebook-keys',
                controller: _keys,
                placeholder: 'placeholder_keys'.tr(),
                onChanged: (v) =>
                    _type(_entry.copyWith(keys: splitLorebookKeys(v))),
              ),
            MenuFieldItem(
              label: 'lore_text'.tr(),
              controller: _content,
              placeholder: 'placeholder_lore_content'.tr(),
              keyboardType: TextInputType.multiline,
              minLines: 4,
              maxLines: 12,
              onExpand: _expandContent,
              onChanged: (v) => _type(_entry.copyWith(content: v)),
            ),
            MenuSwitchItem(
              label: 'label_constant'.tr(),
              description: 'lore_constant_desc'.tr(),
              value: _entry.constant,
              onChanged: (v) => _change(_entry.copyWith(constant: v)),
            ),
          ],
        ),
        MenuCollapsibleSection(
          label: 'section_advanced'.tr(),
          children: [
            if (!_entry.constant) _matching(),
            _place(),
            _timing(),
            _otherEntries(),
            _forCharacters(),
          ],
        ),
      ],
    ),
  );

  void _expandContent() => FullscreenEditorScreen.show(
    context,
    title: 'lore_text'.tr(),
    initialValue: _content.text,
    hintText: 'placeholder_lore_content'.tr(),
    onChanged: (text) {
      if (!mounted) return;
      _content.text = text;
      _type(_entry.copyWith(content: text));
    },
  );

  Widget _matching() => MenuGroup(
    header: 'lorebook_matching'.tr(),
    helpTerm: 'lorebook-logic',
    items: [
      _pick<int>(
        label: 'label_logic_mode'.tr(),
        value: _usesSecondary ? _entry.selectiveLogic : 4,
        options: [
          GlazeOption(4, 'logic_primary_only'.tr()),
          GlazeOption(0, 'logic_and_any'.tr()),
          GlazeOption(1, 'logic_and_all'.tr()),
          GlazeOption(2, 'logic_not_any'.tr()),
          GlazeOption(3, 'logic_not_all'.tr()),
        ],
        apply: (v) => _entry.copyWith(selectiveLogic: v),
      ),
      if (_usesSecondary)
        MenuFieldItem(
          label: 'label_secondary_keys'.tr(),
          controller: _secondary,
          placeholder: 'placeholder_keys'.tr(),
          onChanged: (v) =>
              _type(_entry.copyWith(secondaryKeys: splitLorebookKeys(v))),
        ),
      _threeWay(
        'label_match_whole_words'.tr(),
        'lore_whole_words_desc'.tr(),
        _entry.matchWholeWords,
        (v) => _entry.copyWith(matchWholeWords: v),
      ),
      _threeWay(
        'label_case_sensitive'.tr(),
        'lore_case_desc'.tr(),
        _entry.caseSensitive,
        (v) => _entry.copyWith(caseSensitive: v),
      ),
      _number(
        'label_scan_depth_lore',
        'lore_scan_depth_desc',
        _scanDepth,
        (n) => _entry.copyWith(scanDepth: n),
        placeholder: 'lore_same_as_book'.tr(),
      ),
      _number(
        'label_probability',
        'lore_probability_desc',
        _probability,
        (n) => _entry.copyWith(probability: n ?? 100),
        helpTerm: 'lorebook-probability',
      ),
    ],
  );

  Widget _place() => MenuGroup(
    header: 'section_injection_rules'.tr(),
    items: [
      _pick<String>(
        label: 'label_injection_position'.tr(),
        value: _entry.position,
        options: [
          GlazeOption('matchGlobal', 'lore_same_as_all'.tr()),
          GlazeOption('worldInfoBefore', 'pos_before_char'.tr()),
          GlazeOption('worldInfoAfter', 'pos_after_char'.tr()),
          GlazeOption('lorebooksMacro', 'pos_lorebooks_macro'.tr()),
        ],
        apply: (v) => _entry.copyWith(position: v),
      ),
      _number(
        'label_order_priority',
        'lore_order_desc',
        _order,
        (n) => _entry.copyWith(order: n ?? 100),
      ),
      MenuSwitchItem(
        label: 'label_ignore_budget'.tr(),
        description: 'lore_ignore_budget_desc'.tr(),
        value: _entry.ignoreBudget,
        onChanged: (v) => _change(_entry.copyWith(ignoreBudget: v)),
      ),
    ],
  );

  Widget _timing() => MenuGroup(
    header: 'section_temporal_logic'.tr(),
    description: 'lore_timing_desc'.tr(),
    helpTerm: 'lorebook-temporal',
    items: [
      _number(
        'label_sticky',
        'lore_sticky_desc',
        _sticky,
        (n) => _entry.copyWith(sticky: n ?? 0),
      ),
      _number(
        'label_cooldown',
        'lore_cooldown_desc',
        _cooldown,
        (n) => _entry.copyWith(cooldown: n ?? 0),
      ),
      _number(
        'label_delay_turns',
        'lore_delay_desc',
        _delay,
        (n) => _entry.copyWith(delay: n ?? 0),
      ),
    ],
  );

  Widget _otherEntries() => MenuGroup(
    header: 'section_grouping_filter'.tr(),
    helpTerm: 'lorebook-group',
    items: [
      MenuFieldItem(
        label: 'label_group_name'.tr(),
        description: 'lore_group_desc'.tr(),
        controller: _group,
        placeholder: 'placeholder_faction'.tr(),
        onChanged: (v) => _type(_entry.copyWith(group: v.trim())),
      ),
      if (_entry.group.isNotEmpty) ...[
        _number(
          'label_group_weight',
          'lore_group_weight_desc',
          _groupWeight,
          (n) => _entry.copyWith(groupProminence: n ?? 100),
        ),
        MenuSwitchItem(
          label: 'label_group_scoring'.tr(),
          description: 'lore_group_scoring_desc'.tr(),
          value: _entry.useGroupScoring,
          onChanged: (v) => _change(_entry.copyWith(useGroupScoring: v)),
        ),
      ],
      MenuSwitchItem(
        label: 'label_prevent_recursion'.tr(),
        description: 'lore_prevent_recursion_desc'.tr(),
        helpTerm: 'lorebook-recursion',
        value: _entry.preventRecursion,
        onChanged: (v) => _change(_entry.copyWith(preventRecursion: v)),
      ),
      MenuSwitchItem(
        label: 'label_delay_until_recursion'.tr(),
        description: 'lore_delay_recursion_desc'.tr(),
        value: _entry.delayUntilRecursion,
        onChanged: (v) => _change(_entry.copyWith(delayUntilRecursion: v)),
      ),
    ],
  );

  Widget _forCharacters() => MenuGroup(
    header: 'header_characters'.tr(),
    items: [
      MenuFieldItem(
        label: 'label_character_filter'.tr(),
        description: 'lore_characters_desc'.tr(),
        controller: _characters,
        placeholder: 'placeholder_char_names'.tr(),
        onChanged: (v) {
          final names = _list(v);
          _type(
            _entry.copyWith(
              characterFilter: names.isEmpty
                  ? null
                  : LorebookCharacterFilter(
                      names: names,
                      isExclude: _entry.characterFilter?.isExclude ?? false,
                    ),
            ),
          );
        },
      ),
      if (_entry.characterFilter case final filter?)
        MenuSwitchItem(
          label: 'label_exclude_characters'.tr(),
          description: 'lore_exclude_desc'.tr(),
          value: filter.isExclude,
          onChanged: (v) => _change(
            _entry.copyWith(characterFilter: filter.copyWith(isExclude: v)),
          ),
        ),
    ],
  );

  Widget _number(
    String label,
    String description,
    TextEditingController controller,
    LorebookEntry Function(int? value) apply, {
    String? placeholder,
    String? helpTerm,
  }) => MenuFieldItem(
    label: label.tr(),
    description: description.tr(),
    helpTerm: helpTerm,
    placeholder: placeholder,
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    onChanged: (v) => _type(apply(int.tryParse(v))),
  );

  Widget _pick<T>({
    required String label,
    String? description,
    required T value,
    required List<GlazeOption<T>> options,
    required LorebookEntry Function(T value) apply,
  }) => MenuSelectorItem(
    label: label,
    description: description,
    currentValue: options
        .firstWhere((o) => o.value == value, orElse: () => options.first)
        .label,
    onTap: () => showOptionSheet<T>(
      context,
      title: label,
      current: value,
      options: options,
      onSelect: (v) => _change(apply(v)),
    ),
  );

  /// Follows the lorebook, or says on or off for this entry alone.
  Widget _threeWay(
    String label,
    String description,
    bool? value,
    LorebookEntry Function(bool? value) apply,
  ) => _pick<String>(
    label: label,
    description: description,
    value: '$value',
    options: [
      GlazeOption('null', 'lore_same_as_book'.tr()),
      GlazeOption('true', 'on'.tr()),
      GlazeOption('false', 'off'.tr()),
    ],
    apply: (v) => apply(switch (v) {
      'true' => true,
      'false' => false,
      _ => null,
    }),
  );
}
