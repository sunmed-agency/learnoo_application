/// Shares one running request between callers that ask for the same thing at
/// the same moment.
///
/// Nothing is cached: once the request finishes (with an answer or an error)
/// the next call starts a new one. Callers that joined get the same answer or
/// the same error.
class KeyedInFlight<K, T> {
  final Map<K, Future<T>> _running = {};

  /// Runs [task] for [key], unless one is already running for it — then the
  /// running one is returned.
  Future<T> run(K key, Future<T> Function() task) {
    final running = _running[key];
    if (running != null) return running;
    late final Future<T> future;
    future = Future<T>.sync(task).whenComplete(() {
      if (identical(_running[key], future)) _running.remove(key);
    });
    _running[key] = future;
    return future;
  }

  /// Whether a request for [key] is running now.
  bool isRunning(K key) => _running.containsKey(key);
}
