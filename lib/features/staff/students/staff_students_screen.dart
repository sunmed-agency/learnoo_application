import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import 'data/staff_students_models.dart';
import 'data/staff_students_repository.dart';
import 'staff_student_details_screen.dart';
import 'staff_ui.dart';

/// The students list of the staff side: search by name, phone or code, then
/// open a student. Teachers see only their own students (the server limits
/// the list), supervisors those of their assignment.
class StaffStudentsScreen extends StatefulWidget {
  const StaffStudentsScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffStudentsScreen> createState() => _StaffStudentsScreenState();
}

class _StaffStudentsScreenState extends State<StaffStudentsScreen> {
  final _repo = StaffStudentsRepository();
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;

  List<StaffStudent>? _rows;
  String? _error;
  int _page = 1;
  bool _hasMore = false;
  bool _loadingMore = false;

  /// Answers of an older search that arrive late are dropped.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 300) _more();
    });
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
    setState(() {
      _error = null;
      _page = 1;
    });
    try {
      final page = await _repo.list(search: _search.text, page: 1);
      if (!mounted || request != _request) return;
      setState(() {
        _rows = page.rows;
        _hasMore = page.hasMore;
      });
    } catch (e) {
      if (mounted && request == _request) setState(() => _error = StaffStudentsRepository.messageOf(e));
    }
  }

  Future<void> _more() async {
    if (!_hasMore || _loadingMore || _rows == null) return;
    final request = _request;
    setState(() => _loadingMore = true);
    try {
      final page = await _repo.list(search: _search.text, page: _page + 1);
      if (!mounted || request != _request) return;
      setState(() {
        _page++;
        _rows = [..._rows!, ...page.rows];
        _hasMore = page.hasMore;
      });
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffStudentsRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _onSearch(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), _load);
  }

  Future<void> _open(StaffStudent student) async {
    final changed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => StaffStudentDetailsScreen(access: widget.access, studentId: student.id, initial: student)),
    );
    if (changed == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: StaffUi.background,
      appBar: StaffUi.appBar('staff_students.title'.tr()),
      body: Column(children: [
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
          child: TextField(
            controller: _search,
            onChanged: _onSearch,
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _load(),
            decoration: InputDecoration(
              hintText: 'staff_students.search_hint'.tr(),
              prefixIcon: const Icon(Icons.search),
              isDense: true,
              filled: true,
              fillColor: StaffUi.background,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: StaffUi.border)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: StaffUi.border)),
            ),
          ),
        ),
        Expanded(child: RefreshIndicator(onRefresh: _load, child: _body())),
      ]),
    );
  }

  Widget _body() {
    if (_error != null) return StaffUi.error(_error!, _load);
    final rows = _rows;
    if (rows == null) return const Center(child: CircularProgressIndicator());
    if (rows.isEmpty) {
      return StaffUi.empty(Icons.person_search_outlined,
          _search.text.trim().isEmpty ? 'staff_students.empty'.tr() : 'staff_students.no_results'.tr());
    }
    return LayoutBuilder(builder: (context, box) {
      final columns = StaffUi.columns(box.maxWidth);
      return GridView.builder(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisExtent: 92, crossAxisSpacing: 12, mainAxisSpacing: 12),
        itemCount: rows.length + (_hasMore ? 1 : 0),
        itemBuilder: (_, i) => i >= rows.length ? const Center(child: CircularProgressIndicator()) : _card(rows[i]),
      );
    });
  }

  Widget _card(StaffStudent s) {
    final details = [s.phone, s.code].whereType<String>().join(' · ');
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(s),
        child: Ink(
          padding: const EdgeInsets.all(14),
          decoration: StaffUi.card(),
          child: Row(children: [
            CircleAvatar(
              radius: 24,
              backgroundColor: AppColors.primaryBlue.withValues(alpha: 0.1),
              foregroundImage: s.image != null ? NetworkImage(s.image!) : null,
              child: Text(s.name.characters.first, style: TextStyle(color: AppColors.primaryBlue, fontWeight: FontWeight.bold)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: StaffUi.ink)),
                if (details.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(details, maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr,
                        style: const TextStyle(fontSize: 12, color: StaffUi.muted)),
                  ),
              ]),
            ),
            if (!s.active) StaffUi.badge('staff_students.status_${s.status == 2 ? 'suspended' : 'inactive'}'.tr(), const Color(0xFFB45309)),
            const Icon(Icons.chevron_right, color: StaffUi.faint),
          ]),
        ),
      ),
    );
  }
}
