import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import 'data/staff_notify_repository.dart';

enum _Audience { courses, students, all }

/// Send a notification to students (app and platform), like the website's
/// "Send to students" tab: the students of chosen subjects, specific
/// students found from a pasted list of phone numbers, or every active
/// student. A teacher sends to their own subjects only.
class StaffSendNotificationScreen extends StatefulWidget {
  const StaffSendNotificationScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffSendNotificationScreen> createState() => _StaffSendNotificationScreenState();
}

class _StaffSendNotificationScreenState extends State<StaffSendNotificationScreen> {
  final _repo = StaffNotifyRepository();
  final _title = TextEditingController();
  final _message = TextEditingController();
  final _phones = TextEditingController();

  NotifyOptions? _options;
  String? _error;
  _Audience _audience = _Audience.courses;
  final Set<int> _selected = {};
  PhoneMatch? _match;
  bool _matching = false;
  bool _sending = false;

  /// The server refuses "all students" and specific students for a teacher.
  bool get _teacher => widget.access.isInstructor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _message.dispose();
    _phones.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final options = await _repo.options();
      if (mounted) setState(() => _options = options);
    } catch (e) {
      if (mounted) setState(() => _error = StaffNotifyRepository.messageOf(e));
    }
  }

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _findStudents() async {
    final phones = StaffNotifyRepository.splitPhones(_phones.text);
    if (phones.isEmpty) return _snack('staff_notify.phones_empty'.tr());
    setState(() => _matching = true);
    try {
      final match = await _repo.matchPhones(phones);
      if (mounted) setState(() => _match = match);
    } catch (e) {
      _snack(StaffNotifyRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _matching = false);
    }
  }

  Future<void> _pickCourses() async {
    final options = _options;
    if (options == null) return;
    final picked = await showModalBottomSheet<Set<int>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16))),
      builder: (_) => _CoursePicker(options: options, initial: _selected),
    );
    if (picked != null && mounted) {
      setState(() => _selected
        ..clear()
        ..addAll(picked));
    }
  }

  Future<void> _send() async {
    final title = _title.text.trim(), message = _message.text.trim();
    if (title.isEmpty || message.isEmpty) return _snack('staff_notify.fill_title_message'.tr());
    final audience = _teacher ? _Audience.courses : _audience;
    String target;
    switch (audience) {
      case _Audience.courses:
        if (_selected.isEmpty) return _snack('staff_notify.choose_course'.tr());
        target = 'staff_notify.confirm_courses'.tr(namedArgs: {'n': '${_selected.length}'});
      case _Audience.students:
        final n = _match?.students.length ?? 0;
        if (n == 0) return _snack('staff_notify.choose_students'.tr());
        target = 'staff_notify.confirm_students'.tr(namedArgs: {'n': '$n'});
      case _Audience.all:
        target = 'staff_notify.confirm_all'.tr();
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('staff_notify.confirm_title'.tr()),
        content: Text('$target\n\n«$title»'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('common.cancel'.tr())),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: Text('staff_notify.send'.tr())),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _sending = true);
    try {
      final sent = await _repo.send(
        title: title,
        message: message,
        courseIds: audience == _Audience.courses ? _selected.toList() : null,
        userIds: audience == _Audience.students ? _match!.students.map((s) => s.id).toList() : null,
      );
      if (!mounted) return;
      if (sent == 0) {
        _snack(audience == _Audience.students ? 'staff_notify.sent_none_students'.tr() : 'staff_notify.sent_none_courses'.tr());
      } else {
        _snack('staff_notify.sent'.tr(namedArgs: {'n': '$sent'}));
        _title.clear();
        _message.clear();
      }
    } catch (e) {
      _snack(StaffNotifyRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Text('staff_notify.title'.tr(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ),
      body: !widget.access.can('notifications.send')
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('staff_notify.no_permission'.tr(), textAlign: TextAlign.center)))
          : _body(),
    );
  }

  Widget _body() {
    if (_error != null) {
      return RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          const SizedBox(height: 120),
          const Icon(Icons.cloud_off, size: 48, color: Color(0xFF94A3B8)),
          Padding(padding: const EdgeInsets.all(16), child: Text(_error!, textAlign: TextAlign.center)),
          Center(child: FilledButton(onPressed: _load, child: Text('common.retry'.tr()))),
        ]),
      );
    }
    if (_options == null) return const Center(child: CircularProgressIndicator());
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _card([
              Text('staff_notify.audience'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              if (_teacher)
                Text('staff_notify.teacher_hint'.tr(), style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)))
              else
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final a in _Audience.values)
                    ChoiceChip(
                      label: Text('staff_notify.audience_${a.name}'.tr()),
                      selected: _audience == a,
                      onSelected: _sending ? null : (_) => setState(() => _audience = a),
                    ),
                ]),
              const SizedBox(height: 12),
              ..._audienceBody(),
            ]),
            const SizedBox(height: 12),
            _card([
              TextField(
                controller: _title,
                maxLength: 255,
                enabled: !_sending,
                decoration: InputDecoration(labelText: 'staff_notify.field_title'.tr(), border: const OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _message,
                maxLength: 2000,
                minLines: 4,
                maxLines: 8,
                enabled: !_sending,
                decoration: InputDecoration(labelText: 'staff_notify.field_message'.tr(), alignLabelWithHint: true, border: const OutlineInputBorder()),
              ),
            ]),
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: AppColors.primaryBlue, minimumSize: const Size.fromHeight(48)),
              onPressed: _sending ? null : _send,
              icon: _sending
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.send),
              label: Text(_sending ? 'staff_notify.sending'.tr() : 'staff_notify.send'.tr()),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _audienceBody() {
    final audience = _teacher ? _Audience.courses : _audience;
    switch (audience) {
      case _Audience.all:
        return [Text('staff_notify.all_hint'.tr(), style: const TextStyle(color: Color(0xFF475569)))];
      case _Audience.courses:
        final courses = {for (final c in _options!.courses) c.id: c};
        return [
          OutlinedButton.icon(
            onPressed: _sending ? null : _pickCourses,
            icon: const Icon(Icons.menu_book_outlined),
            label: Text(_selected.isEmpty
                ? 'staff_notify.choose_courses'.tr()
                : 'staff_notify.courses_chosen'.tr(namedArgs: {'n': '${_selected.length}'})),
          ),
          if (_selected.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final id in _selected)
                InputChip(
                  label: Text(courses[id]?.title ?? '#$id', overflow: TextOverflow.ellipsis),
                  onDeleted: _sending ? null : () => setState(() => _selected.remove(id)),
                ),
            ]),
          ],
        ];
      case _Audience.students:
        final match = _match;
        return [
          Text('staff_notify.phones_hint'.tr(), style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
          const SizedBox(height: 8),
          TextField(
            controller: _phones,
            minLines: 3,
            maxLines: 8,
            enabled: !_sending,
            keyboardType: TextInputType.multiline,
            onChanged: (_) {
              if (_match != null) setState(() => _match = null);
            },
            decoration: InputDecoration(hintText: '01000000000\n01100000000', border: const OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: _matching || _sending ? null : _findStudents,
              icon: _matching
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.person_search_outlined),
              label: Text('staff_notify.find_students'.tr()),
            ),
          ),
          if (match != null) ...[
            const SizedBox(height: 8),
            Text('staff_notify.match_found'.tr(namedArgs: {'n': '${match.students.length}', 'checked': '${match.checked}'}),
                style: const TextStyle(color: Color(0xFF16A34A), fontWeight: FontWeight.w600)),
            if (match.inactive.isNotEmpty)
              Text('staff_notify.match_inactive'.tr(namedArgs: {'n': '${match.inactive.length}'}), style: const TextStyle(color: Color(0xFFB45309))),
            if (match.notFound.isNotEmpty)
              Text('staff_notify.match_not_found'.tr(namedArgs: {'n': '${match.notFound.length}', 'list': match.notFound.take(20).join('، ')}),
                  style: const TextStyle(color: Color(0xFFDC2626))),
          ],
        ];
    }
  }

  Widget _card(List<Widget> children) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
}

