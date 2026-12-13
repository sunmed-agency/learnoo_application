import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import 'data/staff_students_models.dart';
import 'data/staff_students_repository.dart';
import 'staff_ui.dart';

/// One student, as on the website's student profile, cut to what fits a
/// phone: details, activated subjects, devices, notes and views. Each action
/// shows only when the account may do it; the server checks it again.
class StaffStudentDetailsScreen extends StatefulWidget {
  const StaffStudentDetailsScreen({super.key, required this.access, required this.studentId, this.initial});

  final StaffAccess access;
  final String studentId;

  /// The row from the list, shown while the full profile loads.
  final StaffStudent? initial;

  @override
  State<StaffStudentDetailsScreen> createState() => _StaffStudentDetailsScreenState();
}

class _StaffStudentDetailsScreenState extends State<StaffStudentDetailsScreen> {
  final _repo = StaffStudentsRepository();
  StaffStudent? _student;
  String? _error;
  List<StaffStudentNote>? _notes;
  String? _notesError;
  StaffStudentDevices? _devices;
  String? _devicesError;
  StaffStudentViews? _views;
  String? _viewsError;
  bool _showAllViews = false;
  bool _busy = false;

  /// Something changed here: the list reloads on the way back.
  bool _changed = false;

  StaffAccess get _access => widget.access;

  // Teachers have a read-only profile on the website; the server refuses
  // them editing, removing activations and the devices of a student.
  bool get _canEdit => _access.can('students.edit') && !_access.isInstructor;
  bool get _canDeactivate => _access.can('students.deactivate') && !_access.isInstructor;
  bool get _canNotes => _access.can('students.notes');
  bool get _seesDevices => !_access.isInstructor;
  bool get _canViews => _access.can('views.view');

  @override
  void initState() {
    super.initState();
    _student = widget.initial;
    _loadAll();
  }

  Future<void> _loadAll() async {
    await Future.wait([
      _loadStudent(),
      _loadNotes(),
      if (_seesDevices) _loadDevices(),
      if (_canViews) _loadViews(),
    ]);
  }

  Future<void> _loadStudent() async {
    setState(() => _error = null);
    try {
      final s = await _repo.show(widget.studentId);
      if (mounted) setState(() => _student = s);
    } catch (e) {
      if (mounted) setState(() => _error = StaffStudentsRepository.messageOf(e));
    }
  }

