import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/shell/desktop/workspace/docked_pages_provider.dart';
import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/group_columns.dart';
import '../../shared/widgets/menu_group.dart';
import '../../shared/widgets/sheet_view.dart';
import '../settings/widgets/settings_content.dart';
import 'image_gen_settings.dart';
import 'image_service.dart';
import 'widgets/image_gen_advanced_section.dart';
import 'widgets/image_gen_field.dart';
import 'widgets/image_service_group.dart';

Future<void> openImageGenScreen(BuildContext context) async {
  if (openDocked(context, 'images')) return;
  await showGlazePage<void>(
    context: context,
    builder: (_) => const ImageGenScreen(),
  );
}

/// What is drawn by itself, who draws it, and how.
class ImageGenScreen extends ConsumerWidget {
  const ImageGenScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(imageGenSettingsProvider).value;
    return SheetView(
      title: 'images_title'.tr(),
      showBack: true,
      showRouteBackground: false,
      body: settings == null
          ? const SizedBox.shrink()
          : SettingsContent(
              // The header inset is only known below the sheet.
              child: Builder(
                builder: (context) => ListView(
                  padding: EdgeInsets.only(
                    top: MediaQuery.paddingOf(context).top,
                    bottom: MediaQuery.paddingOf(context).bottom + 24,
                  ),
                  children: [
                    ...GroupColumns.inList(context, [
                      _AutomaticGroup(settings: settings),
                      ImageServiceGroup(settings: settings),
                      MenuGroup(
                        header: 'images_look'.tr(),
                        items: [
                          ImageGenField(
                            label: 'images_style'.tr(),
                            initial: settings.style,
                            placeholder: 'masterpiece, best quality',
                            helper: 'images_style_hint'.tr(),
                            maxLines: 3,
                            update: (s, text) => s.copyWith(style: text),
                          ),
                          if (settings.connection.takesReference)
                            MenuSwitchItem(
                              label: 'images_avatar'.tr(),
                              description:
                                  (settings.service == ImageService.custom
                                          ? 'images_avatar_desc_custom'
                                          : 'images_avatar_desc')
                                      .tr(
                                        namedArgs: {
                                          'service': settings.service.label,
                                        },
                                      ),
                              value: settings.sendAvatar,
                              onChanged: (on) => ref
                                  .read(imageGenSettingsProvider.notifier)
                                  .change((s) => s.copyWith(sendAvatar: on)),
                            ),
                        ],
                      ),
                      ImageGenAdvancedSection(settings: settings),
                    ]),
                  ],
                ),
              ),
            ),
    );
  }
}

class _AutomaticGroup extends ConsumerWidget {
  const _AutomaticGroup({required this.settings});

  final ImageGenSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void set(bool on, ImageGenSettings Function(ImageGenSettings) update) {
      final missing = settings.connection.missing;
      if (on && missing != null) {
        GlazeToast.show(context, missing.tr(), isWarning: true);
        return;
      }
      ref.read(imageGenSettingsProvider.notifier).change(update);
    }

    return MenuGroup(
      header: 'images_automatic'.tr(),
      description:
          (settings.connection.service.onOwnComputer
                  ? 'images_automatic_desc'
                  : 'images_automatic_desc_online')
              .tr(),
      items: [
        MenuSwitchItem(
          label: 'images_backgrounds'.tr(),
          description: 'images_backgrounds_desc'.tr(),
          value: settings.backgrounds,
          onChanged: (on) => set(on, (s) => s.copyWith(backgrounds: on)),
        ),
        MenuSwitchItem(
          label: 'images_replies'.tr(),
          description: 'images_replies_desc'.tr(),
          value: settings.replyPictures,
          onChanged: (on) => set(on, (s) => s.copyWith(replyPictures: on)),
        ),
      ],
    );
  }
}
