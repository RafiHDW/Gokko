import 'dart:async';

/// Writes a form's changes as they are made: shortly after the last one, and
/// one write after another.
///
/// [write] reads the form itself, so changes made while it waits go along with
/// the rest. After a failed write the next change, or [flush], tries again.
class Autosave {
  Autosave({
    required this.write,
    required this.onError,
    this.delay = const Duration(milliseconds: 400),
  });

  final Future<void> Function() write;
  final void Function(Object error) onError;
  final Duration delay;

  Timer? _timer;
  bool _pending = false;
  Future<void> _last = Future.value();

  void changed() {
    _pending = true;
    _timer?.cancel();
    _timer = Timer(delay, flush);
  }

  /// Writes what is waiting. Completes when nothing is being written, whether
  /// or not it worked. Call it before the form closes.
  Future<void> flush() {
    _timer?.cancel();
    if (!_pending) return _last;
    _pending = false;
    return _last = _last.then((_) async {
      try {
        await write();
      } catch (error) {
        _pending = true;
        onError(error);
      }
    });
  }

  void dispose() => _timer?.cancel();
}
