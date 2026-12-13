import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import 'data/staff_discussions_repository.dart';

/// Students' questions on lessons, like the website's discussions page:
/// each question with its thread, reply as staff, delete.
class StaffDiscussionsScreen extends StatefulWidget {
  const StaffDiscussionsScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffDiscussionsScreen> createState() => _StaffDiscussionsScreenState();
}

String _fmtMoment(int sec) => '${sec ~/ 60}:${(sec % 60).toString().padLeft(2, '0')}';

String _where(StaffDiscussion d) =>
    [d.courseTitle, d.lectureTitle, d.lessonTitle].where((e) => e.isNotEmpty).join(' • ');

class _StaffDiscussionsScreenState extends State<StaffDiscussionsScreen> {
  final _repo = StaffDiscussionsRepository();
  final List<StaffDiscussion> _items = [];
  bool _loaded = false;
  bool _loadingMore = false;
  bool _unanswered = false;
  int _page = 1;
  bool _hasMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final page = await _repo.list(unanswered: _unanswered);
      if (!mounted) return;
      setState(() {
        _items
          ..clear()
          ..addAll(page.items);
        _page = page.page;
        _hasMore = page.hasMore;
        _loaded = true;
      });
    } catch (e) {
      if (mounted) setState(() => _error = StaffDiscussionsRepository.messageOf(e));
    }
  }

  Future<void> _more() async {
    setState(() => _loadingMore = true);
    try {
      final page = await _repo.list(page: _page + 1, unanswered: _unanswered);
      if (!mounted) return;
      setState(() {
        final seen = _items.map((e) => e.id).toSet();
        _items.addAll(page.items.where((e) => !seen.contains(e.id)));
        _page = page.page;
        _hasMore = page.hasMore;
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(StaffDiscussionsRepository.messageOf(e))));
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _setUnanswered(bool v) {
    if (v == _unanswered) return;
    setState(() {
      _unanswered = v;
      _loaded = false;
      _items.clear();
    });
    _load();
  }

  Future<void> _open(StaffDiscussion d) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => _ThreadScreen(access: widget.access, root: d)));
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
        title: Text('staff_discussions.title'.tr(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ),
      body: !widget.access.can('discussions.view')
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('staff_discussions.no_permission'.tr(), textAlign: TextAlign.center)))
          : RefreshIndicator(onRefresh: _load, child: _body()),
    );
  }

  Widget _body() {
    if (_error != null && _items.isEmpty) {
      return ListView(children: [
        const SizedBox(height: 120),
        const Icon(Icons.cloud_off, size: 48, color: Color(0xFF94A3B8)),
        Padding(padding: const EdgeInsets.all(16), child: Text(_error!, textAlign: TextAlign.center)),
        Center(child: FilledButton(onPressed: _load, child: Text('common.retry'.tr()))),
      ]);
    }
    if (!_loaded) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(builder: (context, box) {
      final columns = box.maxWidth >= 720 ? 2 : 1;
      return CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            sliver: SliverToBoxAdapter(
              child: Wrap(spacing: 8, children: [
                ChoiceChip(label: Text('staff_discussions.filter_all'.tr()), selected: !_unanswered, onSelected: (_) => _setUnanswered(false)),
                ChoiceChip(label: Text('staff_discussions.filter_unanswered'.tr()), selected: _unanswered, onSelected: (_) => _setUnanswered(true)),
              ]),
            ),
          ),
          if (_items.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: 100),
                child: Column(children: [
                  const Icon(Icons.forum_outlined, size: 56, color: Color(0xFF94A3B8)),
                  const SizedBox(height: 12),
                  Text('staff_discussions.empty'.tr(), textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF475569))),
                ]),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              sliver: SliverGrid(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisExtent: 160, crossAxisSpacing: 12, mainAxisSpacing: 12),
                delegate: SliverChildBuilderDelegate((_, i) => _card(_items[i]), childCount: _items.length),
              ),
            ),
          if (_hasMore)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 32),
                child: Center(
                  child: _loadingMore
                      ? const CircularProgressIndicator()
                      : OutlinedButton(onPressed: _more, child: Text('staff_discussions.load_more'.tr())),
                ),
              ),
            )
          else
            const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      );
    });
  }

  Widget _card(StaffDiscussion d) {
    final date = d.createdAt?.toLocal();
    final where = _where(d);
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _open(d),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(d.authorName.isEmpty ? 'staff_discussions.student'.tr() : d.authorName,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
              ),
              if (date != null)
                Text(DateFormat('d MMM • h:mm a', context.locale.languageCode).format(date), style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
            ]),
            if (where.isNotEmpty)
              Text(where, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
            const SizedBox(height: 6),
            Expanded(
              child: d.isVoice
                  ? Row(children: [
                      const Icon(Icons.mic, size: 18, color: Color(0xFF7C3AED)),
                      const SizedBox(width: 4),
                      Text('staff_discussions.voice_note'.tr(), style: const TextStyle(color: Color(0xFF7C3AED))),
                    ])
                  : Text(d.content.isEmpty && d.imageUrl != null ? 'staff_discussions.image'.tr() : d.content,
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFF1E293B))),
            ),
            Row(children: [
              Icon(d.answered ? Icons.check_circle : Icons.help_outline, size: 16, color: d.answered ? const Color(0xFF16A34A) : const Color(0xFFEA580C)),
              const SizedBox(width: 4),
              Text(d.answered ? 'staff_discussions.answered'.tr() : 'staff_discussions.unanswered'.tr(),
                  style: TextStyle(fontSize: 12, color: d.answered ? const Color(0xFF16A34A) : const Color(0xFFEA580C))),
              const Spacer(),
              const Icon(Icons.chat_bubble_outline, size: 15, color: Color(0xFF64748B)),
              const SizedBox(width: 4),
              Text('${d.threadCount}', style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
            ]),
          ]),
        ),
      ),
    );
  }
}

