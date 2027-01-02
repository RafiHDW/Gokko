import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_action_button.dart';
import '../../../shared/widgets/glaze_sheet.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import 'catalog_imported_toast.dart';
import '../../character_list/widgets/library_message.dart';
import '../../settings/app_settings_provider.dart';
import '../catalog_embed_scope.dart';
import '../catalog_models.dart';
import '../catalog_provider.dart';
import '../services/cf_challenge_service.dart';
import '../services/janitor_waiting_room.dart';
import '../services/janitor_webview_proxy.dart';
import 'catalog_active_filters.dart';
import 'catalog_card_grid.dart';
import 'catalog_detail_launcher.dart';
import 'catalog_onboarding_sheet.dart';
import 'janitor_catalog_status.dart';
import 'janitor_challenge_view.dart';
import 'janitor_session_expired_state.dart';

/// The results of the source in use, page by page as the list scrolls.
class CatalogGrid extends ConsumerStatefulWidget {
  final ScrollController controller;
  final double bottomPadding;

  const CatalogGrid({
    super.key,
    required this.controller,
    this.bottomPadding = 16,
  });

  @override
  ConsumerState<CatalogGrid> createState() => _CatalogGridState();
}

class _CatalogGridState extends ConsumerState<CatalogGrid> {
  /// How many results were on screen when the last page was asked for because
  /// they did not fill it. Asking once per count keeps a source that answers
  /// with empty pages from being asked forever.
  int _filledAt = 0;

  void _onNewSearch() {
    _filledAt = 0;
    if (widget.controller.hasClients) widget.controller.jumpTo(0);
  }

