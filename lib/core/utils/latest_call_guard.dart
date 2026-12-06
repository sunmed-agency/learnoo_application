/// Lets only the most recent of several overlapping async calls carry on.
///
/// A call takes a ticket with [begin] and, after each `await`, checks
/// [isCurrent]; a newer [begin] (or [invalidate]) makes every older ticket
/// stale, so the older call stops instead of finishing work that was replaced.
class LatestCallGuard {
  int _latest = 0;

  /// Starts a call and makes every earlier one stale.
  int begin() => ++_latest;

  /// Whether [ticket] still belongs to the most recent call.
  bool isCurrent(int ticket) => ticket == _latest;

  /// Makes every call in flight stale without starting a new one.
  void invalidate() => _latest++;
}
