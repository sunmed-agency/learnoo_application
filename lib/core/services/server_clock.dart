/// The server's time as far as the app knows it.
///
/// Whether an exam has started or ended, a live session is on, or a lesson is
/// released was worked out with the phone's clock, so a phone set to the wrong
/// time showed the wrong state. The server sends its own time (`server_time`
/// in `/v1/app-config` and `/v1/student/home`); [sync] keeps the difference,
/// and every such rule asks [now] instead of `DateTime.now()`.
///
/// The server still decides access when an item is opened; this only keeps
/// what the app shows in line with it.
class ServerClock {
  ServerClock._();

  static Duration _offset = Duration.zero;

  /// How far the phone's clock is behind (+) or ahead (−) of the server's.
  static Duration get offset => _offset;

  /// Records the server's time from a response; ignores anything unreadable.
  static void sync(dynamic serverTime) {
    final parsed = serverTime == null ? null : DateTime.tryParse('$serverTime');
    if (parsed == null) return;
    _offset = parsed.difference(DateTime.now());
  }

  /// Now, by the server's clock.
  static DateTime now() => DateTime.now().add(_offset);
}
