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

  group('lesson row follows the server\'s watch_access_state', () {
    /// A row as the current server sends it: the state plus the old flags.
    Map<String, dynamic> row(
      String? state, {
      Object? maxViews,
      Object? currentViews,
      Object? videoStatus = 'ready',
      bool withPdf = false,
      Object? isActivated,
      Object? canWatch,
      Object? isFreePreviewAttachment,
      String? duration = '12:30',
    }) {
      final record = chapter(
        isActivated: isActivated,
        canWatch: canWatch,
        isFreePreviewAttachment: isFreePreviewAttachment,
        maxViews: maxViews,
        currentViews: currentViews,
        withPdf: withPdf,
        duration: duration,
      );
      final attrs = record['attributes'] as Map<String, dynamic>;
      if (state != null) attrs['watch_access_state'] = state;
      if (videoStatus != null) attrs['video_status'] = videoStatus;
      return record;
    }

    ChapterAccessSummary access(Map<String, dynamic> record) =>
        summarizeChapterAccess(record, courseLocked: true);

    test('available: the video opens, even when the old flags say locked', () {
      final a = access(row('available', isActivated: false, canWatch: false));
      expect(a.watchAccessState, 'available');
      expect(a.videoOpen, isTrue);
      expect(a.videoNotReady, isFalse);
      expect(a.needsActivation, isFalse);
    });

    test('activation_required: locked, even when the old flags say open', () {
      final a = access(
        row('activation_required', isActivated: true, canWatch: true),
      );
      expect(a.hasVideo, isTrue);
      expect(a.videoOpen, isFalse);
      expect(a.videoLocked, isTrue);
      expect(a.needsActivation, isTrue);
    });

    test('video_not_ready: no video button and nothing to activate', () {
      final a = access(
        row('video_not_ready', videoStatus: 'processing', isActivated: true),
      );
      expect(a.hasVideo, isTrue);
      expect(a.videoOpen, isFalse);
      expect(a.videoNotReady, isTrue);
      expect(a.needsActivation, isFalse);
    });

    test('view_limit_reached: exhausted whatever the count says', () {
      final a = access(
        row('view_limit_reached', maxViews: 5, currentViews: 1),
      );
      expect(a.viewsExhausted, isTrue);
      expect(a.videoOpen, isFalse);
      expect(a.needsActivation, isTrue);
    });

    test('available with the count at the limit is exhausted from the list', () {
      // The server keeps the opening that used the last view playing; from
      // the list any opening is a new one (the website's rule).
      expect(
        access(row('available', maxViews: 3, currentViews: 3)).viewsExhausted,
        isTrue,
      );
      expect(
        access(row('available', maxViews: 3, currentViews: 2)).viewsExhausted,
        isFalse,
      );
      // No limit: never exhausted.
      expect(
        access(row('available', currentViews: 40)).viewsExhausted,
        isFalse,
      );
      // Another state with a full count is that state, not "exhausted".
      expect(
        access(
          row('activation_required', maxViews: 3, currentViews: 3),
        ).viewsExhausted,
        isFalse,
      );
    });

    test('without the field the old flags still decide', () {
      final open = access(row(null, videoStatus: null, isActivated: true));
      expect(open.watchAccessState, isNull);
      expect(open.videoOpen, isFalse, reason: 'activated but no video URL');
      final playable = summarizeChapterAccess(
        chapter(
          isActivated: true,
          video: 'https://api.learnoo.app/storage/v.mp4',
        ),
        courseLocked: true,
      );
      expect(playable.videoOpen, isTrue);
      final locked = summarizeChapterAccess(
        chapter(duration: '10:00'),
        courseLocked: true,
      );
      expect(locked.videoLocked, isTrue);
      expect(
        summarizeChapterAccess(
          chapter(isActivated: true, maxViews: 2, currentViews: 2),
          courseLocked: true,
        ).viewsExhausted,
        isTrue,
      );
    });

    test('video_status "none" is a PDF-only lesson; any other has a video', () {
      final pdfOnly = access(
        row(
          'available',
          videoStatus: 'none',
          withPdf: true,
          isFreePreviewAttachment: true,
          duration: '10:00',
        ),
      );
      expect(pdfOnly.hasVideo, isFalse);
      expect(pdfOnly.isPdfOnly, isTrue);
      expect(pdfOnly.pdfOpen, isTrue);

      final withheld = access(
        row('activation_required', videoStatus: 'ready', duration: null),
      );
      expect(withheld.hasVideo, isTrue);
    });

    group('row tags', () {
      List<ChapterRowTag> tags(
        Map<String, dynamic> record, {
        bool hasExam = false,
      }) => chapterRowTags(
        access(record),
        maxViews: chapterMaxViews(record),
        hasExam: hasExam,
      );

      test('views badge: "{current} / {max}" with a limit, else unlimited', () {
        expect(tags(row('available', maxViews: 5, currentViews: 2)), [
          ChapterRowTag.viewsUsage,
          ChapterRowTag.videoWatch,
        ]);
        expect(tags(row('available')), [
          ChapterRowTag.viewsUnlimited,
          ChapterRowTag.videoWatch,
        ]);
        expect(tags(row('available', maxViews: 0, currentViews: 9)), [
          ChapterRowTag.viewsUnlimited,
          ChapterRowTag.videoWatch,
        ]);
      });

      test('has exam', () {
        expect(tags(row('available'), hasExam: true), [
          ChapterRowTag.viewsUnlimited,
          ChapterRowTag.hasExam,
          ChapterRowTag.videoWatch,
        ]);
      });

      test('video not ready replaces the video state; the PDF keeps its own', () {
        expect(
          tags(
            row(
              'video_not_ready',
              videoStatus: 'processing',
              withPdf: true,
              isActivated: true,
            ),
          ),
          [
            ChapterRowTag.viewsUnlimited,
            ChapterRowTag.videoNotReady,
            ChapterRowTag.pdfOpen,
          ],
        );
      });

      test('activation required', () {
        expect(tags(row('activation_required', withPdf: true)), [
          ChapterRowTag.viewsUnlimited,
          ChapterRowTag.videoLocked,
          ChapterRowTag.pdfLocked,
        ]);
      });

      test('views exhausted shows only that state', () {
        expect(
          tags(
            row(
              'view_limit_reached',
              maxViews: 3,
              currentViews: 3,
              withPdf: true,
            ),
            hasExam: true,
          ),
          [
            ChapterRowTag.viewsUsage,
            ChapterRowTag.hasExam,
            ChapterRowTag.viewsExhausted,
          ],
        );
      });

      test('a PDF-only lesson has no views badge', () {
        expect(
          tags(
            row(
              'available',
              videoStatus: 'none',
              withPdf: true,
              isFreePreviewAttachment: true,
            ),
          ),
          [ChapterRowTag.pdfOpen],
        );
      });
    });

    test('lessons with an exam come from the exams\' chapter_id', () {
      expect(chapterIdsWithExams([7, null, '12', 0, 7, '', 'x']), {'7', '12'});
      expect(chapterIdsWithExams(const []), isEmpty);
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

  group('live session lessons', () {
    Map<String, dynamic> lesson(String recording) => {
          'id': '9',
          'attributes': {
            'type': 'live',
            'title': 'Live',
            'live': {'id': '146', 'status': 'live', 'recording': recording},
          },
        };

    test('a live lesson opens its session until the recording is its video', () {
      expect(chapterLiveInfo(lesson('none'))?['id'], '146');
      expect(chapterIsLiveSession(lesson('none')), isTrue);
      expect(chapterIsLiveSession(lesson('preparing')), isTrue);
      expect(chapterIsLiveSession(lesson('ready')), isFalse);
    });

    test('other lessons are not live', () {
      final normal = {'id': '1', 'attributes': {'type': 'chapter', 'title': 'x'}};
      expect(chapterLiveInfo(normal), isNull);
      expect(chapterIsLiveSession(normal), isFalse);
    });
  });

}
