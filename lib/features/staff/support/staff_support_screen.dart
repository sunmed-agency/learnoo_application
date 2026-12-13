import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../support/presentation/widgets/issue_thread.dart';
import '../domain/staff_access.dart';
import 'data/staff_support_repository.dart';

enum _Filter { all, open, closed }

/// Support tickets, like the website's support page: the list with a filter,
/// each ticket's details and attachment, change its status, delete it.
class StaffSupportScreen extends StatefulWidget {
  const StaffSupportScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffSupportScreen> createState() => _StaffSupportScreenState();
}

/// Status colours, as on the website.
(Color, Color) _statusColors(String status) => switch (status) {
      'in processing' => (const Color(0xFFFFFBEB), const Color(0xFFB45309)),
      'completed' => (const Color(0xFFECFDF5), const Color(0xFF047857)),
      _ => (const Color(0xFFEFF6FF), const Color(0xFF1D4ED8)),
    };

(Color, Color) _priorityColors(String priority) => switch (priority) {
      'urgent' => (const Color(0xFFFEF2F2), const Color(0xFFB91C1C)),
      'low' => (const Color(0xFFF0FDF4), const Color(0xFF15803D)),
      _ => (const Color(0xFFFFF7ED), const Color(0xFFC2410C)),
    };

String _statusLabel(String status) =>
    SupportIssue.statuses.contains(status) ? 'staff_support.status_${status.replaceAll(' ', '_')}'.tr() : status;

String _priorityLabel(String p) => const {'urgent', 'medium', 'low'}.contains(p) ? 'staff_support.priority_$p'.tr() : p;

Widget _badge(String text, (Color, Color) colors) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: colors.$1, borderRadius: BorderRadius.circular(8)),
      child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: colors.$2)),
    );

/// The server only lets support, supervisors and the owner change tickets;
/// a teacher only sees the tickets they sent.
bool _canUpdate(StaffAccess a) => a.can('support.update') && !a.isInstructor;
bool _canDelete(StaffAccess a) => a.can('support.delete') && !a.isInstructor;

class _StaffSupportScreenState extends State<StaffSupportScreen> {
  final _repo = StaffSupportRepository();
  List<SupportIssue>? _issues;
  String? _error;
  _Filter _filter = _Filter.open;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final issues = await _repo.list();
      if (mounted) setState(() => _issues = issues);
    } catch (e) {
      if (mounted) setState(() => _error = StaffSupportRepository.messageOf(e));
    }
  }

  Future<void> _open(SupportIssue issue) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => _IssueDetailScreen(access: widget.access, issue: issue)));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Text('staff_support.title'.tr(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ),
      body: !widget.access.can('support.view')
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('staff_support.no_permission'.tr(), textAlign: TextAlign.center)))
          : RefreshIndicator(onRefresh: _load, child: _body()),
    );
  }

  Widget _body() {
    if (_error != null) {
      return ListView(children: [
        const SizedBox(height: 120),
        const Icon(Icons.cloud_off, size: 48, color: Color(0xFF94A3B8)),
        Padding(padding: const EdgeInsets.all(16), child: Text(_error!, textAlign: TextAlign.center)),
        Center(child: FilledButton(onPressed: _load, child: Text('common.retry'.tr()))),
      ]);
    }
    final all = _issues;
    if (all == null) return const Center(child: CircularProgressIndicator());
    final open = all.where((i) => !i.isClosed).length;
    final shown = all.where((i) => switch (_filter) {
          _Filter.all => true,
          _Filter.open => !i.isClosed,
          _Filter.closed => i.isClosed,
        }).toList();
    final counts = {_Filter.all: all.length, _Filter.open: open, _Filter.closed: all.length - open};
    return LayoutBuilder(builder: (context, box) {
      final columns = box.maxWidth >= 720 ? 2 : 1;
      return CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            sliver: SliverToBoxAdapter(
              child: Wrap(spacing: 8, runSpacing: 8, children: [
                for (final f in _Filter.values)
                  ChoiceChip(
                    label: Text('${'staff_support.filter_${f.name}'.tr()} (${counts[f]})'),
                    selected: _filter == f,
                    onSelected: (_) => setState(() => _filter = f),
                  ),
              ]),
            ),
          ),
          if (shown.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 100),
                child: Column(children: [
                  const Icon(Icons.support_agent_outlined, size: 56, color: Color(0xFF94A3B8)),
                  const SizedBox(height: 12),
                  Text('staff_support.empty'.tr(), textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF475569))),
                ]),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisExtent: 150, crossAxisSpacing: 12, mainAxisSpacing: 12),
                delegate: SliverChildBuilderDelegate((_, i) => _card(shown[i]), childCount: shown.length),
              ),
            ),
        ],
      );
    });
  }

  Widget _card(SupportIssue issue) {
    final date = issue.createdAt?.toLocal();
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(issue),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              _badge(_statusLabel(issue.status), _statusColors(issue.status)),
              const SizedBox(width: 6),
              _badge(_priorityLabel(issue.priority), _priorityColors(issue.priority)),
              const Spacer(),
              if (issue.attachment != null) const Icon(Icons.attach_file, size: 16, color: Color(0xFF64748B)),
              if (date != null)
                Text(DateFormat('d MMM', context.locale.languageCode).format(date), style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
            ]),
            const SizedBox(height: 8),
            Expanded(
              child: Text(issue.description.isEmpty ? '—' : issue.description,
                  maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF1E293B))),
            ),
            Text([issue.category, issue.type].where((e) => e.isNotEmpty).join(' • '),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
            if (issue.userName.isNotEmpty)
              Text(issue.userName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
          ]),
        ),
      ),
    );
  }
}

