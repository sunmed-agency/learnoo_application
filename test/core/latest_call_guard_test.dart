import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/utils/latest_call_guard.dart';

void main() {
  test('only the newest call stays current', () {
    final guard = LatestCallGuard();
    final first = guard.begin();
    expect(guard.isCurrent(first), isTrue);

    final second = guard.begin();
    expect(guard.isCurrent(first), isFalse);
    expect(guard.isCurrent(second), isTrue);
  });

  test('invalidate stops every call in flight', () {
    final guard = LatestCallGuard();
    final ticket = guard.begin();
    guard.invalidate();
    expect(guard.isCurrent(ticket), isFalse);
  });
}
