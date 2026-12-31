import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/navigation/router.dart';
import '../../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../services/auto_sync.dart';

/// Says at the top of the app that newer data is on its way from the cloud,
/// for as long as that takes, and then what came of it. It covers nothing but
/// its own size, so the app stays in use under it.
class SyncNoticePill extends ConsumerStatefulWidget {
  /// Opens the Cloud sync page.
  final VoidCallback onTap;

  const SyncNoticePill({super.key, required this.onTap});

  @override
  ConsumerState<SyncNoticePill> createState() => _SyncNoticePillState();
}

class _SyncNoticePillState extends ConsumerState<SyncNoticePill> {
  static const _enter = Duration(milliseconds: 300);
  static const _leave = Duration(milliseconds: 250);
  static const _change = Duration(milliseconds: 150);

  Timer? _hide;

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      syncNoticeProvider,
      (_, next) => _hideLater(next),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _hideLater(SyncNotice? notice) {
    _hide?.cancel();
    final shown = switch (notice) {
      SyncNotice.done => const Duration(seconds: 2),
      SyncNotice.failed => const Duration(seconds: 4),
      SyncNotice.syncing || null => null,
    };
    if (shown == null) return;
    _hide = Timer(
      shown,
      () => ref.read(syncNoticeProvider.notifier).state = null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final notice = ref.watch(syncNoticeProvider);
    final still = MediaQuery.disableAnimationsOf(context);
    final page = ref.watch(routerProvider).routerDelegate;
    return ListenableBuilder(
      listenable: page,
      child: _content(notice, still),
      builder: (context, child) {
        return AnimatedPositioned(
          duration: still ? Duration.zero : _change,
          curve: Curves.easeOut,
          left: 0,
          right: 0,
          top:
              MediaQuery.paddingOf(context).top +
              _belowTop(context, page.currentConfiguration.uri.path),
          child: child!,
        );
      },
    );
  }

  /// Clear of what the user came to tap, as it can stay for a while.
  static double _belowTop(BuildContext context, String path) {
    const header = 56.0;
    // Where a toast at the top is.
    const under = header + 16;
    if (isDesktopLayout(context)) return under;
    return switch (path) {
      // In the free middle of the header: right below it is the newest chat.
      '/' || '/setup' || '/settings' => 6,
      // The header is full of icons, and tabs follow it.
      '/characters' || '/browse' => header + 48 + 12,
      _ => under,
    };
  }

  Widget _content(SyncNotice? notice, bool still) => Center(
    child: AnimatedSwitcher(
      duration: still ? Duration.zero : _enter,
      reverseDuration: still ? Duration.zero : _leave,
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      transitionBuilder: (child, animation) => FadeTransition(
        opacity: animation,
        child: SlideTransition(
          position: Tween(
            begin: const Offset(0, -0.5),
            end: Offset.zero,
          ).animate(animation),
          child: child,
        ),
      ),
      child: notice == null
          ? const SizedBox.shrink()
          : KeyedSubtree(
              key: const ValueKey('pill'),
              child: _pill(notice, still ? Duration.zero : _change),
            ),
    ),
  );

  Widget _pill(SyncNotice notice, Duration change) {
    final text = switch (notice) {
      SyncNotice.syncing => 'sync_status_syncing'.tr(),
      SyncNotice.done => 'sync_notice_done'.tr(),
      SyncNotice.failed => 'sync_notice_failed'.tr(),
    };
    return Semantics(
      button: true,
      liveRegion: true,
      label: text,
      excludeSemantics: true,
      onTap: widget.onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: widget.onTap,
          child: ToastSurface(
            isError: notice == SyncNotice.failed,
            padding: const EdgeInsets.fromLTRB(16, 13, 20, 13),
            child: AnimatedSize(
              duration: change,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox.square(
                    dimension: 16,
                    child: AnimatedSwitcher(
                      duration: change,
                      child: switch (notice) {
                        SyncNotice.syncing => const GlazeSpinner(
                          color: Colors.white,
                          glow: false,
                        ),
                        SyncNotice.done => const Icon(
                          Icons.check_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                        SyncNotice.failed => const Icon(
                          Icons.sync_problem_rounded,
                          size: 16,
                          color: Colors.white,
                        ),
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      text,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: Colors.white,
                        height: 1.3,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
