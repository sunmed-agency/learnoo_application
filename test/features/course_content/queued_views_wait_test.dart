import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/course_content/domain/queued_views_wait.dart';

void main() {
  test('with a connection the server gets the usual 8 seconds', () {
    expect(
      queuedViewsDeliveryWait(hasConnection: true),
      const Duration(seconds: 8),
    );
  });

  test('offline there is no wait before the downloaded lesson opens', () {
    expect(queuedViewsDeliveryWait(hasConnection: false), Duration.zero);
  });
}