/// One ticket: who sent it, the report, the attachment, its status.
class _IssueDetailScreen extends StatefulWidget {
  const _IssueDetailScreen({required this.access, required this.issue});

  final StaffAccess access;
  final SupportIssue issue;

  @override
  State<_IssueDetailScreen> createState() => _IssueDetailScreenState();
}

class _IssueDetailScreenState extends State<_IssueDetailScreen> {
  final _repo = StaffSupportRepository();
  late SupportIssue _issue = widget.issue;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  /// The attachment link from the list expires after 10 minutes: fetch a fresh one.
  Future<void> _refresh() async {
    try {
      final fresh = await _repo.show(_issue.id);
      if (mounted) setState(() => _issue = SupportIssue({..._issue.raw, ...fresh.raw}));
    } catch (_) {
      // The list copy is still shown.
    }
  }

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _setStatus(String status) async {
    if (status == _issue.status) return;
    final before = _issue;
    setState(() {
      _busy = true;
      _issue = _issue.withStatus(status);
    });
    try {
      await _repo.setStatus(_issue.id, status);
      _snack('staff_support.status_saved'.tr());
    } catch (e) {
      if (mounted) setState(() => _issue = before);
      _snack(StaffSupportRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('staff_support.delete_title'.tr()),
        content: Text('staff_support.delete_confirm'.tr()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('common.cancel'.tr())),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('staff_support.delete'.tr(), style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    try {
      await _repo.delete(_issue.id);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      _snack(StaffSupportRepository.messageOf(e));
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openLink(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _snack('errors.request_failed'.tr());
    }
  }

  @override
  Widget build(BuildContext context) {
    final issue = _issue;
    final date = issue.createdAt?.toLocal();
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Text('staff_support.ticket_title'.tr(namedArgs: {'id': issue.id})),
        actions: [
          if (_canDelete(widget.access))
            IconButton(tooltip: 'staff_support.delete'.tr(), onPressed: _busy ? null : _delete, icon: const Icon(Icons.delete_outline, color: Colors.red)),
        ],
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(padding: const EdgeInsets.all(16), children: [
            _box([
              if (issue.userName.isNotEmpty) Text(issue.userName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
              if (issue.userEmail.isNotEmpty) SelectableText(issue.userEmail, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
              if (issue.userPhone.isNotEmpty) SelectableText(issue.userPhone, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
              if (date != null)
                Text(DateFormat('EEE d MMM yyyy • h:mm a', context.locale.languageCode).format(date),
                    style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8))),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                _badge(_priorityLabel(issue.priority), _priorityColors(issue.priority)),
                if (issue.category.isNotEmpty) _badge(issue.category, (const Color(0xFFF1F5F9), const Color(0xFF475569))),
                if (issue.type.isNotEmpty) _badge(issue.type, (const Color(0xFFF1F5F9), const Color(0xFF475569))),
              ]),
            ]),
            const SizedBox(height: 12),
            _box([
              Text('staff_support.status'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              if (_canUpdate(widget.access))
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final s in SupportIssue.statuses)
                    ChoiceChip(
                      label: Text(_statusLabel(s)),
                      selected: issue.status == s,
                      onSelected: _busy ? null : (_) => _setStatus(s),
                    ),
                ])
              else
                Align(alignment: AlignmentDirectional.centerStart, child: _badge(_statusLabel(issue.status), _statusColors(issue.status))),
            ]),
            const SizedBox(height: 12),
            _box([
              _field('staff_support.description', issue.description),
              _field('staff_support.steps', issue.steps),
              _field('staff_support.expected', issue.expected),
              _field('staff_support.actual', issue.actual),
              if (issue.browser != null) _field('staff_support.browser', issue.browser!),
              if (issue.pageUrl != null) ...[
                Text('staff_support.page_url'.tr(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
                InkWell(
                  onTap: () => _openLink(issue.pageUrl!),
                  child: Text(issue.pageUrl!, style: const TextStyle(color: Color(0xFF2563EB), decoration: TextDecoration.underline)),
                ),
              ],
            ]),
            if (issue.attachment != null) ...[
              const SizedBox(height: 12),
              _box([
                Text('staff_support.attachment'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                if (!issue.attachmentIsVideo)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Image.network(
                      issue.attachment!,
                      fit: BoxFit.contain,
                      height: 280,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: () => _openLink(issue.attachment!),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: Text('staff_support.open_attachment'.tr()),
                  ),
                ),
              ]),
            ],
            const SizedBox(height: 12),
            // The conversation with the sender: they get the reply in the app.
            IssueThread(issueId: issue.id, canReply: widget.access.can('support.reply')),
          ]),
        ),
      ),
    );
  }

  Widget _field(String key, String value) => value.trim().isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(key.tr(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF475569))),
            const SizedBox(height: 2),
            SelectableText(value, style: const TextStyle(color: Color(0xFF1E293B))),
          ]),
        );

  Widget _box(List<Widget> children) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
      );
}
