import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../shared/widgets/menu_group.dart';

/// A [MenuFieldItem] that takes whole numbers.
class LorebookNumberItem extends StatelessWidget {
  final String label;
  final String? description;
  final String? placeholder;
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const LorebookNumberItem({
    super.key,
    required this.label,
    this.description,
    this.placeholder,
    required this.controller,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) => MenuFieldItem(
    label: label,
    description: description,
    placeholder: placeholder,
    controller: controller,
    keyboardType: TextInputType.number,
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
    onChanged: onChanged,
  );
}
