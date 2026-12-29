import 'package:collection/collection.dart';

import '../../../core/llm/regex_depth.dart';
import '../../../core/models/chat_message.dart';
import '../../../core/models/preset.dart';
import '../../image_gen/message_pictures.dart';
import '../bridge/chat_bridge_controller.dart';

/// Pure diff between the previous and current [ChatMessage] list and
/// the dispatch of the right [ChatBridgeController] method.
///
/// Extracted from `chat_webview_widget._syncMessages` so the widget
/// can stay focused on the build / lifecycle delegation. The sync
/// contract is preserved exactly:
///   * No-op when a session switch is in progress (defer to caller).
///   * First load (old empty) → `setMessages`.
///   * Cleared (new empty) → `clearAll` + an empty `setMessages`.
///   * Otherwise, all of these that apply, in one pass: new messages above
///     → `prependMessages`; removed ones (head or tail trim, mid-chat or
///     scattered delete) → `removeMessage` each; new messages below
///     → `appendMessages`; kept messages whose shown fields changed
///     → `updateMessage` each.
///   * Anything else — a reorder, an insert in the middle, a swap
///     → `clearAll` + `setMessages`.
///
/// A message whose depth crosses the limit of a display regex shows other
/// text without having changed itself, so it is sent again too.
class ChatMessageSync {
  const ChatMessageSync();

  /// Apply the diff between [oldMsgs] and [newMsgs] using the given
  /// [bridge]. The virtual streaming placeholder is owned by the bridge and is
  /// never part of [newMsgs], so every message in this list must participate in
  /// the diff.
  /// [visibleStartIndex] is forwarded to `setMessages` / `prependMessages`
  /// for the scrollback window.
  /// [busy] suppresses `setLastMessage`, whose only job is to stamp the
  /// Regenerate button under a trailing user message. That button belongs to
  /// an idle chat: a reply already on its way is not idle. It covers the
  /// streaming window (`isGenerating`) *and* the send window before it
  /// (`ChatState.isSendPending`) — the optimistic user bubble is a tail
  /// append, so gating on `isGenerating` alone flashed a Regenerate button
  /// under the message for as long as the durable append took.
  /// [sessionSwitching] short-circuits the diff entirely so a session
  /// switch can complete its full reset.
  Future<void> sync({
    required ChatBridgeController? bridge,
    required List<ChatMessage> oldMsgs,
    required List<ChatMessage> newMsgs,
    required int visibleStartIndex,
    required bool busy,
    required bool sessionSwitching,
    void Function()? onDomReset,
  }) async {
    if (sessionSwitching) return;
    if (bridge == null) return;

    final oldIds = oldMsgs.map((m) => m.id).toList();
    final newIds = newMsgs.map((m) => m.id).toList();

    if (oldIds.isEmpty) {
      onDomReset?.call();
      await bridge.setMessages(newMsgs, visibleStartIndex: visibleStartIndex);
      if (!busy) {
        await bridge.setLastMessage(
          lastUserMessageId(newMsgs) ?? newMsgs.lastOrNull?.id,
        );
      }
      return;
    }

    if (newIds.isEmpty) {
      onDomReset?.call();
      await bridge.clearAll();
      // `clearAll` raises the page's loading screen for the `setMessages` that
      // follows it on every other reset path. Deleting the last message has no
      // such call, so the spinner sat over the emptied chat — a chat that
      // renders nothing until it is re-entered — until this one arrived.
      await bridge.setMessages(const [], visibleStartIndex: visibleStartIndex);
      return;
    }

    final diff = _ListDiff.of(oldIds, newIds);
    if (diff == null) {
      onDomReset?.call();
      await bridge.clearAll();
      await bridge.setMessages(newMsgs, visibleStartIndex: visibleStartIndex);
      if (!busy) {
        await bridge.setLastMessage(
          lastUserMessageId(newMsgs) ?? newMsgs.lastOrNull?.id,
        );
      }
      return;
    }

    // One rebuild can carry several changes at once — a page of older messages
    // and a new reply, a delete and an edit. The next diff starts from
    // [newMsgs], so whatever is not sent here never reaches the page.
    if (diff.prepended > 0) {
      await bridge.prependMessages(
        newMsgs.sublist(0, diff.prepended),
        visibleStartIndex: visibleStartIndex,
      );
    }

    // Removals one by one keep the WebView's exit animation and its scroll
    // position; `clearAll` + `setMessages` flashes the loading screen and
    // re-renders the whole window instead, which is what made a delete land
    // late and with a visible stall.
    for (final id in diff.removedIds) {
      await bridge.removeMessage(id);
    }

    final appendAt = diff.prepended + diff.kept;
    final appends = newMsgs.sublist(appendAt);
    if (appends.isNotEmpty) {
      await bridge.appendMessages(
        appends,
        startIndex: visibleStartIndex + appendAt,
      );
    }

    final oldById = {for (final m in oldMsgs) m.id: m};
    final crossed = _changedByDepth(bridge.displayRegexes, oldMsgs, newMsgs);
    var anyUpdated = false;
    for (final message in newMsgs.getRange(diff.prepended, appendAt)) {
      if (!crossed.contains(message.id) &&
          !_needsUpdate(oldById[message.id]!, message)) {
        continue;
      }
      await bridge.updateMessage(message);
      anyUpdated = true;
    }

    // Same-length per-index edits (e.g. user editMessage while the
    // last message is still a user message) need a fresh setLastMessage
    // because the WebView footer/regen controls are not re-rendered by
    // `updateMessage`. The previous dispatcher call relied on a
    // changing isGenerating flag, which does not move on edit.
    if (!busy &&
        (anyUpdated || appends.isNotEmpty || diff.removedIds.isNotEmpty)) {
      await bridge.setLastMessage(
        lastUserMessageId(newMsgs) ?? newMsgs.lastOrNull?.id,
      );
    }
  }
}

