import 'dart:async';

/// Connects an open editor to the stored item it edits, which sync, a plugin
/// or another screen may change or delete at any time.
///
/// Saves run one after another. Each writes only what the user changed since
/// the one before, on top of the latest stored item. Changes made elsewhere are
/// shown in the editor once the user has nothing unsaved.
///
/// The editor keeps the text. The session compares snapshots of it, so
/// [current] must return an independent copy.
class EditSession<T extends Object> {
  EditSession({
    T? stored,
    required this.current,
    required this.viewOf,
    required this.show,
    required this.isOpen,
    required this.apply,
    required this.create,
    required this.change,
    required this.onDeleted,
  }) : _stored = stored,
       _synced = stored == null ? null : current();

  /// The item as the editor shows it now.
  final T Function() current;

  /// How [current] would return a stored item that is on screen unedited.
  final T Function(T stored) viewOf;

  /// Puts a stored item on screen.
  final void Function(T stored) show;

  /// Whether the editor is still on screen. A save may finish after it closed.
  final bool Function() isOpen;

  final T Function(T stored, {required T before, required T after}) apply;

  /// Stores an item that does not exist yet.
  final Future<T> Function(T item) create;

  /// Changes the stored item in one step. Null when it no longer exists.
  final Future<T?> Function(T Function(T latest) change) change;

  /// Called when there are edits for an item that has been deleted, with the
  /// item as it would have been saved. Returns the new item it was kept as, or
  /// null when the user let it go.
  final Future<T?> Function(T edited) onDeleted;

  T? _stored;

  /// What the editor showed at the last save, or when it last matched the
  /// stored item. Null while a new item has not been saved.
  T? _synced;

  /// Set after a failed save: the next one starts from here, to carry the
  /// edits that were not written.
  T? _unwrittenFrom;

  Future<bool> _last = Future.value(true);
  int _running = 0;
  bool _closed = false;

  /// The item as last read or written, with the fields the editor does not
  /// show. Null for a new item that has not been saved.
  T? get stored => _stored;

  T? get synced => _synced;

  /// Completes when every save so far has finished, whether or not it worked.
  Future<void> get settled => _last.then((_) {}, onError: (_, _) {});

  /// The stored item with the edits on screen.
  T get edited {
    final stored = _stored;
    final from = _unwrittenFrom ?? _synced;
    return stored == null || from == null
        ? current()
        : apply(stored, before: from, after: current());
  }

  /// Writes what changed since the last save. [force] writes even when nothing
  /// did, for a change the item itself does not show, such as a new picture
  /// under the same file name.
  ///
  /// Returns false when the edits were not kept because the item is gone.
  /// Throws when writing failed; the next save then tries again.
  Future<bool> save({bool force = false}) {
    if (_closed) return Future.value(false);
    final local = current();
    final before = _synced;
    if (!force && _unwrittenFrom == null && local == before) return _last;
    _synced = local;
    _running++;
    final previous = settled;
    return _last = () async {
      await previous;
      try {
        return await _write(local, before);
      } finally {
        _running--;
      }
    }();
  }

  Future<bool> _write(T local, T? before) async {
    if (_closed) return false;
    final stored = _stored;
    final from = _unwrittenFrom ?? before;
    T? result;
    try {
      if (stored == null || from == null) {
        result = await create(local);
      } else {
        result = await change(
          (latest) => apply(latest, before: from, after: local),
        );
        if (result == null) {
          if (_closed) return false;
          result = await onDeleted(apply(stored, before: from, after: local));
        }
      }
    } catch (_) {
      _unwrittenFrom = from;
      rethrow;
    }
    _unwrittenFrom = null;
    if (result == null) return false;
    _stored = result;
    if (_running == 1 && isOpen() && current() == local) _showIfNew(result);
    return true;
  }

  /// Shows what [load] finds when it was changed elsewhere. Does nothing while
  /// there are unsaved edits: saving those brings the two together.
  Future<void> refresh(Future<T?> Function() load) async {
    if (!_idle) return;
    final latest = await load();
    if (latest == null || !_idle) return;
    _stored = latest;
    _showIfNew(latest);
  }

  bool get _idle =>
      !_closed &&
      _running == 0 &&
      _synced != null &&
      _unwrittenFrom == null &&
      isOpen() &&
      current() == _synced;

  void _showIfNew(T stored) {
    if (viewOf(stored) == current()) return;
    show(stored);
    _synced = current();
  }

  /// Drops every edit from now on: the user deleted the item from the editor.
  void close() => _closed = true;
}
