import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('initial memory membership is seeded before messages are mapped', () {
    final source = File(
      'lib/features/chat/widgets/chat_webview_initializer.dart',
    ).readAsStringSync();
    final runStart = source.indexOf('Future<void> run() async');
    final memorySeed = source.indexOf(
      'final memoryFuture = bridge.updateMemoryBookData(',
      runStart,
    );
    final memoryAwait = source.indexOf('await memoryFuture;', runStart);
    final messageSet = source.indexOf('bridge.setMessages(', runStart);

    expect(runStart, isNonNegative);
    expect(memorySeed, isNonNegative);
    expect(memoryAwait, isNonNegative);
    expect(messageSet, isNonNegative);
    expect(memorySeed, lessThan(memoryAwait));
    expect(memoryAwait, lessThan(messageSet));
    expect(
      source.substring(memorySeed, messageSet),
      contains('patchMessages: false'),
    );
  });
}
