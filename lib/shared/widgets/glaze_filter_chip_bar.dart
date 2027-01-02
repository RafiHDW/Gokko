import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

class GlazeFilterChipBar<T> extends StatelessWidget {
  final T current;
  final List<T> options;
  final String Function(T) labelBuilder;
  final ValueChanged<T> onSelected;

  const GlazeFilterChipBar({
    super.key,
    required this.current,
    required this.options,
    required this.labelBuilder,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final cs = context.cs;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: options.map((option) {
            final selected = option == current;
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: ChoiceChip(
                label: Text(labelBuilder(option)),
                selected: selected,
                onSelected: (_) => onSelected(option),
                showCheckmark: false,
                labelStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: selected ? cs.primary : cs.onSurface,
                ),
                labelPadding: const EdgeInsets.symmetric(horizontal: 4),
                backgroundColor: cs.surfaceContainerHighest,
                selectedColor: cs.primary.withValues(alpha: 0.16),
                side: BorderSide.none,
                shape: const StadiumBorder(),
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}
