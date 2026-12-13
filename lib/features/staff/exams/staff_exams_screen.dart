import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../content/data/staff_content_models.dart';
import '../content/staff_ui.dart';
import '../domain/staff_access.dart';
import 'data/staff_exams_models.dart';
import 'data/staff_exams_repository.dart';

/// Exams per subject, like the website's exams list: publish / hide and the
/// results (students, scores, each student's answers). Building exams and
/// their questions stays on the website.
class StaffExamsScreen extends StatefulWidget {
  const StaffExamsScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffExamsScreen> createState() => _StaffExamsScreenState();
}

class _StaffExamsScreenState extends State<StaffExamsScreen> {
  final _repo = StaffExamsRepository();
  List<StaffExam>? _exams;
  List<StaffCourse> _courses = const [];
  String? _error;
  String _query = '';
  String? _courseId;
  final _busy = <String>{};

  StaffAccess get _access => widget.access;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final results = await Future.wait([_repo.exams(), _repo.courses()]);
      if (!mounted) return;
      setState(() {
        _exams = results[0] as List<StaffExam>;
        _courses = results[1] as List<StaffCourse>;
      });
    } catch (e) {
      if (mounted) setState(() => _error = StaffExamsRepository.messageOf(e));
    }
  }

  Future<void> _toggle(StaffExam exam) async {
    setState(() => _busy.add(exam.id));
    try {
      await _repo.setStatus(exam.id, !exam.isActive);
      if (!mounted) return;
      setState(() {
        final list = _exams!;
        final i = list.indexWhere((e) => e.id == exam.id);
        if (i >= 0) list[i] = exam.withStatus(exam.isActive ? 'draft' : 'active');
      });
      staffSnack(context, exam.isActive ? 'staff_exams.hidden_msg'.tr() : 'staff_exams.published_msg'.tr());
    } catch (e) {
      if (mounted) staffSnack(context, StaffExamsRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _busy.remove(exam.id));
    }
  }

  void _results(StaffExam exam) =>
      Navigator.push(context, MaterialPageRoute(builder: (_) => _ResultsScreen(exam: exam, access: _access)));

  /// Subjects that have at least one of the loaded exams, in the subjects' order.
  List<StaffCourse> get _subjects {
    final used = <String>{for (final e in _exams ?? const <StaffExam>[]) ...e.courseIds};
    return _courses.where((c) => used.contains(c.id)).toList();
  }

  String _subjectTitle(StaffExam e) {
    if (e.courseTitle.isNotEmpty) return e.courseTitle;
    final titles = _courses.where((c) => e.courseIds.contains(c.id)).map((c) => c.title);
    return titles.join('، ');
  }

  List<StaffExam> get _visible {
    final q = _query.trim().toLowerCase();
    return (_exams ?? const <StaffExam>[])
        .where((e) => _courseId == null || e.courseIds.contains(_courseId))
        .where((e) => q.isEmpty || e.title.toLowerCase().contains(q))
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final subjects = _subjects;
    return Scaffold(
      backgroundColor: staffBackground,
      appBar: staffAppBar('staff_exams.title'.tr()),
      body: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Column(children: [
            TextField(
              decoration: InputDecoration(
                hintText: 'staff_exams.search'.tr(),
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                filled: true,
                fillColor: staffBackground,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            if (subjects.isNotEmpty) ...[
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 8),
                    child: ChoiceChip(
                      label: Text('staff_exams.all_subjects'.tr()),
                      selected: _courseId == null,
                      onSelected: (_) => setState(() => _courseId = null),
                    ),
                  ),
                  for (final c in subjects)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ChoiceChip(
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 220),
                          child: Text(c.title, overflow: TextOverflow.ellipsis),
                        ),
                        selected: _courseId == c.id,
                        onSelected: (_) => setState(() => _courseId = c.id),
                      ),
                    ),
                ]),
              ),
            ],
          ]),
        ),
        Expanded(child: RefreshIndicator(onRefresh: _load, child: _body())),
      ]),
    );
  }

  Widget _body() {
    if (_error != null) return StaffErrorView(message: _error!, onRetry: _load);
    if (_exams == null) return const Center(child: CircularProgressIndicator());
    final list = _visible;
    final hint = Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        const Icon(Icons.info_outline, size: 18, color: Color(0xFF2563EB)),
        const SizedBox(width: 8),
        Expanded(child: Text('staff_exams.builder_hint'.tr(), style: const TextStyle(fontSize: 12, color: Color(0xFF1E3A8A)))),
      ]),
    );
    if (list.isEmpty) {
      return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(16), children: [
        hint,
        const SizedBox(height: 60),
        const Icon(Icons.quiz_outlined, size: 56, color: Color(0xFF94A3B8)),
        const SizedBox(height: 12),
        Text('staff_exams.empty'.tr(), textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF475569))),
      ]);
    }
    return staffResponsiveList(count: list.length, header: [hint], item: (i) => _card(list[i]));
  }

  Widget _card(StaffExam e) {
    final canEdit = _access.can('exams.edit');
    final canResults = _access.can('exams.results');
    final subject = _subjectTitle(e);
    final facts = <String>[
      if (e.type.isNotEmpty) e.type,
      if (e.duration != null) 'staff_exams.minutes'.tr(namedArgs: {'n': '${e.duration}'}),
      if (e.questionsCount > 0) 'staff_exams.questions'.tr(namedArgs: {'n': '${e.questionsCount}'}),
      if (e.totalMarks != null) 'staff_exams.marks'.tr(namedArgs: {'n': _num(e.totalMarks!)}),
    ];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: staffCardDecoration(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          e.isActive
              ? StaffBadge('staff_exams.status_active'.tr(), const Color(0xFF16A34A), icon: Icons.visibility)
              : StaffBadge('staff_exams.status_draft'.tr(), const Color(0xFFB45309), icon: Icons.visibility_off),
          const Spacer(),
          if (canEdit)
            _busy.contains(e.id)
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : TextButton(
                    onPressed: () => _toggle(e),
                    child: Text(e.isActive ? 'staff_exams.hide'.tr() : 'staff_exams.publish'.tr()),
                  ),
        ]),
        const SizedBox(height: 4),
        Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        if (subject.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(subject, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: staffMuted)),
          ),
        if (facts.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(facts.join(' • '), style: const TextStyle(fontSize: 12, color: staffMuted)),
          ),
        if (canResults) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _results(e),
              icon: const Icon(Icons.bar_chart, size: 18),
              label: Text('staff_exams.results'.tr()),
            ),
          ),
        ],
      ]),
    );
  }
}

