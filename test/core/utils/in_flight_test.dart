import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/utils/in_flight.dart';

void main() {
  test('calls made together for the same key share one request', () async {
    final shared = KeyedInFlight<String, int>();
    final answer = Completer<int>();
    var started = 0;
    Future<int> task() {
      started++;
      return answer.future;
    }

    final a = shared.run('me', task);
    final b = shared.run('me', task);
    final c = shared.run('me', task);
    expect(started, 1);
    expect(shared.isRunning('me'), isTrue);

    answer.complete(7);
    expect(await Future.wait([a, b, c]), [7, 7, 7]);
    expect(shared.isRunning('me'), isFalse);
  });

  test('nothing is kept: the next call asks again', () async {
    final shared = KeyedInFlight<String, int>();
    var started = 0;
    Future<int> task() async => ++started;

    expect(await shared.run('me', task), 1);
    expect(await shared.run('me', task), 2);
  });

  test('different keys do not share', () async {
    final shared = KeyedInFlight<String, String>();
    final results = await Future.wait([
      shared.run('token-a', () async => 'a'),
      shared.run('token-b', () async => 'b'),
    ]);
    expect(results, ['a', 'b']);
  });

  test('an error reaches every caller and is not remembered', () async {
    final shared = KeyedInFlight<String, int>();
    final answer = Completer<int>();
    final a = shared.run('me', () => answer.future);
    final b = shared.run('me', () => answer.future);
    answer.completeError(StateError('offline'));
    await expectLater(a, throwsStateError);
    await expectLater(b, throwsStateError);
    expect(await shared.run('me', () async => 1), 1);
  });

  test('a task that throws at once is an error, not a crash', () async {
    final shared = KeyedInFlight<String, int>();
    await expectLater(
      shared.run('me', () => throw StateError('bad')),
      throwsStateError,
    );
    expect(shared.isRunning('me'), isFalse);
  });
}
