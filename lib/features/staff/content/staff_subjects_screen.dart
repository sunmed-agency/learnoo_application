import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import 'data/staff_content_models.dart';
import 'data/staff_content_repository.dart';
import 'staff_ui.dart';

/// The subjects this account manages, like the website's courses list and
/// content manager: status, approval, search; a subject opens its lectures
/// and lessons. Every action shows only with its permission; the server
/// checks each call again.
class StaffSubjectsScreen extends StatefulWidget {
  const StaffSubjectsScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffSubjectsScreen> createState() => _StaffSubjectsScreenState();
}

enum _Filter { all, pending, draft }

class _StaffSubjectsScreenState extends State<StaffSubjectsScreen> {
  final _repo = StaffContentRepository();
  List<StaffCourse>? _courses;
  String? _error;
  String _query = '';
  _Filter _filter = _Filter.all;

  StaffAccess get _access => widget.access;

  /// A teacher may not delete a subject (the website's administration does).
  bool get _canDeleteSubject => _access.isOwner || (_access.isSupervisor && _access.can('content.delete'));

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final list = await _repo.courses();
      if (mounted) setState(() => _courses = list);
    } catch (e) {
      if (mounted) setState(() => _error = StaffContentRepository.messageOf(e));
    }
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    try {
      await action();
      if (!mounted) return;
      if (done != null) staffSnack(context, done);
      _load();
    } catch (e) {
      if (mounted) staffSnack(context, StaffContentRepository.messageOf(e));
    }
  }

  Future<void> _rename(StaffCourse c) async {
    final title = await staffAskText(context,
        title: 'staff_content.rename'.tr(), label: 'staff_content.name_label'.tr(), save: 'staff_content.save'.tr(), initial: c.title);
    if (title == null || title == c.title) return;
    await _run(() => _repo.updateCourse(c, title: title, isInstructor: _access.isInstructor), done: 'staff_content.saved'.tr());
  }

  Future<void> _togglePublish(StaffCourse c) =>
      _run(() => _repo.updateCourse(c, published: !c.isPublished, isInstructor: _access.isInstructor),
          done: c.isPublished ? 'staff_content.hidden_msg'.tr() : 'staff_content.published_msg'.tr());

  Future<void> _approve(StaffCourse c) => _run(() => _repo.review(c.id, approve: true), done: 'staff_content.approved_msg'.tr());

  Future<void> _decline(StaffCourse c) async {
    final reason = await staffAskText(context,
        title: 'staff_content.decline_title'.tr(namedArgs: {'title': c.title}),
        label: 'staff_content.reason_hint'.tr(),
        save: 'staff_content.decline'.tr(),
        required: false,
        maxLines: 3);
    if (reason == null) return;
    await _run(() => _repo.review(c.id, approve: false, reason: reason), done: 'staff_content.declined_msg'.tr());
  }

  Future<void> _delete(StaffCourse c) async {
    final ok = await staffConfirm(context,
        title: 'staff_content.delete_title'.tr(),
        message: 'staff_content.delete_confirm'.tr(namedArgs: {'title': c.title}),
        yes: 'staff_content.delete'.tr(),
        danger: true);
    if (ok) await _run(() => _repo.deleteCourse(c.id), done: 'staff_content.deleted_msg'.tr());
  }

  Future<void> _open(StaffCourse c) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => _SubjectScreen(course: c, access: _access)));
    _load();
  }

  List<StaffCourse> get _visible => (_courses ?? const <StaffCourse>[]).where((c) {
        if (!c.matches(_query)) return false;
        switch (_filter) {
          case _Filter.pending:
            return !c.isApproved;
          case _Filter.draft:
            return !c.isPublished;
          case _Filter.all:
            return true;
        }
      }).toList();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: staffBackground,
      appBar: staffAppBar('staff_content.title'.tr()),
      body: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Column(children: [
            TextField(
              decoration: InputDecoration(
                hintText: 'staff_content.search'.tr(),
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                filled: true,
                fillColor: staffBackground,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final f in _Filter.values)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(
                      label: Text('staff_content.filter_${f.name}'.tr()),
                      selected: _filter == f,
                      onSelected: (_) => setState(() => _filter = f),
                    ),
                  ),
              ]),
            ),
          ]),
        ),
        Expanded(child: RefreshIndicator(onRefresh: _load, child: _body())),
      ]),
    );
  }

  Widget _body() {
    if (_error != null) return StaffErrorView(message: _error!, onRetry: _load);
    if (_courses == null) return const Center(child: CircularProgressIndicator());
    final list = _visible;
    if (list.isEmpty) return StaffEmptyView(icon: Icons.menu_book_outlined, message: 'staff_content.empty'.tr());
    return staffResponsiveList(count: list.length, item: (i) => _card(list[i]));
  }

  Widget _card(StaffCourse c) {
    final canEdit = _access.can('content.edit');
    final canReview = _access.can('content.approve');
    final items = <PopupMenuEntry<String>>[
      if (canEdit) PopupMenuItem(value: 'rename', child: Text('staff_content.rename'.tr())),
      if (canEdit) PopupMenuItem(value: 'publish', child: Text(c.isPublished ? 'staff_content.hide'.tr() : 'staff_content.publish'.tr())),
      if (canReview && !c.isApproved) PopupMenuItem(value: 'approve', child: Text('staff_content.approve'.tr())),
      if (canReview && !c.isDeclined) PopupMenuItem(value: 'decline', child: Text('staff_content.decline'.tr())),
      if (_canDeleteSubject)
        PopupMenuItem(value: 'delete', child: Text('staff_content.delete'.tr(), style: const TextStyle(color: Colors.red))),
    ];
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(c),
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 4, 14),
          decoration: staffCardDecoration(border: c.isDeclined ? const Color(0xFFFCA5A5) : staffBorder),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(c.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              ),
              if (items.isNotEmpty)
                PopupMenuButton<String>(
                  itemBuilder: (_) => items,
                  onSelected: (v) {
                    switch (v) {
                      case 'rename':
                        _rename(c);
                      case 'publish':
                        _togglePublish(c);
                      case 'approve':
                        _approve(c);
                      case 'decline':
                        _decline(c);
                      case 'delete':
                        _delete(c);
                    }
                  },
                )
              else
                const SizedBox(height: 40),
            ]),
            if (c.instructorName.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 10, bottom: 6),
                child: Text(c.instructorName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: staffMuted)),
              ),
            Wrap(spacing: 6, runSpacing: 6, children: [
              c.isPublished
                  ? StaffBadge('staff_content.status_published'.tr(), const Color(0xFF16A34A), icon: Icons.visibility)
                  : StaffBadge('staff_content.status_draft'.tr(), const Color(0xFFB45309), icon: Icons.visibility_off),
              if (c.isApproved) StaffBadge('staff_content.approval_approved'.tr(), const Color(0xFF2563EB)),
              if (c.isPending) StaffBadge('staff_content.approval_pending'.tr(), const Color(0xFFD97706), icon: Icons.hourglass_top),
              if (c.isDeclined) StaffBadge('staff_content.approval_declined'.tr(), const Color(0xFFDC2626)),
            ]),
            if (c.isDeclined && c.reason.isNotEmpty)
              Padding(
                padding: const EdgeInsetsDirectional.only(top: 6, end: 10),
                child: Text('staff_content.decline_reason'.tr(namedArgs: {'reason': c.reason}),
                    style: const TextStyle(fontSize: 12, color: Color(0xFFB91C1C))),
              ),
            const SizedBox(height: 10),
            Wrap(spacing: 14, runSpacing: 4, children: [
              _stat(Icons.video_library_outlined, 'staff_content.lectures_count'.tr(namedArgs: {'n': '${c.lecturesCount}'})),
              _stat(Icons.play_lesson_outlined, 'staff_content.lessons_count'.tr(namedArgs: {'n': '${c.chaptersCount}'})),
              if (c.studentsCount != null) _stat(Icons.people_outline, 'staff_content.students_count'.tr(namedArgs: {'n': '${c.studentsCount}'})),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _stat(IconData icon, String text) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 15, color: staffMuted),
        const SizedBox(width: 4),
        Text(text, style: const TextStyle(fontSize: 12, color: staffMuted)),
      ]);
}

