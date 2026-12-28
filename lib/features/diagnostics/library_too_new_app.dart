import 'package:flutter/material.dart';

import '../../core/services/update_check_service.dart';
import '../../shared/utils/external_link.dart';
import '../../shared/widgets/standalone_notice_app.dart';

/// Shown in place of the whole app when the library was saved by a newer
/// version (see `DatabaseFromNewerVersionException`).
class LibraryTooNewApp extends StatelessWidget {
  const LibraryTooNewApp({super.key});

  @override
  Widget build(BuildContext context) => StandaloneNoticeApp(
    icon: Icons.system_update_rounded,
    titleKey: 'library_too_new_title',
    descriptionKey: 'library_too_new_desc',
    actionIcon: Icons.open_in_new_rounded,
    actionLabelKey: 'library_too_new_action',
    onAction: (_) =>
        openExternalLink('${UpdateCheckService.repositoryUrl}/releases'),
  );
}
