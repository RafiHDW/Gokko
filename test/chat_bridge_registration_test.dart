import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:glaze_flutter/features/chat/bridge/chat_bridge_controller.dart';
import 'package:glaze_flutter/features/chat/bridge/chat_bridge_registry.dart';

class _Page extends Fake implements ChatBridgeController {}

void main() {
  late ProviderContainer container;
  setUp(() {
    container = ProviderContainer();
    addTearDown(container.dispose);
  });

  StateController<ChatBridgeController?> entry(String id) =>
      container.read(chatBridgeRegistryProvider(id).notifier);
  ChatBridgeController? on(String id) =>
      container.read(chatBridgeRegistryProvider(id));
  Future<void> turn() => Future<void>.delayed(Duration.zero);

  test('a page moves from one chat to the next', () async {
    final page = _Page();
    final registration = ChatBridgeRegistration()..publish(entry('a'), page);
    expect(on('a'), same(page));
    registration.publish(entry('b'), page);
    await turn();
    expect(on('a'), isNull);
    expect(on('b'), same(page));
  });

  test('a page withdrawn and put back in one turn stays', () async {
    final page = _Page();
    final registration = ChatBridgeRegistration()..publish(entry('a'), page);
    registration.withdraw();
    registration.publish(entry('a'), page);
    registration.publish(entry('b'), page);
    registration.publish(entry('a'), page);
    await turn();
    expect(on('a'), same(page));
    expect(on('b'), isNull);
  });

  test('the widget on its way out leaves the next one its entry', () async {
    final old = ChatBridgeRegistration()..publish(entry('a'), _Page());
    final page = _Page();
    final next = ChatBridgeRegistration()..publish(entry('a'), page);
    old.withdraw();
    await turn();
    expect(on('a'), same(page));
    next.withdraw();
    await turn();
    expect(on('a'), isNull);
  });

  test('withdrawing after the app is gone does nothing', () async {
    final gone = ProviderContainer();
    final registration = ChatBridgeRegistration()
      ..publish(gone.read(chatBridgeRegistryProvider('a').notifier), _Page());
    gone.dispose();
    registration.withdraw();
    await turn();
  });
}