// ---------------------------------------------------------------------------
// One subject: its lectures and their lessons.
// ---------------------------------------------------------------------------

class _SubjectScreen extends StatefulWidget {
  const _SubjectScreen({required this.course, required this.access});

  final StaffCourse course;
  final StaffAccess access;

  @override
  State<_SubjectScreen> createState() => _SubjectScreenState();
}

class _SubjectScreenState extends State<_SubjectScreen> {
  final _repo = StaffContentRepository();
  StaffCourse? _course;
  String? _error;

  StaffAccess get _access => widget.access;
  bool get _canViewers => (_access.isOwner || _access.isSupervisor) && _access.can('views.view');

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final c = await _repo.course(widget.course.id);
      if (mounted) setState(() => _course = c);
    } catch (e) {
      if (mounted) setState(() => _error = StaffContentRepository.messageOf(e));
    }
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    try {
      await action();
      if (!mounted) return;
      if (done != null) staffSnack(context, done);
      _load();
    } catch (e) {
      if (mounted) staffSnack(context, StaffContentRepository.messageOf(e));
    }
  }

  Future<void> _addLecture() async {
    final title = await staffAskText(context,
        title: 'staff_content.add_lecture'.tr(), label: 'staff_content.lecture_title'.tr(), save: 'staff_content.add'.tr());
    if (title == null) return;
    await _run(() => _repo.createLecture(widget.course.id, title), done: 'staff_content.saved'.tr());
  }

  Future<void> _renameLecture(StaffLecture l) async {
    final title = await staffAskText(context,
        title: 'staff_content.rename'.tr(), label: 'staff_content.lecture_title'.tr(), save: 'staff_content.save'.tr(), initial: l.title);
    if (title == null || title == l.title) return;
    await _run(() => _repo.renameLecture(l, title), done: 'staff_content.saved'.tr());
  }

  Future<void> _deleteLecture(StaffLecture l) async {
    final ok = await staffConfirm(context,
        title: 'staff_content.delete_title'.tr(),
        message: 'staff_content.delete_lecture_confirm'.tr(namedArgs: {'title': l.title}),
        yes: 'staff_content.delete'.tr(),
        danger: true);
    if (ok) await _run(() => _repo.deleteLecture(l.id), done: 'staff_content.deleted_msg'.tr());
  }

  Future<void> _addLesson(StaffLecture l) async {
    final added = await Navigator.push<bool>(context, MaterialPageRoute(builder: (_) => _AddLessonScreen(lecture: l, access: _access)));
    if (added == true) {
      if (mounted) staffSnack(context, 'staff_content.lesson_added'.tr());
      _load();
    }
  }

  Future<void> _renameLesson(StaffChapter ch) async {
    final title = await staffAskText(context,
        title: 'staff_content.rename'.tr(), label: 'staff_content.lesson_title'.tr(), save: 'staff_content.save'.tr(), initial: ch.title);
    if (title == null || title == ch.title) return;
    await _run(() => _repo.renameChapter(ch, title), done: 'staff_content.saved'.tr());
  }

  Future<void> _deleteLesson(StaffChapter ch) async {
    final ok = await staffConfirm(context,
        title: 'staff_content.delete_title'.tr(),
        message: 'staff_content.delete_confirm'.tr(namedArgs: {'title': ch.title}),
        yes: 'staff_content.delete'.tr(),
        danger: true);
    if (ok) await _run(() => _repo.deleteChapter(ch.id), done: 'staff_content.deleted_msg'.tr());
  }

  void _viewers(StaffChapter ch) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => _ViewersScreen(chapter: ch)));

  @override
  Widget build(BuildContext context) {
    final c = _course ?? widget.course;
    return Scaffold(
      backgroundColor: staffBackground,
      appBar: staffAppBar(c.title, subtitle: c.instructorName),
      floatingActionButton: _access.can('content.create')
          ? FloatingActionButton.extended(
              backgroundColor: AppColors.primaryBlue,
              foregroundColor: Colors.white,
              onPressed: _addLecture,
              icon: const Icon(Icons.add),
              label: Text('staff_content.add_lecture'.tr()),
            )
          : null,
      body: RefreshIndicator(onRefresh: _load, child: _body()),
    );
  }

  Widget _body() {
    if (_error != null) return StaffErrorView(message: _error!, onRetry: _load);
    final c = _course;
    if (c == null) return const Center(child: CircularProgressIndicator());
    final lectures = c.lectures;
    if (lectures.isEmpty) return StaffEmptyView(icon: Icons.video_library_outlined, message: 'staff_content.no_lectures'.tr());
    return staffResponsiveList(count: lectures.length, item: (i) => _lectureCard(lectures[i], i + 1));
  }

  Widget _lectureCard(StaffLecture l, int number) {
    final canEdit = _access.can('content.edit');
    final canDelete = _access.can('content.delete');
    final chapters = l.chapters;
    return Container(
      decoration: staffCardDecoration(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 4, 0),
          child: Row(children: [
            CircleAvatar(
              radius: 14,
              backgroundColor: AppColors.primaryBlue.withValues(alpha: 0.1),
              child: Text('$number', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.primaryBlue)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                Text('staff_content.lessons_count'.tr(namedArgs: {'n': '${chapters.length}'}),
                    style: const TextStyle(fontSize: 12, color: staffMuted)),
              ]),
            ),
            if (canEdit || canDelete)
              PopupMenuButton<String>(
                onSelected: (v) => v == 'rename' ? _renameLecture(l) : _deleteLecture(l),
                itemBuilder: (_) => [
                  if (canEdit) PopupMenuItem(value: 'rename', child: Text('staff_content.rename'.tr())),
                  if (canDelete) PopupMenuItem(value: 'delete', child: Text('staff_content.delete'.tr(), style: const TextStyle(color: Colors.red))),
                ],
              )
            else
              const SizedBox(height: 48),
          ]),
        ),
        const Divider(height: 12),
        if (chapters.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
            child: Text('staff_content.no_lessons'.tr(), style: const TextStyle(fontSize: 13, color: staffMuted)),
          ),
        for (final ch in chapters) _lessonRow(ch),
        if (_access.can('content.create'))
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 6),
              child: TextButton.icon(
                onPressed: () => _addLesson(l),
                icon: const Icon(Icons.add, size: 18),
                label: Text('staff_content.add_lesson'.tr()),
              ),
            ),
          )
        else
          const SizedBox(height: 8),
      ]),
    );
  }

  Widget _lessonRow(StaffChapter ch) {
    final canEdit = _access.can('content.edit');
    final canDelete = _access.can('content.delete');
    final (IconData icon, Color color, String label) = switch (ch.kind) {
      StaffLessonKind.live => (Icons.sensors, const Color(0xFFDC2626), 'staff_content.kind_live'.tr()),
      StaffLessonKind.note => (Icons.sticky_note_2_outlined, const Color(0xFF7C3AED), 'staff_content.kind_note'.tr()),
      StaffLessonKind.videoPdf => (Icons.smart_display_outlined, AppColors.primaryBlue, 'staff_content.kind_video_pdf'.tr()),
      StaffLessonKind.video => (Icons.smart_display_outlined, AppColors.primaryBlue, 'staff_content.kind_video'.tr()),
      StaffLessonKind.pdf => (Icons.picture_as_pdf_outlined, const Color(0xFFEA580C), 'staff_content.kind_pdf'.tr()),
      StaffLessonKind.empty => (Icons.insert_drive_file_outlined, staffMuted, 'staff_content.kind_empty'.tr()),
    };
    final status = ch.videoStatus;
    final notes = <String>[
      label,
      if (ch.duration.isNotEmpty) ch.duration,
      if (status == 'queued' || status == 'processing')
        ch.conversionProgress != null
            ? 'staff_content.video_processing_p'.tr(namedArgs: {'p': '${ch.conversionProgress}'})
            : 'staff_content.video_processing'.tr(),
      if (status == 'failed') 'staff_content.video_failed'.tr(),
      if (!ch.isReleased && ch.scheduleStart != null)
        'staff_content.scheduled'.tr(namedArgs: {
          'date': DateFormat('d MMM • h:mm a', context.locale.languageCode).format(ch.scheduleStart!.toLocal()),
        }),
    ];
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsetsDirectional.only(start: 14, end: 4),
      leading: Icon(icon, color: color),
      title: Text(ch.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      subtitle: Text(notes.join(' • '),
          style: TextStyle(fontSize: 12, color: status == 'failed' ? const Color(0xFFDC2626) : staffMuted)),
      onTap: _canViewers ? () => _viewers(ch) : null,
      trailing: (canEdit || canDelete || _canViewers)
          ? PopupMenuButton<String>(
              onSelected: (v) {
                switch (v) {
                  case 'rename':
                    _renameLesson(ch);
                  case 'viewers':
                    _viewers(ch);
                  case 'delete':
                    _deleteLesson(ch);
                }
              },
              itemBuilder: (_) => [
                if (_canViewers) PopupMenuItem(value: 'viewers', child: Text('staff_content.viewers'.tr())),
                if (canEdit) PopupMenuItem(value: 'rename', child: Text('staff_content.rename'.tr())),
                if (canDelete) PopupMenuItem(value: 'delete', child: Text('staff_content.delete'.tr(), style: const TextStyle(color: Colors.red))),
              ],
            )
          : null,
    );
  }
}