String _num(double v) => v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);

// ---------------------------------------------------------------------------
// An exam's results: who took it and their scores.
// ---------------------------------------------------------------------------

class _ResultsScreen extends StatefulWidget {
  const _ResultsScreen({required this.exam, required this.access});

  final StaffExam exam;
  final StaffAccess access;

  @override
  State<_ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<_ResultsScreen> {
  final _repo = StaffExamsRepository();
  final _rows = <StaffAttempt>[];
  StaffAttemptsPage? _last;
  String? _error;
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
      final page = await _repo.attempts(widget.exam.id, page: more ? (_last?.page ?? 0) + 1 : 1);
      if (!mounted) return;
      setState(() {
        if (!more) _rows.clear();
        _rows.addAll(page.rows);
        _last = page;
      });
    } catch (e) {
      if (!mounted) return;
      if (more) {
        staffSnack(context, StaffExamsRepository.messageOf(e));
      } else {
        setState(() => _error = StaffExamsRepository.messageOf(e));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = _last?.total;
    return Scaffold(
      backgroundColor: staffBackground,
      appBar: staffAppBar(widget.exam.title,
          subtitle: total != null ? 'staff_exams.attempts_count'.tr(namedArgs: {'n': '$total'}) : 'staff_exams.results'.tr()),
      body: RefreshIndicator(onRefresh: _load, child: _body()),
    );
  }

  Widget _body() {
    if (_error != null) return StaffErrorView(message: _error!, onRetry: _load);
    if (_last == null) return const Center(child: CircularProgressIndicator());
    if (_rows.isEmpty) return StaffEmptyView(icon: Icons.people_outline, message: 'staff_exams.no_attempts'.tr());
    final hasMore = _last!.hasMore;
    return staffResponsiveList(
      count: _rows.length + (hasMore ? 1 : 0),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      item: (i) {
        if (i >= _rows.length) {
          return Center(
            child: _loading
                ? const Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator())
                : OutlinedButton(onPressed: () => _load(more: true), child: Text('staff_exams.load_more'.tr())),
          );
        }
        return _row(_rows[i]);
      },
    );
  }

