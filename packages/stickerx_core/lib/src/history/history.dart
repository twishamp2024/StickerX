/// Snapshot-based undo/redo for immutable state.
///
/// Because documents are immutable and share unchanged layers structurally,
/// each snapshot costs only the changed objects. Rapid edits (slider drags)
/// can be merged with [coalesceKey] so one gesture is one undo step.
class History<T> {
  History(T initial, {this.limit = 200}) : _present = initial;

  final int limit;
  final _past = <T>[];
  final _future = <T>[];
  T _present;
  String? _lastKey;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);

  T get present => _present;
  bool get canUndo => _past.isNotEmpty;
  bool get canRedo => _future.isNotEmpty;

  /// Records a new state. Consecutive pushes with the same non-null
  /// [coalesceKey] within [window] replace the present instead of adding a
  /// step.
  void push(T next,
      {String? coalesceKey, Duration window = const Duration(milliseconds: 800)}) {
    final now = DateTime.now();
    final merge = coalesceKey != null &&
        coalesceKey == _lastKey &&
        now.difference(_lastAt) < window &&
        _past.isNotEmpty;
    if (!merge) {
      _past.add(_present);
      if (_past.length > limit) _past.removeAt(0);
    }
    _present = next;
    _future.clear();
    _lastKey = coalesceKey;
    _lastAt = now;
  }

  T? undo() {
    if (!canUndo) return null;
    _future.add(_present);
    _present = _past.removeLast();
    _lastKey = null;
    return _present;
  }

  T? redo() {
    if (!canRedo) return null;
    _past.add(_present);
    _present = _future.removeLast();
    _lastKey = null;
    return _present;
  }

  /// Replaces the present without creating an undo step (e.g. after save).
  void replacePresent(T value) => _present = value;
}
