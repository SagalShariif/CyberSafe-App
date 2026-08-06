import 'package:flutter/foundation.dart';

/// Per-call stage timing for private calls only.
class CallTiming {
  CallTiming._();

  static final Map<String, Stopwatch> _watches = {};
  static final Map<String, int> _lastMs = {};
  static final Map<String, DateTime> _createdAt = {};

  /// Start once per callId. Subsequent calls only [mark].
  static void ensureStarted(
    String callId,
    String stage, {
    DateTime? createdAt,
  }) {
    final id = callId.trim();
    if (id.isEmpty || id == 'none') return;
    if (createdAt != null) {
      _createdAt.putIfAbsent(id, () => createdAt);
    }
    if (_watches.containsKey(id)) {
      mark(id, stage, createdAt: createdAt);
      return;
    }
    _watches[id] = Stopwatch()..start();
    _lastMs[id] = 0;
    mark(id, stage, createdAt: createdAt);
  }

  static void start(String callId, String stage, {DateTime? createdAt}) {
    final id = callId.trim();
    if (id.isEmpty) return;
    if (createdAt != null) {
      _createdAt[id] = createdAt;
    }
    if (_watches.containsKey(id)) {
      mark(id, stage, createdAt: createdAt);
      return;
    }
    _watches[id] = Stopwatch()..start();
    _lastMs[id] = 0;
    mark(id, stage, createdAt: createdAt);
  }

  static void mark(String callId, String stage, {DateTime? createdAt}) {
    final id = callId.trim();
    if (id.isEmpty || id == 'none') return;
    if (createdAt != null) {
      _createdAt.putIfAbsent(id, () => createdAt);
    }
    final sw = _watches.putIfAbsent(id, () => Stopwatch()..start());
    final ms = sw.elapsedMilliseconds;
    final prev = _lastMs[id] ?? 0;
    final delta = ms - prev;
    _lastMs[id] = ms;
    final created = _createdAt[id] ?? createdAt;
    final sinceCreated = created != null
        ? DateTime.now().difference(created).inMilliseconds
        : null;
    debugPrint(
      'CALL TIMING callId=$id stage=$stage '
      'elapsedMs=$ms deltaMs=$delta'
      '${sinceCreated != null ? ' sinceCreatedMs=$sinceCreated' : ''}',
    );
  }

  static void clear(String callId) {
    final id = callId.trim();
    _watches.remove(id);
    _lastMs.remove(id);
    _createdAt.remove(id);
  }
}
