import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/preset.dart';
import '../../core/state/summary_providers.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/generic_editor.dart';
import '../../shared/widgets/menu_group.dart';
import '../chat/chat_provider.dart';
import '../chat/widgets/authors_note_sheet.dart';
import '../chat/widgets/memory_sheet.dart';

/// The editors for one prompt part. All of them read in the same order: what
/// the part says, where it goes, and the rest under Advanced.

/// Where a part goes: with the other parts, or at a depth in the chat.
GenericEditorSection _placeSection({
  bool inPlace = false,
  List<GenericEditorField> more = const [],
}) => GenericEditorSection(
  title: 'part_where'.tr(),
  fields: [
    GenericEditorField(
      key: 'insertionMode',
      label: 'part_position'.tr(),
      description: 'part_position_desc'.tr(),
      helpTerm: 'preset-injection',
      type: 'select',
      options: [
        if (inPlace)
          {
            'label': 'injection_in_place'.tr(),
            'value': summaryInPlaceInsertion,
          },
        {'label': 'injection_relative'.tr(), 'value': 'relative'},
        {'label': 'injection_depth'.tr(), 'value': 'depth'},
      ],
    ),
    GenericEditorField(
      key: 'depth',
      label: 'label_depth'.tr(),
      description: 'part_depth_desc'.tr(),
      type: 'select',
      options: [
        for (var i = 0; i <= 20; i++) {'label': '$i', 'value': i},
      ],
      showIf: (item) => item['insertionMode'] == 'depth',
    ),
    ...more,
  ],
);

GenericEditorSection _advancedSection({
  List<GenericEditorField> more = const [],
}) => GenericEditorSection(
  advanced: true,
  fields: [
    GenericEditorField(
      key: 'role',
      label: 'part_role'.tr(),
      description: 'part_role_desc'.tr(),
      helpTerm: 'preset-role',
      type: 'select',
      options: [
        for (final role in const ['system', 'user', 'assistant'])
          {'label': 'role_$role'.tr(), 'value': role},
      ],
    ),
    ...more,
  ],
);

/// Editor for a part the user writes. Stash and Delete are not here: they are
/// in the host's header.
class PresetPartEditor extends StatelessWidget {
  final PresetBlock block;
  final ValueChanged<PresetBlock> onSave;

  const PresetPartEditor({
    super.key,
    required this.block,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) => GenericEditor(
    item: block.toJson(),
    config: [
      GenericEditorSection(
        fields: [
          GenericEditorField(key: 'name', label: 'part_name'.tr()),
          GenericEditorField(
            key: 'content',
            label: 'part_text'.tr(),
            type: 'textarea',
            rows: 6,
            expandable: true,
          ),
        ],
      ),
      _placeSection(
        more: [
          GenericEditorField(
            key: 'appendToLastMessage',
            label: 'part_append'.tr(),
            description: 'part_append_desc'.tr(),
            type: 'switch',
          ),
        ],
      ),
      _advancedSection(
        more: [
          GenericEditorField(
            key: 'sendEmptyBlock',
            label: 'part_send_empty'.tr(),
            description: 'part_send_empty_desc'.tr(),
            type: 'switch',
            showIf: (item) => item['appendToLastMessage'] != true,
          ),
        ],
      ),
    ],
    // In a desktop window the text takes the window's remaining height.
    fillField: 'content',
    onChanged: (values) => onSave(PresetBlock.fromJson(values)),
  );
}

/// Editor for the `authors_note` part. Its place is the preset's; the note's
/// text belongs to the chat and is edited in the note's own sheet.
class AuthorsNotePartEditor extends ConsumerWidget {
  final PresetBlock block;
  final String? charId;

  /// The preset being edited, so the note sheet edits the same part rather
  /// than the one the open chat resolves to. Null for a preset that has not
  /// been saved yet.
  final String? presetId;
  final ValueChanged<PresetBlock> onSave;

  const AuthorsNotePartEditor({
    super.key,
    required this.block,
    required this.charId,
    required this.presetId,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final note = charId == null
        ? null
        : ref.watch(chatProvider(charId!)).value?.session?.authorsNote;
    return _LinkedPartEditor(
      block: block,
      hasChat: charId != null,
      text: note?.content ?? '',
      noChatHint: 'authors_note_no_chat'.tr(),
      onEditText: () =>
          showAuthorsNoteSheet(context, charId, presetId: presetId),
      onSave: onSave,
    );
  }
}

/// Editor for the `summary` part. Its place is the preset's; the summary
/// itself belongs to the chat and is edited in the Memory sheet.
class SummaryPartEditor extends ConsumerWidget {
  final PresetBlock block;
  final String? charId;
  final ValueChanged<PresetBlock> onSave;

