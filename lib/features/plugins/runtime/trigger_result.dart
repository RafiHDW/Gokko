import 'trigger_mode.dart';

/// Result of a JS-side `glaze.triggerGeneration(...)` call as resolved by
/// GenerationDispatcher. Serialized back to the bridge as a plain map.
sealed class TriggerResult {
  const TriggerResult();
}

class TriggerAccepted extends TriggerResult {
  const TriggerAccepted({required this.mode, this.reason});

  final TriggerMode mode;
  final String? reason;
}

class TriggerBusy extends TriggerResult {
  const TriggerBusy({required this.busyKind, required this.mode});

  /// Either `'chat'` or `'memory_draft'`.
  final String busyKind;
  final TriggerMode mode;
}

class TriggerNoSession extends TriggerResult {
  const TriggerNoSession({required this.mode});

  final TriggerMode mode;
}

class TriggerError extends TriggerResult {
  const TriggerError({required this.message, required this.mode});

  final String message;

  final TriggerMode mode;
}
