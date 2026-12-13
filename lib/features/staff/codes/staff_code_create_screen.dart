import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../students/staff_ui.dart';
import 'data/staff_codes_repository.dart';

/// Make activation codes for a subject or one of its lessons, like the
/// website's "generate codes" form (1 to 100 at a time). Pops `true` once
/// codes were made.
class StaffCodeCreateScreen extends StatefulWidget {
  const StaffCodeCreateScreen({super.key, this.courses = const [], this.initialCourseId});

  /// Subjects already loaded by the list; loaded again when empty.
  final List<StaffCodeItem> courses;
  final String? initialCourseId;

  @override
  State<StaffCodeCreateScreen> createState() => _StaffCodeCreateScreenState();
}

class _StaffCodeCreateScreenState extends State<StaffCodeCreateScreen> {
  final _repo = StaffCodesRepository();
  final _count = TextEditingController(text: '1');

  late List<StaffCodeItem> _courses = widget.courses;
  String? _coursesError;
  String _type = StaffCodeType.course;
  String? _courseId;
  List<StaffCodeItem>? _lessons;
  bool _lessonsLoading = false;
  String? _lessonId;
  bool _saving = false;
  List<String>? _made;

  @override
  void initState() {
    super.initState();
    _courseId = widget.initialCourseId;
    if (_courses.isEmpty) _loadCourses();
  }

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  Future<void> _loadCourses() async {
    setState(() => _coursesError = null);
    try {
      final c = await _repo.courses();
      if (mounted) setState(() => _courses = c);
    } catch (e) {
      if (mounted) setState(() => _coursesError = StaffCodesRepository.messageOf(e));
    }
  }

