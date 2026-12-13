import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import '../students/staff_ui.dart';
import 'data/staff_codes_repository.dart';
import 'staff_code_create_screen.dart';

/// Activation codes: list (search, subject, used / available), copy or share
/// a code, make new ones and delete. Teachers see only the codes they made
/// (the server limits the list).
class StaffCodesScreen extends StatefulWidget {
  const StaffCodesScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffCodesScreen> createState() => _StaffCodesScreenState();
}

class _StaffCodesScreenState extends State<StaffCodesScreen> {
  final _repo = StaffCodesRepository();
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;

  List<StaffCodeItem> _courses = const [];
  String? _courseId;
  bool? _used;

  List<StaffCode>? _rows;
  String? _error;
  int _page = 1;
  bool _hasMore = false;
  bool _loadingMore = false;
  String? _busy;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _more();
    });
    _repo.courses().then((c) {
      if (mounted) setState(() => _courses = c);
    }).catchError((_) {});
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() => _error = null);
    try {
      final page = await _repo.list(search: _search.text, courseId: _courseId, used: _used);
      if (!mounted || request != _request) return;
      setState(() {
        _rows = page.rows;
        _hasMore = page.hasMore;
        _page = 1;
      });
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = StaffCodesRepository.messageOf(e));
    }
  }

  Future<void> _more() async {
    if (!_hasMore || _loadingMore || _rows == null) return;
    final request = _request;
    setState(() => _loadingMore = true);
    try {
      final page = await _repo.list(search: _search.text, courseId: _courseId, used: _used, page: _page + 1);
      if (!mounted || request != _request) return;
      setState(() {
        _page++;
        _rows = [..._rows!, ...page.rows];
        _hasMore = page.hasMore;
      });
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffCodesRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  String _itemName(StaffCode c) {
    if (c.isCourse) {
      for (final course in _courses) {
        if (course.id == c.codeableId) return course.title;
      }
      return 'staff_codes.subject_n'.tr(namedArgs: {'id': c.codeableId});
    }
    if (c.isChapter) return 'staff_codes.lesson_n'.tr(namedArgs: {'id': c.codeableId});
    return '${c.codeableType.split(r'\').last} #${c.codeableId}';
  }

  Future<void> _copy(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (mounted) StaffUi.snack(context, 'staff_codes.copied'.tr());
  }

  Future<void> _share(StaffCode c) async {
    await SharePlus.instance.share(ShareParams(text: 'staff_codes.share_text'.tr(namedArgs: {'code': c.code, 'item': _itemName(c)})));
  }

  Future<void> _delete(StaffCode c) async {
    final ok = await StaffUi.confirm(
      context,
      title: 'staff_codes.delete_title'.tr(),
      message: 'staff_codes.delete_confirm'.tr(namedArgs: {'code': c.code}),
      confirmLabel: 'staff_codes.delete'.tr(),
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = c.id);
    try {
      await _repo.delete(c.id);
      if (!mounted) return;
      setState(() => _rows = _rows?.where((r) => r.id != c.id).toList());
      StaffUi.snack(context, 'staff_codes.deleted'.tr());
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffCodesRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _create() async {
    final made = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => StaffCodeCreateScreen(courses: _courses, initialCourseId: _courseId)),
    );
    if (made == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: StaffUi.background,
      appBar: StaffUi.appBar('staff_codes.title'.tr()),
      floatingActionButton: widget.access.can('codes.create')
          ? FloatingActionButton.extended(
              backgroundColor: AppColors.primaryBlue,
              foregroundColor: Colors.white,
              onPressed: _create,
              icon: const Icon(Icons.add),
              label: Text('staff_codes.create'.tr()),
            )
          : null,
      body: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
          child: Column(children: [
            TextField(
              controller: _search,
              onChanged: _onSearch,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                hintText: 'staff_codes.search_hint'.tr(),
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                filled: true,
                fillColor: StaffUi.background,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: StaffUi.border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: StaffUi.border)),
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: DropdownButtonFormField<String?>(
                  initialValue: _courseId,
                  isExpanded: true,
                  isDense: true,
                  decoration: InputDecoration(
                    labelText: 'staff_codes.subject'.tr(),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  items: [
                    DropdownMenuItem<String?>(value: null, child: Text('staff_codes.all_subjects'.tr())),
                    for (final c in _courses)
                      DropdownMenuItem<String?>(value: c.id, child: Text(c.title, overflow: TextOverflow.ellipsis)),
                  ],
                  onChanged: (v) {
                    setState(() => _courseId = v);
                    _load();
                  },
                ),
              ),
              const SizedBox(width: 8),
              DropdownButton<bool?>(
                value: _used,
                underline: const SizedBox.shrink(),
                items: [
                  DropdownMenuItem<bool?>(value: null, child: Text('staff_codes.all'.tr())),
                  DropdownMenuItem<bool?>(value: false, child: Text('staff_codes.available'.tr())),
                  DropdownMenuItem<bool?>(value: true, child: Text('staff_codes.used'.tr())),
                ],
                onChanged: (v) {
                  setState(() => _used = v);
                  _load();
                },
              ),
            ]),
          ]),
        ),
        Expanded(child: RefreshIndicator(onRefresh: _load, child: _body())),
      ]),
    );
  }

  Widget _body() {
    if (_error != null) return StaffUi.error(_error!, _load);
    final rows = _rows;
    if (rows == null) return const Center(child: CircularProgressIndicator());
    if (rows.isEmpty) return StaffUi.empty(Icons.qr_code_2, 'staff_codes.empty'.tr());
    return LayoutBuilder(builder: (context, box) {
      final columns = StaffUi.columns(box.maxWidth);
      return GridView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisExtent: 132, crossAxisSpacing: 12, mainAxisSpacing: 12),
        itemCount: rows.length + (_hasMore ? 1 : 0),
        itemBuilder: (_, i) => i >= rows.length ? const Center(child: CircularProgressIndicator()) : _card(rows[i]),
      );
    });
  }

  Widget _card(StaffCode c) {
    final busy = _busy == c.id;
    final (String status, Color color) =
        c.isUsed ? ('staff_codes.used'.tr(), const Color(0xFF64748B)) : ('staff_codes.available'.tr(), const Color(0xFF059669));
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: StaffUi.card(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: SelectableText(
                c.code,
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, letterSpacing: 1.5, fontFamily: 'monospace', color: StaffUi.ink),
              ),
            ),
          ),
          StaffUi.badge(status, color),
          if (busy)
            const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
          else
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'copy' => _copy(c.code),
                'share' => _share(c),
                _ => _delete(c),
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'copy', child: Text('staff_codes.copy'.tr())),
                PopupMenuItem(value: 'share', child: Text('staff_codes.share'.tr())),
                if (widget.access.can('codes.delete'))
                  PopupMenuItem(value: 'delete', child: Text('staff_codes.delete'.tr(), style: const TextStyle(color: Colors.red))),
              ],
            ),
        ]),
        Row(children: [
          Icon(c.isChapter ? Icons.play_lesson_outlined : Icons.menu_book_outlined, size: 16, color: AppColors.primaryBlue),
          const SizedBox(width: 6),
          Expanded(child: Text(_itemName(c), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13, color: StaffUi.ink))),
        ]),
        const Spacer(),
        Row(children: [
          Expanded(
            child: Text(
              c.isUsed && c.usedBy != null ? 'staff_codes.used_by'.tr(namedArgs: {'name': c.usedBy!}) : StaffUi.date(context, c.createdAt),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: StaffUi.muted),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'staff_codes.copy'.tr(),
            icon: const Icon(Icons.copy, size: 18, color: StaffUi.muted),
            onPressed: () => _copy(c.code),
          ),
        ]),
      ]),
    );
  }
}
