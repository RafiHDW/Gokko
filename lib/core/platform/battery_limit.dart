import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Android's battery limit on Gokko. While it is on, the system may cut the
/// app off when the phone is locked, even with a foreground service running.
class BatteryLimit {
  const BatteryLimit();

  /// Only Android has a limit the user can lift.
  static bool get existsHere => !kIsWeb && Platform.isAndroid;

  bool get exists => existsHere;

  Future<bool> isLifted() =>
      FlutterForegroundTask.isIgnoringBatteryOptimizations;

  /// Shows Android's own yes/no popup, or its battery list on a phone that
  /// has no popup.
  Future<void> askToLift() async {
    try {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (error) {
      debugPrint('BATTERY: popup failed: $error');
      await openSettings();
    }
  }

  /// Opens Android's battery list, the only place to put the limit back.
  Future<void> openSettings() async {
    try {
      await FlutterForegroundTask.openIgnoreBatteryOptimizationSettings();
    } catch (error) {
      debugPrint('BATTERY: settings failed: $error');
    }
  }
}

final batteryLimitProvider = Provider<BatteryLimit>(
  (_) => const BatteryLimit(),
);

/// Whether the limit is lifted, read again each time the app comes back: the
/// answer changes in Android's own screens.
final batteryLimitLiftedProvider = FutureProvider.autoDispose<bool>((ref) {
  final listener = AppLifecycleListener(onResume: ref.invalidateSelf);
  ref.onDispose(listener.dispose);
  return ref.watch(batteryLimitProvider).isLifted();
});
