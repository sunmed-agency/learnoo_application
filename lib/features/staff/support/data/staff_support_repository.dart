import 'package:easy_localization/easy_localization.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_exception.dart';

/// A support ticket (`Modules/Issue`, `GET /v1/issues`): plain JSON rows with
/// the reporter as `user`. A ticket is one report with a status; the server
/// has no replies on it.
class SupportIssue {
  SupportIssue(this.raw);

  final Map<String, dynamic> raw;

  /// The statuses the website offers, in order.
  static const statuses = ['new', 'in processing', 'completed'];

  String get id => (raw['id'] ?? '').toString();
  String get category => (raw['category'] ?? '').toString();
  String get type => (raw['type'] ?? '').toString();

  /// urgent / medium / low (medium when missing, like the website).
  String get priority {
    final p = (raw['priority'] ?? '').toString().trim().toLowerCase();
    return p.isEmpty ? 'medium' : p;
  }

  /// new / in processing / completed; `opened` and empty count as new.
  String get status {
    final s = (raw['status'] ?? '').toString().trim().toLowerCase().replaceAll('_', ' ');
    return s.isEmpty || s == 'opened' ? 'new' : s;
  }

  bool get isClosed => const {'completed', 'resolved', 'closed'}.contains(status);

  String get description => (raw['description'] ?? '').toString();
  String get steps => (raw['steps_before_problem_appears'] ?? '').toString();
  String get expected => (raw['expected_result'] ?? '').toString();
  String get actual => (raw['actual_result'] ?? '').toString();
  String? get pageUrl => _text(raw['page_url']);
  String? get browser => _text(raw['browser']);

  /// A signed link valid for 10 minutes (image or video).
  String? get attachment => _text(raw['attachment']);

  bool get attachmentIsVideo => RegExp(r'\.(mp4|webm|ogg)(\?|$)', caseSensitive: false).hasMatch(attachment ?? '');

  DateTime? get createdAt => DateTime.tryParse('${raw['created_at'] ?? ''}');

  Map<String, dynamic> get _user => raw['user'] is Map ? Map<String, dynamic>.from(raw['user'] as Map) : const {};

  String get userName => [_user['first_name'], _user['last_name']]
      .where((p) => p != null && '$p'.trim().isNotEmpty)
      .join(' ');
  String get userEmail => (_user['email'] ?? '').toString();
  String get userPhone => (_user['phone'] ?? '').toString();

  SupportIssue withStatus(String status) => SupportIssue({...raw, 'status': status});

  static String? _text(dynamic v) {
    final s = v?.toString().trim() ?? '';
    return s.isEmpty ? null : s;
  }
}

class StaffSupportRepository {
  StaffSupportRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;
  static const _base = '/v1/issues';

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  static List<SupportIssue> parseList(dynamic body) {
    final data = body is Map ? body['data'] : body;
    return data is List ? data.whereType<Map>().map((e) => SupportIssue(Map<String, dynamic>.from(e))).toList() : <SupportIssue>[];
  }

  /// Latest first (the server sorts them).
  Future<List<SupportIssue>> list() async => parseList(await _api.get(_base));

  Future<SupportIssue> show(String id) async {
    final body = await _api.get('$_base/$id');
    final data = body is Map && body['data'] is Map ? body['data'] as Map : body as Map;
    return SupportIssue(Map<String, dynamic>.from(data));
  }

  /// `PUT /v1/issues/{id}` with the new status (the only field the website changes).
  Future<void> setStatus(String id, String status) => _api.put('$_base/$id', body: {'status': status});

  Future<void> delete(String id) => _api.delete('$_base/$id');
}
