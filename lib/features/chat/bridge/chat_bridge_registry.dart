import 'package:flutter_riverpod/legacy.dart';

import 'chat_bridge_controller.dart';

/// The chat page that shows a character's chat, by charId; null while none
/// does.
///
/// For code outside the chat WebView, such as the plugin host and the Ledger.
/// The WebView's own widgets are handed their page and must not look it up
/// here. Written only through [ChatBridgeRegistration].
final chatBridgeRegistryProvider =
    StateProvider.family<ChatBridgeController?, String>((ref, charId) => null);

/// One chat WebView's entry in [chatBridgeRegistryProvider].
///
/// A page outlives the chat it was opened for: on the desktop layout the next
/// character's chat takes it over. And two widgets can stand for one chat
/// while it is left and opened again. So an entry moves with the page, and is
/// only ever taken back by the widget that made it.
class ChatBridgeRegistration {
  StateController<ChatBridgeController?>? _entry;
  ChatBridgeController? _bridge;

  /// Puts [bridge] on record in [entry], and nowhere else. Not during a build.
  void publish(
    StateController<ChatBridgeController?> entry,
    ChatBridgeController bridge,
  ) {
    if (!identical(entry, _entry)) withdraw();
    _entry = entry;
    _bridge = bridge;
    entry.state = bridge;
  }

  /// Takes the page off the record, unless another one has replaced it there.
  void withdraw() {
    final entry = _entry;
    final bridge = _bridge;
    _entry = null;
    _bridge = null;
    if (entry == null) return;
    // Called while the tree is built or unmounted, when no provider may
    // change. A microtask would still run inside that frame.
    Future(() {
      // Put back on the same record since.
      if (identical(entry, _entry) && identical(bridge, _bridge)) return;
      if (entry.mounted && identical(entry.state, bridge)) entry.state = null;
    });
  }
}