  Widget _row(StaffAttempt a) {
    final fmt = DateFormat('d MMM • h:mm a', context.locale.languageCode);
    final contact = [a.userPhone, a.userCode].where((s) => s != null && s.isNotEmpty).join(' • ');
    final pct = a.percentage;
    final passing = widget.exam.passingMarks;
    // passing_marks is a percentage (0..100) on the server.
    final passed = pct != null && passing != null ? pct >= passing : null;
    final color = !a.finished
        ? const Color(0xFFD97706)
        : passed == false
            ? const Color(0xFFDC2626)
            : const Color(0xFF16A34A);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => _AttemptScreen(attempt: a, examTitle: widget.exam.title, access: widget.access)));
          _load();
        },
        child: Container(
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
                Text(a.userName.isEmpty ? '—' : a.userName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
                if (contact.isNotEmpty) Text(contact, style: const TextStyle(fontSize: 12, color: staffMuted)),
                Text(
                  a.finished ? fmt.format(a.finishedAt!.toLocal()) : 'staff_exams.in_progress'.tr(),
                  style: const TextStyle(fontSize: 12, color: staffMuted),
                ),
              ]),
            ),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text('${_num(a.score)} / ${_num(a.totalScore)}', style: TextStyle(fontWeight: FontWeight.bold, color: color)),
              if (pct != null) Text('${pct.round()}%', style: const TextStyle(fontSize: 12, color: staffMuted)),
              if (a.pendingReview > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: StaffBadge('staff_exams.awaiting_count'.tr(namedArgs: {'n': '${a.pendingReview}'}), const Color(0xFFD97706), icon: Icons.hourglass_top),
                ),
            ]),
            const Icon(Icons.chevron_right, color: staffMuted),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// One student's answers (`GET /v1/quiz-attempts/{id}/result`).
// ---------------------------------------------------------------------------

class _AttemptScreen extends StatefulWidget {
  const _AttemptScreen({required this.attempt, required this.examTitle, required this.access});

  final StaffAttempt attempt;
  final String examTitle;
  final StaffAccess access;

  @override
  State<_AttemptScreen> createState() => _AttemptScreenState();
}

