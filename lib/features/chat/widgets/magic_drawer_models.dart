import 'package:flutter/material.dart';

import '../../../core/models/api_config.dart';
import '../../../core/models/character.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/persona.dart';
import '../../../core/models/preset.dart';

/// What a tool is about, in the order of the chat's menu. Heads the blocks of
/// the desktop tools and the sections of the "Add Tool" sheet; the phone's grid
/// stays freely orderable.
enum MagicDrawerCategory {
  answers('drawer_group_answers'),
  knowledge('drawer_group_knowledge'),
  chat('drawer_group_chat'),
  more('drawer_group_more');

  const MagicDrawerCategory(this.labelKey);

  final String labelKey;
}

class MagicDrawerItemDef {
  final String id;
  final String label;
  final IconData icon;

  /// A short text token to draw in place of [icon] — the `**` on the insert
  /// action, which types characters rather than opening a feature. Null on
  /// every ordinary card.
  final String? glyph;

  /// See [ActionGlyph.file]; a plugin card's own icon.
  final String? iconFile;
  final MagicDrawerCategory category;

  const MagicDrawerItemDef({
    required this.id,
    required this.label,
    required this.icon,
    required this.category,
    this.glyph,
    this.iconFile,
  });
}

class MagicDrawerCardItem {
  final MagicDrawerItemDef def;
  final String? status;

  /// [status] is a sentence, which a list row puts under the label. Anything
  /// shorter stands at the row's end.
  final bool longStatus;

  /// Drawn before [status] — the puzzle piece that marks a plugin's card.
  final IconData? statusIcon;
  final bool isAddButton;

  const MagicDrawerCardItem({
    required this.def,
    this.status,
    this.longStatus = false,
    this.statusIcon,
    this.isAddButton = false,
  });
}

class MagicDrawerStats {
  final Character? character;
  final Preset? activePreset;
  final String? activePresetDisplayName;
  final Persona? activePersona;
  final ApiConfig? apiConfig;
  final ChatSession? session;
  final int sessionCount;
  final int messageCount;
  final int lorebookEntryCount;
  final int memoryEntryCount;
  final int regexCount;
  final int summaryChars;
  final int promptTokens;
  final int approximateHistoryTokens;
  final int contextSize;
  final int characterTokens;
  final int presetTokens;
  final int personaTokens;
  final int summaryTokens;
  final int vectorLoreTokens;
  final int keywordLoreTokens;
  final String? summaryContent;
  final String? memoryContent;
  final String? memoryMacroContent;
  final String memoryInjectionTarget;
  final Map<String, dynamic> memoryCoverage;
  final List<dynamic> triggeredMemories;

  const MagicDrawerStats({
    this.character,
    this.activePreset,
    this.activePresetDisplayName,
    this.activePersona,
    this.apiConfig,
    this.session,
    this.sessionCount = 0,
    this.messageCount = 0,
    this.lorebookEntryCount = 0,
    this.memoryEntryCount = 0,
    this.regexCount = 0,
    this.summaryChars = 0,
    this.promptTokens = 0,
    this.approximateHistoryTokens = 0,
    this.contextSize = 0,
    this.characterTokens = 0,
    this.presetTokens = 0,
    this.personaTokens = 0,
    this.summaryTokens = 0,
    this.vectorLoreTokens = 0,
    this.keywordLoreTokens = 0,
    this.summaryContent,
    this.memoryContent,
    this.memoryMacroContent,
    this.memoryInjectionTarget = 'hard_block',
    this.memoryCoverage = const {},
    this.triggeredMemories = const [],
  });
}