/// A question and its replies; reply (to the question or to one message) and delete.
class _ThreadScreen extends StatefulWidget {
  const _ThreadScreen({required this.access, required this.root});

  final StaffAccess access;
  final StaffDiscussion root;

  @override
  State<_ThreadScreen> createState() => _ThreadScreenState();
}

class _ThreadScreenState extends State<_ThreadScreen> {
  final _repo = StaffDiscussionsRepository();
  final _text = TextEditingController();
  late StaffDiscussion _root = widget.root;
  late StaffDiscussion _target = widget.root;
  bool _sending = false;
  bool _gone = false;

  bool get _canReply => widget.access.can('discussions.reply');
  bool get _canDelete => widget.access.can('discussions.delete');

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _snack(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _reload() async {
    try {
      final fresh = await _repo.thread(_root.id);
      if (!mounted) return;
      if (fresh == null) {
        setState(() => _gone = true);
      } else {
        setState(() {
          _root = fresh;
          _target = fresh;
        });
      }
    } catch (e) {
      _snack(StaffDiscussionsRepository.messageOf(e));
    }
  }

  Future<void> _send() async {
    final text = _text.text.trim();
    if (text.isEmpty) return;
    setState(() => _sending = true);
    try {
      await _repo.reply(_target, text);
      _text.clear();
      _snack('staff_discussions.replied'.tr());
      await _reload();
    } catch (e) {
      _snack(StaffDiscussionsRepository.messageOf(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _delete(StaffDiscussion d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('staff_discussions.delete_title'.tr()),
        content: Text(d.id == _root.id ? 'staff_discussions.delete_question_confirm'.tr() : 'staff_discussions.delete_confirm'.tr()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text('common.cancel'.tr())),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('staff_discussions.delete'.tr(), style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _repo.delete(d.id);
      if (!mounted) return;
      if (d.id == _root.id) {
        Navigator.pop(context);
      } else {
        _snack('staff_discussions.deleted'.tr());
        await _reload();
      }
    } catch (e) {
      _snack(StaffDiscussionsRepository.messageOf(e));
    }
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) _snack('errors.request_failed'.tr());
  }

  @override
  Widget build(BuildContext context) {
    final where = _where(_root);
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Text('staff_discussions.thread_title'.tr(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ),
      body: _gone
          ? Center(child: Text('staff_discussions.gone'.tr()))
          : Column(children: [
              Expanded(
                child: RefreshIndicator(
                  onRefresh: _reload,
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 820),
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.all(16),
                        children: [
                          if (where.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(where, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                            ),
                          ..._messages(_root, 0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_canReply) _composer(),
            ]),
    );
  }

  List<Widget> _messages(StaffDiscussion d, int depth) => [
        Padding(
          padding: EdgeInsetsDirectional.only(start: (depth.clamp(0, 4)) * 18.0, bottom: 10),
          child: _message(d, depth == 0),
        ),
        for (final r in d.replies) ..._messages(r, depth + 1),
      ];

  Widget _message(StaffDiscussion d, bool isRoot) {
    final date = d.createdAt?.toLocal();
    final selected = _canReply && _target.id == d.id;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: d.byStaff ? const Color(0xFFEEF2FF) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: selected ? AppColors.primaryBlue : const Color(0xFFE2E8F0), width: selected ? 1.5 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Text(d.authorName.isEmpty ? 'staff_discussions.student'.tr() : d.authorName,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold)),
          ),
          if (d.byStaff)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: AppColors.primaryBlue, borderRadius: BorderRadius.circular(6)),
              child: Text('staff_discussions.staff_badge'.tr(), style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold)),
            ),
        ]),
        Row(children: [
          if (date != null)
            Text(DateFormat('d MMM • h:mm a', context.locale.languageCode).format(date), style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
          if (isRoot) ...[
            const SizedBox(width: 8),
            const Icon(Icons.play_circle_outline, size: 13, color: Color(0xFF64748B)),
            const SizedBox(width: 2),
            Text(_fmtMoment(d.moment), style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
          ],
        ]),
        const SizedBox(height: 6),
        if (d.isVoice)
          OutlinedButton.icon(
            onPressed: d.content.isEmpty ? null : () => _openUrl(d.content),
            icon: const Icon(Icons.play_arrow),
            label: Text('staff_discussions.play_voice'.tr()),
          )
        else if (d.content.isNotEmpty)
          SelectableText(d.content, style: const TextStyle(color: Color(0xFF1E293B))),
        if (d.imageUrl != null) ...[
          const SizedBox(height: 8),
          GestureDetector(
            onTap: () => _openUrl(d.imageUrl!),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.network(d.imageUrl!, height: 180, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Icon(Icons.broken_image_outlined)),
            ),
          ),
        ],
        if (_canReply || _canDelete)
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            if (_canReply)
              TextButton.icon(
                onPressed: () => setState(() => _target = d),
                icon: const Icon(Icons.reply, size: 18),
                label: Text('staff_discussions.reply'.tr()),
              ),
            if (_canDelete)
              IconButton(
                tooltip: 'staff_discussions.delete'.tr(),
                onPressed: () => _delete(d),
                icon: const Icon(Icons.delete_outline, color: Colors.red, size: 20),
              ),
          ]),
      ]),
    );
  }

  Widget _composer() => Material(
        color: Colors.white,
        elevation: 8,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              if (_target.id != _root.id)
                Row(children: [
                  Expanded(
                    child: Text(
                      'staff_discussions.replying_to'.tr(namedArgs: {'name': _target.authorName.isEmpty ? 'staff_discussions.student'.tr() : _target.authorName}),
                      style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                    ),
                  ),
                  IconButton(icon: const Icon(Icons.close, size: 18), onPressed: () => setState(() => _target = _root)),
                ]),
              Row(children: [
                Expanded(
                  child: TextField(
                    controller: _text,
                    enabled: !_sending,
                    minLines: 1,
                    maxLines: 5,
                    decoration: InputDecoration(hintText: 'staff_discussions.reply_hint'.tr(), border: const OutlineInputBorder(), isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: AppColors.primaryBlue),
                  onPressed: _sending ? null : _send,
                  icon: _sending
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.send, color: Colors.white),
                ),
              ]),
            ]),
          ),
        ),
      );
}
