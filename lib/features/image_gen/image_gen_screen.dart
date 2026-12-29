import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/list_controls.dart';
import '../../shared/widgets/menu_group.dart';
import '../../shared/widgets/sheet_view.dart';
import '../settings/widgets/settings_content.dart';
import 'image_gen_settings.dart';
import 'services/image_gen_service.dart';
import 'widgets/image_gen_advanced_section.dart';
import 'widgets/image_gen_field.dart';

Future<void> openImageGenScreen(BuildContext context) => showGlazePage<void>(
  context: context,
  builder: (_) => const ImageGenScreen(),
);

/// What SwarmUI draws by itself, where it is, and how it draws.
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
                    _AutomaticGroup(settings: settings),
                    _ServerGroup(settings: settings),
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
                      ],
                    ),
                    ImageGenAdvancedSection(settings: settings),
                  ],
                ),
              ),
            ),
    );
  }
}

Future<void> _change(
  WidgetRef ref,
  ImageGenSettings Function(ImageGenSettings settings) update,
) => ref.read(imageGenSettingsProvider.notifier).change(update);

class _ServerGroup extends ConsumerStatefulWidget {
  const _ServerGroup({required this.settings});

  final ImageGenSettings settings;

  @override
  ConsumerState<_ServerGroup> createState() => _ServerGroupState();
}

class _ServerGroupState extends ConsumerState<_ServerGroup> {
  bool _loading = false;

  /// Also the connection test: the list only comes from a SwarmUI that
  /// answers.
  Future<void> _pickModel() async {
    if (_loading) return;
    setState(() => _loading = true);
    final List<String> models;
    try {
      final settings = await ref.read(imageGenSettingsProvider.future);
      models = await ref.read(swarmClientProvider).listModels(settings);
    } catch (e) {
      if (mounted) {
        GlazeToast.show(
          context,
          ImageGenService.reason(e),
          isError: true,
          duration: 5000,
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    if (!mounted) return;
    if (models.isEmpty) {
      GlazeToast.show(context, 'images_no_models'.tr(), isWarning: true);
      return;
    }
    final current = ref.read(imageGenSettingsProvider).value?.model;
    showGlazePickerSheet(
      context,
      title: 'images_model'.tr(),
      items: [
        for (final model in models)
          GlazePickerItem(
            label: _modelName(model),
            value: model,
            isActive: model == current,
          ),
      ],
      onSelect: (model) => _change(ref, (s) => s.copyWith(model: '$model')),
    );
  }

  static String _modelName(String path) =>
      path.replaceFirst(RegExp(r'\.(safetensors|sft|gguf|ckpt)$'), '');

  @override
  Widget build(BuildContext context) {
    final model = widget.settings.model;
    return MenuGroup(
      header: 'SwarmUI',
      description: 'images_server_desc'.tr(),
      items: [
        ImageGenField(
          label: 'images_address'.tr(),
          initial: widget.settings.endpoint,
          placeholder: ImageGenSettings.defaultEndpoint,
          keyboardType: TextInputType.url,
          helper: 'images_address_hint'.tr(),
          update: (s, text) => s.copyWith(endpoint: text),
        ),
        MenuSelectorItem(
          label: 'images_model'.tr(),
          currentValue: _loading
              ? 'images_connecting'.tr()
              : model.isEmpty
              ? 'images_pick_model'.tr()
              : _modelName(model),
          onTap: _pickModel,
        ),
      ],
    );
  }
}

class _AutomaticGroup extends ConsumerWidget {
  const _AutomaticGroup({required this.settings});

  final ImageGenSettings settings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    void set(bool on, ImageGenSettings Function(ImageGenSettings) update) {
      if (on && !settings.isReady) {
        GlazeToast.show(context, 'images_model_first'.tr(), isWarning: true);
        return;
      }
      _change(ref, update);
    }

    return MenuGroup(
      header: 'images_automatic'.tr(),
      description: 'images_automatic_desc'.tr(),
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
