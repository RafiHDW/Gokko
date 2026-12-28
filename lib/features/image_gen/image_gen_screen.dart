import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/glaze_sheet.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../../shared/widgets/list_controls.dart';
import '../../shared/widgets/menu_group.dart';
import '../../shared/widgets/sheet_view.dart';
import '../settings/widgets/api_slot_group.dart';
import 'image_gen_settings.dart';
import 'services/image_gen_service.dart';

Future<void> openImageGenScreen(BuildContext context) => showGlazePage<void>(
  context: context,
  builder: (_) => const ImageGenScreen(),
);

/// Where SwarmUI is, what it draws by itself, and how.
class ImageGenScreen extends ConsumerWidget {
  const ImageGenScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(imageGenSettingsProvider).value;
    return SheetView(
      title: 'images_title'.tr(),
      showRouteBackground: false,
      // The header inset is only known below the sheet.
      body: settings == null
          ? const SizedBox.shrink()
          : Builder(
              builder: (context) => ListView(
                padding: EdgeInsets.only(
                  top: MediaQuery.paddingOf(context).top + 12,
                  bottom: MediaQuery.paddingOf(context).bottom + 24,
                ),
                children: [
                  _ServerGroup(initial: settings),
                  const _AutomaticGroup(),
                  _LookGroup(initial: settings),
                  ApiSlotGroup(
                    header: 'images_writer'.tr(),
                    description: 'images_writer_desc'.tr(),
                    apiConfigId: settings.apiConfigId,
                    onApiConfigChanged: (id) => _change(
                      ref,
                      (s) => s.copyWith(apiConfigId: id, writerModel: ''),
                    ),
                    modelRows: [
                      ApiSlotModelRow(
                        value: settings.writerModel,
                        onChanged: (model) =>
                            _change(ref, (s) => s.copyWith(writerModel: model)),
                      ),
                    ],
                  ),
                ],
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
  const _ServerGroup({required this.initial});

  final ImageGenSettings initial;

  @override
  ConsumerState<_ServerGroup> createState() => _ServerGroupState();
}

class _ServerGroupState extends ConsumerState<_ServerGroup> {
  late final _endpoint = TextEditingController(text: widget.initial.endpoint);
  late final _token = TextEditingController(text: widget.initial.token);
  bool _loading = false;

  @override
  void dispose() {
    _endpoint.dispose();
    _token.dispose();
    super.dispose();
  }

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
    final model = ref.watch(
      imageGenSettingsProvider.select((s) => s.value?.model ?? ''),
    );
    return MenuGroup(
      header: 'SwarmUI',
      description: 'images_server_desc'.tr(),
      items: [
        MenuFieldItem(
          label: 'images_address'.tr(),
          controller: _endpoint,
          placeholder: ImageGenSettings.defaultEndpoint,
          keyboardType: TextInputType.url,
          helper: 'images_address_hint'.tr(),
          onChanged: (text) => _change(ref, (s) => s.copyWith(endpoint: text)),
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
        MenuFieldItem(
          label: 'images_token'.tr(),
          controller: _token,
          obscure: true,
          helper: 'images_token_hint'.tr(),
          onChanged: (text) => _change(ref, (s) => s.copyWith(token: text)),
        ),
      ],
    );
  }
}

class _AutomaticGroup extends ConsumerWidget {
  const _AutomaticGroup();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(imageGenSettingsProvider).value;
    if (settings == null) return const SizedBox.shrink();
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

class _LookGroup extends ConsumerStatefulWidget {
  const _LookGroup({required this.initial});

  final ImageGenSettings initial;

  @override
  ConsumerState<_LookGroup> createState() => _LookGroupState();
}

class _LookGroupState extends ConsumerState<_LookGroup> {
  late final _style = TextEditingController(text: widget.initial.style);
  late final _negative = TextEditingController(
    text: widget.initial.negativePrompt,
  );

  @override
  void dispose() {
    _style.dispose();
    _negative.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(imageGenSettingsProvider).value;
    if (settings == null) return const SizedBox.shrink();
    return MenuGroup(
      header: 'images_look'.tr(),
      description: 'images_look_desc'.tr(),
      items: [
        MenuRangeItem(
          label: 'images_steps'.tr(),
          value: settings.steps.toDouble(),
          min: ImageGenSettings.minSteps.toDouble(),
          max: ImageGenSettings.maxSteps.toDouble(),
          divisions: ImageGenSettings.maxSteps - ImageGenSettings.minSteps,
          decimalPlaces: 0,
          onChanged: (v) => _change(ref, (s) => s.copyWith(steps: v.round())),
        ),
        MenuRangeItem(
          label: 'images_cfg'.tr(),
          value: settings.cfgScale,
          min: ImageGenSettings.minCfgScale,
          max: ImageGenSettings.maxCfgScale,
          divisions: 22,
          decimalPlaces: 1,
          onChanged: (v) => _change(ref, (s) => s.copyWith(cfgScale: v)),
        ),
        MenuFieldItem(
          label: 'images_style'.tr(),
          controller: _style,
          placeholder: 'masterpiece, best quality',
          maxLines: 3,
          onChanged: (text) => _change(ref, (s) => s.copyWith(style: text)),
        ),
        MenuFieldItem(
          label: 'images_negative'.tr(),
          controller: _negative,
          placeholder: 'worst quality, low quality',
          maxLines: 3,
          helper: 'images_negative_hint'.tr(),
          onChanged: (text) =>
              _change(ref, (s) => s.copyWith(negativePrompt: text)),
        ),
      ],
    );
  }
}
