import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/glaze_spinner.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../../shared/widgets/list_controls.dart';
import '../../../shared/widgets/menu_group.dart';
import '../image_connection.dart';
import '../image_gen_settings.dart';
import '../image_service.dart';
import '../services/clients/image_client.dart';
import '../services/image_failure.dart';

/// The model that draws, picked from the service's own list. A custom address
/// may have no list, so there it can be typed as well.
///
/// Needs a key per service: a custom address keeps its text in the row.
class ImageModelRow extends ConsumerStatefulWidget {
  const ImageModelRow({super.key, required this.connection});

  final ImageConnection connection;

  @override
  ConsumerState<ImageModelRow> createState() => _ImageModelRowState();
}

class _ImageModelRowState extends ConsumerState<ImageModelRow> {
  late final _typed = TextEditingController(text: widget.connection.model);
  bool _loading = false;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  /// Also the connection test: the list only comes from a service that
  /// answers.
  Future<void> _pick() async {
    if (_loading) return;
    // What was typed a moment ago counts.
    final settings = await ref.read(imageGenSettingsProvider.future);
    if (!mounted) return;
    final connection = settings.connectionOf(widget.connection.service);
    if (connection.missingToConnect case final missing?) {
      GlazeToast.show(context, missing.tr(), isWarning: true);
      return;
    }
    setState(() => _loading = true);
    final List<ImageModel> models;
    try {
      models = await ref.read(imageClientProvider)(connection).listModels();
    } catch (e) {
      if (mounted) {
        GlazeToast.show(
          context,
          imageFailure(e, connection),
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
      GlazeToast.show(
        context,
        (connection.service.onOwnComputer
                ? 'images_no_models'
                : 'images_no_models_online')
            .tr(namedArgs: {'service': connection.service.label}),
        isWarning: true,
      );
      return;
    }
    showGlazePickerSheet(
      context,
      title: 'images_model'.tr(),
      searchHint: 'settings_search_models'.tr(),
      items: [
        for (final model in models)
          GlazePickerItem(
            label: _nameOf(model.id),
            hint: model.name,
            value: model,
            isActive: model.id == connection.model,
          ),
      ],
      onSelect: (model) {
        model as ImageModel;
        _typed.text = model.id;
        _save(model.id, takesReference: model.takesReference);
      },
    );
  }

  void _save(String model, {bool? takesReference}) => ref
      .read(imageGenSettingsProvider.notifier)
      .change(
        (s) => s.connecting(
          s
              .connectionOf(widget.connection.service)
              .copyWith(model: model, listedReference: takesReference),
        ),
      );

  /// On somebody's computer models are files, and AUTOMATIC1111 adds a hash.
  static String _nameOf(String id) =>
      id.replaceFirst(RegExp(r'\.(safetensors|sft|gguf|ckpt)( \[\w+\])?$'), '');

  @override
  Widget build(BuildContext context) {
    final model = widget.connection.model;
    if (widget.connection.service != ImageService.custom) {
      return MenuSelectorItem(
        label: 'images_model'.tr(),
        currentValue: _loading
            ? 'images_connecting'.tr()
            : model.isEmpty
            ? 'images_pick_model'.tr()
            : _nameOf(model),
        onTap: _pick,
      );
    }
    return MenuFieldItem(
      label: 'images_model'.tr(),
      controller: _typed,
      placeholder: 'gpt-image-2.6-flare',
      onChanged: (text) => _save(text),
      suffix: _loading
          ? const Padding(
              padding: EdgeInsets.all(12),
              child: SizedBox(width: 18, height: 18, child: GlazeSpinner()),
            )
          : IconButton(
              icon: Icon(
                Icons.keyboard_arrow_down_rounded,
                color: context.cs.onSurfaceVariant,
                size: 22,
              ),
              tooltip: 'settings_select_model'.tr(),
              onPressed: _pick,
            ),
    );
  }
}
