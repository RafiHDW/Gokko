/// Runs the memory panel's changes to its book one after another.
///
/// Each one is a transaction of its own in `MemoryBookRepo`, so what else
/// writes the book (draft generation, a deleted message) is never overwritten.
class MemoryBookWriteQueue {
  Future<void> _tail = Future<void>.value();

  Future<void> run(Future<void> Function() operation) {
    final previous = _tail;
    final next = () async {
      await previous;
      await operation();
    }();
    // One failed write must not poison the ones queued after it.
    _tail = next.then<void>((_) {}, onError: (_, _) {});
    return next;
  }
}
