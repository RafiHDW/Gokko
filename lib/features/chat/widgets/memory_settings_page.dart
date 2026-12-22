import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/item_edits.dart';
import '../../../core/models/memory_book.dart';
import '../../../core/state/db_provider.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/sheet_view.dart';
import '../../memory/controllers/memory_book_controller.dart';
import '../../memory/state/memory_book_revision_provider.dart';
import 'memory/memory_tab_bar.dart';
import 'memory_books_settings_form.dart';
import 'summary_settings_form.dart';

/// Opens the memory settings on [tab].
Future<void> showMemorySettingsPage(
  BuildContext context, {
  required String charId,
  required String sessionId,
  required MemoryTab tab,
}) => showGlazePage<void>(
  context: context,
  builder: (_) =>
      MemorySettingsPage(charId: charId, sessionId: sessionId, initialTab: tab),
);

/// The settings of both halves of a session's memory on one page, a tab each.
///
/// Each half is a form of its own that saves as it is changed; the page only
/// switches between them and makes sure both are stored before it closes.
class MemorySettingsPage extends ConsumerStatefulWidget {
  const MemorySettingsPage({
    super.key,
    required this.charId,
    required this.sessionId,
    this.initialTab = MemoryTab.summary,
  });

  final String charId;
  final String sessionId;
  final MemoryTab initialTab;

  @override
  ConsumerState<MemorySettingsPage> createState() => _MemorySettingsPageState();
}

class _MemorySettingsPageState extends ConsumerState<MemorySettingsPage> {
  final _summary = GlobalKey<SummarySettingsFormState>();
  final _books = GlobalKey<MemoryBooksSettingsFormState>();
  final Map<MemoryTab, ScrollController> _scroll = {
    for (final tab in MemoryTab.values) tab: ScrollController(),
  };

  late final MemoryBookController _ctrl = MemoryBookController(
    ref,
    widget.sessionId,
    widget.charId,
  );

  /// What the Memories form opened with.
  late final MemoryBookSettings _bookSettings = _ctrl
      .globalSettingsAsBookSettings();

  late MemoryTab _tab = widget.initialTab;

  /// Opened tabs stay mounted, so a switch keeps their place and what is
  /// unfolded. The other one is not built before it is asked for.
  late final Set<MemoryTab> _visited = {widget.initialTab};

  @override
  void dispose() {
    for (final controller in _scroll.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _select(MemoryTab tab) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
  }

  /// Writes what changed over the settings as they are now, so a change that
  /// arrived meanwhile (from sync, say) is kept.
  Future<void> _saveBooks(MemorySettingsEdit edit) async {
    final (:before, :after) = edit;
    if (before.settings != after.settings ||
        before.vectorThreshold != after.vectorThreshold) {
      if (_ctrl.loading) await _ctrl.load();
      final settings = MemoryBookSettings.fromJson(
        mergeJsonEdits(
          _ctrl.globalSettingsAsBookSettings().toJson(),
          before.settings.toJson(),
          after.settings.toJson(),
        ),
      );
      await _ctrl.updateSettings(settings, after.vectorThreshold);
      // The Memories tab under this page holds its own copy of the book.
      if (mounted) ref.read(memoryBookRevisionProvider.notifier).state++;
    }
    if (before.memoryBookApi != after.memoryBookApi) {
      final pipeline = ref.read(pipelineSettingsProvider);
      await ref
          .read(pipelineSettingsProvider.notifier)
          .save(pipeline.copyWith(memoryBookApi: after.memoryBookApi));
    }
  }

  Future<bool> _store() async {
    await _summary.currentState?.flush();
    await _books.currentState?.flush();
    return true;
  }

  Future<void> _back() async {
    await _store();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => SheetView(
    title: 'memory_books_settings_title'.tr(),
    showBack: true,
    startExpanded: true,
    canPop: false,
    onBack: _back,
    confirmDismiss: _store,
    scrollController: _scroll[_tab],
    headerBottom: MemoryTabBar(active: _tab, onChanged: _select),
    body: IndexedStack(
      index: _tab.index,
      sizing: StackFit.expand,
      children: [
        _visited.contains(MemoryTab.summary)
            ? SummarySettingsForm(
                key: _summary,
                charId: widget.charId,
                sessionId: widget.sessionId,
                scrollController: _scroll[MemoryTab.summary],
              )
            : const SizedBox.shrink(),
        _visited.contains(MemoryTab.books)
            ? MemoryBooksSettingsForm(
                key: _books,
                settings: _bookSettings,
                scrollController: _scroll[MemoryTab.books],
                onSave: _saveBooks,
              )
            : const SizedBox.shrink(),
      ],
    ),
  );
}
