import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/chat_message.dart';
import '../../../core/models/item_edits.dart';
import '../../../core/models/memory_book.dart';
import '../../../core/utils/error_format.dart';
import '../../../core/state/db_provider.dart';
import '../../../core/state/memory_settings_provider.dart';
import '../../../shared/state/preset_sort.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/glaze_filter_chip_bar.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import '../../../shared/widgets/glaze_text_field.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../../shared/widgets/selection_bar.dart';
import '../../memory/controllers/memory_book_controller.dart';
import '../../memory/state/auto_run_backoff_provider.dart';
import '../../memory/state/memory_book_revision_provider.dart';
import '../../memory/state/memory_draft_jobs_provider.dart';
import 'auto_run_failed_note.dart';
import 'memory/memory_books_controls.dart';
import 'memory/memory_books_toolbar.dart';
import 'memory/memory_draft_card.dart';
import 'memory/memory_entry_card.dart';
import 'memory/memory_list.dart';
import 'memory_entry_editor_sheet.dart';
import 'memory_generation_settings_sheet.dart';

/// What the list can be narrowed to. [problems] is a memory whose messages
/// changed or a suggestion that failed; it is offered only while there is one.
enum _Filter { all, waiting, remembered, problems }

/// What the host sheet drives from its own chrome: the settings button in the
/// header and the extended FAB over the list. The tab owns the controller, so
/// it hands these out once it is mounted rather than the sheet reaching into
/// it.
class MemoryBooksActions {
  final VoidCallback openSettings;
  final VoidCallback scanChat;
  final VoidCallback addEntry;

  /// Rows are being picked: the selection bar has the bottom of the list.
  final bool selecting;

  const MemoryBooksActions({
    required this.openSettings,
    required this.scanChat,
    required this.addEntry,
    required this.selecting,
  });

  /// Whether [other] would render the same chrome. The callbacks are stable
  /// behaviour of the tab's state, so only the values the chrome reads can
  /// differ — publishing a new set that matches the old one changes nothing on
  /// screen.
  bool sameChrome(MemoryBooksActions other) => selecting == other.selecting;
}

/// What this chat remembers, as one list: suggestions waiting for a decision
/// first, then the memories, newest first.
///
/// The filters are pinned above the list with the search button at their
/// right; searching swaps them for a search bar. Expects a bounded height from
/// its host.
class MemoryBooksTab extends ConsumerStatefulWidget {
  final String sessionId;
  final String charId;
  final List<ChatMessage> messages;

  /// Published whenever the set changes, so the host sheet can render the
  /// header button and the FAB from it.
  final ValueChanged<MemoryBooksActions>? onActions;

  const MemoryBooksTab({
    super.key,
    required this.sessionId,
    required this.charId,
    this.messages = const [],
    this.onActions,
  });

  @override
  ConsumerState<MemoryBooksTab> createState() => _MemoryBooksTabState();
}

class _MemoryBooksTabState extends ConsumerState<MemoryBooksTab> {
  late final MemoryBookController _ctrl;
  late final TextEditingController _searchCtrl;
  late final FocusNode _searchFocus;
  _Filter _filter = _Filter.all;

  /// Whether the pinned row is the search bar rather than the filters.
  bool _searching = false;

  String _query = '';

  /// Picked rows, suggestions and memories alike; null outside selection.
  Set<String>? _selected;
  bool _batchBusy = false;

  /// The generation failure this tab has already put in a toast. Failures are
  /// published as state rather than handed to a callback, because the request
  /// may well outlive the sheet that started it; this is what keeps a reopened
  /// sheet from re-announcing one it already showed — or one that happened
  /// while it was closed, which the draft's own row already carries.
  int _reportedFailureSeq = 0;

  /// The last [MemoryBooksActions] handed to the host, so an unchanged set is
  /// not republished. The host rebuilds from these, and publishing from
  /// `build` means that rebuild runs this `build` again: without the guard the
  /// sheet setState'd itself on every frame and never settled.
  MemoryBooksActions? _publishedActions;

  @override
  void initState() {
    super.initState();
    _ctrl = MemoryBookController(ref, widget.sessionId, widget.charId);
    _searchCtrl = TextEditingController();
    _searchFocus = FocusNode();
    _reportedFailureSeq =
        ref.read(memoryDraftJobsProvider).lastFailure?.seq ?? 0;
    _load();
  }

