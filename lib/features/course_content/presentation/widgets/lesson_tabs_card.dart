import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';

import '../../../../core/utils/coerce.dart';
import '../../../../core/utils/media_url.dart';
import '../../data/lecture_repository.dart';
import '../../domain/chapter_access.dart';
import '../screens/pdf_reviewer_screen.dart';

/// The platform's card under the video (`ChapterWatchView`): two tabs,
/// "Lessons" with the lecture's lessons (the current one marked "playing")
/// and "Discussions" with the latest questions and a button to all of them.
class LessonTabsCard extends StatefulWidget {
  const LessonTabsCard({
    super.key,
    required this.lectureId,
    required this.currentChapterId,
    required this.courseLocked,
    required this.discussions,
    required this.onOpenDiscussions,
    required this.onOpenLesson,
  });

  final String lectureId;
  final String currentChapterId;
  final bool courseLocked;
  final List<dynamic> discussions;
  final VoidCallback onOpenDiscussions;

  /// Opens another lesson of the lecture whose video the student may watch.
  final void Function(dynamic chapter) onOpenLesson;

  @override
  State<LessonTabsCard> createState() => _LessonTabsCardState();
}

class _LessonTabsCardState extends State<LessonTabsCard> {
  static const _blue = Color(0xFF3451E5);
  int _tab = 0;
  List<dynamic>? _lessons;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.lectureId.isEmpty) {
      setState(() => _lessons = const []);
      return;
    }
    try {
      final result = await LectureRepository().getLectureById(widget.lectureId);
      if (!mounted) return;
      if (result['success'] == true) {
        setState(() {
          _lessons = studentVisibleChapters(result['data']);
          _failed = false;
        });
      } else {
        setState(() => _failed = true);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Opens the first PDF of a PDF-only lesson in the app's reader.
  void _openLessonPdf(dynamic chapter, String title) {
    final pdfs = chapterPdfAttachments(chapter);
    final first = pdfs.isEmpty ? null : pdfs.first;
    final attrs = first is Map
        ? (first['attributes'] is Map ? first['attributes'] as Map : first)
        : const <String, dynamic>{};
    final url = resolveMediaUrl(attrs['path']);
    if (url == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('course.no_pdf_available'.tr())),
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PdfReviewerScreen(
          pdfUrl: url,
          title: coerceString(attrs['name']) ?? title,
        ),
      ),
    );
  }

  String _idOf(dynamic chapter) =>
      chapter is Map ? (chapter['id'] ?? '').toString() : '';

  List<dynamic> get _rootDiscussions => widget.discussions.where((d) {
    final attrs = d is Map ? d['attributes'] : null;
    final parent = attrs is Map ? attrs['parent_id'] : null;
    return parent == null ||
        parent.toString().isEmpty ||
        parent.toString() == '0';
  }).toList();

  @override
  Widget build(BuildContext context) {
    final lessons = _lessons ?? const [];
    final index = lessons.indexWhere(
      (c) => _idOf(c) == widget.currentChapterId,
    );
    final lessonsLabel = lessons.isEmpty
        ? 'course.lessons_tab'.tr()
        : '${'course.lessons_tab'.tr()} ${index < 0 ? '' : '${index + 1}/'}${lessons.length}';
    final discussionCount = _rootDiscussions.length;

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE5E9F8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _tabButton(0, FontAwesomeIcons.layerGroup, lessonsLabel),
              _tabButton(
                1,
                FontAwesomeIcons.comments,
                discussionCount > 0
                    ? 'course.discussions_with_count'.tr(
                        args: ['$discussionCount'],
                      )
                    : 'course.discussions'.tr(),
              ),
            ],
          ),
          const Divider(height: 1, color: Color(0xFFEEF0F7)),
          Padding(
            padding: const EdgeInsets.all(10),
            child: _tab == 0 ? _lessonsList(lessons) : _discussionsPreview(),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(int tab, FaIconData icon, String label) {
    final selected = _tab == tab;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _tab = tab),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? _blue : Colors.transparent,
                width: 2.5,
              ),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FaIcon(
                icon,
                size: 13,
                color: selected ? _blue : const Color(0xFF9CA3AF),
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? _blue : const Color(0xFF6B7280),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lessonsList(List<dynamic> lessons) {
    if (_lessons == null && !_failed) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_failed) {
      return Center(
        child: TextButton(onPressed: _load, child: Text('common.retry'.tr())),
      );
    }
    if (lessons.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          'course.lecture_no_parts'.tr(),
          textAlign: TextAlign.center,
          style: const TextStyle(color: Color(0xFF9CA3AF), fontSize: 13),
        ),
      );
    }
    return Column(
      children: [
        for (var i = 0; i < lessons.length; i++) _lessonRow(i, lessons[i]),
      ],
    );
  }

  Widget _lessonRow(int i, dynamic chapter) {
    final attrs = chapterAttributes(chapter);
    final current = _idOf(chapter) == widget.currentChapterId;
    final access = summarizeChapterAccess(
      chapter,
      courseLocked: widget.courseLocked,
    );
    final playable = access.videoOpen && !access.viewsExhausted;
    // A lesson that is only a PDF (a ملزمة) has no video to play: it opens
    // its file instead of showing a lock, like the course page does.
    final pdfLesson = access.isPdfOnly &&
        canOpenChapterPdf(chapter, courseLocked: widget.courseLocked);
    final open = playable || pdfLesson;
    final title =
        coerceString(attrs['title']) ?? 'course.untitled_chapter'.tr();
    final duration = coerceString(attrs['duration']) ?? '';

    return Material(
      color: current ? const Color(0xFFEEF1FF) : Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: current
            ? null
            : () {
                if (playable) {
                  widget.onOpenLesson(chapter);
                } else if (pdfLesson) {
                  _openLessonPdf(chapter, title);
                } else {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        access.videoNotReady && !access.needsActivation
                            ? 'course.video_not_ready'.tr()
                            : 'course.lesson_open_from_course'.tr(),
                      ),
                    ),
                  );
                }
              },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: open || current ? _blue : const Color(0xFFE5E7EB),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: Icon(
                  pdfLesson
                      ? Icons.picture_as_pdf_rounded
                      : playable || current
                          ? Icons.play_arrow_rounded
                          : Icons.lock_rounded,
                  color: open || current
                      ? Colors.white
                      : const Color(0xFF9CA3AF),
                  size: 20,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: current ? _blue : const Color(0xFF1F2937),
                      ),
                    ),
                    if (duration.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        duration,
                        textDirection: TextDirection.ltr,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF9CA3AF),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (current)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFDCFCE7),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    'course.now_playing'.tr(),
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF15803D),
                    ),
                  ),
                )
              else
                Text(
                  '${i + 1}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF9CA3AF),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _discussionsPreview() {
    final roots = _rootDiscussions;
    final latest = roots.reversed.take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (latest.isEmpty)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'course.no_discussions_yet'.tr(),
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF9CA3AF), fontSize: 13),
            ),
          )
        else
          for (final d in latest) _discussionRow(d),
        const SizedBox(height: 6),
        OutlinedButton.icon(
          onPressed: widget.onOpenDiscussions,
          icon: const FaIcon(FontAwesomeIcons.comments, size: 14),
          label: Text('course.open_discussions'.tr()),
          style: OutlinedButton.styleFrom(
            foregroundColor: _blue,
            side: const BorderSide(color: Color(0xFFD7DCF5)),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ],
    );
  }

  Widget _discussionRow(dynamic discussion) {
    final attrs = discussion is Map && discussion['attributes'] is Map
        ? discussion['attributes'] as Map
        : const {};
    final user = attrs['user'] is Map && attrs['user']['data'] is Map
        ? (attrs['user']['data']['attributes'] as Map? ?? const {})
        : const {};
    final name = '${user['first_name'] ?? ''} ${user['last_name'] ?? ''}'
        .trim();
    final type = (attrs['type'] ?? 'text').toString();
    final content = (attrs['content'] ?? '').toString().trim();
    final text = content.isNotEmpty
        ? content
        : type == 'audio'
        ? 'course.voice_question'.tr()
        : 'course.image_question'.tr();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CircleAvatar(
            radius: 15,
            backgroundColor: Color(0xFFEEF1FF),
            child: Icon(Icons.person, size: 17, color: _blue),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (name.isNotEmpty)
                  Text(
                    name,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF374151),
                    ),
                  ),
                Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFF4B5563),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
