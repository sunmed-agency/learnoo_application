import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../domain/staff_access.dart';
import 'data/staff_overview_repository.dart';

/// The dashboard numbers, like the website's home page: the owner (or a
/// supervisor given "dashboard.view") sees the platform's figures for a
/// period; a teacher sees their own subjects' figures.
class StaffOverviewScreen extends StatefulWidget {
  const StaffOverviewScreen({super.key, required this.access});

  final StaffAccess access;

  @override
  State<StaffOverviewScreen> createState() => _StaffOverviewScreenState();
}

class _StaffOverviewScreenState extends State<StaffOverviewScreen> {
  final _repo = StaffOverviewRepository();
  StaffOverview? _data;
  String? _error;
  int _days = 30;

  bool get _teacher => widget.access.isInstructor;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final data = _teacher ? await _repo.instructor() : await _repo.owner(days: _days);
      if (mounted) setState(() => _data = data);
    } catch (e) {
      if (mounted) setState(() => _error = StaffOverviewRepository.messageOf(e));
    }
  }

  void _setDays(int days) {
    if (days == _days) return;
    setState(() {
      _days = days;
      _data = null;
    });
    _load();
  }

  String _format(OverviewStat s, String currency) {
    final locale = context.locale.languageCode;
    final n = NumberFormat.decimalPattern(locale).format(s.value);
    if (s.money) return '$n ${currency == 'EGP' ? 'staff_overview.currency_egp'.tr() : currency}';
    if (s.percent) return '$n%';
    return n;
  }

  @override
  Widget build(BuildContext context) {
    final allowed = widget.access.can('dashboard.view');
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0,
        title: Text('staff_overview.title'.tr(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ),
      body: !allowed
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('staff_overview.no_permission'.tr(), textAlign: TextAlign.center)))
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
    final data = _data;
    if (data == null) return const Center(child: CircularProgressIndicator());
    return LayoutBuilder(builder: (context, box) {
      final columns = box.maxWidth >= 720 ? 4 : 2;
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          if (!_teacher) _periodPicker(),
          if (!_teacher && data.from != null && data.to != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('staff_overview.period_range'.tr(namedArgs: {'from': data.from!, 'to': data.to!}),
                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
            ),
          if (data.stats.isNotEmpty) ...[
            _section(_teacher ? 'staff_overview.section_mine' : 'staff_overview.section_period'),
            _grid(data.stats, data.currency, columns),
          ],
          if (data.pending.isNotEmpty) ...[
            _section('staff_overview.section_pending'),
            _grid(data.pending, data.currency, columns, accent: const Color(0xFFEA580C)),
          ],
          if (data.totals.isNotEmpty) ...[
            _section('staff_overview.section_totals'),
            _grid(data.totals, data.currency, columns),
          ],
          if (data.stats.isEmpty && data.totals.isEmpty && data.pending.isEmpty)
            Padding(padding: const EdgeInsets.all(32), child: Text('staff_overview.empty'.tr(), textAlign: TextAlign.center)),
          ..._topLists(data, columns >= 4),
        ],
      );
    });
  }

  Widget _periodPicker() => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Wrap(spacing: 8, children: [
          for (final d in const [7, 30, 90, 365])
            ChoiceChip(
              label: Text('staff_overview.last_days'.tr(namedArgs: {'n': '$d'})),
              selected: _days == d,
              onSelected: (_) => _setDays(d),
            ),
        ]),
      );

  Widget _section(String key) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Text(key.tr(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
      );

  Widget _grid(List<OverviewStat> stats, String currency, int columns, {Color accent = AppColors.primaryBlue}) => GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: columns, mainAxisExtent: 104, crossAxisSpacing: 10, mainAxisSpacing: 10),
        itemCount: stats.length,
        itemBuilder: (_, i) => _statCard(stats[i], currency, accent),
      );

  Widget _statCard(OverviewStat s, String currency, Color accent) {
    final change = s.change;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('staff_overview.${s.key}'.tr(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(_format(s, currency), style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: accent)),
        ),
        if (change != null)
          Text(
            '${change >= 0 ? '▲' : '▼'} ${change.abs()}%',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: change >= 0 ? const Color(0xFF16A34A) : const Color(0xFFDC2626)),
          )
        else
          const SizedBox(height: 14),
      ]),
    );
  }

  List<Widget> _topLists(StaffOverview data, bool wide) {
    final cards = [for (final e in data.top.entries) _topCard(e.key, e.value)];
    if (cards.isEmpty) return const [];
    if (!wide) return [for (final c in cards) Padding(padding: const EdgeInsets.only(top: 12), child: c)];
    return [
      for (var i = 0; i < cards.length; i += 2)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: cards[i]),
              const SizedBox(width: 12),
              Expanded(child: i + 1 < cards.length ? cards[i + 1] : const SizedBox()),
            ]),
          ),
        ),
    ];
  }

  Widget _topCard(String key, List<OverviewRow> rows) {
    final max = rows.fold<num>(0, (m, r) => r.value > m ? r.value : m);
    final showBars = key != 'enrollments';
    final fmt = NumberFormat.decimalPattern(context.locale.languageCode);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE2E8F0))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('staff_overview.top_$key'.tr(), style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
        if (showBars)
          Text('staff_overview.top_${key}_unit'.tr(), style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8))),
        const SizedBox(height: 10),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(r.name.isEmpty ? '—' : r.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                if (showBars) Text(fmt.format(r.value), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ]),
              if (r.extra != null && r.extra!.isNotEmpty)
                Text(r.extra!, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
              if (showBars) ...[
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: max > 0 ? (r.value / max).toDouble() : 0,
                    minHeight: 6,
                    backgroundColor: const Color(0xFFF1F5F9),
                    color: AppColors.primaryBlue,
                  ),
                ),
              ],
            ]),
          ),
      ]),
    );
  }
}
