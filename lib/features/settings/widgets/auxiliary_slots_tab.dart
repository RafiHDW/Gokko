import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/memory_book_api_settings.dart';
import '../../../core/state/db_provider.dart';
import '../../../shared/theme/app_colors.dart';
import '../../../shared/widgets/group_columns.dart';
import '../../catalog/widgets/lorebook_build_settings.dart';
import 'api_slot_group.dart';

/// The auxiliary slots tab of the API settings sheet: which API connection and
/// which model MemoryBook and catalog lorebook builds run on.
///
/// Everything is optional — an empty slot falls back to the connection
/// selected in the LLM tab.
class AuxiliarySlotsTab extends ConsumerWidget {
  final ScrollController controller;

  /// Scroll target for a deep link that opens the API screen on the
  /// MemoryBook slot — the memory settings sheet links here.
  final Key? memoryBookSlotKey;

  /// Off where the hint already stands in the list beside it.
  final bool showHint;

  const AuxiliarySlotsTab({
    super.key,
    required this.controller,
    this.memoryBookSlotKey,
    this.showHint = true,
  });

  Future<void> _saveMemoryBookApi(
    WidgetRef ref,
    MemoryBookApiSettings Function(MemoryBookApiSettings) mutate,
  ) async {
    final notifier = ref.read(pipelineSettingsProvider.notifier);
    final current = ref.read(pipelineSettingsProvider);
    await notifier.save(
      current.copyWith(memoryBookApi: mutate(current.memoryBookApi)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pipeline = ref.watch(pipelineSettingsProvider);

    return ListView(
      controller: controller,
      padding: EdgeInsets.only(
        top: MediaQuery.paddingOf(context).top + 12,
        bottom: MediaQuery.paddingOf(context).bottom + 16,
      ),
      children: [
        if (showHint)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Text(
              'studio_slots_hint'.tr(),
              style: TextStyle(
                fontSize: 12,
                color: context.cs.onSurfaceVariant,
              ),
            ),
          ),
        ...GroupColumns.inList(context, [
          ApiSlotGroup(
            key: memoryBookSlotKey ?? const ValueKey('studio-slot-memory_book'),
            header: 'memory_slot_title'.tr(),
            description: 'memory_books_slot_desc'.tr(),
            apiConfigId: pipeline.memoryBookApi.apiConfigId,
            onApiConfigChanged: (id) => _saveMemoryBookApi(
              ref,
              (api) => api.copyWith(
                apiConfigId: id,
                generationSource: 'current',
                generationModel: '',
              ),
            ),
            modelRows: [
              ApiSlotModelRow(
                value: pipeline.memoryBookApi.generationModel,
                onChanged: (value) => _saveMemoryBookApi(
                  ref,
                  (api) => api.copyWith(generationModel: value),
                ),
              ),
            ],
          ),
          const LorebookBuildLlmGroup(key: ValueKey('studio-slot-lorebook')),
        ]),
      ],
    );
  }
}