// ---------------------------------------------------------------------------
// New lesson: a title and a PDF and / or a video, uploaded like the website.
// ---------------------------------------------------------------------------

class _AddLessonScreen extends StatefulWidget {
  const _AddLessonScreen({required this.lecture, required this.access});

  final StaffLecture lecture;
  final StaffAccess access;

  @override
  State<_AddLessonScreen> createState() => _AddLessonScreenState();
}

class _AddLessonScreenState extends State<_AddLessonScreen> {
  final _repo = StaffContentRepository();
  final _title = TextEditingController();
  PlatformFile? _pdf;
  PlatformFile? _video;
  bool _uploading = false;
  double _progress = 0;

  // A supervisor uploads only the kinds the owner ticked; the server checks the exact mix.
  bool get _canPdf => widget.access.can('lessons.pdf') || widget.access.can('lessons.video_pdf');
  bool get _canVideo => widget.access.can('lessons.video') || widget.access.can('lessons.video_pdf');

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickPdf() async {
    final r = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['pdf']);
    final f = r?.files.single;
    if (f?.path != null) setState(() => _pdf = f);
  }

  Future<void> _pickVideo() async {
    final r = await FilePicker.pickFiles(type: FileType.video);
    final f = r?.files.single;
    if (f?.path != null) setState(() => _video = f);
  }

  Future<void> _upload() async {
    final title = _title.text.trim();
    if (title.isEmpty) return staffSnack(context, 'staff_content.need_title'.tr());
    if (_pdf == null && _video == null) return staffSnack(context, 'staff_content.need_file'.tr());
    setState(() {
      _uploading = true;
      _progress = 0;
    });
    try {
      await _repo.createChapter(
        lectureId: widget.lecture.id,
        title: title,
        pdfPath: _pdf?.path,
        videoPath: _video?.path,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _uploading = false);
      staffSnack(context, StaffContentRepository.messageOf(e));
    }
  }

  String _size(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    if (bytes >= 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  Widget _fileTile({required IconData icon, required String pick, required PlatformFile? file, required VoidCallback onPick, required VoidCallback onClear}) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: staffCardDecoration(),
      child: ListTile(
        leading: Icon(icon, color: AppColors.primaryBlue),
        title: Text(file?.name ?? pick, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: file != null ? Text(_size(file.size)) : null,
        trailing: file != null
            ? IconButton(icon: const Icon(Icons.close), onPressed: _uploading ? null : onClear)
            : const Icon(Icons.upload_file),
        onTap: _uploading ? null : onPick,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_uploading,
      child: Scaffold(
        backgroundColor: staffBackground,
        appBar: staffAppBar('staff_content.add_lesson'.tr(), subtitle: widget.lecture.title),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              TextField(
                controller: _title,
                enabled: !_uploading,
                decoration: InputDecoration(
                  labelText: 'staff_content.lesson_title'.tr(),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              if (_canPdf)
                _fileTile(
                    icon: Icons.picture_as_pdf_outlined,
                    pick: 'staff_content.pick_pdf'.tr(),
                    file: _pdf,
                    onPick: _pickPdf,
                    onClear: () => setState(() => _pdf = null)),
              if (_canVideo)
                _fileTile(
                    icon: Icons.smart_display_outlined,
                    pick: 'staff_content.pick_video'.tr(),
                    file: _video,
                    onPick: _pickVideo,
                    onClear: () => setState(() => _video = null)),
              if (_video != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text('staff_content.video_hint'.tr(), style: const TextStyle(fontSize: 12, color: staffMuted)),
                ),
              const SizedBox(height: 20),
              if (_uploading) ...[
                LinearProgressIndicator(value: _progress > 0 && _progress < 1 ? _progress : null),
                const SizedBox(height: 8),
                Text(
                  _progress >= 1
                      ? 'staff_content.saving'.tr()
                      : 'staff_content.uploading'.tr(namedArgs: {'p': '${(_progress * 100).round()}'}),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: staffMuted),
                ),
              ] else
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: AppColors.primaryBlue, minimumSize: const Size.fromHeight(48)),
                  onPressed: _upload,
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: Text('staff_content.upload'.tr()),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// A lesson's viewers (`GET /v1/chapter/{id}/viewers`), read-only.
// ---------------------------------------------------------------------------

class _ViewersScreen extends StatefulWidget {
  const _ViewersScreen({required this.chapter});

  final StaffChapter chapter;

  @override
  State<_ViewersScreen> createState() => _ViewersScreenState();
}

class _ViewersScreenState extends State<_ViewersScreen> {
  final _repo = StaffContentRepository();
  final _rows = <StaffViewer>[];
  StaffViewersPage? _last;
  String? _error;
  String _search = '';
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool more = false}) async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _repo.viewers(widget.chapter.id, page: more ? (_last?.page ?? 0) + 1 : 1, search: _search);
      if (!mounted) return;
      setState(() {
        if (!more) _rows.clear();
        _rows.addAll(page.rows);
        _last = page;
      });
    } catch (e) {
      if (!mounted) return;
      if (more) {
        staffSnack(context, StaffContentRepository.messageOf(e));
      } else {
        setState(() => _error = StaffContentRepository.messageOf(e));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: staffBackground,
      appBar: staffAppBar('staff_content.viewers'.tr(), subtitle: widget.chapter.title),
      body: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: TextField(
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'staff_content.viewers_search'.tr(),
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              filled: true,
              fillColor: staffBackground,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
            onSubmitted: (v) {
              _search = v;
              _load();
            },
          ),
        ),
        Expanded(child: RefreshIndicator(onRefresh: _load, child: _body())),
      ]),
    );
  }

  Widget _body() {
    if (_error != null) return StaffErrorView(message: _error!, onRetry: _load);
    if (_last == null) return const Center(child: CircularProgressIndicator());
    if (_rows.isEmpty) return StaffEmptyView(icon: Icons.visibility_off_outlined, message: 'staff_content.no_viewers'.tr());
    final hasMore = _last!.hasMore;
    return staffResponsiveList(
      count: _rows.length + (hasMore ? 1 : 0),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      item: (i) {
        if (i >= _rows.length) {
          return Center(
            child: _loading
                ? const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator())
                : OutlinedButton(onPressed: () => _load(more: true), child: Text('staff_content.load_more'.tr())),
          );
        }
        return _row(_rows[i]);
      },
    );
  }

  Widget _row(StaffViewer v) {
    final fmt = DateFormat('d MMM • h:mm a', context.locale.languageCode);
    final contact = [v.phone, v.code].where((s) => s != null && s.isNotEmpty).join(' • ');
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: staffCardDecoration(),
      child: Row(children: [
        CircleAvatar(
          backgroundColor: AppColors.primaryBlue.withValues(alpha: 0.1),
          child: const Icon(Icons.person_outline, color: AppColors.primaryBlue),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(v.name.isEmpty ? '—' : v.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
            if (contact.isNotEmpty) Text(contact, style: const TextStyle(fontSize: 12, color: staffMuted)),
            if (v.lastAt != null)
              Text('staff_content.last_view'.tr(namedArgs: {'date': fmt.format(v.lastAt!.toLocal())}),
                  style: const TextStyle(fontSize: 12, color: staffMuted)),
          ]),
        ),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(
            v.maxViews > 0
                ? 'staff_content.views_of'.tr(namedArgs: {'count': '${v.count}', 'max': '${v.maxViews}'})
                : 'staff_content.views_count'.tr(namedArgs: {'count': '${v.count}'}),
            style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.primaryBlue),
          ),
          if (v.remaining != null)
            Text('staff_content.remaining'.tr(namedArgs: {'n': '${v.remaining}'}), style: const TextStyle(fontSize: 12, color: staffMuted)),
        ]),
      ]),
    );
  }
}
