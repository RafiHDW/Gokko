import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../generation_notification_service.dart';

/// Asks for the notification permission once, after a new user's first reply.
///
/// Only a first run of setup arms it. Without that mark, someone who set
/// Gokko up earlier is never asked.
class FirstReplyNotificationAsk {
  FirstReplyNotificationAsk(this._notifications, {bool? needsPermission})
    : _needsPermission =
          needsPermission ?? _notifications.notificationsNeedPermission;

  static const prefsKey = 'notification_ask';
  static const _pending = 'pending';
  static const _done = 'done';

  final GenerationNotificationService _notifications;
  final bool _needsPermission;

  static Future<void> arm(SharedPreferences prefs) async {
    if (!prefs.containsKey(prefsKey)) await prefs.setString(prefsKey, _pending);
  }

  Future<void> askIfPending() async {
    if (!_needsPermission) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      // In the background there is no screen for the dialog: the next reply
      // asks instead.
      if (prefs.getString(prefsKey) != _pending ||
          !_notifications.isAppResumed) {
        return;
      }
      await prefs.setString(prefsKey, _done);
      if (await _notifications.areNotificationsEnabled() == true) return;
      await _notifications.requestNotificationPermission();
    } catch (error) {
      debugPrint('NOTIF: first reply ask failed: $error');
    }
  }
}