  Future<void> _loadNotes() async {
    try {
      final n = await _repo.notes(widget.studentId);
      if (mounted) {
        setState(() {
          _notes = n;
          _notesError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _notesError = StaffStudentsRepository.messageOf(e));
    }
  }

  Future<void> _loadDevices() async {
    try {
      final d = await _repo.devices(widget.studentId);
      if (mounted) {
        setState(() {
          _devices = d;
          _devicesError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _devicesError = StaffStudentsRepository.messageOf(e));
    }
  }

  Future<void> _loadViews() async {
    try {
      final v = await _repo.views(widget.studentId);
      if (mounted) {
        setState(() {
          _views = v;
          _viewsError = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _viewsError = StaffStudentsRepository.messageOf(e));
    }
  }

  /// Runs one action with a spinner; errors go to a SnackBar.
  Future<bool> _run(Future<void> Function() action, {String? done}) async {
    setState(() => _busy = true);
    try {
      await action();
      _changed = true;
      if (mounted && done != null) StaffUi.snack(context, done);
      return true;
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffStudentsRepository.messageOf(e));
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ----- actions -----

  Future<void> _edit() async {
    final s = _student;
    if (s == null) return;
    final saved = await showDialog<bool>(context: context, builder: (_) => _EditStudentDialog(student: s, repo: _repo));
    if (saved == true) {
      _changed = true;
      if (mounted) StaffUi.snack(context, 'staff_students.saved'.tr());
      _loadStudent();
    }
  }

  Future<void> _removeCourse(StaffStudentCourse course) async {
    final ok = await StaffUi.confirm(
      context,
      title: 'staff_students.remove_course_title'.tr(),
      message: 'staff_students.remove_course_confirm'.tr(namedArgs: {'subject': course.title}),
      confirmLabel: 'staff_students.remove_course'.tr(),
      danger: true,
    );
    if (!ok) return;
    if (await _run(() => _repo.removeCourse(widget.studentId, course.id), done: 'staff_students.course_removed'.tr())) _loadStudent();
  }

  Future<void> _addNote() async {
    final text = await showDialog<String>(context: context, builder: (_) => const _NoteDialog());
    if (text == null || text.trim().isEmpty) return;
    if (await _run(() => _repo.addNote(widget.studentId, text.trim()), done: 'staff_students.note_added'.tr())) _loadNotes();
  }

  Future<void> _deleteNote(StaffStudentNote note) async {
    final ok = await StaffUi.confirm(
      context,
      title: 'staff_students.delete_note_title'.tr(),
      message: 'staff_students.delete_note_confirm'.tr(),
      confirmLabel: 'staff_students.delete'.tr(),
      danger: true,
    );
    if (!ok) return;
    if (await _run(() => _repo.deleteNote(widget.studentId, note.id), done: 'staff_students.note_deleted'.tr())) _loadNotes();
  }

  Future<void> _device(String action) async {
    final ok = await StaffUi.confirm(
      context,
      title: 'staff_devices.${action}_title'.tr(),
      message: 'staff_devices.${action}_confirm'.tr(),
      confirmLabel: 'staff_devices.$action'.tr(),
      danger: action != 'approve',
    );
    if (!ok) return;
    final id = widget.studentId;
    final call = switch (action) {
      'approve' => () => _repo.approveDevice(id),
      'cancel' => () => _repo.cancelDevice(id),
      _ => () => _repo.resetDevice(id),
    };
    if (await _run(call, done: 'staff_devices.${action}_done'.tr())) _loadDevices();
  }

  // ----- UI -----

  @override
  Widget build(BuildContext context) {
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, _changed);
      },
      child: Scaffold(
        backgroundColor: StaffUi.background,
        appBar: StaffUi.appBar(
          _student?.name ?? 'staff_students.student'.tr(),
          actions: [
            if (_canEdit && _student != null)
              IconButton(tooltip: 'staff_students.edit'.tr(), icon: const Icon(Icons.edit_outlined), onPressed: _busy ? null : _edit),
          ],
          bottom: _busy ? const PreferredSize(preferredSize: Size.fromHeight(2), child: LinearProgressIndicator(minHeight: 2)) : null,
        ),
        body: RefreshIndicator(onRefresh: _loadAll, child: _body()),
      ),
    );
  }

  Widget _body() {
    final s = _student;
    if (s == null) {
      return _error != null ? StaffUi.error(_error!, _loadAll) : const Center(child: CircularProgressIndicator());
    }
    final first = <Widget>[
      if (_error != null) _inlineError(_error!, _loadStudent),
      _profile(s),
      _courses(s),
      if (_seesDevices) _devicesCard(),
    ];
    final second = <Widget>[
      _notesCard(),
      if (_canViews) _viewsCard(),
    ];
    return LayoutBuilder(builder: (context, box) {
      if (StaffUi.columns(box.maxWidth) == 2) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Column(children: first)),
            const SizedBox(width: 12),
            Expanded(child: Column(children: second)),
          ]),
        );
      }
      return ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 32), children: [...first, ...second]);
    });
  }

  Widget _inlineError(String message, VoidCallback retry) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFFEF2F2), borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Expanded(child: Text(message, style: const TextStyle(color: Color(0xFFB91C1C), fontSize: 13))),
          TextButton(onPressed: retry, child: Text('common.retry'.tr())),
        ]),
      );

  Widget _profile(StaffStudent s) {
    final status = s.status == 1 ? 'active' : (s.status == 2 ? 'suspended' : 'inactive');
    return StaffUi.section(
      'staff_students.profile'.tr(),
      trailing: StaffUi.badge('staff_students.status_$status'.tr(), s.active ? const Color(0xFF059669) : const Color(0xFFB45309)),
      children: [
        Row(children: [
          CircleAvatar(
            radius: 28,
            backgroundColor: AppColors.primaryBlue.withValues(alpha: 0.1),
            foregroundImage: s.image != null ? NetworkImage(s.image!) : null,
            child: Text(s.name.characters.first, style: TextStyle(color: AppColors.primaryBlue, fontWeight: FontWeight.bold, fontSize: 20)),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(s.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: StaffUi.ink))),
        ]),
        const SizedBox(height: 8),
        StaffUi.row('staff_students.code'.tr(), s.code, ltr: true),
        StaffUi.row('staff_students.phone'.tr(), s.phone, ltr: true),
        StaffUi.row('staff_students.email'.tr(), s.email, ltr: true),
        StaffUi.row('staff_students.university'.tr(), s.university),
        StaffUi.row('staff_students.faculty'.tr(), s.faculty),
        if (s.centers.isNotEmpty) StaffUi.row('staff_students.centers'.tr(), s.centers.join('، ')),
        StaffUi.row('staff_students.joined'.tr(), s.createdAt == null ? null : StaffUi.date(context, s.createdAt)),
      ],
    );
  }

  Widget _courses(StaffStudent s) {
    final courses = s.courses;
    return StaffUi.section('staff_students.subjects'.tr(), trailing: Text('${courses.length}', style: const TextStyle(color: StaffUi.muted)), children: [
      if (courses.isEmpty) Text('staff_students.no_subjects'.tr(), style: const TextStyle(color: StaffUi.muted, fontSize: 13)),
      for (final c in courses)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Icon(Icons.menu_book_outlined, size: 18, color: AppColors.primaryBlue),
            const SizedBox(width: 8),
            Expanded(child: Text(c.title, style: const TextStyle(fontSize: 14, color: StaffUi.ink))),
            if (_canDeactivate)
              IconButton(
                tooltip: 'staff_students.remove_course'.tr(),
                icon: const Icon(Icons.remove_circle_outline, color: Colors.red, size: 20),
                onPressed: _busy ? null : () => _removeCourse(c),
              ),
          ]),
        ),
    ]);
  }

  Widget _deviceBox(String title, StaffDeviceInfo? d, {Color color = StaffUi.background}) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: StaffUi.muted)),
          const SizedBox(height: 4),
          if (d == null)
            Text('staff_devices.no_device'.tr(), style: const TextStyle(fontSize: 13, color: StaffUi.muted))
          else ...[
            Text(d.label.isEmpty ? '—' : d.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: StaffUi.ink)),
            Text(
              [if (d.ip != null) 'IP ${d.ip}', if (d.at != null) StaffUi.date(context, d.at)].join(' · '),
              style: const TextStyle(fontSize: 12, color: StaffUi.faint),
            ),
          ],
        ]),
      );

  Widget _devicesCard() {
    final d = _devices;
    return StaffUi.section('staff_students.devices'.tr(), children: [
      if (_devicesError != null && d == null)
        _inlineError(_devicesError!, _loadDevices)
      else if (d == null)
        const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
      else ...[
        Text(
          'staff_devices.changes_left'.tr(namedArgs: {'left': '${d.changesRemaining}', 'limit': '${d.changesLimit}'}),
          style: const TextStyle(fontSize: 13, color: StaffUi.muted),
        ),
        _deviceBox('staff_devices.current'.tr(), d.bound),
        if (d.pending != null) _deviceBox('staff_devices.requested'.tr(), d.pending, color: const Color(0xFFF4F5FD)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (d.pending != null && _access.can('devices.approve'))
            FilledButton.icon(
              onPressed: _busy || d.changesRemaining <= 0 ? null : () => _device('approve'),
              icon: const Icon(Icons.check, size: 18),
              label: Text('staff_devices.approve'.tr()),
            ),
          if (d.pending != null && _access.can('devices.cancel'))
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
              onPressed: _busy ? null : () => _device('cancel'),
              icon: const Icon(Icons.close, size: 18),
              label: Text('staff_devices.cancel'.tr()),
            ),
          if (_access.can('devices.reset') && (d.bound != null || d.pending != null))
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _device('reset'),
              icon: const Icon(Icons.phonelink_erase_outlined, size: 18),
              label: Text('staff_devices.reset'.tr()),
            ),
        ]),
      ],
    ]);
  }

  Widget _notesCard() {
    final notes = _notes;
    return StaffUi.section(
      'staff_students.notes'.tr(),
      trailing: _canNotes
          ? TextButton.icon(onPressed: _busy ? null : _addNote, icon: const Icon(Icons.add, size: 18), label: Text('staff_students.add_note'.tr()))
          : null,
      children: [
        if (_notesError != null && notes == null)
          _inlineError(_notesError!, _loadNotes)
        else if (notes == null)
          const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
        else if (notes.isEmpty)
          Text('staff_students.no_notes'.tr(), style: const TextStyle(color: StaffUi.muted, fontSize: 13))
        else
          for (final n in notes)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: const Color(0xFFFFF7F5), borderRadius: BorderRadius.circular(12)),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(n.body, style: const TextStyle(fontSize: 14, color: StaffUi.ink, height: 1.5)),
                    const SizedBox(height: 4),
                    Text(
                      [
                        if (n.authorName != null) n.authorName!,
                        if (n.authorRole != null) 'staff_students.role_${n.authorRole}'.tr(),
                        if (n.createdAt != null) StaffUi.date(context, n.createdAt),
                      ].join(' · '),
                      style: const TextStyle(fontSize: 11, color: StaffUi.faint),
                    ),
                  ]),
                ),
                if (_canNotes && n.canDelete)
                  IconButton(
                    tooltip: 'staff_students.delete'.tr(),
                    icon: const Icon(Icons.delete_outline, size: 20, color: StaffUi.faint),
                    onPressed: _busy ? null : () => _deleteNote(n),
                  ),
              ]),
            ),
      ],
    );
  }

  Widget _viewsCard() {
    final v = _views;
    final rows = v == null ? const <StaffChapterViews>[] : (_showAllViews ? v.chapters : v.chapters.take(8).toList());
    return StaffUi.section(
      'staff_students.views'.tr(),
      trailing: v == null ? null : Text('staff_students.total_views'.tr(namedArgs: {'count': '${v.totalViews}'}), style: const TextStyle(color: StaffUi.muted, fontSize: 12)),
      children: [
        if (_viewsError != null && v == null)
          _inlineError(_viewsError!, _loadViews)
        else if (v == null)
          const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
        else if (v.chapters.isEmpty)
          Text('staff_students.no_views'.tr(), style: const TextStyle(color: StaffUi.muted, fontSize: 13))
        else ...[
          for (final c in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(c.chapter, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: StaffUi.ink)),
                    Text([c.course, c.lecture].whereType<String>().join(' › '),
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: StaffUi.faint)),
                  ]),
                ),
                const SizedBox(width: 8),
                Text(
                  c.maxViews > 0 ? '${c.count} / ${c.maxViews}' : '${c.count}',
                  textDirection: TextDirection.ltr,
                  style: TextStyle(fontWeight: FontWeight.bold, color: c.remaining == 0 ? Colors.red : AppColors.primaryBlue),
                ),
              ]),
            ),
          if (v.chapters.length > 8)
            Center(
              child: TextButton(
                onPressed: () => setState(() => _showAllViews = !_showAllViews),
                child: Text(_showAllViews ? 'staff_students.show_less'.tr() : 'staff_students.show_all'.tr(namedArgs: {'count': '${v.chapters.length}'})),
              ),
            ),
        ],
      ],
    );
  }
}

