import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/course_content/domain/chapter_access.dart';

/// Chapter record shaped like the course payload's `lectures[].chapters[]`.
Map<String, dynamic> chapter({
  Object? isActivated,
  Object? isFreePreview,
  Object? isFreePreviewAttachment,
  Object? canWatch,
  Object? isLocked = true,
  String? video,
  String? duration,
  bool withPdf = false,
  Object? maxViews,
  Object? currentViews,
}) {
  return {
    'id': '7',
    'attributes': {
      'title': 'Part',
      'is_locked': ?isLocked,
      'is_activated': ?isActivated,
      'is_free_preview': ?isFreePreview,
      'is_free_preview_attachment': ?isFreePreviewAttachment,
      'can_watch': ?canWatch,
      'video': video ?? 'https://api.learnoo.app/storage',
      'duration': ?duration,
      'max_views': ?maxViews,
      'current_user_views': ?currentViews,
      'attachments': withPdf
          ? [
              {
                'id': '1',
                'attributes': {
                  'name': 'file 1',
                  'extension': 'pdf',
                  'path': '/storage/chapters/file1.pdf',
                  // The API marks the attachment locked too; the web ignores it.
                  'is_locked': true,
                },
              },
            ]
          : <dynamic>[],
    },
  };
}

void main() {
  group('coercePreviewFlag (port of the web helper)', () {
    test('explicit forms', () {
      for (final v in [true, 1, '1', 'true', 'TRUE', ' yes ']) {
        expect(coercePreviewFlag(v), isTrue, reason: '$v');
      }
      for (final v in [false, 0, '0', 'false', 'no', '', null]) {
        expect(coercePreviewFlag(v), isFalse, reason: '$v');
      }
    });

    test('falls back to JavaScript Boolean()', () {
      expect(coercePreviewFlag(2), isTrue);
      expect(coercePreviewFlag('on'), isTrue);
      expect(coercePreviewFlag(double.nan), isFalse);
    });
  });

  group('web rule: preview flags are independent', () {
    test('is_free_preview unlocks the video only', () {
      final ch = chapter(isFreePreview: 1);
      expect(isChapterVideoPlayable(ch, courseLocked: true), isTrue);
      expect(chapterVideoRequiresActivation(ch, courseLocked: true), isFalse);
      expect(isChapterPdfVisible(ch, courseLocked: true), isFalse);
      expect(chapterPdfRequiresActivation(ch, courseLocked: true), isTrue);
    });

    test('is_free_preview_attachment unlocks the PDF only', () {
      final ch = chapter(isFreePreviewAttachment: '1');
      expect(isChapterVideoPlayable(ch, courseLocked: true), isFalse);
      expect(isChapterPdfVisible(ch, courseLocked: true), isTrue);
      expect(chapterPdfRequiresActivation(ch, courseLocked: true), isFalse);
    });

    test('activation or an unlocked course unlocks both', () {
      final activated = chapter(isActivated: true);
      expect(isChapterVideoPlayable(activated, courseLocked: true), isTrue);
      expect(isChapterPdfVisible(activated, courseLocked: true), isTrue);

      final inUnlockedCourse = chapter();
      expect(
        isChapterVideoPlayable(inUnlockedCourse, courseLocked: false),
        isTrue,
      );
      expect(isChapterPdfVisible(inUnlockedCourse, courseLocked: false), isTrue);
    });

    test('is_locked on its own never decides', () {
      final ch = chapter(isLocked: false);
      expect(isChapterFullyUnlocked(ch, courseLocked: true), isFalse);
      expect(isChapterPdfVisible(ch, courseLocked: true), isFalse);
    });

    test('can_watch only counts when explicitly true', () {
      expect(
        isChapterVideoPlayable(chapter(canWatch: 'true'), courseLocked: true),
        isTrue,
      );
      expect(
        isChapterVideoPlayable(chapter(canWatch: 'yes'), courseLocked: true),
        isFalse,
      );
    });
  });

  group('client cases (#9 / #19)', () {
    test('(a) video + PDF both locked: listed as video + PDF, both locked', () {
      // The API withholds the stream URL, but the duration shows a video.
      final ch = chapter(duration: '03:27', withPdf: true);
      final access = summarizeChapterAccess(ch, courseLocked: true);
      expect(access.hasVideo, isTrue);
      expect(access.hasPdf, isTrue);
      expect(access.isPdfOnly, isFalse);
      expect(access.videoLocked, isTrue);
      expect(access.pdfLocked, isTrue);
      expect(access.needsActivation, isTrue);
      expect(chapterIsPdfOnly(ch, courseLocked: true), isFalse);
    });

    test('(b) PDF-only chapter with a free PDF opens', () {
      final ch = chapter(isFreePreviewAttachment: true, withPdf: true);
      final access = summarizeChapterAccess(ch, courseLocked: true);
      expect(access.isPdfOnly, isTrue);
      expect(access.pdfOpen, isTrue);
      expect(access.needsActivation, isFalse);
      expect(canOpenChapterPdf(ch, courseLocked: true), isTrue);
    });

    test('(c) locked video + free PDF: PDF opens, video stays locked', () {
      final ch = chapter(
        isFreePreviewAttachment: 1,
        duration: '1:02:03',
        withPdf: true,
      );
      final access = summarizeChapterAccess(ch, courseLocked: true);
      expect(access.hasVideo, isTrue);
      expect(access.videoOpen, isFalse);
      expect(access.pdfOpen, isTrue);
      expect(access.needsActivation, isTrue);
    });

    test('free video + locked PDF', () {
      final ch = chapter(
        isFreePreview: true,
        video: 'https://api.learnoo.app/storage/v.mp4',
        withPdf: true,
      );
      final access = summarizeChapterAccess(ch, courseLocked: true);
      expect(access.videoOpen, isTrue);
      expect(access.pdfOpen, isFalse);
    });

    test('views exhausted blocks both, like the web re-activate branch', () {
      final ch = chapter(
        isActivated: true,
        withPdf: true,
        maxViews: '3',
        currentViews: 3,
      );
      final access = summarizeChapterAccess(ch, courseLocked: true);
      expect(access.viewsExhausted, isTrue);
      expect(access.videoOpen, isFalse);
      expect(access.pdfOpen, isFalse);
      expect(canOpenChapterPdf(ch, courseLocked: true), isFalse);
    });
  });

  group('chapterHasVideo', () {
    test('a playable chapter without a URL has no video', () {
      final ch = chapter(isActivated: true, duration: '05:00', withPdf: true);
      expect(chapterHasVideo(ch, courseLocked: true), isFalse);
      expect(chapterIsPdfOnly(ch, courseLocked: true), isTrue);
    });

    test('a locked chapter with a zero / missing duration is PDF-only', () {
      for (final d in [null, '', '00:00', '0', '--:--']) {
        final ch = chapter(duration: d, withPdf: true);
        expect(chapterHasVideo(ch, courseLocked: true), isFalse, reason: d);
      }
    });

    test('a real stream URL always counts', () {
      final ch = chapter(video: '/storage/chapters/v.mp4');
      expect(chapterHasVideo(ch, courseLocked: false), isTrue);
    });
  });

  test('chapterDurationSeconds parses the dashboard formats', () {
    expect(chapterDurationSeconds(chapter(duration: '3:27')), 207);
    expect(chapterDurationSeconds(chapter(duration: '01:00:05')), 3605);
    expect(chapterDurationSeconds(chapter(duration: '90')), 90);
    expect(chapterDurationSeconds(chapter(duration: 'abc')), 0);
  });

  test('chapterFirstPdfPath mirrors getFirstPdfUrl', () {
    expect(
      chapterFirstPdfPath(chapter(withPdf: true)),
      '/storage/chapters/file1.pdf',
    );
    expect(chapterFirstPdfPath(chapter()), isNull);
  });

  group('hidden lessons (port of isChapterHiddenFromStudent)', () {
    Map<String, dynamic> lesson(Map<String, dynamic> attributes) => {
      'id': '1',
      'attributes': attributes,
    };
    bool hidden(Map<String, dynamic> attributes, {DateTime? now}) =>
        isChapterHiddenFromStudent(lesson(attributes), now: now);

    // The website's test cases, in the same order.
    test('a chapter the server marks not published is hidden', () {
      expect(hidden({'watch_access_state': 'not_published'}), isTrue);
      expect(hidden({'watch_access_state': 'available'}), isFalse);
    });

    test('falls back to the schedule when there is no access state', () {
      final future = DateTime.now()
          .add(const Duration(days: 1))
          .toUtc()
          .toIso8601String();
      final past = DateTime.now()
          .subtract(const Duration(days: 1))
          .toUtc()
          .toIso8601String();

      expect(hidden({'schedule': future}), isTrue);
      expect(hidden({'schedule': past}), isFalse);
      // `YYYY-MM-DD HH:mm:ss` must be understood.
      expect(hidden({'schedule_start': '2999-01-01 08:00:00'}), isTrue);
      expect(hidden({'schedule': null}), isFalse);
    });

    // The rest of the website's rule, line by line.
    test('a lesson outside its schedule is hidden', () {
      expect(hidden({'watch_access_state': 'outside_schedule'}), isTrue);
      // The server's word wins over dates that look fine.
      expect(
        hidden({
          'watch_access_state': 'outside_schedule',
          'schedule': '2000-01-01 00:00:00',
        }),
        isTrue,
      );
    });

    test('states that are shown, locked or not, do not hide the lesson', () {
      for (final state in [
        'available',
        'activation_required',
        'video_not_ready',
        'view_limit_reached',
      ]) {
        expect(hidden({'watch_access_state': state}), isFalse, reason: state);
      }
    });

    final now = DateTime(2026, 6, 15, 12);

    test('schedule_end closes the lesson at that very moment', () {
      expect(hidden({'schedule_end': '2026-06-15 11:59:59'}, now: now), isTrue);
      expect(hidden({'schedule_end': '2026-06-15 12:00:00'}, now: now), isTrue);
      expect(hidden({'schedule_end': '2026-06-15 12:00:01'}, now: now), isFalse);
    });

    test('the start opens the lesson at that very moment', () {
      expect(hidden({'schedule': '2026-06-15 12:00:00'}, now: now), isFalse);
      expect(hidden({'schedule': '2026-06-15 12:00:01'}, now: now), isTrue);
      expect(
        hidden({'schedule_start': '2026-06-15 12:00:01'}, now: now),
        isTrue,
      );
    });

    test('inside a window it shows; schedule wins over schedule_start', () {
      expect(
        hidden({
          'schedule_start': '2026-06-01 00:00:00',
          'schedule_end': '2026-06-30 00:00:00',
        }, now: now),
        isFalse,
      );
      expect(
        hidden({
          'schedule': '2026-06-01 00:00:00',
          'schedule_start': '2999-01-01 00:00:00',
        }, now: now),
        isFalse,
      );
    });

    test('empty or unreadable dates never hide a lesson', () {
      expect(hidden({}), isFalse);
      expect(hidden({'schedule': '', 'schedule_end': ''}), isFalse);
      expect(hidden({'schedule': 'soon', 'schedule_end': 'later'}), isFalse);
      expect(hidden({'schedule_end': null}), isFalse);
    });

    test('the lectures list leaves hidden lessons out', () {
      final lecture = {
        'attributes': {
          'chapters': [
            lesson({'title': 'shown'}),
            lesson({'title': 'a', 'watch_access_state': 'not_published'}),
            lesson({'title': 'b', 'watch_access_state': 'outside_schedule'}),
            lesson({'title': 'c', 'schedule_start': '2999-01-01 08:00:00'}),
            lesson({'title': 'd', 'schedule_end': '2000-01-01 08:00:00'}),
            lesson({'title': 'locked', 'watch_access_state': 'activation_required'}),
          ],
        },
      };
      final titles = studentVisibleChapters(
        lecture,
      ).map((c) => (c as Map)['attributes']['title']).toList();
      expect(titles, ['shown', 'locked']);
    });
  });

  group('a missing view limit is unlimited, never 5', () {
    test('missing, null, 0 and junk all mean no limit', () {
      for (final v in [null, 0, '0', '', 'abc', -3, 0.0]) {
        expect(normalizedMaxViews(v), 0, reason: '$v');
      }
      expect(normalizedMaxViews(3), 3);
      expect(normalizedMaxViews('7'), 7);
    });

    test('no limit never reads as used up, whatever the count', () {
      expect(viewLimitReached(currentViews: 99, maxViews: 0), isFalse);
      expect(viewLimitReached(currentViews: 5, maxViews: 5), isTrue);
      expect(viewLimitReached(currentViews: 4, maxViews: 5), isFalse);
    });

    test('a chapter without max_views is not exhausted after many views', () {
      expect(chapterMaxViews(chapter(currentViews: 12)), isNull);
      expect(chapterViewsExhausted(chapter(currentViews: 12)), isFalse);
      expect(
        chapterViewsExhausted(chapter(currentViews: 12, maxViews: 0)),
        isFalse,
      );
      final access = summarizeChapterAccess(
        chapter(
          isActivated: true,
          video: 'https://api.learnoo.app/storage/v.mp4',
          currentViews: 12,
        ),
        courseLocked: true,
      );
      expect(access.viewsExhausted, isFalse);
      expect(access.videoOpen, isTrue);
    });
  });

  group('canOpenChapterPdfFlags', () {
    test('free attachment on a locked course opens', () {
      expect(
        canOpenChapterPdfFlags(
          courseLocked: true,
          chapterIsActivated: false,
          chapterIsFreePreviewAttachment: true,
        ),
        isTrue,
      );
    });

    test('maxViews 0 means unlimited', () {
      expect(
        canOpenChapterPdfFlags(
          courseLocked: false,
          chapterIsActivated: false,
          chapterIsFreePreviewAttachment: false,
          currentViews: 10,
        ),
        isTrue,
      );
    });

    test('locked course, nothing free, is blocked', () {
      expect(
        canOpenChapterPdfFlags(
          courseLocked: true,
          chapterIsActivated: false,
          chapterIsFreePreviewAttachment: false,
        ),
        isFalse,
      );
    });
  });
}
