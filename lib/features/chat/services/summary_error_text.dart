import 'package:easy_localization/easy_localization.dart';

import '../../../core/models/summary_block.dart';
import '../../../core/utils/error_format.dart';

/// Why a summary run failed, as the reader is told.
String summaryErrorText(Object error) {
  if (error is! SummaryChainException) return formatError(error);
  return switch (error.reason) {
    'busy' => 'summary_error_busy'.tr(),
    'not_shorter' => 'summary_error_not_shorter'.tr(),
    'not_shortened' => 'summary_error_not_shortened'.tr(),
    'not_adjacent' => 'summary_error_not_adjacent'.tr(),
    'mixed_levels' => 'summary_error_mixed_levels'.tr(),
    'select_two' => 'summary_error_select_two'.tr(),
    'stale_merge' => 'summary_error_stale_merge'.tr(),
    'stale' => 'summary_block_stale'.tr(),
    'sources_gone' => 'summary_error_sources_gone'.tr(),
    'nothing_to_compact' => 'summary_nothing_to_compact'.tr(),
    _ => 'summary_error_changed'.tr(),
  };
}