  void _loadMoreNear(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical || metrics.extentAfter >= 600) return;
    final state = ref.read(catalogProvider);
    // After a failed page the footer offers the retry.
    if (state.loading ||
        !state.hasMore ||
        state.error != null ||
        state.results.isEmpty) {
      return;
    }
    unawaited(ref.read(catalogProvider.notifier).loadMore());
  }

  /// A tall window can show a whole page at once, which leaves nothing to
  /// scroll and so nothing to ask for the next one.
  void _fillViewport() {
    if (!mounted || !widget.controller.hasClients) return;
    final metrics = widget.controller.position;
    final count = ref.read(catalogProvider).results.length;
    if (!metrics.hasContentDimensions ||
        metrics.maxScrollExtent > 0 ||
        count <= _filledAt) {
      return;
    }
    _filledAt = count;
    _loadMoreNear(metrics);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(catalogProvider);
    final notifier = ref.read(catalogProvider.notifier);
    ref.listen(
      catalogProvider.select((s) => (s.activeProvider, s.filters, s.query)),
      (_, _) => _onNewSearch(),
    );
    ref.listen(
      catalogProvider.select((s) => s.results.length),
      (_, _) =>
          WidgetsBinding.instance.addPostFrameCallback((_) => _fillViewport()),
    );

    // The catalog is now on screen: offer its one-time explainer. The service
    // guards itself, so scheduling on every build is safe.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) maybeShowCatalogOnboarding(context);
    });

    final isJanitor = state.activeProvider == CatalogProvider.janitor;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (_) {
        _fillViewport();
        return false;
      },
      child: NotificationListener<ScrollEndNotification>(
        onNotification: (notification) {
          _loadMoreNear(notification.metrics);
          return false;
        },
        child: CustomScrollView(
          controller: widget.controller,
          slivers: [
            if (isJanitor) ..._janitorSlivers(context),
            SliverToBoxAdapter(
              child: CatalogActiveFilters(state: state, notifier: notifier),
            ),
            ..._resultSlivers(context, state, notifier),
            SliverToBoxAdapter(child: SizedBox(height: widget.bottomPadding)),
          ],
        ),
      ),
    );
  }

  List<Widget> _janitorSlivers(BuildContext context) => [
    const SliverToBoxAdapter(child: JanitorProxyLifecycle()),
    SliverToBoxAdapter(
      child: ValueListenableBuilder<JanitorWaitingRoom?>(
        valueListenable: JanitorWebViewProxy.instance.waitingRoom,
        builder: (context, room, _) => room == null
            ? const SizedBox.shrink()
            : JanitorQueueBanner(room: room),
      ),
    ),
    SliverToBoxAdapter(
      child: ValueListenableBuilder<bool>(
        valueListenable: CfChallengeService.instance.isPending,
        builder: (context, pending, _) => pending
            ? SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.72,
                child: const JanitorChallengeView(),
              )
            : const SizedBox.shrink(),
      ),
    ),
  ];

  List<Widget> _resultSlivers(
    BuildContext context,
    CatalogState state,
    CatalogNotifier notifier,
  ) {
    if (state.results.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: _buildPlaceholder(context, state, notifier),
        ),
      ];
    }
    return [
      // Only Janitor.AI says how many there are.
      if (state.activeProvider == CatalogProvider.janitor && state.total > 0)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Text(
              'catalog_results_count'.plural(state.total),
              style: TextStyle(
                fontSize: 12,
                color: context.cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      CatalogCardGridSliver(
        items: state.results,
        onTap: (item) => _openDetail(item, state.activeProvider),
      ),
      SliverToBoxAdapter(child: _buildFooter(context, state, notifier)),
    ];
  }

  Widget _buildPlaceholder(
    BuildContext context,
    CatalogState state,
    CatalogNotifier notifier,
  ) {
    final error = state.error;
    if (error != null) {
      return state.janitorSessionExpired
          ? const JanitorSessionExpiredState()
          : LibraryMessage(
              icon: Icons.cloud_off_rounded,
              title: 'catalog_load_error'.tr(),
              hint: error,
              action: GlazeActionButton(
                icon: Icons.refresh_rounded,
                label: 'btn_retry'.tr(),
                onTap: () => notifier.search(reset: true),
              ),
            );
    }
    // Past the first page: the search ran and found nothing.
    if (!state.loading && state.page > 1) {
      return LibraryMessage(
        icon: Icons.search_off_rounded,
        title: 'catalog_empty'.tr(),
        hint: 'catalog_empty_hint'.tr(),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: GlazeSpinner(color: context.cs.primary),
      ),
    );
  }

  Widget _buildFooter(
    BuildContext context,
    CatalogState state,
    CatalogNotifier notifier,
  ) {
    final error = state.error;
    if (error != null && state.janitorSessionExpired) {
      return const JanitorSessionExpiredState();
    }
    if (error != null) {
      return LibraryMessage(
        icon: Icons.cloud_off_rounded,
        title: 'catalog_load_more_error'.tr(),
        hint: error,
        action: GlazeActionButton(
          icon: Icons.refresh_rounded,
          label: 'btn_retry'.tr(),
          onTap: notifier.loadMore,
        ),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Center(
        child: state.loading
            ? SizedBox.square(
                dimension: 22,
                child: GlazeSpinner(color: context.cs.primary),
              )
            : state.hasMore
            ? null
            : Text(
                'catalog_end'.tr(),
                style: TextStyle(
                  fontSize: 12,
                  color: context.cs.onSurfaceVariant,
                ),
              ),
      ),
    );
  }

  Future<void> _openDetail(CatalogItem item, CatalogProvider provider) async {
    final importedCharId = await showGlazeSheet<String>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      windowFills: true,
      builder: (_) => CatalogDetailLauncher(item: item, provider: provider),
    );
    if (!mounted || importedCharId == null || importedCharId.isEmpty) return;

    final embedded = CatalogEmbedScope.of(context);
    showCatalogImported(
      context,
      name: item.name,
      withoutPicture: ref
          .read(catalogProvider.notifier)
          .cameWithoutPicture(importedCharId),
      startChatWith: embedded ? null : importedCharId,
    );

    // Opened from onboarding: stay on the catalog; Back returns to setup.
    if (embedded) return;

    // Only navigate to the freshly imported character card when the user has
    // opted in (default on). Otherwise stay on the catalog so they can keep
    // browsing/importing.
    final openCard =
        ref.read(appSettingsProvider).value?.openCardAfterImport ?? true;
    if (!openCard) return;
    context.go('/characters?open=${Uri.encodeQueryComponent(importedCharId)}');
  }
}
