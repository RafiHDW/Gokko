import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/menu_group.dart';
import '../../settings/widgets/api_slot_group.dart';
import '../image_gen_settings.dart';
import 'image_gen_field.dart';

/// What most people leave alone: how the model runs, who writes the prompts
/// and the sign-in of a shared SwarmUI.
class ImageGenAdvancedSection extends ConsumerWidget {
  const ImageGenAdvancedSection({super.key, required this.settings});

  final ImageGenSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final change = ref.read(imageGenSettingsProvider.notifier).change;
    return MenuCollapsibleSection(
      label: 'section_advanced'.tr(),
      children: [
        MenuGroup(
          header: 'images_tuning'.tr(),
          description: 'images_tuning_desc'.tr(),
          items: [
            MenuRangeItem(
              label: 'images_steps'.tr(),
              value: settings.steps.toDouble(),
              min: ImageGenSettings.minSteps.toDouble(),
              max: ImageGenSettings.maxSteps.toDouble(),
              divisions: ImageGenSettings.maxSteps - ImageGenSettings.minSteps,
              decimalPlaces: 0,
              onChanged: (v) => change((s) => s.copyWith(steps: v.round())),
            ),
            MenuRangeItem(
              label: 'images_cfg'.tr(),
              value: settings.cfgScale,
              min: ImageGenSettings.minCfgScale,
              max: ImageGenSettings.maxCfgScale,
              divisions: 22,
              decimalPlaces: 1,
              onChanged: (v) => change((s) => s.copyWith(cfgScale: v)),
            ),
            ImageGenField(
              label: 'images_negative'.tr(),
              initial: settings.negativePrompt,
              placeholder: 'worst quality, low quality',
              helper: 'images_negative_hint'.tr(),
              maxLines: 3,
              update: (s, text) => s.copyWith(negativePrompt: text),
            ),
          ],
        ),
        ApiSlotGroup(
          header: 'images_writer'.tr(),
          description: 'images_writer_desc'.tr(),
          apiConfigId: settings.apiConfigId,
          onApiConfigChanged: (id) =>
              change((s) => s.copyWith(apiConfigId: id, writerModel: '')),
          modelRows: [
            ApiSlotModelRow(
              value: settings.writerModel,
              onChanged: (model) =>
                  change((s) => s.copyWith(writerModel: model)),
            ),
          ],
        ),
        MenuGroup(
          header: 'images_sign_in'.tr(),
          items: [
            ImageGenField(
              label: 'images_token'.tr(),
              initial: settings.token,
              obscure: true,
              helper: 'images_token_hint'.tr(),
              update: (s, text) => s.copyWith(token: text),
            ),
          ],
        ),
      ],
    );
  }
}
