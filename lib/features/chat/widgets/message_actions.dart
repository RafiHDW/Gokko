import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/llm/history_trim.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/utils/image_tag_markup.dart';
import '../../../shared/theme/theme_provider.dart';
import '../../../shared/widgets/glaze_bottom_sheet.dart';
import '../../../shared/widgets/glaze_toast.dart';
import '../../image_gen/image_gen_settings.dart';
import '../../image_gen/services/image_gen_service.dart';
import '../../settings/api_list_provider.dart';
import '../../settings/app_settings_provider.dart';
import '../chat_actions_service.dart';
import '../chat_provider.dart';
import '../editing_message_provider.dart';
import 'memory/memory_books_controls.dart';
import 'message_delete_confirmation.dart';
import 'session_actions.dart' show exportChatItem;

/// Opens the inline editor for [messageId] when the chat is idle.
void startEditingMessage(WidgetRef ref, String charId, String messageId) {
  final state = ref.read(chatProvider(charId)).value;
  if (state == null ||
      state.isGenerating ||
      state.isGeneratingImage ||
      state.isPostGenRunning) {
    // Said, not swallowed: a flag left up after a run is how editing
    // "stops working" for good, and a silent return hid which one.
    debugPrint(
      '[edit] not opened: busy (generating=${state?.isGenerating} '
      'image=${state?.isGeneratingImage} '
      'postGen=${state?.isPostGenRunning})',
    );
    GlazeToast.showWithoutContext(
      'edit_unavailable_busy'.tr(),
      isWarning: true,
      duration: 4000,
    );
    return;
  }
  final editing = ref.read(editingMessageIdProvider(charId).notifier);
  // Already pointed at this message means the tap is not changing the value,
  // and a same-value write notifies nobody — cycle through null so the
  // listener stops the stale session and opens a fresh editor.
  if (editing.state == messageId) editing.state = null;
  editing.state = messageId;
}

/// Confirms and deletes the message at [messageIndex] when the chat is idle.
Future<void> deleteMessageWithConfirmation(
  BuildContext context,
  WidgetRef ref, {
  required String charId,
  required String? sessionId,
  required int messageIndex,
}) async {
  final state = ref.read(chatProvider(charId)).value;
  if (state == null || state.isGenerating) return;
  final messages = state.messages;
  if (messageIndex < 0 || messageIndex >= messages.length) return;
  final withFollowing =
      ref.read(appSettingsProvider).value?.deleteFollowingMessages ?? false;
  // By id: the chat may move on while the question is up, and only what the
  // question named may go.
  final ids = {
    for (final m in messages.sublist(
      messageIndex,
      withFollowing ? messages.length : messageIndex + 1,
    ))
      m.id,
  };
  if (!await confirmMessageDeletion(
    context,
    ref,
    sessionId: sessionId,
    following: ids.length - 1,
  )) {
    return;
  }
  if (!context.mounted) return;
  final current = ref.read(chatProvider(charId)).value;
  if (current == null || current.session?.id != state.session?.id) return;
  final indices = {
    for (final (index, m) in current.messages.indexed)
      if (ids.contains(m.id)) index,
  };
  if (indices.isEmpty) return;
  await ref.read(chatProvider(charId).notifier).deleteMessages(indices);
}

/// Asks, then deletes the version of a reply that is on screen. The setting
/// that silences the message question silences this one too.
///
/// The index was right when the menu opened. If the chat moved on while the
/// question was up, nothing is deleted rather than the wrong message.
Future<void> _deleteVersion(
  BuildContext context,
  WidgetRef ref, {
  required String charId,
  required String messageId,
  required Future<void> Function(ChatNotifier notifier) delete,
}) async {
  Navigator.of(context, rootNavigator: true).pop();
  ({int index, int swipe, int pass})? target() {
    final state = ref.read(chatProvider(charId)).value;
    if (state == null || state.isGenerating) return null;
    final index = state.messages.indexWhere((m) => m.id == messageId);
    if (index < 0) return null;
    final message = state.messages[index];
    return (index: index, swipe: message.swipeId, pass: message.agentSwipeId);
  }

  final before = target();
  if (before == null) return;
  final ask = ref.read(appSettingsProvider).value?.confirmMessageDelete ?? true;
  if (ask &&
      !await confirmMemoryDelete(
        context,
        title: 'delete_version_title'.tr(),
        description: 'delete_version_desc'.tr(),
      )) {
    return;
  }
  if (!context.mounted || target() != before) return;
  await delete(ref.read(chatProvider(charId).notifier));
}

