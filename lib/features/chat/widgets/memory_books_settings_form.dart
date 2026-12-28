import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/memory_book.dart';
import '../../../core/models/memory_book_api_settings.dart';
import '../../../core/services/memory_prompt_presets.dart';
import '../../../core/state/db_provider.dart';
import '../../../core/state/memory_settings_provider.dart';
import '../../../core/utils/autosave.dart';
import '../../settings/api_settings_screen.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/glaze_error_dialog.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/recommended_settings.dart';
import 'custom_prompt_manager_sheet.dart';
import 'memory/settings/memory_api_section.dart';
import 'memory/settings/memory_capture_tab.dart';
import 'memory/settings/memory_retrieval_tab.dart';
import 'memory/settings/memory_selection_tab.dart';
import 'memory/settings/memory_settings_draft.dart';

/// The Memories half of the memory settings: the choices most people make
/// first, everything else under one Advanced section.
///
/// The edit is buffered in [MemorySettingsDraft] and handed to [onSave] as it
/// is made. The connection block ([MemoryApiSections]) binds the same slot the
/// API settings do.
class MemoryBooksSettingsForm extends ConsumerStatefulWidget {
  final MemoryBookSettings settings;
  final ScrollController? scrollController;

  /// Stores an edit. Called once per change, never twice at a time.
  final Future<void> Function(MemorySettingsEdit edit) onSave;

  const MemoryBooksSettingsForm({
    super.key,
    required this.settings,
    required this.onSave,
    this.scrollController,
  });

  @override
  ConsumerState<MemoryBooksSettingsForm> createState() =>
      MemoryBooksSettingsFormState();
}

