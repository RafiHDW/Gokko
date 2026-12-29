import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../features/menu/search/menu_search_entry.dart';
import '../../../features/menu/search/menu_search_index.dart';
import '../../../features/menu/search/menu_search_results.dart';
import '../../widgets/glaze_sheet.dart';
import '../../widgets/nav_tab_button.dart';
import '../nav_retap_provider.dart';
import '../shell_navigation_provider.dart';
import 'workspace/last_chat_provider.dart';

Future<void> openDesktopSearch(BuildContext context, WidgetRef ref) async {
  final destinations = [
    for (final item in ref.read(visibleNavItemsProvider))
      MenuSearchEntry(
        title: item.labelKey.tr(),
        breadcrumb: const [],
        icon: item.icon,
        open: (context) => item.branch == kDialogsBranchIndex
            ? unawaited(openLastChat(context, ref))
            : goShellBranch(
                context,
                ref,
                item.branch,
                fallbackLocation: item.location,
              ),
      ),
  ];
  final result = await showGlazeSheet<MenuSearchEntry>(
    context: context,
    windowDialog: true,
    useRootNavigator: true,
    windowTitle: MaterialLocalizations.of(context).searchFieldLabel,
    builder: (_) => _DesktopSearch(
      destinations: destinations,
      settings: buildSettingsSearchIndex(),
    ),
  );
  if (context.mounted) result?.open(context);
}

class _DesktopSearch extends StatefulWidget {
  const _DesktopSearch({required this.destinations, required this.settings});

  final List<MenuSearchEntry> destinations;
  final List<MenuSearchEntry> settings;

  @override
  State<_DesktopSearch> createState() => _DesktopSearchState();
}

class _DesktopSearchState extends State<_DesktopSearch> {
  String _query = '';

  List<MenuSearchEntry> _resultsFor(String query) => query.trim().isEmpty
      ? widget.destinations
      : filterMenuSearchEntries([
          ...widget.destinations,
          ...widget.settings,
        ], query);

  @override
  Widget build(BuildContext context) {
    void select(MenuSearchEntry entry) => Navigator.of(context).pop(entry);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: (query) => setState(() => _query = query),
            onSubmitted: (query) {
              final results = _resultsFor(query);
              if (results.isNotEmpty) select(results.first);
            },
            decoration: InputDecoration(
              hintText: MaterialLocalizations.of(context).searchFieldLabel,
              prefixIcon: const Icon(Icons.search_rounded),
              border: const OutlineInputBorder(
                borderRadius: BorderRadius.all(Radius.circular(10)),
              ),
            ),
          ),
        ),
        Expanded(
          child: MenuSearchResults(
            padding: const EdgeInsets.only(bottom: 16),
            results: _resultsFor(_query),
            onTap: select,
          ),
        ),
      ],
    );
  }
}
