import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:glaze_flutter/core/services/generation_notification_service.dart';
import 'package:glaze_flutter/core/services/notifications/first_reply_notification_ask.dart';
import 'package:glaze_flutter/core/services/notifications/message_notification_presenter.dart';
import 'package:glaze_flutter/core/services/onboarding_service.dart';

class _FakePresenter extends MessageNotificationPresenter {
  int asked = 0;
  bool allowed = false;

  @override
  bool get isSupported => true;

  @override
  Future<bool> ensureInitialized({
    required DidReceiveNotificationResponseCallback onTap,
  }) async => true;

  @override
  Future<bool?> areNotificationsEnabled() async => allowed;

  @override
  Future<bool> requestPermission() async {
    asked++;
    return true;
  }
}

/// The permission is asked for after a new user's first reply, once, and never
/// from someone who set Gokko up before.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = GenerationNotificationService.instance;
  late _FakePresenter presenter;

  setUp(() {
    presenter = _FakePresenter();
    service
      ..debugSetPresenter(presenter)
      ..updateLifecycleState(AppLifecycleState.resumed);
  });
  tearDown(() => service.updateLifecycleState(AppLifecycleState.resumed));

  Future<void> replyFinishes({bool needsPermission = true}) =>
      FirstReplyNotificationAsk(
        service,
        needsPermission: needsPermission,
      ).askIfPending();

  Future<void> launch(WidgetTester tester, Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues(prefs);
    await tester.pumpWidget(const SizedBox());
    await checkAndShowOnboarding(tester.element(find.byType(SizedBox)));
    expect(presenter.asked, 0, reason: 'never during setup');
  }

  testWidgets('a new user is asked once, after the first reply', (
    tester,
  ) async {
    await launch(tester, {});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(kSetupChecklistKey), isTrue);
    await replyFinishes();
    await replyFinishes();
    expect(presenter.asked, 1);
    // Closing setup halfway and opening it again does not start over.
    await checkAndShowOnboarding(tester.element(find.byType(SizedBox)));
    await replyFinishes();
    expect(presenter.asked, 1);
  });

  testWidgets('a reply in the background waits for the next one', (
    tester,
  ) async {
    await launch(tester, {});
    service.updateLifecycleState(AppLifecycleState.paused);
    await replyFinishes();
    expect(presenter.asked, 0);
    service.updateLifecycleState(AppLifecycleState.resumed);
    await replyFinishes();
    expect(presenter.asked, 1);
  });

  testWidgets('someone who already allowed it sees no dialog', (tester) async {
    await launch(tester, {});
    presenter.allowed = true;
    await replyFinishes();
    expect(presenter.asked, 0);
  });

  testWidgets('existing users are never asked', (tester) async {
    await launch(tester, {'onboarding_complete': true});
    await replyFinishes();
    // Replaying setup from the menu writes false.
    await launch(tester, {'onboarding_complete': false});
    await replyFinishes();
    expect(presenter.asked, 0);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(kSetupChecklistKey), isNull);
  });

  testWidgets('platforms with nothing to ask for never ask', (tester) async {
    await launch(tester, {});
    await replyFinishes(needsPermission: false);
    expect(presenter.asked, 0);
  });
}
