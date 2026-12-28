import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
// Pinned via dependency_overrides to keep Windows builds green; see docs/BUILD_NOTES.md.
// ignore: depend_on_referenced_packages
import 'package:path_provider/path_provider.dart';

import '../../core/models/chat_message.dart';
import '../../core/services/chat_file_memory.dart';
import '../../core/services/chat_import_export.dart';
import '../../core/services/file_export_service.dart';
import '../../core/state/db_provider.dart';
import '../../core/state/persona_resolution.dart';
import '../../core/utils/time_helpers.dart';
import '../../shared/widgets/glaze_error_dialog.dart';
import '../../shared/widgets/glaze_toast.dart';
import '../chat_history/chat_history_provider.dart';
import 'chat_session_service.dart';
import 'chat_provider.dart';

final chatActionsServiceProvider = Provider<ChatActionsService>((ref) {
  return ChatActionsService(ref);
});

class ChatImportSaveResult {
  const ChatImportSaveResult({
    required this.count,
    required this.sessionId,
    required this.sessionIndex,
    this.skipped = 0,
    this.memoryUnreadable = false,
  });

  final int count;

  /// The file carries memories or a summary that could not be read.
  final bool memoryUnreadable;

  /// Messages of the file that could not be read.
  final int skipped;
  final String? sessionId;
  final int? sessionIndex;

  /// [message], followed by what of the file is missing, if anything is.
  String withSkipped(String message) => [
    message,
    if (skipped > 0) 'chat_import_skipped'.plural(skipped),
    if (memoryUnreadable) 'chat_import_memory_unreadable'.tr(),
  ].join('. ');
}

class ChatActionsService {
  final Ref _ref;

  ChatActionsService(this._ref);

  /// Exports the stored chat [sessionId], open or not, and returns the path
  /// it was saved to (empty when the save dialog was cancelled).
  Future<String> exportChat(String charId, String sessionId) async {
    final session = await _ref.read(chatRepoProvider).getById(sessionId);
    if (session == null) {
      throw StateError('No active chat session');
    }

    final charRepo = _ref.read(characterRepoProvider);
    final character = await charRepo.getById(charId);
    if (character == null) {
      throw StateError('Character not found');
    }

    final outputDir = await getTemporaryDirectory();

    // The fallback name for user messages that carry no persona of their own.
    // The active persona is the closest thing to who sent them; without it the
    // export named every one of them the literal "User".
    final persona = _ref.read(
      effectivePersonaForChatProvider((charId: charId, sessionId: sessionId)),
    );
    final personaName = persona?.name.trim() ?? '';

    final result = await exportChatAsJsonl(
      session: session,
      character: character,
      outputDir: outputDir.path,
      userName: personaName.isEmpty ? 'User' : personaName,
      memory: await _memoryOf(sessionId),
    );

    final filename = p.basename(result.filePath);
    return FileExportService.exportFile(
      sourcePath: result.filePath,
      filename: filename,
      subfolder: 'chats',
    );
  }

  Future<ChatFileMemory?> _memoryOf(String sessionId) async {
    final book = await _ref
        .read(memoryBookRepoProvider)
        .getBySessionId(sessionId);
    final summary = await _ref.read(summaryRepoProvider).get(sessionId);
    return ChatFileMemory.of(
      book: book,
      summary: summary == null
          ? null
          : ChatFileSummary(
              content: summary.content,
              enabled: summary.enabled,
              messageCount: summary.messageCount,
              prompt: summary.prompt,
              blocksJson: summary.blocksJson,
            ),
    );
  }

  Future<void> exportSessionUI(
    BuildContext context, {
    required String charId,
    required String sessionId,
  }) async {
    try {
      final filePath = await exportChat(charId, sessionId);
      if (filePath.isEmpty) return; // user cancelled the save dialog
      if (context.mounted) {
        GlazeToast.show(context, 'exported_to_path'.tr(args: [filePath]));
      }
    } on StateError catch (e) {
      if (context.mounted) GlazeToast.show(context, e.message);
    } on Exception catch (e) {
      if (context.mounted) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_export_failed_prefix'.tr(),
        );
      }
    } catch (e) {
      if (context.mounted) {
        GlazeErrorDialog.show(
          context,
          e,
          prefix: 'error_export_failed_prefix'.tr(),
        );
      }
    }
  }

  Future<ChatImportSaveResult> importChat(
    String charId,
    String filePath,
  ) async {
    final importResult = await importChatFromJsonl(filePath);
    return importChatFromResult(charId, importResult);
  }

  Future<ChatImportSaveResult> importChatFromResult(
    String charId,
    ChatImportResult importResult,
  ) async {
    if (importResult.messages.isEmpty) {
      return ChatImportSaveResult(
        count: 0,
        sessionId: null,
        sessionIndex: null,
        skipped: importResult.skipped,
        memoryUnreadable: importResult.memoryUnreadable,
      );
    }

    final repo = _ref.read(chatRepoProvider);
    // Indexes only; the sessions' messages are not needed for the next index.
    final existingSessions = await repo.getMetadataByCharacterId(charId);

    int maxIdx = 0;
    for (final s in existingSessions) {
      if (s.sessionIndex > maxIdx) maxIdx = s.sessionIndex;
    }

    final newIdx = maxIdx + 1;
    final newSession = ChatSession(
      id: '${charId}_$newIdx',
      characterId: charId,
      sessionIndex: newIdx,
      messages: importResult.messages,
      updatedAt: currentTimestampSeconds(),
    );

    // The import opens in place of the chat on screen.
    if (_ref.exists(chatProvider(charId))) {
      await _ref.read(chatProvider(charId).notifier).stopReply();
    }
    await repo.transaction(() async {
      await repo.put(newSession);
      await _restoreMemory(importResult.memory, newSession.id);
    });
    ChatSessionService.updateCache(newSession);

    final charRepo = _ref.read(characterRepoProvider);
    final character = await charRepo.getById(charId);
    if (character != null) {
      await charRepo.put(character.copyWith(currentSessionIndex: newIdx));
    }

    _ref.invalidate(chatProvider(charId));
    _ref.invalidate(chatHistoryProvider);

    return ChatImportSaveResult(
      count: importResult.messages.length,
      sessionId: newSession.id,
      sessionIndex: newIdx,
      skipped: importResult.skipped,
      memoryUnreadable: importResult.memoryUnreadable,
    );
  }

  Future<void> _restoreMemory(ChatFileMemory? memory, String sessionId) async {
    if (memory?.book case final book?) {
      await _ref.read(memoryBookRepoProvider).putImported(book, sessionId);
    }
    if (memory?.summary case final summary?) {
      await _ref
          .read(summaryRepoProvider)
          .putSynced(
            sessionId: sessionId,
            content: summary.content,
            messageCount: summary.messageCount,
            enabled: summary.enabled,
            prompt: summary.prompt,
            updatedAt: currentTimestampSeconds(),
            blocksJson: summary.blocksJson,
          );
    }
  }
}
