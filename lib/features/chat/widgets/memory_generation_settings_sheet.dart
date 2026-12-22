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
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/glaze_error_dialog.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../../shared/widgets/sheet_view.dart';
import 'custom_prompt_manager_sheet.dart';
import 'memory/settings/memory_api_section.dart';
import 'memory/settings/memory_capture_tab.dart';
import 'memory/settings/memory_retrieval_tab.dart';
import 'memory/settings/memory_selection_tab.dart';
import 'memory/settings/memory_settings_draft.dart';
import '../../../shared/widgets/glaze_sheet.dart';

/// Memory settings: the choices most people make first, everything else under
/// one Advanced section.
///
/// The edit is buffered in [MemorySettingsDraft] and handed to [onSave] as it
/// is made. The connection block ([MemoryApiSections]) binds the same slot the
/// API settings do.
class MemoryGenerationSettingsSheet extends ConsumerStatefulWidget {
  final MemoryBookSettings settings;
  final String? sessionId;

  /// Stores an edit. Called once per change, never twice at a time.
  final Future<void> Function(MemorySettingsEdit edit) onSave;

  const MemoryGenerationSettingsSheet({
    super.key,
    required this.settings,
    required this.onSave,
    this.sessionId,
  });

  static Future<void> show(
    BuildContext context, {
    required MemoryBookSettings settings,
    required Future<void> Function(MemorySettingsEdit edit) onSave,
    String? sessionId,
  }) {
    return showGlazeSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => MemoryGenerationSettingsSheet(
        settings: settings,
        onSave: onSave,
        sessionId: sessionId,
      ),
    );
  }

  @override
  ConsumerState<MemoryGenerationSettingsSheet> createState() =>
      _MemoryGenerationSettingsSheetState();
}

class _MemoryGenerationSettingsSheetState
    extends ConsumerState<MemoryGenerationSettingsSheet> {
  late final MemorySettingsDraft _draft;
  final ScrollController _scrollController = ScrollController();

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
    _scrollController.dispose();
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

  Future<bool> _mayLeave() async {
    await _autosave.flush();
    return true;
  }

  Future<void> _back() async {
    await _autosave.flush();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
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
      child: SheetView(
        title: 'memory_books_settings_title'.tr(),
        showBack: true,
        canPop: false,
        onBack: _back,
        confirmDismiss: _mayLeave,
        scrollController: _scrollController,
        // Builder, not this build's `context`: SheetView reports its measured
        // header height as MediaQuery padding *to its body subtree*, so reading
        // it from the context that creates the SheetView returns zero and the
        // first row lays out underneath the header.
        body: Builder(
          builder: (bodyContext) => ListView(
            controller: _scrollController,
            padding: EdgeInsets.only(
              top: MediaQuery.paddingOf(bodyContext).top + 12,
              bottom: MediaQuery.paddingOf(bodyContext).bottom + 24,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(28, 0, 28, 12),
                child: Text(
                  'memory_settings_scope'.tr(),
                  style: TextStyle(
                    fontSize: 13,
                    color: context.cs.onSurfaceVariant,
                  ),
                ),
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
            ],
          ),
        ),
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
    final slot = ref.read(pipelineSettingsProvider).memoryBookApi;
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
      title: preset.label,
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
