import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/glaze_toast.dart';
import '../../../shared/widgets/list_controls.dart';
import '../../../shared/widgets/menu_group.dart';
import '../image_connection.dart';
import '../image_gen_settings.dart';
import '../services/clients/comfy_workflow.dart';
import '../services/image_failure.dart';

/// The workflow ComfyUI runs: the built-in one, or a file of the reader's.
class ComfyWorkflowRow extends ConsumerWidget {
  const ComfyWorkflowRow({super.key, required this.connection});

  final ImageConnection connection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final own = connection.workflow.isNotEmpty;
    void save(String workflow) => ref
        .read(imageGenSettingsProvider.notifier)
        .change(
          (s) => s.connecting(
            s.connectionOf(connection.service).copyWith(workflow: workflow),
          ),
        );

    return MenuSelectorItem(
      label: 'images_workflow'.tr(),
      description: 'images_workflow_desc'.tr(),
      currentValue: (own ? 'images_workflow_own' : 'images_workflow_built_in')
          .tr(),
      onTap: () => showGlazePickerSheet(
        context,
        title: 'images_workflow'.tr(),
        items: [
          GlazePickerItem(
            label: 'images_workflow_built_in'.tr(),
            hint: 'images_workflow_built_in_desc'.tr(),
            value: false,
            isActive: !own,
          ),
          GlazePickerItem(
            label: 'images_workflow_file'.tr(),
            hint: 'images_workflow_file_desc'.tr(),
            value: true,
            isActive: own,
          ),
        ],
        onSelect: (fromFile) async {
          if (fromFile != true) return save('');
          final workflow = await _pick(context);
          if (workflow != null) save(workflow);
        },
      ),
    );
  }

  Future<String?> _pick(BuildContext context) async {
    final picked = await FilePicker.pickFiles(
      type: Platform.isIOS ? FileType.any : FileType.custom,
      allowedExtensions: Platform.isIOS ? null : const ['json'],
    );
    final path = picked?.files.firstOrNull?.path;
    if (path == null) return null;
    try {
      final workflow = utf8.decode(await File(path).readAsBytes());
      ComfyWorkflow.parse(workflow);
      return workflow;
    } catch (e) {
      if (context.mounted) {
        GlazeToast.show(
          context,
          imageFailure(e, connection),
          isError: true,
          duration: 6000,
        );
      }
      return null;
    }
  }
}
