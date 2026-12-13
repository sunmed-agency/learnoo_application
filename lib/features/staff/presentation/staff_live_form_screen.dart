import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../data/staff_live_repository.dart';

/// New or edited live session, like the website's schedule / edit forms:
/// subjects, title, start and end, active or draft, waiting room, chat, and
/// the lecture the session's lesson goes in (a new one by default).
class StaffLiveFormScreen extends StatefulWidget {
  const StaffLiveFormScreen({super.key, this.room});

  final StaffLiveRoom? room;

  @override
  State<StaffLiveFormScreen> createState() => _StaffLiveFormScreenState();
}

class _StaffLiveFormScreenState extends State<StaffLiveFormScreen> {
  final _repo = StaffLiveRepository();
  final _title = TextEditingController();
  final _description = TextEditingController();
  List<Map<String, String>>? _courses;
  List<Map<String, String>> _lectures = const [];
  final Set<String> _courseIds = {};
  String _lecture = 'new';
  late DateTime _start;
  late DateTime _end;
  bool _active = true;
  bool _waitingRoom = false;
  bool _chat = true;
  bool _saving = false;
  String? _error;

  bool get _editing => widget.room != null;

  @override
  void initState() {
    super.initState();
    final r = widget.room;
    final now = DateTime.now();
    _start = r?.startedAt?.toLocal() ?? DateTime(now.year, now.month, now.day, now.hour, now.minute).add(const Duration(minutes: 10));
    _end = r?.endedAt?.toLocal() ?? _start.add(const Duration(hours: 1));
    if (r != null) {
      _title.text = r.title;
      _description.text = r.description;
      _courseIds.addAll(r.courseIds);
      _active = !r.isDraft;
      _waitingRoom = r.waitingRoom;
      _chat = r.enableChat;
      _lecture = r.lessonLectureId ?? 'keep';
    }
    _loadCourses();
  }

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _loadCourses() async {
    try {
      final courses = await _repo.courses();
      if (!mounted) return;
      setState(() => _courses = courses);
      _loadLectures();
    } catch (e) {
      if (mounted) setState(() => _error = StaffLiveRepository.messageOf(e));
    }
  }

  /// Lectures of the first chosen subject (the lesson goes in one of them).
  Future<void> _loadLectures() async {
    if (_courseIds.isEmpty) {
      setState(() => _lectures = const []);
      return;
    }
    try {
      final lectures = await _repo.lectures(_courseIds.first);
      if (mounted) setState(() => _lectures = lectures);
    } catch (_) {
      if (mounted) setState(() => _lectures = const []);
    }
  }

  Future<DateTime?> _pick(DateTime initial) async {
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return null;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(initial));
    if (time == null) return null;
    return DateTime(date.year, date.month, date.day, time.hour, time.minute);
  }

  static String _api(DateTime d) => DateFormat('yyyy-MM-dd HH:mm:ss', 'en').format(d);

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _courseIds.isEmpty) {
      setState(() => _error = 'staff.form_required'.tr());
      return;
    }
    if (!_end.isAfter(_start)) {
      setState(() => _error = 'staff.form_end_after_start'.tr());
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final payload = <String, dynamic>{
      'course_ids': _courseIds.map(int.parse).toList(),
      'title': _title.text.trim(),
      'description': _description.text.trim(),
      'started_at': _api(_start),
      'ended_at': _api(_end),
      'publication_status': _active ? 'active' : 'draft',
      'waiting_room': _waitingRoom,
      'enable_chat': _chat,
      if (!_editing) 'is_public': 'included',
      if (_lecture == 'new') 'new_lecture': true,
      if (_lecture != 'new' && _lecture != 'keep') 'lecture_id': int.tryParse(_lecture),
    };
    try {
      await _repo.save(payload, id: widget.room?.id);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      // Kept on screen (e.g. too many sessions at the same time).
      if (mounted) setState(() => _error = StaffLiveRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  InputDecoration _input(String label) => InputDecoration(
        labelText: label,
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      );

  @override
  Widget build(BuildContext context) {
    final fmt = DateFormat('EEE d MMM yyyy • h:mm a', context.locale.languageCode);
    final courses = _courses;
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Text(_editing ? 'staff.edit_session'.tr() : 'staff.new_session'.tr()),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            TextField(controller: _title, decoration: _input('staff.form_title'.tr())),
            const SizedBox(height: 12),
            TextField(controller: _description, maxLines: 3, decoration: _input('staff.form_description'.tr())),
            const SizedBox(height: 20),
            Text('staff.form_courses'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (courses == null)
              const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
            else
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final c in courses)
                  FilterChip(
                    label: Text(c['title']!),
                    selected: _courseIds.contains(c['id']),
                    onSelected: (on) {
                      setState(() => on ? _courseIds.add(c['id']!) : _courseIds.remove(c['id']));
                      _loadLectures();
                    },
                  ),
              ]),
            const SizedBox(height: 20),
            Text('staff.form_lecture'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: ValueKey('lectures-${_courseIds.join(",")}-${_lectures.length}'),
              initialValue: _lecture == 'keep' || _lecture == 'new' || _lectures.any((l) => l['id'] == _lecture) ? _lecture : 'new',
              isExpanded: true,
              decoration: _input(''),
              items: [
                if (_editing) DropdownMenuItem(value: 'keep', child: Text('staff.form_lecture_keep'.tr())),
                DropdownMenuItem(value: 'new', child: Text('staff.form_lecture_new'.tr())),
                for (final l in _lectures) DropdownMenuItem(value: l['id'], child: Text(l['title']!, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _lecture = v ?? 'new'),
            ),
            const SizedBox(height: 20),
            ListTile(
              tileColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              leading: const Icon(Icons.play_circle_outline),
              title: Text('staff.form_start'.tr()),
              subtitle: Text(fmt.format(_start)),
              onTap: () async {
                final picked = await _pick(_start);
                if (picked == null) return;
                setState(() {
                  final length = _end.difference(_start);
                  _start = picked;
                  _end = picked.add(length.isNegative ? const Duration(hours: 1) : length);
                });
              },
            ),
            const SizedBox(height: 8),
            ListTile(
              tileColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              leading: const Icon(Icons.stop_circle_outlined),
              title: Text('staff.form_end'.tr()),
              subtitle: Text(fmt.format(_end)),
              onTap: () async {
                final picked = await _pick(_end);
                if (picked != null) setState(() => _end = picked);
              },
            ),
            const SizedBox(height: 12),
            SwitchListTile(
              value: _active,
              onChanged: (v) => setState(() => _active = v),
              title: Text('staff.form_active'.tr()),
              subtitle: Text(_active ? 'staff.form_active_hint'.tr() : 'staff.form_draft_hint'.tr()),
            ),
            SwitchListTile(value: _waitingRoom, onChanged: (v) => setState(() => _waitingRoom = v), title: Text('staff.form_waiting_room'.tr())),
            SwitchListTile(value: _chat, onChanged: (v) => setState(() => _chat = v), title: Text('staff.form_chat'.tr())),
            if (_error != null)
              Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Text(_error!, style: const TextStyle(color: Color(0xFFB91C1C), height: 1.5)),
              ),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.primaryBlue, minimumSize: const Size.fromHeight(50)),
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(_editing ? 'staff.save'.tr() : 'staff.schedule'.tr()),
            ),
            const SizedBox(height: 32),
          ]),
        ),
      ),
    );
  }
}
