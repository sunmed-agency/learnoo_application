import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../../core/network/api_exception.dart';
import '../../data/issue_replies_repository.dart';

/// The conversation on a support ticket with a reply box: the sender's
/// messages on one side and the support team's on the other. Used by the
/// student's "My tickets" and by the support team's ticket screen.
class IssueThread extends StatefulWidget {
  const IssueThread({super.key, required this.issueId, this.canReply = true, this.repository});

  final String issueId;
  final bool canReply;
  final IssueRepliesRepository? repository;

  @override
  State<IssueThread> createState() => _IssueThreadState();
}

class _IssueThreadState extends State<IssueThread> {
  late final IssueRepliesRepository _repo = widget.repository ?? IssueRepliesRepository();
  final _text = TextEditingController();
  List<IssueReply>? _replies;
  String? _error;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final rows = await _repo.list(widget.issueId);
      if (mounted) setState(() => _replies = rows);
    } catch (e) {
      if (mounted) setState(() => _error = e is ApiException ? e.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr());
    }
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    try {
      final reply = await _repo.send(widget.issueId, text);
      _text.clear();
      if (mounted) setState(() => _replies = [...?_replies, reply]);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e is ApiException ? e.display('support.reply_failed'.tr()) : 'support.reply_failed'.tr())));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final replies = _replies;
    final fmt = DateFormat('d MMM • h:mm a', context.locale.languageCode);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('support.conversation'.tr(), style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 10),
        if (_error != null)
          Row(children: [
            Expanded(child: Text(_error!, style: const TextStyle(color: Colors.red))),
            TextButton(onPressed: _load, child: Text('common.retry'.tr())),
          ])
        else if (replies == null)
          const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
        else if (replies.isEmpty)
          Text('support.no_replies'.tr(), style: const TextStyle(color: Color(0xFF64748B)))
        else
          for (final r in replies)
            Align(
              alignment: r.mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                constraints: const BoxConstraints(maxWidth: 520),
                decoration: BoxDecoration(
                  color: r.mine ? const Color(0xFF2563EB) : (r.fromStaff ? const Color(0xFFEFF6FF) : const Color(0xFFF1F5F9)),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    [r.fromStaff ? (r.name.isEmpty ? 'support.team'.tr() : '${r.name} · ${'support.team'.tr()}') : r.name, if (r.createdAt != null) fmt.format(r.createdAt!.toLocal())]
                        .where((s) => s.isNotEmpty)
                        .join(' · '),
                    style: TextStyle(fontSize: 11, color: r.mine ? Colors.white70 : const Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 2),
                  SelectableText(r.body, style: TextStyle(color: r.mine ? Colors.white : const Color(0xFF1E293B))),
                ]),
              ),
            ),
        if (widget.canReply) ...[
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Expanded(
              child: TextField(
                controller: _text,
                minLines: 1,
                maxLines: 5,
                maxLength: 5000,
                decoration: InputDecoration(
                  hintText: 'support.reply_hint'.tr(),
                  counterText: '',
                  filled: true,
                  fillColor: const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: _sending ? null : _send,
              icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.send),
            ),
          ]),
        ],
      ]),
    );
  }
}