class MemoryBooksSettingsFormState
    extends ConsumerState<MemoryBooksSettingsForm> {
  late MemorySettingsDraft _draft;

  /// The form as it was last stored.
  late MemorySettingsValues _saved;

  late final Autosave _autosave = Autosave(
    write: _write,
    onError: (error) {
      if (!mounted) return;
      GlazeErrorDialog.show(
        context,
        error,
        prefix: 'error_save_failed_prefix'.tr(),
      );
    },
  );

  @override
  void initState() {
    super.initState();
    _draft = MemorySettingsDraft.from(
      widget.settings,
      vectorThreshold: ref.read(memoryGlobalSettingsProvider).vectorThreshold,
      memoryBookApi: ref.read(pipelineSettingsProvider).memoryBookApi,
    );
    _saved = _values();
  }

  @override
  void dispose() {
    _autosave.dispose();
    _draft.dispose();
    super.dispose();
  }

  List<MemoryPromptPreset> get _customPrompts =>
      MemoryPromptPreset.fromJsonList(
        ref.read(memoryGlobalSettingsProvider).customPrompts,
      );

  void _onChanged() {
    setState(() {});
    _autosave.changed();
  }

  static final _recommendedThreshold =
      const MemoryGlobalSettings().vectorThreshold;

  void _resetToRecommended() {
    final old = _draft;
    _draft = MemorySettingsDraft.from(
      old.recommendedSettings(widget.settings),
      vectorThreshold: _recommendedThreshold,
      memoryBookApi: old.memoryBookApi,
    );
    _onChanged();
    // The budget field drops this controller with the rebuild just asked for.
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  MemorySettingsValues _values() => (
    settings: _draft.toSettings(widget.settings),
    vectorThreshold: _draft.vectorThreshold,
    memoryBookApi: _draft.memoryBookApi,
  );

  Future<void> _write() async {
    final now = _values();
    if (now == _saved) return;
    await widget.onSave((before: _saved, after: now));
    _saved = now;
  }

  /// Stores what is still waiting. The page calls it before it closes.
  Future<void> flush() => _autosave.flush();

  @override
  Widget build(BuildContext context) {
    // The Summary half opens the same connection slot. What it leaves behind is
    // taken over, unless this form holds a change of its own to it.
    ref.listen(pipelineSettingsProvider.select((s) => s.memoryBookApi), (
      _,
      slot,
    ) {
      if (_draft.memoryBookApi != _saved.memoryBookApi) return;
      _takeSlot(slot);
    });
    final capture = MemoryCaptureSections(
      draft: _draft,
      customPrompts: _customPrompts,
      onChanged: _onChanged,
      onViewPrompt: _viewCurrentPrompt,
      onManagePrompts: _openPromptManager,
    );
    final selection = MemorySelectionSections(
      draft: _draft,
      onChanged: _onChanged,
      budgetPercent: widget.settings.maxInjectionBudgetPercent,
    );
    final api = MemoryApiSections(
      api: _draft.memoryBookApi,
      onChanged: (value) {
        _draft.memoryBookApi = value;
        _onChanged();
      },
      onOpenApiSettings: _openApiSettings,
    );
    final retrieval = MemoryRetrievalSections(
      draft: _draft,
      onChanged: _onChanged,
    );

    return QuietMenuGroups(
      child: ListView(
        controller: widget.scrollController,
        padding: EdgeInsets.only(
          top: MediaQuery.paddingOf(context).top + 12,
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          RecommendedSettingsNote(
            'memory_recommended_note'.tr(),
            footnote: 'memory_recommended_footnote'.tr(),
          ),
          ...capture.build(context),
          MenuCollapsibleSection(
            key: const Key('memory_advanced'),
            label: 'section_advanced'.tr(),
            children: [
              ...capture.advancedSections(context),
              ...api.build(context),
              ...capture.promptSections(context),
              ...selection.budgetSections(context),
              ...selection.selectorSections(context),
              ...retrieval.placementSections(context),
            ],
          ),
          ResetToRecommendedRow(
            key: const Key('memory_reset_recommended'),
            description: 'memory_recommended_reset_hint'.tr(),
            isRecommended:
                _draft.toSettings(widget.settings) ==
                    _draft.recommendedSettings(widget.settings) &&
                _draft.vectorThreshold == _recommendedThreshold,
            onReset: _resetToRecommended,
          ),
        ],
      ),
    );
  }

  /// The API screen edits the same slot, so it opens on what is stored and this
  /// form takes what it leaves behind.
  Future<void> _openApiSettings() async {
    await _autosave.flush();
    if (!mounted) return;
    await showApiSettingsSheet(
      context,
      focusSection: ApiSettingsSection.memoryBook,
    );
    if (!mounted) return;
    _takeSlot(ref.read(pipelineSettingsProvider).memoryBookApi);
  }

  void _takeSlot(MemoryBookApiSettings slot) {
    setState(() => _draft.memoryBookApi = slot);
    _saved = (
      settings: _saved.settings,
      vectorThreshold: _saved.vectorThreshold,
      memoryBookApi: slot,
    );
  }

  Future<void> _viewCurrentPrompt() async {
    final custom = _customPrompts;
    final preset =
        MemoryPromptPresets.find(_draft.promptPreset, custom) ??
        MemoryPromptPresets.builtIn.first;
    await GlazeBottomSheet.show<void>(
      context,
      title: preset.displayLabel,
      child: MemoryPromptPreviewSheet(preset: preset),
    );
  }

  void _openPromptManager() async {
    final custom = _customPrompts;
    final result = await GlazeBottomSheet.show<List<MemoryPromptPreset>>(
      context,
      title: 'memory_prompt_presets_title'.tr(),
      child: CustomPromptManagerSheet(customPrompts: custom),
    );
    if (!mounted || result == null) return;
    final notifier = ref.read(memoryGlobalSettingsProvider.notifier);
    final current = ref.read(memoryGlobalSettingsProvider);
    final repo = ref.read(memoryBookRepoProvider);
    final selected = MemoryPromptPresets.validSelection(
      _draft.promptPreset,
      result,
    );
    await notifier.save(
      current.copyWith(
        customPrompts: MemoryPromptPreset.toJsonList(result),
        promptPreset: MemoryPromptPresets.validSelection(
          current.promptPreset,
          result,
        ),
      ),
    );
    // Preset definitions are global, while selections are stored per book.
    // Complete the repair even if this sheet is dismissed during persistence.
    await repo.repairPromptPresetSelections(result.map((preset) => preset.key));
    if (!mounted) return;
    ref.invalidate(memoryBookProvider);
    _draft.promptPreset = selected;
    _onChanged();
  }
}

/// What the form edits. [memoryBookApi] is global app state (it lives in
/// `PipelineSettings`), not part of the book.
typedef MemorySettingsValues = ({
  MemoryBookSettings settings,
  double vectorThreshold,
  MemoryBookApiSettings memoryBookApi,
});

/// One change: the form as it was last stored and as it is now.
typedef MemorySettingsEdit = ({
  MemorySettingsValues before,
  MemorySettingsValues after,
});
