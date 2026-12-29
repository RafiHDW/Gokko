import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/state/shared_prefs_provider.dart';

/// Room beside the sidebar below which the chat's tools open over the chat.
const double kChatToolsBesideWidth = 860;

const _prefsKey = 'gz_chat_tools_hidden';

/// Whether the chat's tools show: beside the chat, which is remembered, and
/// over it in a small window, where they start out hidden.
class ChatToolsState extends Notifier<({bool beside, bool over})> {
  @override
  ({bool beside, bool over}) build() {
    final prefs = ref.watch(sharedPreferencesProvider).value;
    return (beside: !(prefs?.getBool(_prefsKey) ?? false), over: false);
  }

  void show(bool shown, {required double width}) {
    if (width < kChatToolsBesideWidth) {
      state = (beside: state.beside, over: shown);
      return;
    }
    state = (beside: shown, over: state.over);
    final prefs = ref.read(sharedPreferencesProvider).value;
    if (prefs != null) unawaited(prefs.setBool(_prefsKey, !shown));
  }
}

final chatToolsStateProvider =
    NotifierProvider<ChatToolsState, ({bool beside, bool over})>(
      ChatToolsState.new,
    );

bool chatToolsShown(({bool beside, bool over}) state, double width) =>
    width < kChatToolsBesideWidth ? state.over : state.beside;
