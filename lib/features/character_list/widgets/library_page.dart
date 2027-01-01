import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/character_folder_provider.dart';
import '../../../core/state/character_provider.dart';
import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import '../character_sort.dart';
import '../filtered_characters_provider.dart';
import '../library_tabs_provider.dart';
import 'character_grid.dart';
import 'empty_state.dart';
import 'library_message.dart';

/// The covers of one tab: the whole library page by page, or a folder, the
/// favorites or search matches in full.
class LibraryPage extends ConsumerWidget {
  final LibraryTab tab;
  final LibraryView view;
  final String search;
  final double bottomPadding;
  final ScrollController controller;
  final VoidCallback onAdd;

  /// Null while the catalog is turned off.
  final VoidCallback? onBrowse;

  /// Leaves characters in a folder out of the All tab.
  final bool hideFoldered;

  /// Turns off whatever hides characters.
  final VoidCallback onShowAll;

  const LibraryPage({
    super.key,
    required this.tab,
    required this.view,
    required this.search,
    required this.bottomPadding,
    required this.controller,
    required this.onAdd,
    required this.onBrowse,
    required this.onShowAll,
    this.hideFoldered = false,
  });

  /// A search scrolls on its own, so leaving it returns to the tab's place.
  String get _storageId =>
      'library/${tab.id}${search.isEmpty ? '' : '/search'}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = libraryQuery(
      tab,
      view,
      search: search,
      hideFoldered: hideFoldered,
    );
    if (tab.isAll && search.isEmpty && !view.favOnly && !query.unfiledOnly) {
      return _buildPaged(context, ref);
    }
    // Who is in a folder has to be known first, or they would show for a
    // moment and then go.
    if (query.unfiledOnly &&
        (ref.watch(characterFoldersProvider).isLoading ||
            ref.watch(folderMembershipsProvider).isLoading)) {
      return _loading(context);
    }
    return ref
        .watch(charactersProvider)
        .when(
          loading: () => _loading(context),
          error: (_, _) =>
              _error(onRetry: () => ref.invalidate(charactersProvider)),
          data: (all) => CharacterGrid(
            characters: ref.watch(filteredCharactersProvider(query)),
            controller: controller,
            storageId: _storageId,
            bottomPadding: bottomPadding,
            emptyState: all.isEmpty && query.unfiledOnly
                ? EmptyCharacterState(onAdd: onAdd, onDiscover: onBrowse)
                : _empty(context),
          ),
        );
  }

  Widget _buildPaged(BuildContext context, WidgetRef ref) {
    final provider = infiniteCharactersProvider(
      InfiniteCharactersKey(
        sort: view.sortBy.field,
        dir: view.sortDir.queryDir,
      ),
    );
    return ref
        .watch(provider)
        .when(
          loading: () => _loading(context),
          error: (_, _) => _error(onRetry: () => ref.invalidate(provider)),
          data: (state) => NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (state.hasMore &&
                  !state.isLoadingMore &&
                  n.metrics.axis == Axis.vertical &&
                  n.metrics.extentAfter < 600) {
                ref.read(provider.notifier).loadMore();
              }
              return false;
            },
            child: CharacterGrid(
              characters: state.items,
              isLoadingMore: state.isLoadingMore,
              hasMore: state.hasMore,
              controller: controller,
              storageId: _storageId,
              bottomPadding: bottomPadding,
              emptyState: EmptyCharacterState(
                onAdd: onAdd,
                onDiscover: onBrowse,
              ),
            ),
          ),
        );
  }

  Widget _loading(BuildContext context) =>
      Center(child: GlazeSpinner(color: context.cs.primary));

  Widget _error({required VoidCallback onRetry}) => LibraryMessage(
    icon: Icons.error_outline_rounded,
    title: 'library_load_error'.tr(),
    action: GlazeActionButton(
      icon: Icons.refresh_rounded,
      label: 'btn_retry'.tr(),
      onTap: onRetry,
    ),
  );

  Widget _empty(BuildContext context) {
    if (view.favOnly && !tab.isFavorites) {
      return LibraryMessage(
        icon: Icons.favorite_border_rounded,
        title: 'no_characters'.tr(),
        hint: 'library_favorites_only_empty_hint'.tr(),
        action: GlazeActionButton(
          icon: Icons.filter_alt_off_outlined,
          label: 'library_show_all'.tr(),
          onTap: onShowAll,
        ),
      );
    }
    if (search.isNotEmpty) {
      return LibraryMessage(
        icon: Icons.search_off_rounded,
        title: 'no_results'.tr(),
        hint: 'library_search_empty_hint'.tr(),
      );
    }
    if (tab.isAll) {
      return LibraryMessage(
        icon: Icons.folder_open_rounded,
        title: 'library_all_foldered'.tr(),
        hint: 'library_all_foldered_hint'.tr(),
        action: GlazeActionButton(
          icon: Icons.filter_alt_off_outlined,
          label: 'library_show_all'.tr(),
          onTap: onShowAll,
        ),
      );
    }
    return LibraryMessage(
      icon: tab.isFavorites
          ? Icons.favorite_border_rounded
          : Icons.folder_open_rounded,
      title: (tab.isFavorites ? 'folder_favorites_empty' : 'folder_empty').tr(),
      hint:
          (isDesktopLayout(context)
                  ? 'library_tab_empty_hint_desktop'
                  : 'library_tab_empty_hint')
              .tr(),
    );
  }
}
