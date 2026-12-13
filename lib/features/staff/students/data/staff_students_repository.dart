import 'package:easy_localization/easy_localization.dart';

import '../../../../core/network/api_client.dart';
import '../../../../core/network/api_exception.dart';
import 'staff_students_models.dart';

/// Students, their notes / devices / views, and device-transfer requests.
/// Same endpoints as the website (`studentsApi`, `studentNotesApi`,
/// `studentInsightsApi`, `ownerOperationsApi`); the server checks the
/// account's role, scope and permissions on each call.
class StaffStudentsRepository {
  StaffStudentsRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;
  static const perPage = 20;

  static String messageOf(Object error) =>
      error is ApiException ? error.display('errors.request_failed'.tr()) : 'errors.request_failed'.tr();

  /// `GET /v1/student?role=0`: `search` matches name, email, phone and code.
  Future<StaffStudentPage> list({String search = '', int page = 1}) async {
    final body = await _api.get('/v1/student', query: {
      'role': '0',
      'page': '$page',
      'perPage': '$perPage',
      if (search.trim().isNotEmpty) 'search': search.trim(),
    });
    return StaffStudentPage.fromBody(body, perPage: perPage);
  }

  Future<StaffStudent> show(String id) async {
    final body = await _api.get('/v1/student/$id');
    final data = body is Map ? body['data'] : null;
    return StaffStudent(data is Map ? Map<String, dynamic>.from(data) : const {});
  }

  /// `PUT /v1/student/{id}`. `feedback` is sent back as it was: the server
  /// writes whatever comes (or null) into it.
  Future<void> update(StaffStudent student, {
    required String firstName,
    required String lastName,
    required String phone,
    required String email,
    required int status,
  }) async {
    await _api.put('/v1/student/${student.id}', body: {
      'first_name': firstName,
      'last_name': lastName,
      'phone': phone,
      if (email.isNotEmpty) 'email': email,
      'status': status,
      'feedback': student.feedback,
    });
  }

  /// `POST /v1/student/{id}/remove-activation` for one subject.
  Future<void> removeCourse(String studentId, String courseId) => _api.post(
        '/v1/student/$studentId/remove-activation',
        body: {'item_id': int.tryParse(courseId) ?? courseId, 'item_type': 'course'},
      );

  Future<List<StaffStudentNote>> notes(String studentId) async {
    final body = await _api.get('/v1/student/$studentId/notes');
    final data = body is Map ? body['data'] : null;
    return data is List ? data.whereType<Map>().map((e) => StaffStudentNote(Map<String, dynamic>.from(e))).toList() : const [];
  }

  Future<void> addNote(String studentId, String text) => _api.post('/v1/student/$studentId/notes', body: {'body': text});

  Future<void> deleteNote(String studentId, String noteId) => _api.delete('/v1/student/$studentId/notes/$noteId');

  Future<StaffStudentDevices> devices(String studentId) async {
    final body = await _api.get('/v1/student/$studentId/devices');
    final data = body is Map ? body['data'] : null;
    return StaffStudentDevices(data is Map ? Map<String, dynamic>.from(data) : const {});
  }

  Future<StaffStudentViews> views(String studentId) async {
    final body = await _api.get('/v1/student/$studentId/views');
    final data = body is Map ? body['data'] : null;
    return StaffStudentViews(data is Map ? Map<String, dynamic>.from(data) : const {});
  }

  // ----- device transfers (the id is the student's) -----

  Future<List<StaffDeviceTransfer>> deviceTransfers() async {
    final body = await _api.get('/v1/owner/device-transfers');
    final data = body is Map ? body['data'] : null;
    return data is List ? data.whereType<Map>().map((e) => StaffDeviceTransfer(Map<String, dynamic>.from(e))).toList() : const [];
  }

  Future<void> approveDevice(String studentId) => _api.post('/v1/owner/device-transfers/$studentId/approve');
  Future<void> cancelDevice(String studentId) => _api.post('/v1/owner/device-transfers/$studentId/cancel');
  Future<void> resetDevice(String studentId) => _api.post('/v1/owner/device-transfers/$studentId/reset');
}

/// The landing page's join requests (`/v1/owner/subscription-requests`).
class StaffSubscriptionRequestsRepository {
  StaffSubscriptionRequestsRepository({ApiClient? api}) : _api = api ?? ApiClient();

  final ApiClient _api;
  static const _base = '/v1/owner/subscription-requests';

  Future<StaffSubscriptionPage> list({String? status, String search = '', int page = 1}) async {
    final body = await _api.get(_base, query: {
      'page': '$page',
      'status': ?status,
      if (search.trim().isNotEmpty) 'search': search.trim(),
    });
    return StaffSubscriptionPage.fromBody(body);
  }

  Future<StaffSubscriptionRequest> update(String id, {String? status, String? notes, bool setNotes = false}) async {
    final body = await _api.patch('$_base/$id', body: {
      'status': ?status,
      if (setNotes) 'owner_notes': (notes ?? '').trim().isEmpty ? null : notes!.trim(),
    });
    final data = body is Map ? body['data'] : null;
    return StaffSubscriptionRequest(data is Map ? Map<String, dynamic>.from(data) : const {});
  }

  Future<void> delete(String id) => _api.delete('$_base/$id');
}
