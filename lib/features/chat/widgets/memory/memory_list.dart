import 'package:flutter/material.dart';

import '../../../../shared/theme/app_colors.dart';

/// What an empty list says, and what can be done about it.
class MemoryEmptyState extends StatelessWidget {
  final String message;
  final List<Widget> actions;

  const MemoryEmptyState({
    super.key,
    required this.message,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 28, 20, 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          message,
          style: TextStyle(
            fontSize: 15,
            height: 1.45,
            color: context.cs.onSurfaceVariant,
          ),
        ),
        if (actions.isNotEmpty) ...[
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ],
    ),
  );
}
