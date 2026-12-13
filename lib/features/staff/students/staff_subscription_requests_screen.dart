import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import 'data/staff_students_models.dart';
import 'data/staff_students_repository.dart';
import 'staff_ui.dart';

/// Lecturers who filled in the join form on the landing page: call or
/// WhatsApp them, then set the status (and private notes), or delete spam.
class StaffSubscriptionRequestsScreen extends StatefulWidget {
  const StaffSubscriptionRequestsScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffSubscriptionRequestsScreen> createState() => _StaffSubscriptionRequestsScreenState();
}

class _StaffSubscriptionRequestsScreenState extends State<StaffSubscriptionRequestsScreen> {
  final _repo = StaffSubscriptionRequestsRepository();
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;

  /// `null` = all. The website opens on "new".
  String? _status = 'new';
  List<StaffSubscriptionRequest>? _rows;
  Map<String, int> _counts = const {};
  String? _error;
  int _page = 1;
  bool _hasMore = false;
  bool _loadingMore = false;
  String? _busy;
  int _request = 0;

  static const _colors = {
    'new': Color(0xFF2137D6),
    'contacted': Color(0xFFB45309),
    'subscribed': Color(0xFF059669),
    'rejected': Color(0xFF64748B),
  };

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
    setState(() => _error = null);
    try {
      final page = await _repo.list(status: _status, search: _search.text, page: 1);
      if (!mounted || request != _request) return;
      setState(() {
        _rows = page.rows;
        _counts = page.counts;
        _hasMore = page.hasMore;
        _page = 1;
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
      final page = await _repo.list(status: _status, search: _search.text, page: _page + 1);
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
    _debounce = Timer(const Duration(milliseconds: 400), _load);
  }

  Future<void> _setStatus(StaffSubscriptionRequest r, String status) async {
    if (status == r.status) return;
    setState(() => _busy = r.id);
    try {
      await _repo.update(r.id, status: status);
      if (mounted) StaffUi.snack(context, 'staff_subs.status_saved'.tr());
      await _load();
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffStudentsRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _editNotes(StaffSubscriptionRequest r) async {
    final notes = await showDialog<String>(context: context, builder: (_) => _NotesDialog(initial: r.ownerNotes ?? ''));
    if (notes == null || notes.trim() == (r.ownerNotes ?? '')) return;
    setState(() => _busy = r.id);
    try {
      final updated = await _repo.update(r.id, notes: notes, setNotes: true);
      if (!mounted) return;
      setState(() => _rows = _rows?.map((x) => x.id == r.id && updated.id.isNotEmpty ? updated : x).toList());
      StaffUi.snack(context, 'staff_subs.notes_saved'.tr());
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffStudentsRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _delete(StaffSubscriptionRequest r) async {
    final ok = await StaffUi.confirm(
      context,
      title: 'staff_subs.delete'.tr(),
      message: 'staff_subs.delete_confirm'.tr(namedArgs: {'name': r.name}),
      confirmLabel: 'staff_subs.delete'.tr(),
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _busy = r.id);
    try {
      await _repo.delete(r.id);
      if (mounted) StaffUi.snack(context, 'staff_subs.deleted'.tr());
      await _load();
    } catch (e) {
      if (mounted) StaffUi.snack(context, StaffStudentsRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _open(String url) async {
    final ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication).catchError((_) => false);
    if (!ok && mounted) StaffUi.snack(context, 'errors.request_failed'.tr());
  }

  @override
  Widget build(BuildContext context) {
    final total = _counts.values.fold(0, (a, b) => a + b);
    return Scaffold(
      backgroundColor: StaffUi.background,
      appBar: StaffUi.appBar('staff_subs.title'.tr()),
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
                hintText: 'staff_subs.search_hint'.tr(),
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                filled: true,
                fillColor: StaffUi.background,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: StaffUi.border)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: StaffUi.border)),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 36,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                for (final s in <String?>[null, ...StaffSubscriptionRequest.statuses])
                  Padding(
                    padding: const EdgeInsetsDirectional.only(end: 6),
                    child: ChoiceChip(
                      label: Text('${'staff_subs.status_${s ?? 'all'}'.tr()} (${s == null ? total : (_counts[s] ?? 0)})'),
                      selected: _status == s,
                      onSelected: (_) {
                        setState(() => _status = s);
                        _load();
                      },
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
    if (_error != null) return StaffUi.error(_error!, _load);
    final rows = _rows;
    if (rows == null) return const Center(child: CircularProgressIndicator());
    if (rows.isEmpty) return StaffUi.empty(Icons.inbox_outlined, 'staff_subs.empty'.tr());
    return LayoutBuilder(builder: (context, box) {
      final columns = StaffUi.columns(box.maxWidth);
      final width = (box.maxWidth - 32 - (columns - 1) * 12) / columns;
      return ListView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          Wrap(spacing: 12, runSpacing: 12, children: [for (final r in rows) SizedBox(width: width, child: _card(r))]),
          if (_hasMore) const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
        ],
      );
    });
  }

  Widget _card(StaffSubscriptionRequest r) {
    final access = widget.access;
    final canUpdate = access.can('subscriptions.update');
    final busy = _busy == r.id;
    final color = _colors[r.status] ?? StaffUi.muted;
    final plan = r.planName == null
        ? 'staff_subs.no_plan'.tr()
        : [
            r.planName!,
            if (r.planPrice != null) '${NumberFormat.decimalPattern('en').format(r.planPrice)} ${'staff_subs.per_month'.tr()}',
            if (r.planMaxStudents != null) 'staff_subs.up_to'.tr(namedArgs: {'count': '${r.planMaxStudents}'}),
          ].join(' · ');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: StaffUi.card(borderColor: r.status == 'new' ? AppColors.primaryBlue.withValues(alpha: 0.3) : null),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(r.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: StaffUi.ink))),
          StaffUi.badge('staff_subs.status_${r.status}'.tr(), color),
          if (access.can('subscriptions.delete'))
            IconButton(
              tooltip: 'staff_subs.delete'.tr(),
              icon: const Icon(Icons.delete_outline, color: StaffUi.faint),
              onPressed: _busy != null ? null : () => _delete(r),
            ),
        ]),
        Text(
          [
            'staff_subs.sent_at'.tr(namedArgs: {'date': StaffUi.date(context, r.createdAt)}),
            if (r.contactedAt != null) 'staff_subs.contacted_at'.tr(namedArgs: {'date': StaffUi.date(context, r.contactedAt)}),
          ].join(' · '),
          style: const TextStyle(fontSize: 12, color: StaffUi.muted),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(color: const Color(0xFFF4F5FD), borderRadius: BorderRadius.circular(10)),
          child: Text('${'staff_subs.plan'.tr()}: $plan', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.primaryBlue)),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          FilledButton.icon(
            onPressed: () => _open('tel:${r.phone}'),
            icon: const Icon(Icons.call, size: 18),
            label: Text(r.phone, textDirection: TextDirection.ltr),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
            onPressed: () => _open(r.whatsapp),
            icon: const Icon(Icons.chat, size: 18),
            label: Text('staff_subs.whatsapp'.tr()),
          ),
          if (r.email != null)
            OutlinedButton.icon(
              onPressed: () => _open('mailto:${r.email}'),
              icon: const Icon(Icons.mail_outline, size: 18),
              label: Text(r.email!, textDirection: TextDirection.ltr),
            ),
        ]),
        const SizedBox(height: 6),
        if (r.university != null || r.faculty != null)
          StaffUi.row('staff_subs.university'.tr(), [r.university, r.faculty].whereType<String>().join(' · ')),
        if (r.subjects != null) StaffUi.row('staff_subs.subjects'.tr(), r.subjects),
        if (r.studentsCount != null) StaffUi.row('staff_subs.students'.tr(), '${r.studentsCount}'),
        if (r.message != null) ...[
          const SizedBox(height: 4),
          Text('staff_subs.message'.tr(), style: const TextStyle(fontSize: 12, color: StaffUi.muted)),
          Text(r.message!, style: const TextStyle(fontSize: 14, color: StaffUi.ink, height: 1.5)),
        ],
        const Divider(height: 20),
        if (r.ownerNotes != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('${'staff_subs.notes'.tr()}: ${r.ownerNotes}', style: const TextStyle(fontSize: 13, color: StaffUi.ink)),
          ),
        if (busy)
          const Center(child: Padding(padding: EdgeInsets.all(6), child: CircularProgressIndicator()))
        else if (canUpdate)
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: ValueKey('status-${r.id}-${r.status}'),
                initialValue: StaffSubscriptionRequest.statuses.contains(r.status) ? r.status : null,
                isDense: true,
                decoration: InputDecoration(
                  labelText: 'staff_subs.change_status'.tr(),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                ),
                items: [
                  for (final s in StaffSubscriptionRequest.statuses) DropdownMenuItem(value: s, child: Text('staff_subs.status_$s'.tr())),
                ],
                onChanged: _busy != null
                    ? null
                    : (v) {
                        if (v != null) _setStatus(r, v);
                      },
              ),
            ),
            const SizedBox(width: 8),
            TextButton.icon(
              onPressed: _busy != null ? null : () => _editNotes(r),
              icon: const Icon(Icons.edit_note, size: 20),
              label: Text('staff_subs.notes'.tr()),
            ),
          ]),
      ]),
    );
  }
}

class _NotesDialog extends StatefulWidget {
  const _NotesDialog({required this.initial});

  final String initial;

  @override
  State<_NotesDialog> createState() => _NotesDialogState();
}

class _NotesDialogState extends State<_NotesDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('staff_subs.notes'.tr()),
      content: SizedBox(
        width: 420,
        child: TextField(
          controller: _text,
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          maxLength: 2000,
          decoration: InputDecoration(hintText: 'staff_subs.notes_hint'.tr(), border: const OutlineInputBorder()),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text('common.cancel'.tr())),
        FilledButton(onPressed: () => Navigator.pop(context, _text.text), child: Text('staff_subs.save_notes'.tr())),
      ],
    );
  }
}
