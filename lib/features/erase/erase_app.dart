import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../shared/widgets/glaze_spinner.dart';
import '../../shared/widgets/standalone_notice_app.dart';

/// Shown while everything is deleted. It reads nothing the app stored, so it
/// cannot write any of it back.
class ErasingApp extends StatelessWidget {
  final ThemeData theme;

  const ErasingApp({super.key, required this.theme});

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: theme,
    debugShowCheckedModeBanner: false,
    localizationsDelegates: context.localizationDelegates,
    supportedLocales: context.supportedLocales,
    locale: context.locale,
    home: Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GlazeSpinner(size: 32),
            const SizedBox(height: 20),
            Text('erase_running'.tr(), style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    ),
  );
}

/// Shown when the library would not go. The app must not open it again.
class EraseFailedApp extends StatelessWidget {
  final Future<void> Function(ThemeData theme) onRetry;

  const EraseFailedApp({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context) => StandaloneNoticeApp(
    icon: Icons.lock_outline_rounded,
    titleKey: 'erase_failed_title',
    descriptionKey: 'erase_failed_desc',
    actionIcon: Icons.refresh_rounded,
    actionLabelKey: 'erase_failed_action',
    onAction: (context) => onRetry(Theme.of(context)),
  );
}
