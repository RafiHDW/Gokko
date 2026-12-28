import 'dart:async';

import 'package:flutter/foundation.dart';

/// How a run of [AutoSyncScheduler] ended.
enum AutoSyncEnd {
  done,

  /// Something could not be done yet, see `AutoSyncResult.unfinished`.
  unfinished,

  /// Something else was running, or it was a bad moment. Not an error.
  busy,

  failed,

  /// Nothing to repeat until the user does something.
  stopped,
}

/// Decides when the automatic sync runs.
///
/// Shortly after the last of a series of changes, every so often to see
/// whether another device was there, at once when the app opens or is left.
/// After an error it waits, longer each time.
class AutoSyncScheduler {
  /// Runs one sync; [localChanges] when something here may have changed.
  final Future<AutoSyncEnd> Function({required bool localChanges}) sync;

  /// Whether the settings changed since the last call: nothing announces that.
  final bool Function() settingsChanged;

  final Duration quiet;
  final Duration longest;
  final Duration look;

  /// How often everything here is compared even though nothing said it
  /// changed. Pictures and plugins are files, which not every writer
  /// announces.
  final Duration compare;

  final DateTime Function() _time;

  AutoSyncScheduler({
    required this.sync,
    required this.settingsChanged,
    this.quiet = const Duration(seconds: 5),
    this.longest = const Duration(seconds: 45),
    this.look = const Duration(seconds: 45),
    this.compare = const Duration(minutes: 10),
    @visibleForTesting this._time = DateTime.now,
  });

  static const _busyWait = Duration(seconds: 3);
  static const _firstWait = Duration(seconds: 15);
  static const _longestWait = Duration(minutes: 10);

  Timer? _timer;
  Timer? _looking;
  DateTime? _firstChange;
  Future<void>? _running;
  bool _disposed = false;
  bool _started = false;

  /// Something here may differ from the cloud.
  bool _changed = false;
  int _failures = 0;
  DateTime? _compared;

  bool get isRunning => _running != null;

  /// Whether leaving now would leave something behind.
  bool get hasPending => _started && (_changed || isRunning);

  /// Starts looking after both sides, with a full comparison first: what
  /// changed while this was off left no trace.
  void start() {
    if (_disposed) return;
    _started = true;
    _changed = true;
    settingsChanged();
    _lookEvery();
    _run();
  }

  void stop() {
    _started = false;
    _timer?.cancel();
    _looking?.cancel();
    _timer = _looking = null;
    _firstChange = null;
    _failures = 0;
  }

  void dispose() {
    stop();
    _disposed = true;
  }

  /// The user asked for it. Completes when it is done.
  Future<void> now() async {
    if (_disposed) return;
    if (!_started) {
      _started = true;
      _lookEvery();
    }
    await _running;
    _changed = true;
    _failures = 0;
    _run();
    await _running;
  }

  /// Something that is synced was written here.
  void changed() {
    if (!_started) return;
    _changed = true;
    if (isRunning || _failures > 0) return;
    final first = _firstChange ??= _time();
    final left = longest - _time().difference(first);
    _after(left < quiet ? (left.isNegative ? Duration.zero : left) : quiet);
  }

  /// The app is in front again.
  void resumed() {
    if (!_started) return;
    _failures = 0;
    _lookEvery();
    _checkSettings();
    _run();
  }

  /// The app is left: other apps may be all that runs from here on, so what is
  /// waiting goes now. Completes once it is done.
  Future<void> left() async {
    if (!_started) return;
    _looking?.cancel();
    _looking = null;
    _checkSettings();
    await _running;
    if (_started && _changed) {
      _run();
      await _running;
    }
  }

  void _checkSettings() {
    final compared = _compared;
    if (settingsChanged() ||
        compared == null ||
        _time().difference(compared) >= compare) {
      _changed = true;
    }
  }

  void _lookEvery() {
    _looking?.cancel();
    _looking = Timer.periodic(look, (_) {
      if (isRunning || _failures > 0) return;
      _checkSettings();
      if (_timer == null) _run();
    });
  }

  void _after(Duration wait) {
    _timer?.cancel();
    _timer = Timer(wait, _run);
  }

  void _run() {
    if (!_started || isRunning) return;
    _timer?.cancel();
    _timer = null;
    _firstChange = null;
    final withChanges = _changed;
    // Whatever is written from here on counts for the next run.
    _changed = false;
    if (withChanges) _compared = _time();
    _running = _sync(withChanges).whenComplete(() => _running = null);
  }

  Future<void> _sync(bool withChanges) async {
    AutoSyncEnd end;
    try {
      end = await sync(localChanges: withChanges);
    } catch (e) {
      debugPrint('[auto sync] ${e.runtimeType}');
      end = AutoSyncEnd.failed;
    }
    if (!_started) return;
    switch (end) {
      case AutoSyncEnd.done:
        _failures = 0;
        if (_changed) {
          _firstChange = _time();
          _after(quiet);
        }
      case AutoSyncEnd.unfinished:
        _failures = 0;
        _changed = true;
        _after(quiet);
      case AutoSyncEnd.busy:
        _changed = _changed || withChanges;
        _after(_busyWait);
      case AutoSyncEnd.failed:
        _changed = _changed || withChanges;
        final wait = _firstWait * (1 << _failures.clamp(0, 6));
        _failures++;
        _after(wait > _longestWait ? _longestWait : wait);
      case AutoSyncEnd.stopped:
        stop();
    }
  }
}
