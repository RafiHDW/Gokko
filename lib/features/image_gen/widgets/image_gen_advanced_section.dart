import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/list_controls.dart';
import '../../../shared/widgets/menu_group.dart';
import '../../settings/widgets/api_slot_group.dart';
import '../image_connection.dart';
import '../image_gen_settings.dart';
import '../image_service.dart';
import 'comfy_workflow_row.dart';
import 'image_gen_field.dart';

/// What most people leave alone: how the model runs, who writes the prompts
/// and the sign-in of a shared server.
class ImageGenAdvancedSection extends ConsumerWidget {
  const ImageGenAdvancedSection({super.key, required this.settings});

  final ImageGenSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(imageGenSettingsProvider.notifier);
    final connection = settings.connection;
    final runsModels = connection.api.runsModels;
    final tuning = [
      if (connection.api == ImageApi.comfy)
        ComfyWorkflowRow(connection: connection),
      ..._running(connection, notifier),
      if (connection.details.isNotEmpty) _detail(context, connection, notifier),
      if (connection.takesNegative)
        ImageGenField(
          label: 'images_negative'.tr(),
          initial: settings.negativePrompt,
          placeholder: 'worst quality, low quality',
          helper: runsModels ? 'images_negative_hint'.tr() : null,
          maxLines: 3,
          update: (s, text) => s.copyWith(negativePrompt: text),
        ),
    ];
    return MenuCollapsibleSection(
      label: 'section_advanced'.tr(),
      children: [
        if (tuning.isNotEmpty)
          MenuGroup(
            header: 'images_tuning'.tr(),
            description: connection.takesSteps
                ? 'images_tuning_desc'.tr()
                : null,
            items: tuning,
          ),
        ApiSlotGroup(
          header: 'images_writer'.tr(),
          description: 'images_writer_desc'.tr(),
          apiConfigId: settings.apiConfigId,
          onApiConfigChanged: (id) => notifier.change(
            (s) => s.copyWith(apiConfigId: id, writerModel: ''),
          ),
          modelRows: [
            ApiSlotModelRow(
              value: settings.writerModel,
              onChanged: (model) =>
                  notifier.change((s) => s.copyWith(writerModel: model)),
            ),
          ],
        ),
        if (connection.service.onOwnComputer)
          MenuGroup(
            header: 'images_sign_in'.tr(
              namedArgs: {'service': connection.service.label},
            ),
            items: [
              ImageGenField.of(
                connection,
                label:
                    (connection.api.takesLogin
                            ? 'images_login'
                            : 'images_token')
                        .tr(),
                initial: connection.key,
                obscure: true,
                helper:
                    (connection.api.takesLogin
                            ? 'images_login_hint'
                            : 'images_token_hint')
                        .tr(),
                update: (c, text) => c.copyWith(key: text),
              ),
            ],
          ),
      ],
    );
  }

  List<Widget> _running(
    ImageConnection connection,
    ImageGenSettingsNotifier notifier,
  ) => [
    if (connection.takesSteps)
      MenuRangeItem(
        label: 'images_steps'.tr(),
        value: connection.steps.toDouble(),
        min: ImageConnection.minSteps.toDouble(),
        max: ImageConnection.maxSteps.toDouble(),
        divisions: ImageConnection.maxSteps - ImageConnection.minSteps,
        decimalPlaces: 0,
        onChanged: (v) => notifier.connect((c) => c.copyWith(steps: v.round())),
      ),
    if (connection.takesCfgScale)
      MenuRangeItem(
        label: 'images_cfg'.tr(),
        value: connection.cfgScale,
        min: ImageConnection.minCfgScale,
        max: ImageConnection.maxCfgScale,
        divisions: 22,
        decimalPlaces: 1,
        onChanged: (v) => notifier.connect((c) => c.copyWith(cfgScale: v)),
      ),
  ];

  Widget _detail(
    BuildContext context,
    ImageConnection connection,
    ImageGenSettingsNotifier notifier,
  ) {
    final name = connection.api.runsModels ? 'images_size' : 'images_detail';
    return MenuSelectorItem(
      label: name.tr(),
      description: '${name}_desc'.tr(),
      currentValue: _detailName(connection.detail),
      onTap: () => showGlazePickerSheet(
        context,
        title: name.tr(),
        items: [
          for (final detail in connection.details)
            GlazePickerItem(
              label: _detailName(detail),
              value: detail,
              isActive: detail == connection.detail,
            ),
        ],
        onSelect: (detail) =>
            notifier.connect((c) => c.copyWith(detail: '$detail')),
      ),
    );
  }

  static String _detailName(String detail) => switch (detail) {
    '' => 'images_detail_auto'.tr(),
    'low' => 'images_detail_low'.tr(),
    'medium' => 'images_detail_medium'.tr(),
    'high' => 'images_detail_high'.tr(),
    _ => detail,
  };
}
