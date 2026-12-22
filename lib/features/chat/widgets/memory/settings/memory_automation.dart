import 'package:easy_localization/easy_localization.dart';

import 'memory_settings_draft.dart';

/// Where new memories come from: one choice over the three stored switches
/// (create a draft, have it written, save it without review).
enum MemoryAutomation {
  /// Nothing is suggested.
  off,

  /// Parts worth remembering are marked; the model is asked on a tap.
  ask,

  /// The model writes suggestions; each one waits for approval.
  suggest,

  /// Written and saved without review.
  automatic,

  /// Saved without review, but only written on a tap: possible with the
  /// switches under Advanced, not offered as a choice.
  custom;

  static const choices = [off, ask, suggest, automatic];

  static MemoryAutomation of(MemorySettingsDraft draft) {
    if (!draft.autoCreate) return off;
    if (draft.autoGenerate) return draft.autoApprove ? automatic : suggest;
    return draft.autoApprove ? custom : ask;
  }

  /// [off] leaves the other two switches alone: they still say what happens
  /// to a suggestion the user asks for by hand.
  void applyTo(MemorySettingsDraft draft) {
    switch (this) {
      case off:
        draft.autoCreate = false;
      case ask:
        draft
          ..autoCreate = true
          ..autoGenerate = false
          ..autoApprove = false;
      case suggest:
        draft
          ..autoCreate = true
          ..autoGenerate = true
          ..autoApprove = false;
      case automatic:
        draft
          ..autoCreate = true
          ..autoGenerate = true
          ..autoApprove = true;
      case custom:
        break;
    }
  }

  String get label => 'memory_automation_$name'.tr();
  String get description => 'memory_automation_${name}_desc'.tr();
}
