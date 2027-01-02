import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import '../../../shared/widgets/sheet_view.dart';
import '../chat_provider.dart';
import 'memory/memory_books_toolbar.dart';
import 'memory/memory_tab_bar.dart';
import 'memory/memory_tab_store.dart';
import 'memory_books_tab.dart';
import 'memory_settings_page.dart';
import 'summary_tab.dart';
import '../../../shared/widgets/glaze_sheet.dart';

export 'memory/memory_tab_bar.dart' show MemoryTab;

/// Single home for everything session memory: the chat summary and the memory
/// books, behind one segmented control. Replaces the two separate Quick Access
/// entries that used to open them.
class MemorySheet extends ConsumerStatefulWidget {
  final String charId;

  /// Tab to open on. When null the sheet restores the tab it was closed on
  /// (see [MemoryTabStore]).
  final MemoryTab? initialTab;

  const MemorySheet({super.key, required this.charId, this.initialTab});

  @override
  ConsumerState<MemorySheet> createState() => _MemorySheetState();
}

class _MemorySheetState extends ConsumerState<MemorySheet> {
  static const MemoryTabStore _tabStore = MemoryTabStore.memorySheet;

  /// Null until the remembered tab has been read back. The body shows a
  /// spinner until then rather than opening on Summary and jumping — which
  /// would also mount a tab the user never asked for.
  MemoryTab? _tab;

  /// Tabs the user has actually opened. Both stay mounted afterwards so
  /// switching back does not re-run their loads, but the untouched one is
  /// never built — the books tab queries an embedding status per entry on
  /// first build.
  final Set<MemoryTab> _visited = {};

  /// Published by [MemoryBooksTab] once it is mounted. The books tab owns the
  /// controller, so the FAB in the sheet's own chrome is driven from what the
  /// tab hands out rather than from the sheet reaching into it.
  MemoryBooksActions? _booksActions;

  bool _routeSettled = false;
  bool _restoreScheduled = false;

  @override
  void initState() {
    super.initState();
    final forced = widget.initialTab;
    if (forced != null) {
      _tab = forced;
      _visited.add(forced);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeSettled || _restoreScheduled) return;
    final animation = ModalRoute.of(context)?.animation;
    if (MediaQuery.disableAnimationsOf(context) ||
        animation == null ||
        animation.isCompleted) {
      _routeSettled = true;
      if (_tab == null) {
        _restoreScheduled = true;
        unawaited(_restoreTab());
      }
      return;
    }
    _restoreScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final completed = await waitForRouteTransition(context);
      if (!completed || !mounted) return;
      if (_tab == null) {
        await _restoreTab();
        if (!mounted) return;
      }
      setState(() => _routeSettled = true);
    });
  }

  Future<void> _restoreTab() async {
    final index = await _tabStore.load(MemoryTab.values.length);
    if (!mounted) return;
    final tab = MemoryTab.values[index];
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
  }

  void _select(MemoryTab tab) {
    if (_tab == tab) return;
    setState(() {
      _tab = tab;
      _visited.add(tab);
    });
    unawaited(_tabStore.save(tab.index));
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(chatProvider(widget.charId)).value?.session;
    final tab = _tab;
    final desktop = isDesktopLayout(context);
    final books = tab == MemoryTab.books ? _booksActions : null;
    final canAdd = books != null && !books.selecting && !books.empty;

    return SheetView(
      title: 'memory_sheet_title'.tr(),
      showBack: true,
      // Before the stored tab resolves the strip still has to show a selection;
      // it is replaced a frame later if the remembered tab differs.
      headerBottom: MemoryTabBar(
        active: tab ?? MemoryTab.summary,
        onChanged: _select,
      ),
      actions: [
        if (books != null && !books.searching && !books.empty)
          SheetViewAction(
            icon: const Icon(Icons.search_rounded),
            tooltip: 'memory_books_search_open'.tr(),
            onPressed: books.openSearch,
          ),
        if (tab != null && session != null)
          SheetViewAction(
            icon: const Icon(Icons.tune_rounded),
            tooltip: 'memory_books_settings_title'.tr(),
            onPressed: () => unawaited(
              showMemorySettingsPage(
                context,
                charId: widget.charId,
                sessionId: session.id,
                tab: tab,
              ),
            ),
          ),
        if (canAdd && desktop)
          SheetViewAction(
            icon: const Icon(Icons.add_rounded),
            label: 'memory_add'.tr(),
            onPressed: () => showAddMemories(
              context,
              onScanChat: books.scanChat,
              onAddEntry: books.addEntry,
            ),
          ),
      ],
      floatingActionButton: canAdd && !desktop
          ? MemoryBooksActionsFab(
              onScanChat: books.scanChat,
              onAddEntry: books.addEntry,
            )
          : null,
      body: session == null || tab == null || !_routeSettled
          ? const Center(child: GlazeSpinner())
          : IndexedStack(
              index: tab.index,
              sizing: StackFit.expand,
              children: [
                _visited.contains(MemoryTab.summary)
                    ? SummaryTab(charId: widget.charId)
                    : const SizedBox.shrink(),
                _visited.contains(MemoryTab.books)
                    ? MemoryBooksTab(
                        key: ValueKey(session.id),
                        sessionId: session.id,
                        charId: widget.charId,
                        messages: session.messages,
                        onActions: (actions) {
                          if (!mounted) return;
                          setState(() => _booksActions = actions);
                        },
                      )
                    : const SizedBox.shrink(),
              ],
            ),
    );
  }
}

Future<void> showMemorySheet(
  BuildContext context,
  String charId, {
  MemoryTab? initialTab,
}) {
  return showGlazePage<void>(
    context: context,
    builder: (_) => MemorySheet(charId: charId, initialTab: initialTab),
  );
}
