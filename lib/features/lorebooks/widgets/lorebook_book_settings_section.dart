import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/lorebook.dart';
import '../../../core/state/lorebook_provider.dart';
import '../../../shared/widgets/menu_group.dart';
import 'lorebook_number_item.dart';
import '../../../shared/widgets/option_sheet.dart';

/// One lorebook's own settings and actions, rendered as its own level inside
/// the lorebook editor (adapted from hydall/Glaze #902 without vectors).
///
/// [settings] null means the book follows the settings for all lorebooks; the
/// rows then show those values, and the first change turns them into the
/// book's own copy. [onChanged] receives the new settings, or null after a
/// reset.
class LorebookBookSettingsSection extends ConsumerStatefulWidget {
  final LorebookSettings? settings;
  final ValueChanged<LorebookSettings?> onChanged;

  /// Actions on the book (rename, where it is used, try, update from file),
  /// in a group of their own above the settings.
  final List<Widget> actions;

  const LorebookBookSettingsSection({
    super.key,
    required this.settings,
    required this.onChanged,
    this.actions = const [],
  });

  @override
  ConsumerState<LorebookBookSettingsSection> createState() =>
      _LorebookBookSettingsSectionState();
}

class _LorebookBookSettingsSectionState
    extends ConsumerState<LorebookBookSettingsSection> {
  final _scanDepthCtrl = TextEditingController();
  final _maxEntriesCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _syncControllers();
  }

  @override
  void didUpdateWidget(LorebookBookSettingsSection old) {
    super.didUpdateWidget(old);
    if (old.settings != widget.settings) _syncControllers();
  }

  @override
  void dispose() {
    _scanDepthCtrl.dispose();
    _maxEntriesCtrl.dispose();
    super.dispose();
  }

  /// Rewrites a field only when it disagrees with the value, so the caret is
  /// not thrown to the end of a field the user is typing in.
  void _syncControllers() {
    final s = _effective;
    void sync(TextEditingController ctrl, String text) {
      if (ctrl.text != text) ctrl.text = text;
    }

    sync(_scanDepthCtrl, s.scanDepth?.toString() ?? '');
    sync(_maxEntriesCtrl, s.maxInjectedEntries?.toString() ?? '');
  }

  /// What the rows show: the book's own settings, or the values for all
  /// lorebooks it is following.
  LorebookSettings get _effective =>
      widget.settings ?? _fromGlobal(ref.read(lorebookSettingsProvider));

  static LorebookSettings _fromGlobal(LorebookGlobalSettings g) {
    return LorebookSettings(
      recursiveScan: g.recursiveScan,
      caseSensitive: g.caseSensitive,
      matchWholeWords: g.matchWholeWords ? 'true' : 'false',
    );
  }

  void _update(LorebookSettings s) => widget.onChanged(s);

  @override
  Widget build(BuildContext context) {
    // Keeps the inherited values current while the book has none of its own.
    final global = ref.watch(lorebookSettingsProvider);
    final s = _effective;
    final hasCustom = widget.settings != null;
    final wholeWords = [
      GlazeOption('', 'lore_same_as_all'.tr()),
      GlazeOption('true', 'on'.tr()),
      GlazeOption('false', 'off'.tr()),
      GlazeOption(
        'glaze',
        'match_whole_words_glaze'.tr(),
        hint: 'lore_gokko_words_desc'.tr(),
      ),
    ];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.actions.isNotEmpty) MenuGroup(items: widget.actions),
        MenuGroup(
          header: 'lore_adding'.tr(),
          description: hasCustom ? null : 'lorebook_using_global_defaults'.tr(),
          items: [
            LorebookNumberItem(
              label: 'label_scan_depth_lore'.tr(),
              description: 'lore_scan_depth_desc'.tr(),
              controller: _scanDepthCtrl,
              placeholder: 'lore_same_as_all_value'.tr(
                args: ['${global.scanDepth}'],
              ),
              onChanged: (v) {
                final n = int.tryParse(v);
                if (v.isEmpty || n == 0) {
                  _update(s.copyWith(scanDepth: null));
                } else if (n != null && n <= 100) {
                  _update(s.copyWith(scanDepth: n));
                }
              },
            ),
            LorebookNumberItem(
              label: 'label_max_injected_entries'.tr(),
              description: 'lorebook_book_entry_cap_hint'.tr(),
              controller: _maxEntriesCtrl,
              placeholder: 'lore_no_own_limit'.tr(),
              onChanged: (v) {
                final n = int.tryParse(v);
                if (v.isEmpty || n == 0) {
                  _update(s.copyWith(maxInjectedEntries: null));
                } else if (n != null && n <= 100) {
                  _update(s.copyWith(maxInjectedEntries: n));
                }
              },
            ),
          ],
        ),
        MenuCollapsibleSection(
          label: 'section_advanced'.tr(),
          children: [
            MenuGroup(
              items: [
                MenuSwitchItem(
                  label: 'label_recursive_scan'.tr(),
                  description: 'lore_recursive_desc'.tr(),
                  helpTerm: 'lorebook-recursion',
                  value: s.recursiveScan,
                  onChanged: (v) => _update(s.copyWith(recursiveScan: v)),
                ),
                MenuSelectorItem(
                  label: 'label_match_whole_words'.tr(),
                  description: 'lore_whole_words_desc'.tr(),
                  currentValue: wholeWords
                      .firstWhere(
                        (o) => o.value == s.matchWholeWords,
                        orElse: () => wholeWords.first,
                      )
                      .label,
                  onTap: () => showOptionSheet<String>(
                    context,
                    title: 'label_match_whole_words'.tr(),
                    current: s.matchWholeWords ?? '',
                    options: wholeWords,
                    onSelect: (v) => _update(
                      s.copyWith(matchWholeWords: v.isEmpty ? null : v),
                    ),
                  ),
                ),
                MenuSwitchItem(
                  label: 'label_case_sensitive'.tr(),
                  description: 'lore_case_desc'.tr(),
                  value: s.caseSensitive,
                  onChanged: (v) => _update(s.copyWith(caseSensitive: v)),
                ),
              ],
            ),
          ],
        ),
        if (hasCustom)
          MenuGroup(
            items: [
              MenuItem(
                icon: Icons.undo_rounded,
                label: 'lorebook_reset_to_global'.tr(),
                onTap: () => widget.onChanged(null),
              ),
            ],
          ),
      ],
    );
  }
}
