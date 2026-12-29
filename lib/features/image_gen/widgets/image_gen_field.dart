import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/menu_group.dart';
import '../image_connection.dart';
import '../image_gen_settings.dart';

/// One text setting of [ImageGenSettings], saved as it is typed.
class ImageGenField extends ConsumerStatefulWidget {
  const ImageGenField({
    super.key,
    required this.label,
    required this.initial,
    required this.update,
    this.placeholder,
    this.helper,
    this.helperIsError = false,
    this.helpTerm,
    this.obscure = false,
    this.keyboardType,
    this.maxLines = 1,
  });

  /// A text of [connection], which keeps to its service when another one is
  /// chosen.
  ImageGenField.of(
    ImageConnection connection, {
    required this.label,
    required this.initial,
    required ImageConnection Function(ImageConnection connection, String text)
    update,
    this.placeholder,
    this.helper,
    this.helperIsError = false,
    this.helpTerm,
    this.obscure = false,
    this.keyboardType,
    this.maxLines = 1,
  }) : update = ((s, text) =>
           s.connecting(update(s.connectionOf(connection.service), text))),
       super(key: ValueKey((connection.service, label)));

  final String label;
  final String initial;
  final ImageGenSettings Function(ImageGenSettings settings, String text)
  update;
  final String? placeholder;
  final String? helper;
  final bool helperIsError;
  final String? helpTerm;

  /// Hidden until the reader asks to see it.
  final bool obscure;
  final TextInputType? keyboardType;
  final int maxLines;

  @override
  ConsumerState<ImageGenField> createState() => _ImageGenFieldState();
}

class _ImageGenFieldState extends ConsumerState<ImageGenField> {
  late final _controller = TextEditingController(text: widget.initial);
  late bool _hidden = widget.obscure;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MenuFieldItem(
    label: widget.label,
    helpTerm: widget.helpTerm,
    controller: _controller,
    placeholder: widget.placeholder,
    helper: widget.helper,
    helperIsError: widget.helperIsError,
    obscure: _hidden,
    suffix: widget.obscure
        ? IconButton(
            icon: Icon(
              _hidden
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              color: context.cs.onSurfaceVariant,
              size: 20,
            ),
            tooltip: 'onboarding_label_key'.tr(),
            onPressed: () => setState(() => _hidden = !_hidden),
          )
        : null,
    keyboardType: widget.keyboardType,
    maxLines: widget.maxLines,
    onChanged: (text) => ref
        .read(imageGenSettingsProvider.notifier)
        .change((s) => widget.update(s, text)),
  );
}