  const SummaryPartEditor({
    super.key,
    required this.block,
    required this.charId,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionId = charId == null
        ? null
        : ref.watch(chatProvider(charId!)).value?.session?.id;
    return _LinkedPartEditor(
      block: block,
      hasChat: charId != null,
      text: sessionId == null
          ? ''
          : (ref.watch(summaryContentProvider(sessionId)).value ?? ''),
      noChatHint: 'hint_summary_needs_chat'.tr(),
      onEditText: () => showMemorySheet(context, charId!),
      inPlace: true,
      onSave: onSave,
    );
  }
}

/// Editor for the Guided Generation part. Its two prompts belong to the preset
/// rather than to the part, so they are handed back separately.
class GuidedPartEditor extends StatelessWidget {
  final PresetBlock block;
  final String generationPrompt;
  final String impersonationPrompt;
  final void Function(
    PresetBlock block,
    String generation,
    String impersonation,
  )
  onSave;

  const GuidedPartEditor({
    super.key,
    required this.block,
    required this.generationPrompt,
    required this.impersonationPrompt,
    required this.onSave,
  });

  static const _generationKey = 'guidedGenerationPrompt';
  static const _impersonationKey = 'guidedImpersonationPrompt';

  @override
  Widget build(BuildContext context) => GenericEditor(
    item: {
      ...block.toJson(),
      _generationKey: generationPrompt,
      _impersonationKey: impersonationPrompt,
    },
    config: [
      GenericEditorSection(
        title: 'block_guided_generation'.tr(),
        description: 'guided_generation_block_hint'.tr(),
        fields: [
          GenericEditorField(
            key: _generationKey,
            label: 'label_guided_generation_prompt'.tr(),
            type: 'textarea',
            rows: 3,
            expandable: true,
          ),
          GenericEditorField(
            key: _impersonationKey,
            label: 'label_guided_impersonation_prompt'.tr(),
            type: 'textarea',
            rows: 3,
            expandable: true,
          ),
        ],
      ),
      _placeSection(),
      _advancedSection(),
    ],
    onChanged: (values) {
      // The two prompts are not fields of the part, so they are lifted back
      // out before the rest is read as one.
      final generation = (values[_generationKey] ?? '').toString();
      final impersonation = (values[_impersonationKey] ?? '').toString();
      final blockJson = Map<String, dynamic>.from(values)
        ..remove(_generationKey)
        ..remove(_impersonationKey);
      onSave(PresetBlock.fromJson(blockJson), generation, impersonation);
    },
  );
}

/// A part whose text comes from the open chat: the text with a way to its own
/// editor, then the same place and Advanced groups as any other part.
class _LinkedPartEditor extends StatelessWidget {
  final PresetBlock block;
  final bool hasChat;
  final String text;
  final String noChatHint;
  final VoidCallback onEditText;
  final bool inPlace;
  final ValueChanged<PresetBlock> onSave;

  const _LinkedPartEditor({
    required this.block,
    required this.hasChat,
    required this.text,
    required this.noChatHint,
    required this.onEditText,
    required this.onSave,
    this.inPlace = false,
  });

  @override
  Widget build(BuildContext context) => QuietMenuGroups(
    child: Material(
      type: MaterialType.transparency,
      child: ListView(
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top + 8,
          bottom:
              MediaQuery.paddingOf(context).bottom + editorTrailingGap(context),
        ),
        children: [
          MenuGroup(
            header: 'part_text'.tr(),
            items: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text(
                  !hasChat
                      ? noChatHint
                      : text.isEmpty
                      ? 'part_text_empty'.tr()
                      : text,
                  maxLines: hasChat ? 4 : null,
                  overflow: hasChat ? TextOverflow.ellipsis : null,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: hasChat && text.isNotEmpty
                        ? context.cs.onSurface
                        : context.cs.onSurfaceVariant,
                  ),
                ),
              ),
              if (hasChat)
                MenuItem(
                  icon: Icons.edit_outlined,
                  label: 'part_text_edit'.tr(),
                  onTap: onEditText,
                ),
            ],
          ),
          GenericEditor(
            item: block.toJson(),
            config: [
              _placeSection(inPlace: inPlace),
              _advancedSection(),
            ],
            scrollable: false,
            onChanged: (values) => onSave(PresetBlock.fromJson(values)),
          ),
        ],
      ),
    ),
  );
}
