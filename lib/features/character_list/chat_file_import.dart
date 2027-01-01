import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/import/import_file.dart';
import '../../core/models/character.dart';
import '../../core/services/chat_import_export.dart';
import '../../core/state/db_provider.dart';
import '../chat/chat_actions_service.dart';
import '../file_import/import_result.dart';
import 'character_chat_routes.dart';
import 'widgets/character_picker_sheet.dart';

/// Saves the chats in [files], each with the character it names. Where that is
/// not one character of the library, it asks.
Future<ImportResult?> saveChatFiles(
  BuildContext context,
  WidgetRef ref,
  List<ImportFile> files,
) async {
  final characters = await ref.read(characterRepoProvider).getAll();
  if (characters.isEmpty) {
    return ImportResult(lines: ['import_chat_no_character'.tr()]);
  }
  final lines = <String>[];
  final unreadable = <String>[];
  final routes = <String>[];
  for (final file in files) {
    final String text;
    try {
      text = utf8.decode(await file.read());
    } catch (_) {
      unreadable.add(file.name);
      continue;
    }
    final parsed = importChatFromJsonlString(text);
    if (parsed.messages.isEmpty) {
      unreadable.add(file.name);
      continue;
    }
    if (!context.mounted) return null;
    final character =
        findChatCharacter(characters, chatCharacterName(text)) ??
        await showCharacterPicker(
          context,
          title: 'import_chat_character'.tr(namedArgs: {'name': file.name}),
        );
    if (character == null) continue;
    final saved = await ref
        .read(chatActionsServiceProvider)
        .importChatFromResult(character.id, parsed);
    routes.add(sessionChatRoute(character.id, saved.sessionIndex!));
    lines.add(
      saved.withSkipped(
        'import_chat_done'.tr(
          namedArgs: {'name': characterDisplayName(character)},
        ),
      ),
    );
  }
  return ImportResult(
    added: routes.length,
    lines: lines.length > 3
        ? ['import_chats_done'.plural(lines.length)]
        : lines,
    unreadable: unreadable,
    route: routes.length == 1 ? routes.single : null,
  );
}

/// The name of the character a SillyTavern chat is with: from its first line,
/// or off the first reply where that line leaves it out.
String? chatCharacterName(String text) {
  for (final line in const LineSplitter().convert(text)) {
    if (line.trim().isEmpty) continue;
    final Object? json;
    try {
      json = jsonDecode(line);
    } on FormatException {
      continue;
    }
    if (json is! Map) continue;
    final name = json.containsKey('mes')
        ? json['is_user'] == true || json['is_system'] == true
              ? null
              : json['name']
        : json['character_name'];
    // What newer SillyTavern versions write in the first line.
    if (name is String && name.trim().isNotEmpty && name != 'unused') {
      return name.trim();
    }
  }
  return null;
}

/// The one character called [name], or null when none or several are. Versions
/// of one character count as one.
Character? findChatCharacter(List<Character> characters, String? name) {
  if (name == null) return null;
  final wanted = name.toLowerCase();
  final matches = [
    for (final character in characters)
      if (character.name.trim().toLowerCase() == wanted ||
          characterDisplayName(character).trim().toLowerCase() == wanted)
        character,
  ];
  final groups = {for (final c in matches) characterGroupId(c)};
  if (groups.length != 1) return null;
  return matches.where((c) => c.id == groups.single).firstOrNull ??
      matches.first;
}
