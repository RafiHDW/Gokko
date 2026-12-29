import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/widgets/menu_group.dart';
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
    this.obscure = false,
    this.keyboardType,
    this.maxLines = 1,
  });

  final String label;
  final String initial;
  final ImageGenSettings Function(ImageGenSettings settings, String text)
  update;
  final String? placeholder;
  final String? helper;
  final bool obscure;
  final TextInputType? keyboardType;
  final int maxLines;

  @override
  ConsumerState<ImageGenField> createState() => _ImageGenFieldState();
}

class _ImageGenFieldState extends ConsumerState<ImageGenField> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MenuFieldItem(
    label: widget.label,
    controller: _controller,
    placeholder: widget.placeholder,
    helper: widget.helper,
    obscure: widget.obscure,
    keyboardType: widget.keyboardType,
    maxLines: widget.maxLines,
    onChanged: (text) => ref
        .read(imageGenSettingsProvider.notifier)
        .change((s) => widget.update(s, text)),
  );
}