  Future<void> _load() async {
    await _ctrl.load();
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _openSearch() {
    setState(() {
      _searching = true;
      // A search looks through everything.
      _filter = _Filter.all;
      _selected = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  /// The cross on the right of the search bar: drops the query with the bar,
  /// so the list that comes back is not silently narrowed by a search that is
  /// no longer on screen.
  void _closeSearch() {
    _searchCtrl.clear();
    _searchFocus.unfocus();
    setState(() {
      _searching = false;
      _selected = null;
      _query = '';
    });
  }

  // ─── Filtering ───────────────────────────────────────────────────

  /// Matches the title, the body and the keys — the three places a memory can
  /// be recognised from. Case-insensitive; an empty query matches everything.
  bool _matchesQuery(String title, String content, List<String> keys) {
    if (_query.isEmpty) return true;
    final needle = _query.toLowerCase();
    if (title.toLowerCase().contains(needle)) return true;
    if (content.toLowerCase().contains(needle)) return true;
    return keys.any((key) => key.toLowerCase().contains(needle));
  }

  static bool _outdated(MemoryEntry entry) =>
      entry.status == 'needs_rebuild' ||
      entry.sourceManifest?.invalidated == true;

  static bool _failed(MemoryDraft draft) =>
      draft.status == 'needs_regeneration';

  Iterable<MemoryEntry> _visibleEntries(List<MemoryEntry> entries) =>
      entries.where(
        (entry) =>
            switch (_filter) {
              _Filter.all || _Filter.remembered => true,
              _Filter.waiting => false,
              _Filter.problems => _outdated(entry),
            } &&
            _matchesQuery(entry.title, entry.content, entry.keys),
      );

  Iterable<MemoryDraft> _visibleDrafts(List<MemoryDraft> drafts) =>
      drafts.where(
        (draft) =>
            switch (_filter) {
              _Filter.all || _Filter.waiting => true,
              _Filter.remembered => false,
              _Filter.problems => _failed(draft),
            } &&
            _matchesQuery(draft.title, draft.content, draft.keys),
      );

  /// Newest first: a chat's memory grows at the end.
  static List<T> _newestFirst<T>(
    Iterable<T> items, {
    required String Function(T) idOf,
    required String Function(T) nameOf,
    required int Function(T) createdAtOf,
  }) => sortPresetItems(
    items.toList(),
    const PresetSortState(mode: PresetSortMode.dateAdded),
    idOf: idOf,
    nameOf: nameOf,
    createdAtOf: createdAtOf,
  );

  // ─── Build ───────────────────────────────────────────────────────

  /// Published after the frame, never during build: the host rebuilds on it.
  void _publishActions() {
    final publish = widget.onActions;
    if (publish == null) return;
    final actions = MemoryBooksActions(
      openSettings: _openSettings,
      scanChat: _scanChat,
      addEntry: _addEntry,
      selecting: _selected != null,
    );
    final published = _publishedActions;
    if (published != null && published.sameChrome(actions)) return;
    _publishedActions = actions;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) publish(actions);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Both of these change from outside this widget: a generation keeps
    // running when the sheet is closed, and the auto-create stage writes
    // drafts during a chat turn.
    ref.listen(memoryBookRevisionProvider, (_, _) => unawaited(_reloadBook()));
    ref.listen(
      memoryDraftJobsProvider.select((jobs) => jobs.lastFailure),
      (_, failure) => _reportFailure(failure),
    );

    final book = _ctrl.book;
    final loading = _ctrl.loading || book == null;
    if (loading) return const Center(child: GlazeSpinner());

    // Studio Ledger entries (`source == 'studio_ledger'`) are legacy and
    // excluded from the UI — they were removed from the injection pipeline.
    final curatedEntries = book.entries
        .where((e) => e.source != 'studio_ledger')
        .toList();
    final scanDrafts = book.pendingDrafts
        .where((d) => d.source != 'studio_ledger')
        .toList();

    final draftsNeedingGen = _ctrl.draftsNeedingGeneration;
    // Watched, not read: the rows, the batch panel and the FAB all follow a
    // run that this widget does not own.
    final isGenerating = ref
        .watch(memoryDraftJobsProvider)
        .isBusy(widget.sessionId);
    _publishActions();

    final selected = _selected;
    final list = Column(
      children: [
        // The host sheet reports its header height as MediaQuery top padding;
        // the pinned controls start below it so they do not sit under the
        // blurred strip the sheet paints over the top of its body.
        SizedBox(height: MediaQuery.paddingOf(context).top + 8),
        Padding(
          // The filter bar brings its own inset at the start.
          padding: EdgeInsets.fromLTRB(_searching ? 16 : 1, 0, 16, 0),
          child: _searching
              ? _buildSearchBar()
              : _buildFilters(curatedEntries, scanDrafts),
        ),
        Expanded(
          child: _buildList(
            entries: curatedEntries,
            drafts: scanDrafts,
            pendingGeneration: draftsNeedingGen.length,
            isGenerating: isGenerating,
          ),
        ),
      ],
    );
    if (selected == null) return list;
    // What can be picked is what is shown: a filter narrows "all".
    final shown = [
      for (final d in _visibleDrafts(scanDrafts)) d.id,
      for (final e in _visibleEntries(curatedEntries)) e.id,
    ];
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _selected = null);
      },
      child: Stack(
        children: [
          list,
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.paddingOf(context).bottom + 16,
            child: GlazeSelectionBar(
              count: selected.length,
              allSelected: shown.isNotEmpty && shown.every(selected.contains),
              onCancel: () => setState(() => _selected = null),
              onSelectAll: () => setState(
                () => _selected = shown.every(selected.contains)
                    ? <String>{}
                    : shown.toSet(),
              ),
              onDelete: _batchBusy ? null : _deleteSelected,
              onMore: () => _showSelectionActions(scanDrafts),
            ),
          ),
        ],
      ),
    );
  }

  // ─── Selection ───────────────────────────────────────────────────

  void _toggle(String id) => setState(() {
    final next = {...?_selected};
    if (!next.remove(id)) next.add(id);
    // Unpicking the last row leaves the selection, as elsewhere.
    _selected = next.isEmpty ? null : next;
  });

  void _showSelectionActions(List<MemoryDraft> drafts) {
    final selected = _selected ?? const <String>{};
    final picked = drafts.where((d) => selected.contains(d.id));
    final jobs = ref.read(memoryDraftJobsProvider);
    bool running(MemoryDraft d) => jobs.isGenerating(widget.sessionId, d.id);
    final ready = [
      for (final d in picked)
        if (d.content.isNotEmpty && !running(d)) d.id,
    ];
    final unwritten = [
      for (final d in picked)
        if (d.content.isEmpty && !running(d)) d.id,
    ];
    GlazeBottomSheet.show<void>(
      context,
      title: 'memory_selected_n'.plural(selected.length),
      items: [
        if (ready.isNotEmpty)
          memoryMenuItem(
            context,
            icon: Icons.check_rounded,
            label: 'memory_approve_n'.plural(ready.length),
            onTap: () => _batch(ready, _ctrl.approveDraft),
          ),
        if (unwritten.isNotEmpty)
          memoryMenuItem(
            context,
            icon: Icons.auto_awesome_outlined,
            label: 'memory_write_n'.plural(unwritten.length),
            onTap: () {
              setState(() => _selected = null);
              unawaited(_writeInTurn(unwritten));
            },
          ),
        memoryMenuItem(
          context,
          icon: Icons.delete_outline_rounded,
          label: 'memory_delete_n'.plural(selected.length),
          isDestructive: true,
          onTap: _deleteSelected,
        ),
      ],
    );
  }

  /// One request at a time: the batch size the reader set is for the queue,
  /// and a hand-picked set must not outrun it.
  Future<void> _writeInTurn(List<String> ids) async {
    for (final id in ids) {
      if (!mounted) return;
      await _ctrl.generateDraft(id);
    }
  }

  /// Runs [action] over the rows one after another, so each write builds on
  /// the one before. The first failure stops the run and is shown; rows done
  /// by then stay done.
  Future<void> _batch(
    List<String> ids,
    Future<void> Function(String id) action,
  ) async {
    if (_batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      for (final id in ids) {
        await action(id);
        if (!mounted) return;
        _selected?.remove(id);
      }
      _selected = null;
    } catch (error) {
      if (mounted) GlazeToast.show(context, formatError(error), isError: true);
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _deleteSelected() async {
    final ids = [...?_selected];
    if (ids.isEmpty) return;
    final entryIds = {...?_ctrl.book?.entries.map((e) => e.id)};
    final confirmed = await confirmMemoryDelete(
      context,
      title: 'memory_delete_n'.plural(ids.length),
      description: ids.any(entryIds.contains)
          ? 'memory_delete_entries_hint'.tr()
          : 'memory_delete_drafts_hint'.tr(),
    );
    if (!confirmed || !mounted) return;
    await _batch(
      ids,
      (id) =>
          entryIds.contains(id) ? _ctrl.deleteEntry(id) : _ctrl.deleteDraft(id),
    );
  }

  /// Suggestions, then memories, each under its heading. Rows are built as
  /// they scroll in: a long chat can hold hundreds.
  Widget _buildList({
    required List<MemoryEntry> entries,
    required List<MemoryDraft> drafts,
    required int pendingGeneration,
    required bool isGenerating,
  }) {
    final waiting = _newestFirst<MemoryDraft>(
      _visibleDrafts(drafts),
      idOf: (draft) => draft.id,
      nameOf: (draft) => draft.title,
      createdAtOf: (draft) => draft.createdAt,
    );
    final remembered = _newestFirst<MemoryEntry>(
      _visibleEntries(entries),
      idOf: (entry) => entry.id,
      nameOf: (entry) => entry.title,
      createdAtOf: (entry) => entry.createdAt ?? 0,
    );
    final note = _searching ? null : _buildAutoRunNote(isGenerating);
    final queued =
        !_searching &&
        waiting.isNotEmpty &&
        (pendingGeneration > 0 || isGenerating);
    final nothing = entries.isEmpty && drafts.isEmpty;
    final head = <Widget>[
      ?note,
      if (waiting.isNotEmpty) ...[
        MemoryListHeading(
          'memory_list_waiting'.tr(),
          hint: 'memory_list_waiting_hint'.tr(),
        ),
        if (queued)
          MemoryBatchPanel(
            pendingCount: pendingGeneration,
            isGenerating: isGenerating,
            // The global settings, not the book's snapshot: they are what
            // `MemoryDraftStage` gates writing on.
            autoGenerateEnabled: ref
                .watch(memoryGlobalSettingsProvider)
                .autoGenerateEnabled,
            onGenerateBatch: _batchGenerate,
          ),
      ],
    ];
    final middle = <Widget>[
      if (remembered.isNotEmpty)
        MemoryListHeading('memory_list_remembered'.tr())
      else if (waiting.isEmpty)
        MemoryEmptyState(
          message: nothing
              ? 'memory_books_empty_approved'.tr()
              : 'memory_books_empty_filtered'.tr(),
          actions: nothing && !_searching ? _emptyActions() : const [],
        ),
    ];
    final secondStart = head.length + waiting.length;
    final entriesStart = secondStart + middle.length;
    return ListView.builder(
      padding: EdgeInsets.only(
        // Clears the nav bar and the FAB the host floats over the list.
        bottom: MediaQuery.paddingOf(context).bottom + 88,
      ),
      itemCount: entriesStart + remembered.length,
      itemBuilder: (context, i) => switch (i) {
        _ when i < head.length => head[i],
        _ when i < secondStart => _buildDraftCard(waiting[i - head.length]),
        _ when i < entriesStart => middle[i - secondStart],
        _ => _buildEntryCard(remembered[i - entriesStart]),
      },
    );
  }

  /// Automatic drafts that keep failing, while they are switched on.
  Widget? _buildAutoRunNote(bool isGenerating) {
    if (!ref.watch(memoryGlobalSettingsProvider).autoGenerateEnabled) {
      return null;
    }
    final record = ref.watch(
      autoRunBackoffProvider.select(
        (records) =>
            records.value?[AutoRunBackoffNotifier.key(
              AutoRunKind.drafts,
              widget.sessionId,
            )],
      ),
    );
    if (record == null || !record.failing) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: AutoRunFailedNote(
        kind: AutoRunKind.drafts,
        record: record,
        onRetry: isGenerating
            ? null
            : () async {
                await ref
                    .read(autoRunBackoffProvider.notifier)
                    .clear(AutoRunKind.drafts, widget.sessionId);
                if (mounted) _batchGenerate();
              },
      ),
    );
  }

  Widget _buildFilters(List<MemoryEntry> entries, List<MemoryDraft> drafts) {
    final problems =
        entries.where(_outdated).length + drafts.where(_failed).length;
    String label(_Filter filter) => switch (filter) {
      _Filter.all =>
        '${'memory_books_filter_all'.tr()} ${entries.length + drafts.length}',
      _Filter.waiting => '${'memory_filter_waiting'.tr()} ${drafts.length}',
      _Filter.remembered =>
        '${'memory_filter_remembered'.tr()} ${entries.length}',
      _Filter.problems => '${'memory_filter_problems'.tr()} $problems',
    };
    return Row(
      children: [
        Expanded(
          child: GlazeFilterChipBar<_Filter>(
            current: _filter,
            options: [
              for (final filter in _Filter.values)
                if (filter != _Filter.problems ||
                    problems > 0 ||
                    _filter == filter)
                  filter,
            ],
            labelBuilder: label,
            onSelected: (filter) => setState(() {
              _filter = filter;
              _selected = null;
            }),
          ),
        ),
        const SizedBox(width: 8),
        GlazeActionButton.iconOnly(
          icon: Icons.search_rounded,
          label: 'memory_books_search_open'.tr(),
          onTap: _openSearch,
        ),
      ],
    );
  }

  /// The search bar that replaces the filters. The cross sits where the search
  /// button was, so the control the reader just pressed is the control that
  /// undoes it.
  Widget _buildSearchBar() {
    return Row(
      children: [
        Expanded(
          child: GlazeTextField(
            controller: _searchCtrl,
            focusNode: _searchFocus,
            hint: 'memory_books_search_hint'.tr(),
            isDense: true,
            textInputAction: TextInputAction.search,
            onChanged: (value) => setState(() {
              _query = value.trim();
              // What scrolled out of the results must not stay picked.
              _selected = null;
            }),
          ),
        ),
        const SizedBox(width: 8),
        GlazeActionButton.iconOnly(
          icon: Icons.close_rounded,
          label: 'memory_books_search_close'.tr(),
          onTap: _closeSearch,
        ),
      ],
    );
  }

  List<Widget> _emptyActions() => [
    GlazeActionButton(
      icon: Icons.manage_search_rounded,
      label: 'memory_books_btn_scan_chat'.tr(),
      onTap: _scanChat,
    ),
    GlazeActionButton(
      icon: Icons.edit_note_rounded,
      label: 'memory_books_add_manual'.tr(),
      onTap: _addEntry,
    ),
  ];

  Widget _buildEntryCard(MemoryEntry entry) => MemoryEntryCard(
    key: ValueKey('entry-${entry.id}'),
    entry: entry,
    selected: _selected?.contains(entry.id),
    onSelect: () => _toggle(entry.id),
    onEdit: () => _editEntry(entry),
    onDelete: () => _deleteEntry(entry),
  );

  Widget _buildDraftCard(MemoryDraft draft) {
    final jobs = ref.watch(memoryDraftJobsProvider);
    return MemoryDraftCard(
      // Prefixed: an approved suggestion keeps its id as the memory's.
      key: ValueKey('draft-${draft.id}'),
      draft: draft,
      selected: _selected?.contains(draft.id),
      onSelect: () => _toggle(draft.id),
      isGenerating: jobs.isGenerating(widget.sessionId, draft.id),
      generatingSince: jobs.startedAt(widget.sessionId, draft.id),
      onGenerate: () => _generateDraft(draft.id),
      onRegenerate: () => _generateDraft(draft.id),
      onCancel: () => _cancelDraft(draft.id),
      onApprove: () => _approveDraft(draft.id),
      onEdit: () => _editDraft(draft),
      onDelete: () => _deleteDraft(draft),
    );
  }

  // ─── Actions delegating to controller ────────────────────────────

  void _scanChat() async {
    final msg = await _ctrl.scanChat();
    if (msg != null && mounted) {
      setState(() {});
      GlazeToast.show(context, msg);
    }
  }

  /// Starts a generation and leaves it alone: the run belongs to
  /// [memoryDraftJobsProvider], which this tab watches, so the row updates
  /// whether or not the sheet is still on screen when the request settles.
  void _generateDraft(String draftId) =>
      unawaited(_ctrl.generateDraft(draftId));

  void _cancelDraft(String draftId) => _ctrl.cancelDraftGeneration(draftId);

  void _batchGenerate() => unawaited(_ctrl.batchGenerate());

  /// Re-reads the book after something outside this sheet wrote to it — a
  /// generation finishing, or the auto-create stage adding drafts during a
  /// chat turn. Without it the sheet showed the book as it was when it opened,
  /// and its next save wrote that stale copy back over the new drafts.
  Future<void> _reloadBook() async {
    await _ctrl.load();
    if (mounted) setState(() {});
  }

  /// Reports a generation failure once, and only to a sheet that is open.
  void _reportFailure(MemoryDraftJobFailure? failure) {
    if (failure == null || failure.sessionId != widget.sessionId) return;
    if (failure.seq <= _reportedFailureSeq) return;
    _reportedFailureSeq = failure.seq;
    if (!mounted) return;
    final label = failure.wasRegeneration
        ? 'memory_books_regeneration_failed'.tr()
        : 'error_generation'.tr();
    GlazeToast.show(context, '$label: ${failure.message}');
  }

  void _approveDraft(String draftId) async {
    try {
      await _ctrl.approveDraft(draftId);
      if (mounted) setState(() {});
    } catch (error) {
      if (mounted) GlazeToast.show(context, formatError(error));
    }
  }

  /// An unwritten draft holds nothing of the reader's: it goes at once.
  void _deleteDraft(MemoryDraft draft) async {
    if (draft.content.isNotEmpty) {
      final confirmed = await confirmMemoryDelete(
        context,
        title: memoryTitle(
          draft.title,
          untitled: 'memory_books_untitled_draft'.tr(),
        ),
        description: 'memory_delete_drafts_hint'.tr(),
      );
      if (!confirmed || !mounted) return;
    }
    await _ctrl.deleteDraft(draft.id);
    if (mounted) setState(() {});
  }

  void _deleteEntry(MemoryEntry entry) async {
    final confirmed = await confirmMemoryDelete(
      context,
      title: memoryTitle(
        entry.title,
        untitled: 'memory_books_untitled_memory'.tr(),
      ),
      description: 'memory_delete_entries_hint'.tr(),
    );
    if (!confirmed || !mounted) return;
    await _ctrl.deleteEntry(entry.id);
    if (mounted) setState(() {});
  }

  void _openSettings() async {
    await MemoryGenerationSettingsSheet.show(
      context,
      settings: _ctrl.globalSettingsAsBookSettings(),
      sessionId: widget.sessionId,
      onSave: _saveSettings,
    );
    if (mounted) setState(() {});
  }

  /// Writes what changed over the settings as they are now, so a change that
  /// arrived meanwhile (from sync, say) is kept.
  Future<void> _saveSettings(MemorySettingsEdit edit) async {
    final (:before, :after) = edit;
    if (before.settings != after.settings ||
        before.vectorThreshold != after.vectorThreshold) {
      final settings = MemoryBookSettings.fromJson(
        mergeJsonEdits(
          _ctrl.globalSettingsAsBookSettings().toJson(),
          before.settings.toJson(),
          after.settings.toJson(),
        ),
      );
      await _ctrl.updateSettings(settings, after.vectorThreshold);
    }
    if (before.memoryBookApi != after.memoryBookApi) {
      final pipeline = ref.read(pipelineSettingsProvider);
      await ref
          .read(pipelineSettingsProvider.notifier)
          .save(pipeline.copyWith(memoryBookApi: after.memoryBookApi));
    }
  }

  void _editEntry(MemoryEntry entry) async {
    final result = await MemoryEntryEditorSheet.show(
      context,
      title: 'memory_edit_title'.tr(),
      entry: entry,
    );
    if (result != null && mounted) {
      try {
        await _ctrl.editEntry(entry, result);
        if (mounted) setState(() {});
      } catch (error) {
        if (mounted) GlazeToast.show(context, formatError(error));
      }
    }
  }

  void _addEntry() async {
    final entry = MemoryEntry(
      id: 'mem_${DateTime.now().millisecondsSinceEpoch}',
      status: 'active',
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    final result = await MemoryEntryEditorSheet.show(
      context,
      title: 'memory_new_title'.tr(),
      entry: entry,
    );
    if (result != null && mounted) {
      await _ctrl.addEntry(result);
      if (mounted) setState(() {});
    }
  }

  void _editDraft(MemoryDraft draft) async {
    final entry = MemoryEntry(
      id: draft.id,
      title: draft.title,
      content: draft.content,
      keys: draft.keys,
      keyParagraphs: draft.keyParagraphs,
      ledgerRange: draft.ledgerRange,
      messageIds: draft.messageIds,
      status: 'active',
      createdAt: draft.createdAt,
    );
    final result = await MemoryEntryEditorSheet.show(
      context,
      title: 'memory_edit_draft_title'.tr(),
      entry: entry,
    );
    if (result != null && mounted) {
      await _ctrl.editDraft(draft, result);
      if (mounted) setState(() {});
    }
  }
}
