import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Ids of the messages whose marked pictures are being drawn right now. Their
/// markers show a placeholder on the chat page.
final drawingPicturesProvider =
    NotifierProvider<DrawingPicturesNotifier, Set<String>>(
      DrawingPicturesNotifier.new,
    );

class DrawingPicturesNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  void add(String messageId) => state = {...state, messageId};

  void remove(String messageId) {
    if (state.contains(messageId)) state = {...state}..remove(messageId);
  }
}