class _AttemptScreenState extends State<_AttemptScreen> {
  final _repo = StaffExamsRepository();
  StaffAttemptResult? _result;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final r = await _repo.result(widget.attempt.id);
      if (mounted) setState(() => _result = r);
    } catch (e) {
      if (mounted) setState(() => _error = StaffExamsRepository.messageOf(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: staffBackground,
      appBar: staffAppBar(widget.attempt.userName, subtitle: widget.examTitle),
      body: RefreshIndicator(onRefresh: _load, child: _body()),
    );
  }

  Widget _body() {
    if (_error != null) return StaffErrorView(message: _error!, onRetry: _load);
    final r = _result;
    if (r == null) return const Center(child: CircularProgressIndicator());
    final summary = Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: staffCardDecoration(),
      child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        if (r.earned != null)
          StaffBadge(
            'staff_exams.score_of'.tr(namedArgs: {'score': _num(r.earned!), 'total': _num(r.totalMarks ?? widget.attempt.totalScore)}),
            AppColors.primaryBlue,
          ),
        if (r.percentage != null) StaffBadge('${r.percentage!.round()}%', const Color(0xFF475569)),
        if (r.passed == true) StaffBadge('staff_exams.passed'.tr(), const Color(0xFF16A34A), icon: Icons.check_circle_outline),
        if (r.passed == false) StaffBadge('staff_exams.failed'.tr(), const Color(0xFFDC2626), icon: Icons.cancel_outlined),
        if (r.minutes != null) StaffBadge('staff_exams.minutes'.tr(namedArgs: {'n': '${r.minutes}'}), const Color(0xFF475569), icon: Icons.timer_outlined),
        if (r.awaitingCount > 0)
          StaffBadge('staff_exams.awaiting_count'.tr(namedArgs: {'n': '${r.awaitingCount}'}), const Color(0xFFD97706), icon: Icons.hourglass_top),
      ]),
    );
    if (r.answers.isEmpty) {
      return ListView(physics: const AlwaysScrollableScrollPhysics(), padding: const EdgeInsets.all(16), children: [
        summary,
        Text('staff_exams.no_answers'.tr(), textAlign: TextAlign.center, style: const TextStyle(color: staffMuted)),
      ]);
    }
    return staffResponsiveList(
      count: r.answers.length,
      header: [summary],
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      item: (i) => _answer(r.answers[i], i + 1),
    );
  }

  Widget _answer(StaffAnswer a, int number) {
    final (String label, Color color, IconData icon) = a.awaitingGrading
        ? ('staff_exams.awaiting'.tr(), const Color(0xFFD97706), Icons.hourglass_top)
        : a.isCorrect == true
            ? ('staff_exams.correct'.tr(), const Color(0xFF16A34A), Icons.check_circle_outline)
            : ('staff_exams.wrong'.tr(), const Color(0xFFDC2626), Icons.cancel_outlined);
    final chosen = a.chosenText;
    final correct = a.correctText;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: staffCardDecoration(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('staff_exams.question_n'.tr(namedArgs: {'n': '$number'}),
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: staffMuted)),
          const Spacer(),
          StaffBadge(label, color, icon: icon),
        ]),
        const SizedBox(height: 6),
        if (a.questionText.isNotEmpty) Text(a.questionText, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (a.imageUrl != null && a.imageUrl!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.network(a.imageUrl!, height: 160, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox()),
            ),
          ),
        const SizedBox(height: 8),
        _line('staff_exams.student_answer'.tr(), chosen.isEmpty ? '—' : chosen),
        if (correct.isNotEmpty && !a.isWritten) _line('staff_exams.right_answer'.tr(), correct),
        if (a.scoreEarned != null)
          _line('staff_exams.score_earned'.tr(),
              a.questionScore != null ? '${_num(a.scoreEarned!)} / ${_num(a.questionScore!)}' : _num(a.scoreEarned!)),
        if (a.teacherComment.isNotEmpty) _line('staff_exams.teacher_comment'.tr(), a.teacherComment)
        else if (a.feedback.isNotEmpty && !a.isWritten) _line('staff_exams.feedback'.tr(), a.feedback),
        if (a.isWritten && widget.access.can('exams.grade') && a.questionScore != null)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: FilledButton.tonalIcon(
                onPressed: () => _grade(a),
                icon: const Icon(Icons.rate_review_outlined, size: 18),
                label: Text(a.reviewed ? 'staff_exams.regrade'.tr() : 'staff_exams.grade'.tr()),
              ),
            ),
          ),
      ]),
    );
  }

  /// The teacher's mark on a written answer: marks out of the question's and a comment for the student.
  Future<void> _grade(StaffAnswer a) async {
    final max = a.questionScore!;
    final scoreText = TextEditingController(text: a.reviewed && a.scoreEarned != null ? _num(a.scoreEarned!) : '');
    final comment = TextEditingController(text: a.teacherComment);
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) {
        String? error;
        var saving = false;
        return StatefulBuilder(builder: (c, setDialog) => AlertDialog(
              title: Text('staff_exams.grade_title'.tr()),
              content: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(a.answerText.isEmpty ? '—' : a.answerText, style: const TextStyle(color: Color(0xFF334155))),
                  const SizedBox(height: 12),
                  TextField(
                    controller: scoreText,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: 'staff_exams.grade_marks'.tr(namedArgs: {'max': _num(max)}), errorText: error, border: const OutlineInputBorder()),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: comment,
                    maxLines: 3,
                    maxLength: 2000,
                    decoration: InputDecoration(labelText: 'staff_exams.grade_comment'.tr(), border: const OutlineInputBorder()),
                  ),
                ]),
              ),
              actions: [
                TextButton(onPressed: saving ? null : () => Navigator.pop(c, false), child: Text('common.cancel'.tr())),
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          final value = double.tryParse(scoreText.text.trim().replaceAll(',', '.'));
                          if (value == null || value < 0 || value > max) {
                            setDialog(() => error = 'staff_exams.grade_invalid'.tr(namedArgs: {'max': _num(max)}));
                            return;
                          }
                          setDialog(() => saving = true);
                          try {
                            await _repo.grade(a.id, value, comment.text);
                            if (c.mounted) Navigator.pop(c, true);
                          } catch (e) {
                            setDialog(() {
                              saving = false;
                              error = StaffExamsRepository.messageOf(e);
                            });
                          }
                        },
                  child: Text('staff_exams.grade_save'.tr()),
                ),
              ],
            ));
      },
    );
    scoreText.dispose();
    comment.dispose();
    if (saved == true) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('staff_exams.grade_saved'.tr())));
      _load();
    }
  }

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: '$label: ', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Color(0xFF334155))),
          TextSpan(text: value, style: const TextStyle(fontSize: 13, color: Color(0xFF334155))),
        ])),
      );
}
