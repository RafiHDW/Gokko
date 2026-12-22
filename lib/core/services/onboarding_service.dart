import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../navigation/router.dart' show rootNavigatorKey;
import '../../features/onboarding/onboarding_screen.dart';
import 'notifications/first_reply_notification_ask.dart';

const _onboardingCompleteKey = 'onboarding_complete';

Future<bool> isOnboardingComplete([SharedPreferences? prefs]) async {
  prefs ??= await SharedPreferences.getInstance();
  return prefs.getBool(_onboardingCompleteKey) ?? false;
}

Future<void> markOnboardingComplete([SharedPreferences? prefs]) async {
  prefs ??= await SharedPreferences.getInstance();
  await prefs.setBool(_onboardingCompleteKey, true);
}

Future<void> resetOnboarding([SharedPreferences? prefs]) async {
  prefs ??= await SharedPreferences.getInstance();
  await prefs.setBool(_onboardingCompleteKey, false);
}

/// Set while chats may show what setup left out.
const kSetupChecklistKey = 'setup_checklist';

/// Prepares a first run: chats may show the checklist, and the first finished
/// reply may ask about notifications.
///
/// Replaying setup writes `false` to the completion flag, so only someone who
/// never finished setup has no flag at all. Everyone else was already asked.
Future<void> _armFirstRun(SharedPreferences prefs) async {
  if (prefs.containsKey(_onboardingCompleteKey)) return;
  await prefs.setBool(kSetupChecklistKey, true);
  await FirstReplyNotificationAsk.arm(prefs);
}

Future<void> checkAndShowOnboarding(BuildContext context) async {
  final prefs = await SharedPreferences.getInstance();
  if (await isOnboardingComplete(prefs)) return;
  await _armFirstRun(prefs);
  if (!context.mounted) return;
  await showOnboarding(context);
}

Future<void> showOnboarding(BuildContext context) async {
  final nav = rootNavigatorKey.currentState;
  if (nav == null) return;
  await nav.push(
    PageRouteBuilder<void>(
      opaque: true,
      fullscreenDialog: true,
      pageBuilder: (_, _, _) => const OnboardingScreen(),
      transitionsBuilder: (_, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
    ),
  );
}