/// Choose subjects: search, filter by academic year, tick many.
class _CoursePicker extends StatefulWidget {
  const _CoursePicker({required this.options, required this.initial});

  final NotifyOptions options;
  final Set<int> initial;

  @override
  State<_CoursePicker> createState() => _CoursePickerState();
}

class _CoursePickerState extends State<_CoursePicker> {
  late final Set<int> _picked = {...widget.initial};
  String _query = '';
  int? _department;

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final departments = {for (final d in widget.options.departments) d.id: d.name};
    final courses = widget.options.sendable
        .where((c) => _department == null || c.departmentIds.contains(_department))
        .where((c) => q.isEmpty || c.title.toLowerCase().contains(q) || c.departmentIds.any((d) => (departments[d] ?? '').toLowerCase().contains(q)))
        .toList();
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.8,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(children: [
              Expanded(child: Text('staff_notify.choose_courses'.tr(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
              FilledButton(onPressed: () => Navigator.pop(context, _picked), child: Text('staff_notify.done'.tr(namedArgs: {'n': '${_picked.length}'}))),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'staff_notify.search_courses'.tr(), border: const OutlineInputBorder(), isDense: true),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          if (widget.options.departments.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: DropdownButtonFormField<int?>(
                initialValue: _department,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'staff_notify.department'.tr(), border: const OutlineInputBorder(), isDense: true),
                items: [
                  DropdownMenuItem<int?>(value: null, child: Text('staff_notify.all_departments'.tr())),
                  for (final d in widget.options.departments)
                    DropdownMenuItem<int?>(value: d.id, child: Text(d.name, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _department = v),
              ),
            ),
          if (courses.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: () => setState(() {
                  final all = courses.every((c) => _picked.contains(c.id));
                  for (final c in courses) {
                    all ? _picked.remove(c.id) : _picked.add(c.id);
                  }
                }),
                child: Text('staff_notify.toggle_all'.tr()),
              ),
            ),
          Expanded(
            child: courses.isEmpty
                ? Center(child: Text('staff_notify.no_courses'.tr()))
                : ListView.builder(
                    itemCount: courses.length,
                    itemBuilder: (_, i) {
                      final c = courses[i];
                      final path = c.departmentIds.map((d) => departments[d]).whereType<String>().join(' • ');
                      return CheckboxListTile(
                        value: _picked.contains(c.id),
                        title: Text(c.title),
                        subtitle: path.isEmpty ? null : Text(path, style: const TextStyle(fontSize: 11)),
                        onChanged: (v) => setState(() => v == true ? _picked.add(c.id) : _picked.remove(c.id)),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
