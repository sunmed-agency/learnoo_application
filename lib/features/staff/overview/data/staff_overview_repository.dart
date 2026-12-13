import 'package:easy_localization/easy_localization.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_exception.dart';

/// One number on the overview: a key (its label is `staff_overview.<key>`),
/// the value, and the change against the period before (percent) when the
/// server gives it.
class OverviewStat {
  const OverviewStat(this.key, this.value, {this.change, this.money = false, this.percent = false});

  final String key;
  final num value;
  final double? change;
  final bool money;
  final bool percent;
}

/// A row of a "top" list: a name and its number.
class OverviewRow {
  const OverviewRow(this.name, this.value, {this.extra});

  final String name;
  final num value;

  /// A second, smaller figure (e.g. an exam's average score).
  final String? extra;
}

/// What the overview screen shows, from the owner's `GET /v1/dashboard/overview`
/// or the teacher's `GET /v1/instructor/dashboard/*`.
class StaffOverview {
  const StaffOverview({
    this.stats = const [],
    this.totals = const [],
    this.pending = const [],
    this.top = const {},
    this.currency = 'EGP',
    this.from,
    this.to,
  });

  /// Figures of the chosen period.
  final List<OverviewStat> stats;

  /// Platform totals (all time).
  final List<OverviewStat> totals;

  /// What is waiting for someone to act.
  final List<OverviewStat> pending;

  /// Top lists, by key (`subjects`, `lessons`, `exams`, `teachers`, `enrollments`).
  final Map<String, List<OverviewRow>> top;
  final String currency;
  final String? from;
  final String? to;

  /// The KPI keys of `DashboardOverviewController::figures`, in the order shown.
  static const kpiKeys = [
    'new_students', 'active_students', 'buying_students', 'revenue', 'paid_activations',
    'activations', 'subject_activations', 'lesson_activations', 'lessons_watched',
    'exam_attempts', 'average_exam_score', 'live_sessions', 'community_posts',
    'community_replies', 'support_issues', 'device_requests',
  ];

  static const totalKeys = [
    'students', 'subjects_active', 'subjects_draft', 'lessons', 'exams', 'instructors',
    'library_items', 'watch_hours', 'guardians', 'students_with_device',
  ];

  static const pendingKeys = ['device_requests', 'subscription_requests', 'pre_activations', 'support_issues', 'subjects_draft'];

  static num _num(dynamic v) => v is num ? v : (num.tryParse('${v ?? ''}') ?? 0);
  static double? _double(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
  static Map<String, dynamic> _map(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : const {};
  static List<Map<String, dynamic>> _rows(dynamic v) =>
      v is List ? v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const [];

  /// The owner's (or a supervisor's) dashboard. Keys the server leaves out
  /// (students for supervisors, money without finance.view) are not shown.
  factory StaffOverview.fromOwner(Map<String, dynamic> json) {
    final kpis = _map(json['kpis']);
    final totals = _map(json['totals']);
    final pending = _map(json['pending']);
    final top = _map(json['top']);
    final period = _map(json['period']);
    return StaffOverview(
      currency: (json['currency'] ?? 'EGP').toString(),
      from: period['from']?.toString(),
      to: period['to']?.toString(),
      stats: [
        for (final k in kpiKeys)
          if (kpis[k] is Map)
            OverviewStat(k, _num(kpis[k]['value']),
                change: _double(kpis[k]['change']), money: k == 'revenue', percent: k == 'average_exam_score'),
      ],
      totals: [for (final k in totalKeys) if (totals.containsKey(k)) OverviewStat(k, _num(totals[k]))],
      pending: [for (final k in pendingKeys) if (pending.containsKey(k)) OverviewStat(k, _num(pending[k]))],
      top: {
        'subjects': [for (final r in _rows(top['subjects'])) OverviewRow((r['name'] ?? '').toString(), _num(r['activations']))],
        'lessons': [for (final r in _rows(top['lessons'])) OverviewRow((r['name'] ?? '').toString(), _num(r['viewers']))],
        'exams': [
          for (final r in _rows(top['exams']))
            OverviewRow((r['name'] ?? '').toString(), _num(r['attempts']), extra: '${_num(r['average'])}%')
        ],
        'teachers': [for (final r in _rows(top['teachers'])) OverviewRow((r['name'] ?? '').toString(), _num(r['activations']))],
      }..removeWhere((_, rows) => rows.isEmpty),
    );
  }

  /// A teacher's dashboard: `stats` and `header` data, and the latest enrollments.
  factory StaffOverview.fromInstructor(Map<String, dynamic> stats, Map<String, dynamic> header, List<dynamic> enrollments) {
    double? growth(String k) => _double(_map(stats[k])['growth']);
    num value(String k) => _num(_map(stats[k])['value']);
    final summary = _map(header['summary']);
    final money = _map(stats['monthly_revenue']);
    return StaffOverview(
      currency: (money['currency'] ?? 'EGP').toString(),
      stats: [
        if (stats.containsKey('students')) OverviewStat('students', value('students'), change: growth('students')),
        if (stats.containsKey('courses')) OverviewStat('subjects_active', value('courses')),
        if (stats.containsKey('draft_courses')) OverviewStat('subjects_draft', value('draft_courses')),
        if (stats.containsKey('live_sessions_today')) OverviewStat('live_sessions_today', value('live_sessions_today')),
        if (stats.containsKey('monthly_revenue'))
          OverviewStat('monthly_revenue', value('monthly_revenue'), change: growth('monthly_revenue'), money: true),
      ],
      pending: [
        if (summary.containsKey('pending_discussions')) OverviewStat('pending_discussions', _num(summary['pending_discussions'])),
        if (summary.containsKey('pending_questions')) OverviewStat('pending_questions', _num(summary['pending_questions'])),
      ],
      top: {
        'enrollments': [
          for (final r in _rows(enrollments))
            OverviewRow((r['student'] ?? '').toString(), 0, extra: [r['course'], r['joined']].where((e) => e != null && '$e'.isNotEmpty).join(' • '))
        ],
      }..removeWhere((_, rows) => rows.isEmpty),
    );
  }
}

class StaffOverviewRepository {
  StaffOverviewRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  static String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// `GET /v1/dashboard/overview?from=&to=` for the last [days] days.
  Future<StaffOverview> owner({int days = 30}) async {
    final to = DateTime.now();
    final from = to.subtract(Duration(days: days - 1));
    final body = await _api.get('/v1/dashboard/overview', query: {'from': _day(from), 'to': _day(to)});
    return StaffOverview.fromOwner(body is Map ? Map<String, dynamic>.from(body) : const {});
  }

  /// `GET /v1/instructor/dashboard/{stats,header,recent-enrollments}`.
  Future<StaffOverview> instructor() async {
    Map<String, dynamic> data(dynamic body) =>
        body is Map && body['data'] is Map ? Map<String, dynamic>.from(body['data'] as Map) : const {};
    final results = await Future.wait([
      _api.get('/v1/instructor/dashboard/stats'),
      _api.get('/v1/instructor/dashboard/header'),
      _api.get('/v1/instructor/dashboard/recent-enrollments'),
    ]);
    final enrollments = results[2] is Map ? (results[2] as Map)['data'] : null;
    return StaffOverview.fromInstructor(data(results[0]), data(results[1]), enrollments is List ? enrollments : const []);
  }
}
