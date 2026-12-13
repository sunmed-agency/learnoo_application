import 'package:easy_localization/easy_localization.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_exception.dart';

/// A subject a notification can go to (`courses[]` of `GET /v1/notifications/options`).
class NotifyCourse {
  const NotifyCourse({required this.id, required this.title, this.departmentIds = const [], this.sendable = true});

  factory NotifyCourse.fromJson(Map<String, dynamic> j) => NotifyCourse(
        id: j['id'] is int ? j['id'] as int : int.tryParse('${j['id']}') ?? 0,
        title: (j['title'] ?? '').toString(),
        departmentIds: j['department_ids'] is List
            ? (j['department_ids'] as List).map((e) => e is int ? e : int.tryParse('$e')).whereType<int>().toList()
            : const [],
        sendable: j['sendable'] != false,
      );

  final int id;
  final String title;
  final List<int> departmentIds;

  /// False for subjects only known from past notifications (not sendable now).
  final bool sendable;
}

/// An academic year / department, its name a path like "University / Faculty / Year".
class NotifyDepartment {
  const NotifyDepartment(this.id, this.name);
  final int id;
  final String name;
}

class NotifyOptions {
  const NotifyOptions({this.courses = const [], this.departments = const []});

  factory NotifyOptions.fromJson(Map<String, dynamic> j) => NotifyOptions(
        courses: j['courses'] is List
            ? (j['courses'] as List).whereType<Map>().map((e) => NotifyCourse.fromJson(Map<String, dynamic>.from(e))).where((c) => c.id > 0).toList()
            : const [],
        departments: j['departments'] is List
            ? (j['departments'] as List).whereType<Map>().map((e) {
                final id = e['id'] is int ? e['id'] as int : int.tryParse('${e['id']}') ?? 0;
                return NotifyDepartment(id, (e['name'] ?? '').toString());
              }).where((d) => d.id > 0).toList()
            : const [],
      );

  final List<NotifyCourse> courses;
  final List<NotifyDepartment> departments;

  List<NotifyCourse> get sendable => courses.where((c) => c.sendable).toList();
}

/// A student found from a phone number.
class MatchedStudent {
  const MatchedStudent({required this.id, required this.name, this.phone, this.code});

  factory MatchedStudent.fromJson(Map<String, dynamic> j) => MatchedStudent(
        id: (j['id'] ?? '').toString(),
        name: (j['name'] ?? '').toString(),
        phone: j['phone']?.toString(),
        code: j['code']?.toString(),
      );

  final String id;
  final String name;
  final String? phone;
  final String? code;
}

/// `POST /v1/notifications/match-phones` result.
class PhoneMatch {
  const PhoneMatch({this.students = const [], this.inactive = const [], this.notFound = const [], this.checked = 0});

  factory PhoneMatch.fromJson(Map<String, dynamic> j) {
    List<MatchedStudent> list(dynamic v) =>
        v is List ? v.whereType<Map>().map((e) => MatchedStudent.fromJson(Map<String, dynamic>.from(e))).toList() : const [];
    return PhoneMatch(
      students: list(j['students']),
      inactive: list(j['inactive']),
      notFound: j['not_found'] is List ? (j['not_found'] as List).map((e) => '$e').toList() : const [],
      checked: j['checked'] is num ? (j['checked'] as num).toInt() : 0,
    );
  }

  /// Active students: the ones a notification reaches.
  final List<MatchedStudent> students;
  final List<MatchedStudent> inactive;
  final List<String> notFound;
  final int checked;
}

/// Sending notifications to students, like the website's "Send to students"
/// tab (`notificationsApi` in the dashboard's `src/lib/api.ts`).
class StaffNotifyRepository {
  StaffNotifyRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  /// Splits pasted text (one number per line, or separated by commas / spaces).
  static List<String> splitPhones(String text) =>
      text.split(RegExp(r'[\s,;،]+')).map((e) => e.trim()).where((e) => RegExp(r'\d').hasMatch(e)).toSet().toList();

  Future<NotifyOptions> options() async {
    final body = await _api.get('/v1/notifications/options');
    return NotifyOptions.fromJson(body is Map ? Map<String, dynamic>.from(body) : const {});
  }

  Future<PhoneMatch> matchPhones(List<String> phones) async {
    final body = await _api.post('/v1/notifications/match-phones', body: {'phones': phones});
    return PhoneMatch.fromJson(body is Map ? Map<String, dynamic>.from(body) : const {});
  }

  /// `POST /v1/notifications/send`: to the students of [courseIds], to the
  /// students [userIds], or (neither given) to every active student.
  /// Returns how many notifications were sent.
  Future<int> send({required String title, required String message, List<int>? courseIds, List<String>? userIds}) async {
    final body = await _api.post('/v1/notifications/send', body: {
      'title': title,
      'message': message,
      if (courseIds != null && courseIds.isNotEmpty) 'course_ids': courseIds,
      if (userIds != null && userIds.isNotEmpty) 'user_ids': userIds,
    });
    final sent = body is Map ? body['sent'] : null;
    return sent is num ? sent.toInt() : 0;
  }
}
