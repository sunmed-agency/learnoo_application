import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/course_content/domain/resume_position.dart';
import 'package:learnoo/features/course_content/presentation/widgets/capture_blocked_notice.dart';

void main() {
  group('resumePositionFor', () {
    test('carries on from where the student stopped', () {
      expect(
        resumePositionFor(
          savedSeconds: 754,
          durationSeconds: 1800,
          currentSeconds: 0,
        ),
        const Duration(seconds: 754),
      );
    });

    test('a few seconds in is not worth a jump', () {
      expect(
        resumePositionFor(
          savedSeconds: 6,
          durationSeconds: 1800,
          currentSeconds: 0,
        ),
        isNull,
      );
    });

    test('a lesson watched to the end starts over', () {
      expect(
        resumePositionFor(
          savedSeconds: 1790,
          durationSeconds: 1800,
          currentSeconds: 0,
        ),
        isNull,
      );
    });

    test('the student already moved the player', () {
      expect(
        resumePositionFor(
          savedSeconds: 754,
          durationSeconds: 1800,
          currentSeconds: 300,
        ),
        isNull,
      );
    });

    test('an unknown length still resumes', () {
      expect(
        resumePositionFor(
          savedSeconds: 754,
          durationSeconds: 0,
          currentSeconds: 2,
        ),
        const Duration(seconds: 754),
      );
    });
  });

  testWidgets('the capture notice shows only while capture is active', (
    tester,
  ) async {
    final active = ValueNotifier<bool>(false);
    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 360,
          height: 220,
          child: CaptureBlockedNotice(active: active),
        ),
      ),
    );
    expect(find.byKey(CaptureBlockedNotice.noticeKey), findsNothing);

    active.value = true;
    await tester.pump();
    expect(find.byKey(CaptureBlockedNotice.noticeKey), findsOneWidget);

    active.value = false;
    await tester.pump();
    expect(find.byKey(CaptureBlockedNotice.noticeKey), findsNothing);
  });
}