  Future<void> _loadLessons() async {
    final id = _courseId;
    if (id == null) return;
    setState(() {
      _lessons = null;
      _lessonId = null;
      _lessonsLoading = true;
    });
    try {
      final l = await _repo.lessons(id);
      if (mounted && id == _courseId) setState(() => _lessons = l);
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffCodesRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _lessonsLoading = false);
    }
  }

  int get _quantity => int.tryParse(_count.text.trim()) ?? 0;

  bool get _ready =>
      _courseId != null && (_type == StaffCodeType.course || _lessonId != null) && _quantity >= 1 && _quantity <= 100;

  Future<void> _submit() async {
    if (!_ready) return;
    setState(() => _saving = true);
    try {
      final codes = await _repo.create(
        type: _type,
        itemId: _type == StaffCodeType.course ? _courseId! : _lessonId!,
        count: _quantity,
      );
      if (mounted) setState(() => _made = codes);
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffCodesRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String get _itemTitle {
    final list = _type == StaffCodeType.course ? _courses : (_lessons ?? const <StaffCodeItem>[]);
    final id = _type == StaffCodeType.course ? _courseId : _lessonId;
    for (final i in list) {
      if (i.id == id) return i.title;
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final made = _made;
    return PopScope<bool>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, made != null);
      },
      child: Scaffold(
        backgroundColor: StaffUi.background,
        appBar: StaffUi.appBar('staff_codes.create_title'.tr()),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: made != null ? _result(made) : _form(),
          ),
        ),
      ),
    );
  }

  Widget _form() {
    return ListView(padding: const EdgeInsets.all(16), children: [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: StaffUi.card(),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('staff_codes.type'.tr(), style: const TextStyle(fontWeight: FontWeight.bold, color: StaffUi.ink)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: StaffCodeType.course, label: Text('staff_codes.type_subject'.tr()), icon: const Icon(Icons.menu_book_outlined)),
              ButtonSegment(value: StaffCodeType.chapter, label: Text('staff_codes.type_lesson'.tr()), icon: const Icon(Icons.play_lesson_outlined)),
            ],
            selected: {_type},
            onSelectionChanged: (s) {
              setState(() => _type = s.first);
              if (_type == StaffCodeType.chapter && _lessons == null) _loadLessons();
            },
          ),
          const SizedBox(height: 16),
          if (_coursesError != null)
            Row(children: [
              Expanded(child: Text(_coursesError!, style: const TextStyle(color: Colors.red))),
              TextButton(onPressed: _loadCourses, child: Text('common.retry'.tr())),
            ])
          else
            DropdownButtonFormField<String>(
              initialValue: _courses.any((c) => c.id == _courseId) ? _courseId : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: 'staff_codes.subject'.tr(), border: const OutlineInputBorder()),
              items: [for (final c in _courses) DropdownMenuItem(value: c.id, child: Text(c.title, overflow: TextOverflow.ellipsis))],
              onChanged: (v) {
                setState(() {
                  _courseId = v;
                  _lessons = null;
                  _lessonId = null;
                });
                if (_type == StaffCodeType.chapter) _loadLessons();
              },
            ),
          if (_type == StaffCodeType.chapter) ...[
            const SizedBox(height: 12),
            if (_lessonsLoading)
              const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()))
            else if (_courseId != null && _lessons != null && _lessons!.isEmpty)
              Text('staff_codes.no_lessons'.tr(), style: const TextStyle(color: StaffUi.muted))
            else
              DropdownButtonFormField<String>(
                key: ValueKey('lessons-$_courseId'),
                initialValue: _lessonId,
                isExpanded: true,
                decoration: InputDecoration(labelText: 'staff_codes.lesson'.tr(), border: const OutlineInputBorder()),
                items: [for (final l in _lessons ?? const <StaffCodeItem>[]) DropdownMenuItem(value: l.id, child: Text(l.title, overflow: TextOverflow.ellipsis))],
                onChanged: (v) => setState(() => _lessonId = v),
              ),
          ],
          const SizedBox(height: 12),
          TextField(
            controller: _count,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(3)],
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: 'staff_codes.count'.tr(),
              helperText: 'staff_codes.count_hint'.tr(),
              border: const OutlineInputBorder(),
              errorText: _count.text.isNotEmpty && (_quantity < 1 || _quantity > 100) ? 'staff_codes.count_hint'.tr() : null,
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _ready && !_saving ? _submit : null,
            icon: _saving
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.add),
            label: Text('staff_codes.generate'.tr()),
          ),
        ]),
      ),
    ]);
  }

  Widget _result(List<String> codes) {
    final all = codes.join('\n');
    return ListView(padding: const EdgeInsets.all(16), children: [
      Container(
        padding: const EdgeInsets.all(16),
        decoration: StaffUi.card(borderColor: const Color(0xFFA7F3D0)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Icon(Icons.check_circle, color: Color(0xFF059669)),
            const SizedBox(width: 8),
            Expanded(
              child: Text('staff_codes.made'.tr(namedArgs: {'count': '${codes.length}'}),
                  style: const TextStyle(fontWeight: FontWeight.bold, color: StaffUi.ink)),
            ),
          ]),
          if (_itemTitle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(_itemTitle, style: const TextStyle(color: StaffUi.muted))),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: all));
                if (mounted) StaffUi.snack(context, 'staff_codes.copied_all'.tr());
              },
              icon: const Icon(Icons.copy_all, size: 18),
              label: Text('staff_codes.copy_all'.tr()),
            ),
            OutlinedButton.icon(
              onPressed: () => SharePlus.instance.share(ShareParams(text: all)),
              icon: const Icon(Icons.share, size: 18),
              label: Text('staff_codes.share'.tr()),
            ),
          ]),
          const Divider(height: 24),
          for (var i = 0; i < codes.length; i++)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Text('${i + 1}', style: const TextStyle(color: StaffUi.faint)),
              title: SelectableText(codes[i],
                  textDirection: TextDirection.ltr, style: const TextStyle(fontFamily: 'monospace', fontWeight: FontWeight.bold, letterSpacing: 1.5)),
              trailing: IconButton(
                icon: const Icon(Icons.copy, size: 18),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: codes[i]));
                  if (mounted) StaffUi.snack(context, 'staff_codes.copied'.tr());
                },
              ),
            ),
        ]),
      ),
      const SizedBox(height: 12),
      OutlinedButton(onPressed: () => Navigator.pop(context, true), child: Text('staff_codes.done'.tr())),
    ]);
  }
}
