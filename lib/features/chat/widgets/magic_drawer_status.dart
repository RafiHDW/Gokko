import 'package:easy_localization/easy_localization.dart';

import 'magic_drawer_models.dart';

/// The status line under a Tools card — what the card's feature currently
/// holds for this chat. Shared by every surface the Tools tab is drawn on, so
/// they cannot disagree. [pluginsStatus] is the line of the Plugins card, read
/// by the caller (it follows a provider the caller watches).
String? magicDrawerStatusFor(
  String id,
  MagicDrawerStats stats, {
  String? pluginsStatus,
}) {
  return switch (id) {
    'inspector' =>
      stats.promptTokens > 0 && stats.contextSize > 0
          ? '${_short(stats.promptTokens)} / ${_short(stats.contextSize)}'
          : stats.approximateHistoryTokens > 0 && stats.contextSize > 0
          ? '~${_short(stats.approximateHistoryTokens)} / '
                '${_short(stats.contextSize)}'
          : null,
    'memory' =>
      stats.summaryChars > 0
          ? '${stats.summaryChars} chars • ${stats.memoryEntryCount} entries'
          : '${stats.memoryEntryCount} entries',
    'sessions' => '${stats.sessionCount} sessions',
    'char-card' =>
      stats.characterTokens > 0
          ? '${stats.characterTokens} tokens'
          : stats.character?.name,
    'lorebooks' => '${stats.lorebookEntryCount} entries',
    'regex' => '${stats.regexCount} scripts',
    'api' =>
      stats.apiConfig?.name.isNotEmpty == true
          ? stats.apiConfig!.name
          : stats.apiConfig?.model,
    'presets' =>
      stats.activePresetDisplayName == null
          ? 'label_default'.tr()
          : stats.presetTokens > 0
          ? '${stats.activePresetDisplayName} • ${stats.presetTokens} tokens'
          : stats.activePresetDisplayName,
    'personas' => stats.activePersona?.name ?? 'label_default'.tr(),
    'authors-note' =>
      stats.session?.authorsNote != null &&
              stats.session!.authorsNote!.content.isNotEmpty
          ? '${stats.session!.authorsNote!.content.length} chars'
          : 'placeholder_empty'.tr(),
    'plugins' => pluginsStatus,
    _ => null,
  };
}

/// A token count as it fits at the end of a row: 980, 62k, 1M.
String _short(int tokens) => switch (tokens) {
  < 1000 => '$tokens',
  < 1000000 => '${(tokens / 1000).round()}k',
  _ => '${(tokens / 1000000).toStringAsFixed(1).replaceFirst('.0', '')}M',
};

/// The Plugins card's line: how many installed plugins are on.
String? pluginsDrawerStatus(List<({bool enabled})>? plugins) {
  if (plugins == null) return null;
  return 'plugins_drawer_status'.tr(
    namedArgs: {
      'on': '${plugins.where((x) => x.enabled).length}',
      'total': '${plugins.length}',
    },
  );
}
