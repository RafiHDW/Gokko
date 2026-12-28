import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../shell/desktop/app_title_bar.dart';
import '../shell/desktop/desktop_layout_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';
import '../theme/theme_provider.dart';
import 'glaze_action_button.dart';
import 'root_overlay.dart';

/// One message in place of the whole app, for when the app itself must not
/// start. Nothing in here reads the database.
///
/// Takes translation keys: the texts are not loaded yet when this is built,
/// only once its [MaterialApp] is.
class StandaloneNoticeApp extends StatelessWidget {
  final IconData icon;
  final String titleKey;
  final String descriptionKey;
  final IconData actionIcon;
  final String actionLabelKey;
  final void Function(BuildContext context) onAction;

  const StandaloneNoticeApp({
    super.key,
    required this.icon,
    required this.titleKey,
    required this.descriptionKey,
    required this.actionIcon,
    required this.actionLabelKey,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) => ProviderScope(
    // The desktop title bar shows the header of the open screen, and there is
    // none; the phone layout keeps the plain bar with the window buttons.
    overrides: [forceMobileLayoutProvider.overrideWithValue(true)],
    child: Consumer(
      builder: (context, ref, _) {
        final theme = ref.watch(themeProvider);
        return MaterialApp(
          title: 'Gokko',
          theme: AppTheme.light(theme.activePreset),
          darkTheme: AppTheme.dark(theme.activePreset),
          themeMode: theme.isDark ? ThemeMode.dark : ThemeMode.light,
          debugShowCheckedModeBanner: false,
          localizationsDelegates: context.localizationDelegates,
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          builder: (context, child) =>
              RootOverlay(child: AppWindowFrame(child: child!)),
          home: _NoticeScreen(this),
        );
      },
    ),
  );
}

class _NoticeScreen extends StatelessWidget {
  final StandaloneNoticeApp notice;

  const _NoticeScreen(this.notice);

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                children: [
                  Icon(notice.icon, size: 48, color: context.cs.primary),
                  const SizedBox(height: 20),
                  Semantics(
                    header: true,
                    child: Text(
                      notice.titleKey.tr(),
                      style: text.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    notice.descriptionKey.tr(),
                    style: text.bodyMedium?.copyWith(
                      color: context.cs.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  GlazeActionButton(
                    icon: notice.actionIcon,
                    label: notice.actionLabelKey.tr(),
                    tone: GlazeActionTone.primary,
                    onTap: () => notice.onAction(context),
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