/// Edit the student's basic data (`students.edit`).
class _EditStudentDialog extends StatefulWidget {
  const _EditStudentDialog({required this.student, required this.repo});

  final StaffStudent student;
  final StaffStudentsRepository repo;

  @override
  State<_EditStudentDialog> createState() => _EditStudentDialogState();
}

class _EditStudentDialogState extends State<_EditStudentDialog> {
  final _form = GlobalKey<FormState>();
  late final _first = TextEditingController(text: widget.student.firstName);
  late final _last = TextEditingController(text: widget.student.lastName);
  late final _phone = TextEditingController(text: widget.student.phone ?? '');
  late final _email = TextEditingController(text: widget.student.email ?? '');
  late int _status = widget.student.status;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _first.dispose();
    _last.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repo.update(widget.student,
          firstName: _first.text.trim(), lastName: _last.text.trim(), phone: _phone.text.trim(), email: _email.text.trim(), status: _status);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => _error = StaffStudentsRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _required(String? v) => (v ?? '').trim().isEmpty ? 'staff_students.required'.tr() : null;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('staff_students.edit'.tr()),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(controller: _first, decoration: InputDecoration(labelText: 'staff_students.first_name'.tr()), validator: _required),
              TextFormField(controller: _last, decoration: InputDecoration(labelText: 'staff_students.last_name'.tr()), validator: _required),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: 'staff_students.phone'.tr()),
                validator: _required,
              ),
              TextFormField(
                controller: _email,
                keyboardType: TextInputType.emailAddress,
                textDirection: TextDirection.ltr,
                decoration: InputDecoration(labelText: 'staff_students.email'.tr()),
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<int>(
                initialValue: _status,
                decoration: InputDecoration(labelText: 'staff_students.status'.tr()),
                items: [
                  DropdownMenuItem(value: 1, child: Text('staff_students.status_active'.tr())),
                  DropdownMenuItem(value: 0, child: Text('staff_students.status_inactive'.tr())),
                  DropdownMenuItem(value: 2, child: Text('staff_students.status_suspended'.tr())),
                ],
                onChanged: (v) => setState(() => _status = v ?? _status),
              ),
              if (_error != null)
                Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!, style: const TextStyle(color: Colors.red, fontSize: 13))),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: Text('common.cancel'.tr())),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : Text('staff_students.save'.tr()),
        ),
      ],
    );
  }
}

/// Write a note on the student.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog();

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('staff_students.add_note'.tr()),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _text,
          autofocus: true,
          minLines: 3,
          maxLines: 6,
          maxLength: 2000,
          decoration: InputDecoration(hintText: 'staff_students.note_hint'.tr(), border: const OutlineInputBorder()),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text('common.cancel'.tr())),
        FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: Text('staff_students.save'.tr())),
      ],
    );
  }
}
