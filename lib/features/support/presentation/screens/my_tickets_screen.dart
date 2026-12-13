import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../data/issue_repository.dart';
import '../widgets/issue_thread.dart';

/// The student's own support tickets, each with its conversation: the
/// support team's replies and a box to answer back.
class MyTicketsScreen extends StatefulWidget {
  const MyTicketsScreen({super.key, this.openIssueId});

  /// Opens this ticket straight away (from a "reply from support" notification).
  final String? openIssueId;

  @override
  State<MyTicketsScreen> createState() => _MyTicketsScreenState();
}

class _MyTicketsScreenState extends State<MyTicketsScreen> {
  final _repo = IssueRepository();
  List<Map<String, dynamic>>? _tickets;
  String? _error;
  bool _openedFromNotification = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    final result = await _repo.getIssues();
    if (!mounted) return;
    if (result['success'] != true) {
      setState(() => _error = result['message']?.toString() ?? 'errors.failed_load_reports'.tr());
      return;
    }
    final rows = (result['data'] as List? ?? const []).whereType<Map>().map((e) {
      final m = Map<String, dynamic>.from(e);
      return m['attributes'] is Map ? {...Map<String, dynamic>.from(m['attributes'] as Map), 'id': m['id'] ?? m['attributes']['id']} : m;
    }).toList();
    setState(() => _tickets = rows);
    final target = widget.openIssueId;
    if (target != null && !_openedFromNotification) {
      _openedFromNotification = true;
      final ticket = rows.firstWhere((t) => '${t['id']}' == target, orElse: () => {'id': target});
      _open(ticket);
    }
  }

  static String statusKey(String? status) => switch ((status ?? 'new').toLowerCase()) {
        'completed' || 'resolved' || 'closed' => 'support.status_done',
        'in processing' || 'in_processing' => 'support.status_working',
        _ => 'support.status_new',
      };

  Future<void> _open(Map<String, dynamic> ticket) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => _TicketScreen(ticket: ticket)));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final tickets = _tickets;
    final fmt = DateFormat('d MMM yyyy', context.locale.languageCode);
    return Scaffold(
      backgroundColor: AppColors.backgroundWhite,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('support.my_tickets'.tr(), style: const TextStyle(color: AppColors.textDark, fontWeight: FontWeight.bold)),
        iconTheme: const IconThemeData(color: AppColors.textDark),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: _error != null
            ? ListView(children: [
                const SizedBox(height: 120),
                Padding(padding: const EdgeInsets.all(24), child: Text(_error!, textAlign: TextAlign.center)),
                Center(child: FilledButton(onPressed: _load, child: Text('common.retry'.tr()))),
              ])
            : tickets == null
                ? const Center(child: CircularProgressIndicator())
                : tickets.isEmpty
                    ? ListView(children: [
                        const SizedBox(height: 120),
                        const Icon(Icons.support_agent, size: 56, color: Color(0xFF94A3B8)),
                        Padding(padding: const EdgeInsets.all(24), child: Text('support.no_tickets'.tr(), textAlign: TextAlign.center)),
                      ])
                    : ListView.separated(
                        padding: const EdgeInsets.all(16),
                        itemCount: tickets.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, i) {
                          final t = tickets[i];
                          final replies = int.tryParse('${t['replies_count'] ?? 0}') ?? 0;
                          final created = DateTime.tryParse('${t['created_at'] ?? ''}');
                          return Material(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(16),
                              onTap: () => _open(t),
                              child: Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
                                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Row(children: [
                                    Text(statusKey(t['status']?.toString()).tr(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
                                    const Spacer(),
                                    if (created != null) Text(fmt.format(created.toLocal()), style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                                  ]),
                                  const SizedBox(height: 6),
                                  Text('${t['description'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                                  if (replies > 0) ...[
                                    const SizedBox(height: 6),
                                    Text('support.replies_count'.tr(namedArgs: {'n': '$replies'}), style: const TextStyle(fontSize: 12, color: Color(0xFF16A34A), fontWeight: FontWeight.w600)),
                                  ],
                                ]),
                              ),
                            ),
                          );
                        },
                      ),
      ),
    );
  }
}

class _TicketScreen extends StatelessWidget {
  const _TicketScreen({required this.ticket});
  final Map<String, dynamic> ticket;

  @override
  Widget build(BuildContext context) {
    final description = '${ticket['description'] ?? ''}'.trim();
    return Scaffold(
      backgroundColor: AppColors.backgroundWhite,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        title: Text('support.ticket'.tr(), style: const TextStyle(color: AppColors.textDark, fontWeight: FontWeight.bold)),
        iconTheme: const IconThemeData(color: AppColors.textDark),
      ),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (description.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_MyTicketsScreenState.statusKey(ticket['status']?.toString()).tr(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
              const SizedBox(height: 6),
              SelectableText(description),
            ]),
          ),
        const SizedBox(height: 12),
        IssueThread(issueId: '${ticket['id']}'),
      ]),
    );
  }
}
