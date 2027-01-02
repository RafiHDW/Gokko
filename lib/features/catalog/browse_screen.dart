import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../shared/shell/nav_height_provider.dart';
import '../../shared/shell/nav_retap_provider.dart';
import '../../shared/shell/scroll_to_top.dart';
import '../../shared/shell/shell_header_provider.dart';
import '../../shared/shell/title_bar_header.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/widgets/glaze_bottom_sheet.dart';
import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/glaze_tab_bar.dart';
import '../../shared/widgets/list_controls.dart';
import '../character_list/widgets/library_search_field.dart';
import 'catalog_provider.dart';
import 'third_party_providers_provider.dart';
import 'widgets/catalog_controls.dart';
import 'widgets/catalog_grid.dart';
import 'widgets/third_party_providers_screen.dart';

class BrowseScreen extends ConsumerWidget {
  const BrowseScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ready = ref.watch(catalogPreferencesReadyProvider);
    if (!ref.watch(catalogVisibleProvider) || ready.hasError) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        final uri = GoRouter.of(
          context,
        ).routerDelegate.currentConfiguration.uri;
        if (uri.path == '/browse' &&
            (ready.hasError || !ref.read(catalogVisibleProvider))) {
          context.go(uri.replace(path: '/characters').toString());
        }
      });
      return const SizedBox.shrink();
    }
    if (!ready.hasValue) return const Center(child: GlazeSpinner());
    return const Material(
      type: MaterialType.transparency,
      child: _BrowseCatalog(),
    );
  }
}

class _BrowseCatalog extends ConsumerStatefulWidget {
  const _BrowseCatalog();
  @override
  ConsumerState<_BrowseCatalog> createState() => _BrowseCatalogState();
}

class _BrowseCatalogState extends ConsumerState<_BrowseCatalog>
    with ShellHeaderMixin {
  final _scroll = ScrollController();
  final _searchFocus = FocusNode();
  late final _query = TextEditingController(
    text: ref.read(catalogProvider).query,
  );
  late bool _searching = _query.text.isNotEmpty;
  Timer? _debounce;

  @override
  int get headerBranchIndex => kBrowseBranchIndex;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _searchFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ── Search ──

  void _search(String text) {
    _debounce?.cancel();
    if (!mounted || !ref.read(catalogVisibleProvider)) return;
    final state = ref.read(catalogProvider);
    if (state.chubTimelineActive || state.query == text.trim()) return;
    ref.read(catalogProvider.notifier)
      ..setQuery(text.trim())
      ..search(reset: true);
  }

  void _searchLater(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(text));
  }

  void _openSearch() {
    setState(() => _searching = true);
    refreshShellHeader();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _query.clear();
    _searchFocus.unfocus();
    _search('');
    setState(() => _searching = false);
    refreshShellHeader();
  }

  void _clearSearch() {
    _query.clear();
    _search('');
    _searchFocus.requestFocus();
  }

  // ── Top bar ──

  @override
  ShellHeaderConfig buildShellHeader() {
    final state = ref.read(catalogProvider);
    final notifier = ref.read(catalogProvider.notifier);
    final labels = MaterialLocalizations.of(context);
    return ShellHeaderConfig(
      flat: true,
      title: 'tab_browse'.tr(),
      titleWidget: _searching
          ? LibrarySearchField(
              controller: _query,
              focusNode: _searchFocus,
              onChanged: _searchLater,
            )
          : null,
      showBack: _searching,
      onBack: _searching ? _closeSearch : null,
      actions: [
        if (_searching)
          IconButton(
            tooltip: labels.clearButtonTooltip,
            onPressed: _clearSearch,
            icon: const Icon(Icons.close_rounded),
          )
        else
          IconButton(
            tooltip: labels.searchFieldLabel,
            // Chub's Timeline is a fixed feed without a search.
            onPressed: state.chubTimelineActive ? null : _openSearch,
            icon: const Icon(Icons.search_rounded),
          ),
        IconButton(
          tooltip: 'catalog_filters'.tr(),
          // Tinted while it hides part of the results.
          color: catalogActiveFilterCount(state) > 0
              ? context.cs.primary
              : null,
          onPressed: () => showCatalogFilterSheet(
            context,
            state: ref.read(catalogProvider),
            notifier: notifier,
          ),
          icon: const Icon(Icons.filter_alt_outlined),
        ),
        IconButton(
          tooltip: labels.showMenuTooltip,
          onPressed: _showMenu,
          icon: const Icon(Icons.more_vert_rounded),
        ),
      ],
    );
  }

  void _showMenu() {
    final state = ref.read(catalogProvider);
    void run(VoidCallback action) {
      Navigator.of(context, rootNavigator: true).pop();
      action();
    }

    GlazeBottomSheet.show<void>(
      context,
      items: [
        BottomSheetItem(
          icon: kGlazeSortIcon,
          label: 'sort_by'.tr(),
          hint: catalogSortLabel(state),
          onTap: () => run(
            () => showCatalogSortSheet(
              context,
              state: state,
              notifier: ref.read(catalogProvider.notifier),
            ),
          ),
        ),
        BottomSheetItem(
          icon: Icons.settings_outlined,
          label: 'third_party_providers_title'.tr(),
          onTap: () => run(() => openThirdPartyProvidersScreen(context)),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(catalogProvider.select((s) => (s.activeProvider, s.filters)), (
      _,
      _,
    ) {
      if (ref.read(catalogProvider).chubTimelineActive && _searching) {
        _closeSearch();
      } else {
        refreshShellHeader();
      }
    });
    ref.listen(navReTapProvider, (_, signal) {
      if (signal.branchIndex == kBrowseBranchIndex) {
        _scroll.scrollToTop(context);
      }
    });
    return PopScope(
      canPop: !_searching,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searching) _closeSearch();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The shell paints the app bar over this strip.
          SizedBox(
            height:
                MediaQuery.paddingOf(context).top + kTitleBarHiddenHeaderHeight,
          ),
          _buildSourceTabs(),
          Divider(height: 1, color: context.cs.outlineVariant),
          Expanded(
            child: CatalogGrid(
              controller: _scroll,
              bottomPadding: ref.watch(navHeightProvider) + 20,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSourceTabs() {
    final sources = ref.watch(enabledCatalogProvidersProvider);
    final active = sources.indexOf(
      ref.watch(catalogProvider.select((s) => s.activeProvider)),
    );
    return GlazeTabBar(
      style: GlazeTabBarStyle.underline,
      scrollable: true,
      tabs: [
        for (final source in sources)
          GlazeTabItem(label: catalogProviderLabel(source)),
      ],
      // The saved source may still be loading.
      activeIndex: active < 0 ? 0 : active,
      onChanged: (index) {
        if (index == active) {
          _scroll.scrollToTop(context);
        } else {
          ref.read(catalogProvider.notifier).setProvider(sources[index]);
        }
      },
    );
  }
}