/// How one id list turns into the next when the ids they share are one
/// unbroken run of the new list, in the same order.
class _ListDiff {
  const _ListDiff({
    required this.prepended,
    required this.kept,
    required this.removedIds,
  });

  /// New ids above the shared run.
  final int prepended;

  /// Length of the shared run. Everything after it is new.
  final int kept;

  final List<String> removedIds;

  /// Null when the lists differ by more than this — a reorder, an insert in
  /// the middle, nothing shared, or ids both dropped and added — which takes a
  /// full re-render.
  static _ListDiff? of(List<String> oldIds, List<String> newIds) {
    final inNew = newIds.toSet();
    final shared = <String>[];
    final removed = <String>[];
    for (final id in oldIds) {
      (inNew.contains(id) ? shared : removed).add(id);
    }
    if (shared.isEmpty) return null;
    final start = newIds.indexOf(shared.first);
    final end = start + shared.length;
    if (end > newIds.length) return null;
    for (var i = 0; i < shared.length; i++) {
      if (newIds[start + i] != shared[i]) return null;
    }
    if (removed.isNotEmpty && shared.length != newIds.length) return null;
    return _ListDiff(
      prepended: start,
      kept: shared.length,
      removedIds: removed,
    );
  }
}

/// The ids in both lists that another set of [scripts] applies to now, because
/// the chat grew or shrank under them.
Set<String> _changedByDepth(
  List<PresetRegex> scripts,
  List<ChatMessage> oldMsgs,
  List<ChatMessage> newMsgs,
) {
  final limited = scripts.where((script) => script.hasDepthLimits).toList();
  if (limited.isEmpty) return const {};
  final before = regexDisplayDepths(oldMsgs);
  final now = regexDisplayDepths(newMsgs);
  return {
    for (final MapEntry(key: id, value: depth) in now.entries)
      if (before[id] case final old?)
        if (regexScriptsChangeWithDepth(limited, old, depth)) id,
  };
}

/// Whether the bubble on screen for [o] no longer matches [n].
bool _needsUpdate(ChatMessage o, ChatMessage n) {
  if (identical(o, n)) return false;
  return o.content != n.content ||
      o.reasoning != n.reasoning ||
      o.swipeId != n.swipeId ||
      o.swipes.length != n.swipes.length ||
      o.agentSwipeId != n.agentSwipeId ||
      o.agentSwipes.length != n.agentSwipes.length ||
      o.isHidden != n.isHidden ||
      o.imageHidden != n.imageHidden ||
      !MessagePictures.sameOn(o, n) ||
      o.isTyping != n.isTyping ||
      o.isError != n.isError ||
      o.guidanceText != n.guidanceText ||
      o.greetingIndex != n.greetingIndex ||
      _studioOutputsDiffer(o.studioOutputs, n.studioOutputs) ||
      // Badge fields: genTime/tokens can change without any other field moving
      // (e.g. POST-cleaner finalizes a swipe that already streamed its content
      // into the bubble, so content/isTyping are unchanged but the badge must
      // update). Without these checks the WebView keeps the stale (or null)
      // badge until a session re-entry forces a full reload from DB.
      o.genTime != n.genTime ||
      o.tokens != n.tokens ||
      o.ttftMs != n.ttftMs ||
      // The ledger stamps the game clock onto the message after the turn,
      // post-bubble-render — the same badge-style update path as genTime.
      o.time != n.time;
}

/// Appends the virtual streaming message only after persisted message changes
/// have reached the WebView. Returns false when the generation became stale at
/// either async boundary.
Future<bool> appendStreamingPlaceholderAfterMessageSync({
  required Future<void> messageSync,
  required bool Function() isCurrent,
  required Future<void> Function() appendPlaceholder,
}) async {
  await messageSync;
  if (!isCurrent()) return false;
  await appendPlaceholder();
  return isCurrent();
}

/// Returns the id of the last message in [msgs] **only when it is a
/// user message** (otherwise `null`). The WebView needs this id to
/// inject the Regenerate button under the last user message — but the
/// button must appear *only* when that user message is genuinely the
/// last message in the chat (no char reply after it), mirroring the
/// reference UI (`ChatMessage.vue`: `role === 'user' && isLast`).
///
/// Returning a non-trailing user id here is a bug: `setLastMessage`
/// would move `data-is-last` off the trailing char message (breaking
/// swipe-to-regenerate) and show a stray Regenerate button under the
/// second-to-last user message. Callers fall back to the actual last
/// id (char) so the char section keeps its `data-is-last` flag.
String? lastUserMessageId(List<ChatMessage> msgs) {
  final last = msgs.lastOrNull;
  return last != null && last.role == 'user' ? last.id : null;
}

/// Returns `true` when both [a] and [b] contain the same object
/// references in the same order. Used by [ChatWebViewWidget] to
/// detect no-op parent rebuilds so the message sync is not even
/// invoked.
bool chatMessageListsIdentical(List<ChatMessage> a, List<ChatMessage> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

/// Compares two studioOutputs lists by checking the `status` and `content`
/// fields of each output entry. Returns true if any entry differs.
bool _studioOutputsDiffer(
  List<Map<String, dynamic>> a,
  List<Map<String, dynamic>> b,
) {
  if (a.length != b.length) return true;
  for (var i = 0; i < a.length; i++) {
    if (a[i]['status'] != b[i]['status']) return true;
    if (a[i]['content'] != b[i]['content']) return true;
  }
  return false;
}