/// When the message was sent and what it cost, for the line under the menu's
/// title: `14:32 · 8.2s · 412 tokens · 51.3 t/s`. Leaves out what [settings]
/// hides; null when nothing is left.
String? messageInfoLine(
  ChatMessage message,
  AppSettings settings, {
  String? locale,
}) {
  final sentAt = message.timestamp;
  final tokens = message.tokens ?? 0;
  final parts = [
    if (sentAt != null && sentAt > 0)
      DateFormat.yMMMd(
        locale,
      ).add_Hm().format(DateTime.fromMillisecondsSinceEpoch(sentAt)),
    if (!settings.hideGenerationTime)
      if (message.genTime case final time? when time.isNotEmpty && time != '0s')
        time,
    if (!settings.hideTokenCount && tokens > 0)
      '$tokens ${'label_tokens'.tr()}',
    if (!settings.hideTps) ?_tokensPerSecond(message),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

final _genTimePart = RegExp(r'(\d+(?:\.\d+)?)\s*([ms])\b');

/// The speed the tokens came at, after the wait for the first one — the same
/// figure the badge under a bubble shows.
String? _tokensPerSecond(ChatMessage message) {
  final tokens = message.tokens ?? 0;
  var total = 0.0;
  for (final part in _genTimePart.allMatches(message.genTime ?? '')) {
    total += double.parse(part[1]!) * (part[2] == 'm' ? 60 : 1);
  }
  if (tokens <= 0 || total <= 0) return null;
  final streaming = total - (message.ttftMs ?? 0) / 1000;
  final seconds = streaming >= 0.1 ? streaming : total;
  return '${(tokens / seconds).toStringAsFixed(1)} t/s';
}

void showMessageContextMenu({
  required BuildContext context,
  required WidgetRef ref,
  required String charId,
  required String? sessionId,
  required int messageIndex,
  required String messageId,
  required bool isUser,
  required bool isTyping,
  required bool isError,
  required bool isLast,
  required bool isGenerating,
  required bool isHidden,
  required bool canDeleteSwipe,
  required bool canDeleteAgentSwipe,

  /// The message as it is stored, for Copy and the line under the title.
  ChatMessage? message,

  /// Asked before Continue; false keeps it from starting.
  Future<bool> Function()? beforeContinue,

  /// Opens the instructions box under the message. Null leaves the entry out.
  VoidCallback? onRegenerateWithInstructions,
}) {
  // Notifier is read fresh inside each onTap callback instead of captured
  // here. If the provider is invalidated while the menu is open (e.g. by a
  // background session switch), a captured reference would be disposed and
  // every callback would throw "Cannot use Ref after disposed".
  final isActivelyGenerating = isGenerating && isLast && !isUser;
  final isTypingTarget = isTyping && !isUser;
  // Only the stepped trim holds the start of the history still, so only
  // there is a place to pin it. A hidden message is not in the prompt.
  final session = ref.read(chatProvider(charId)).value?.session;
  final canPinAnchor =
      !isHidden &&
      !isTyping &&
      session != null &&
      session.id == sessionId &&
      ref.read(activeApiConfigProvider)?.historyTrimMode ==
          HistoryTrimMode.stepped;
  final pinnedHere =
      session != null &&
      session.historyAnchorPinned &&
      session.historyAnchorId == messageId;

  // Only the newest reply is written again or carried on, and only while
  // nothing else is being written.
  final failed = isError || (message?.isError ?? false);
  bool stillLastAndIdle() {
    final now = ref.read(chatProvider(charId)).value;
    if (now == null) return false;
    return now.messages.lastOrNull?.id == messageId &&
        !now.isGenerating &&
        !now.isGeneratingImage &&
        !now.isPostGenRunning &&
        !now.isSendPending;
  }

  final canWrite = !isUser && isLast && !isGenerating && stillLastAndIdle();
  void close() => Navigator.of(context, rootNavigator: true).pop();

  final items = <BottomSheetItem>[
    if (isTypingTarget || isActivelyGenerating)
      BottomSheetItem(
        icon: Icons.stop_circle,
        iconColor: Theme.of(context).colorScheme.error,
        label: 'action_stop_generation'.tr(),
        onTap: () {
          close();
          ref.read(chatProvider(charId).notifier).abortGeneration();
        },
      )
    else ...[
      if (canWrite && onRegenerateWithInstructions != null)
        BottomSheetItem(
          icon: Icons.auto_fix_high_outlined,
          label: 'action_regenerate_guided'.tr(),
          onTap: () {
            close();
            onRegenerateWithInstructions();
          },
        ),
      if (canWrite && !failed)
        BottomSheetItem(
          icon: Icons.play_arrow_rounded,
          label: 'action_continue_reply'.tr(),
          onTap: () async {
            close();
            if (await beforeContinue?.call() == false) return;
            if (!context.mounted || !stillLastAndIdle()) return;
            await ref.read(chatProvider(charId).notifier).continueMessage();
          },
        ),
      if (message != null && message.content.isNotEmpty)
        BottomSheetItem(
          icon: Icons.copy_rounded,
          label: 'action_copy'.tr(),
          onTap: () {
            close();
            Clipboard.setData(
              ClipboardData(
                text: isUser
                    ? message.content
                    : ImageTagMarkup.withoutMarkers(message.content),
              ),
            );
            GlazeToast.show(context, 'chat_copied'.tr());
          },
        ),
      if (!isUser &&
          !failed &&
          !isGenerating &&
          (ref.read(imageGenSettingsProvider).value?.isReady ?? false))
        BottomSheetItem(
          icon: Icons.brush_outlined,
          label: 'images_draw'.tr(),
          onTap: () {
            close();
            ref.read(imageGenServiceProvider).drawPicture(charId, messageId);
          },
        ),
      if (!failed && !isActivelyGenerating)
        BottomSheetItem(
          icon: Icons.call_split,
          label: 'action_branch_here'.tr(),
          hint: 'action_branch_hint'.tr(),
          onTap: () async {
            close();
            final branch = await ref
                .read(chatProvider(charId).notifier)
                .branchSession(messageIndex);
            if (branch != null && context.mounted) {
              // A branch that kept the source card lands on that character's
              // next session index, not on 0.
              context.go(
                '/chat/${branch.characterId}?session=${branch.sessionIndex}',
              );
            }
          },
        ),
      if (sessionId != null)
        exportChatItem(
          onTap: () {
            close();
            ref
                .read(chatActionsServiceProvider)
                .exportSessionUI(context, charId: charId, sessionId: sessionId);
          },
        ),
      if (!isGenerating)
        BottomSheetItem(
          icon: Icons.delete_outline_rounded,
          label: 'action_delete'.tr(),
          isDestructive: true,
          onTap: () {
            close();
            deleteMessageWithConfirmation(
              context,
              ref,
              charId: charId,
              sessionId: sessionId,
              messageIndex: messageIndex,
            );
          },
        ),
      if (canWrite)
        BottomSheetItem(
          icon: Icons.refresh,
          label: 'action_regenerate'.tr(),
          onTap: () {
            close();
            ref.read(chatProvider(charId).notifier).writeNewVersion(messageId);
          },
        ),
      if (!isGenerating)
        BottomSheetItem(
          icon: Icons.edit_outlined,
          label: 'action_edit'.tr(),
          onTap: () {
            close();
            startEditingMessage(ref, charId, messageId);
          },
        ),
      if (canDeleteSwipe && !isGenerating)
        BottomSheetItem(
          icon: Icons.delete_sweep_outlined,
          label: 'action_delete_version'.tr(),
          isDestructive: true,
          onTap: () => _deleteVersion(
            context,
            ref,
            charId: charId,
            messageId: messageId,
            delete: (notifier) => notifier.deleteActiveSwipe(messageIndex),
          ),
        ),
      if (canDeleteAgentSwipe && !isGenerating)
        BottomSheetItem(
          icon: Icons.delete_outline,
          label: 'action_delete_pass'.tr(),
          isDestructive: true,
          onTap: () => _deleteVersion(
            context,
            ref,
            charId: charId,
            messageId: messageId,
            delete: (notifier) => notifier.deleteActiveAgentSwipe(messageIndex),
          ),
        ),
      // Last: a tuning tool, and the one entry most readers never need.
      if (canPinAnchor && !isGenerating)
        BottomSheetItem(
          icon: Icons.anchor,
          label: pinnedHere
              ? 'action_unpin_cache_anchor'.tr()
              : 'action_pin_cache_anchor'.tr(),
          hint: 'action_pin_cache_anchor_hint'.tr(),
          onTap: () async {
            close();
            final notifier = ref.read(chatProvider(charId).notifier);
            if (pinnedHere) {
              await notifier.unpinHistoryAnchor();
            } else {
              await notifier.pinHistoryAnchor(messageIndex);
            }
          },
        ),
    ],
  ];

  if (items.isEmpty) return;
  final settings = ref.read(appSettingsProvider).value ?? const AppSettings();
  final preset = ref.read(themeProvider).activePreset;
  GlazeBottomSheet.show<void>(
    context,
    title: 'message_menu_title'.tr(args: ['${messageIndex + 1}']),
    source: message == null
        ? null
        : messageInfoLine(
            message,
            // A theme's own choice wins, as it does on the message itself.
            settings.copyWith(
              hideGenerationTime:
                  preset.hideGenerationTime ?? settings.hideGenerationTime,
              hideTokenCount: preset.hideTokenCount ?? settings.hideTokenCount,
              hideTps: preset.hideTps ?? settings.hideTps,
            ),
            locale: Localizations.maybeLocaleOf(context)?.toLanguageTag(),
          ),
    items: items,
  );
}
