import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../platform/battery_limit.dart';

/// Decides when to offer lifting the battery limit. Setup asks new users. This
/// is for everyone setup did not ask: once, after they left the app while a
/// reply was being written.
///
/// The mark is saved, not kept in memory. If Android closes the app while the
/// phone is locked, the next launch still asks.
class KeepWritingAsk {
  const KeepWritingAsk(this._limit);

  static const prefsKey = 'keep_writing_ask';
  static const _pending = 'pending';
  static const _done = 'done';

  final BatteryLimit _limit;

  /// Call when the app goes to the background during a reply.
  Future<void> leftMidReply() async {
    if (!_limit.exists) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.containsKey(prefsKey)) return;
      await prefs.setString(prefsKey, _pending);
    } catch (error) {
      debugPrint('BATTERY: saving the ask failed: $error');
    }
  }

  /// Call when setup asked: nothing is left to offer.
  Future<void> markAsked() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, _done);
    } catch (error) {
      debugPrint('BATTERY: saving the answer failed: $error');
    }
  }

  /// Whether to ask now. Answers true at most once.
  Future<bool> takePending() async {
    if (!_limit.exists) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(prefsKey) != _pending) return false;
      await prefs.setString(prefsKey, _done);
      return !await _limit.isLifted();
    } catch (error) {
      debugPrint('BATTERY: reading the ask failed: $error');
      return false;
    }
  }
}
