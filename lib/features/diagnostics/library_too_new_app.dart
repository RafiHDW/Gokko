import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/update_check_service.dart';
import '../../shared/shell/desktop/app_title_bar.dart';
import '../../shared/shell/desktop/desktop_layout_provider.dart';
import '../../shared/theme/app_colors.dart';
import '../../shared/theme/app_theme.dart';
import '../../shared/theme/theme_provider.dart';
import '../../shared/utils/external_link.dart';
import '../../shared/widgets/glaze_action_button.dart';
import '../../shared/widgets/root_overlay.dart';

/// Shown in place of the whole app when the library was saved by a newer
/// version (see `DatabaseFromNewerVersionException`). Nothing in here reads
/// the database.
class LibraryTooNewApp extends StatelessWidget {
  const LibraryTooNewApp({super.key});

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
          home: const _LibraryTooNewScreen(),
        );
      },
    ),
  );
}

class _LibraryTooNewScreen extends StatelessWidget {
  const _LibraryTooNewScreen();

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
                  Icon(
                    Icons.system_update_rounded,
                    size: 48,
                    color: context.cs.primary,
                  ),
                  const SizedBox(height: 20),
                  Semantics(
                    header: true,
                    child: Text(
                      'library_too_new_title'.tr(),
                      style: text.titleLarge,
                      textAlign: TextAlign.center,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'library_too_new_desc'.tr(),
                    style: text.bodyMedium?.copyWith(
                      color: context.cs.onSurfaceVariant,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  GlazeActionButton(
                    icon: Icons.open_in_new_rounded,
                    label: 'library_too_new_action'.tr(),
                    tone: GlazeActionTone.primary,
                    onTap: () => openExternalLink(
                      '${UpdateCheckService.repositoryUrl}/releases',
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
