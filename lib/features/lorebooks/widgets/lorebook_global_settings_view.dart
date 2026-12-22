import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/lorebook.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../shared/widgets/menu_group.dart';
import 'lorebook_number_item.dart';
import '../../../shared/widgets/option_sheet.dart';
import 'lorebook_search_type.dart';

/// The settings for all lorebooks, as their own level of the lorebook list,
/// opened from the list's header.
class LorebookGlobalSettingsView extends ConsumerStatefulWidget {
  const LorebookGlobalSettingsView({super.key});

  @override
  ConsumerState<LorebookGlobalSettingsView> createState() =>
      _LorebookGlobalSettingsViewState();
}

class _LorebookGlobalSettingsViewState
    extends ConsumerState<LorebookGlobalSettingsView> {
  late final TextEditingController _scanDepthCtrl;
  late final TextEditingController _maxEntriesCtrl;

  @override
  void initState() {
    super.initState();
    final s = ref.read(lorebookSettingsProvider);
    _scanDepthCtrl = TextEditingController(text: s.scanDepth.toString());
    _maxEntriesCtrl = TextEditingController(
      text: s.maxInjectedEntries.toString(),
    );
  }

  @override
  void dispose() {
    _scanDepthCtrl.dispose();
    _maxEntriesCtrl.dispose();
    super.dispose();
  }

  void _update(LorebookGlobalSettings s) => updateLorebookSettings(ref, s);

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(lorebookSettingsProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: _buildGroups(s),
    );
  }

  /// The global knobs: everyday scan & placement controls up front, obscure
  /// matching toggles tucked under Advanced.
  List<Widget> _buildGroups(LorebookGlobalSettings s) {
    return [
      MenuGroup(
        header: 'lore_adding'.tr(),
        description: 'lorebook_settings_card_hint'.tr(),
        items: [
          LorebookNumberItem(
            label: 'label_scan_depth_lore'.tr(),
            description: 'lore_scan_depth_desc'.tr(),
            controller: _scanDepthCtrl,
            onChanged: (v) {
              final n = int.tryParse(v);
              if (n != null && n >= 1 && n <= 100) {
                _update(s.copyWith(scanDepth: n));
              }
            },
          ),
          LorebookNumberItem(
            label: 'label_max_injected_entries'.tr(),
            description: 'lore_max_entries_desc'.tr(),
            controller: _maxEntriesCtrl,
            onChanged: (v) {
              final n = int.tryParse(v);
              if (n != null && n >= 1 && n <= 100) {
                _update(s.copyWith(maxInjectedEntries: n));
              }
            },
          ),
          MenuSelectorItem(
            label: 'label_injection_position'.tr(),
            currentValue: switch (s.injectionPosition) {
              'worldInfoAfter' => 'pos_after_char'.tr(),
              'lorebooksMacro' => 'pos_lorebooks_macro'.tr(),
              _ => 'pos_before_char'.tr(),
            },
            onTap: () => showOptionSheet<String>(
              context,
              title: 'label_injection_position'.tr(),
              current: s.injectionPosition,
              options: [
                GlazeOption('worldInfoBefore', 'pos_before_char'.tr()),
                GlazeOption('worldInfoAfter', 'pos_after_char'.tr()),
                GlazeOption('lorebooksMacro', 'pos_lorebooks_macro'.tr()),
              ],
              onSelect: (v) => _update(s.copyWith(injectionPosition: v)),
            ),
          ),
        ],
      ),
      MenuCollapsibleSection(
        label: 'section_advanced'.tr(),
        children: [
          MenuGroup(
            items: [
              MenuSelectorItem(
                label: 'label_key_search_mode'.tr(),
                currentValue: s.keySearchMode == 'glaze'
                    ? 'match_whole_words_glaze'.tr()
                    : 'match_whole_words_st'.tr(),
                onTap: () => showOptionSheet<String>(
                  context,
                  title: 'label_key_search_mode'.tr(),
                  current: s.keySearchMode,
                  options: [
                    GlazeOption('tavern', 'match_whole_words_st'.tr()),
                    GlazeOption(
                      'glaze',
                      'match_whole_words_glaze'.tr(),
                      hint: 'lore_gokko_words_desc'.tr(),
                    ),
                  ],
                  onSelect: (v) => _update(s.copyWith(keySearchMode: v)),
                ),
              ),
              MenuSwitchItem(
                label: 'label_recursive_scan'.tr(),
                description: 'lore_recursive_desc'.tr(),
                helpTerm: 'lorebook-recursion',
                value: s.recursiveScan,
                onChanged: (v) => _update(s.copyWith(recursiveScan: v)),
              ),
              MenuSwitchItem(
                label: 'label_case_sensitive'.tr(),
                description: 'lore_case_desc'.tr(),
                value: s.caseSensitive,
                onChanged: (v) => _update(s.copyWith(caseSensitive: v)),
              ),
              MenuSwitchItem(
                label: 'label_match_whole_words'.tr(),
                description: 'lore_whole_words_desc'.tr(),
                value: s.matchWholeWords,
                onChanged: (v) => _update(s.copyWith(matchWholeWords: v)),
              ),
            ],
          ),
        ],
      ),
    ];
  }
}
