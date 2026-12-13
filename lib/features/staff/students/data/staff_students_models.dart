/// What the staff screens read about students, device requests and the
/// landing-page subscription requests. Field names are the backend's
/// (`UserResource`, `StudentInsightsController`, `StudentNoteController`,
/// `OwnerOperationsController::devices`, `SubscriptionRequestController`).
library;

Map<String, dynamic> _map(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// JSON:API rows come as `{id, attributes}` or as plain objects.
Map<String, dynamic> staffAttrs(dynamic v) {
  final m = _map(v);
  return m['attributes'] is Map ? _map(m['attributes']) : m;
}

/// A nested resource or list may be wrapped in `{data: ...}`.
dynamic _unwrap(dynamic v) => v is Map && v.containsKey('data') && !v.containsKey('attributes') ? v['data'] : v;

String? _str(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

int _int(dynamic v, [int fallback = 0]) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? fallback;
int? _intOrNull(dynamic v) => v == null ? null : (v is num ? v.toInt() : int.tryParse(v.toString()));
DateTime? staffDate(dynamic v) => v == null ? null : DateTime.tryParse(v.toString().replaceFirst(' ', 'T'));

/// `GET /v1/student` and `GET /v1/student/{id}` (`UserResource`).
class StaffStudent {
  StaffStudent(Map<String, dynamic> raw)
      : id = (raw['id'] ?? staffAttrs(raw)['id'] ?? '').toString(),
        _a = staffAttrs(raw);

  final String id;
  final Map<String, dynamic> _a;

  String get firstName => (_a['first_name'] ?? '').toString();
  String get lastName => (_a['last_name'] ?? '').toString();
  String get name {
    final full = _str(_a['full_name']) ?? [firstName, lastName].where((p) => p.trim().isNotEmpty).join(' ');
    return full.trim().isEmpty ? '—' : full.trim();
  }

  String? get code => _str(_a['student_code']);
  String? get phone => _str(_a['phone']);
  String? get email => _str(_a['email']);
  String? get image => _str(_a['image']);
  String? get feedback => _str(_a['feedback']);

  /// 0 inactive, 1 active, 2 suspended (`UserStatus`).
  int get status => _int(_a['status'], 1);
  bool get active => status == 1;
  DateTime? get createdAt => staffDate(_a['created_at']);

  String? get university => _str(staffAttrs(_unwrap(_a['university']))['name']);
  String? get faculty => _str(staffAttrs(_unwrap(_a['faculty']))['name']);

  List<String> get centers {
    final list = _unwrap(_a['centers']);
    if (list is! List) return const [];
    return list.map((c) => _str(staffAttrs(c)['name'])).whereType<String>().toList();
  }

  /// `enrolled_courses`: the subjects activated for the student (show only).
  List<StaffStudentCourse> get courses {
    final list = _unwrap(_a['enrolled_courses']);
    if (list is! List) return const [];
    return list.whereType<Map>().map((c) {
      final m = _map(c);
      final at = staffAttrs(m);
      return StaffStudentCourse(id: (m['id'] ?? at['id'] ?? '').toString(), title: _str(at['title']) ?? '—');
    }).where((c) => c.id.isNotEmpty).toList();
  }
}

class StaffStudentCourse {
  const StaffStudentCourse({required this.id, required this.title});
  final String id;
  final String title;
}

/// One page of students. Supervisors get a simple page (no total), so
/// "more" comes from `links.next` or the meta.
class StaffStudentPage {
  StaffStudentPage(this.rows, this.hasMore);

  factory StaffStudentPage.fromBody(dynamic body, {int perPage = 20}) {
    final m = _map(body);
    final data = m['data'];
    final rows = data is List ? data.whereType<Map>().map((e) => StaffStudent(_map(e))).toList() : <StaffStudent>[];
    return StaffStudentPage(rows, staffHasMore(m, rows.length, perPage));
  }

  final List<StaffStudent> rows;
  final bool hasMore;
}

/// Laravel pagination in any of its shapes (`paginate`, `simplePaginate`,
/// a resource collection with `links` / `meta`).
bool staffHasMore(Map<String, dynamic> body, int count, int perPage) {
  final links = _map(body['links']);
  if (links.containsKey('next')) return links['next'] != null;
  if (body.containsKey('next_page_url')) return body['next_page_url'] != null;
  final meta = body['meta'] is Map ? _map(body['meta']) : body;
  final current = _intOrNull(meta['current_page']);
  final last = _intOrNull(meta['last_page']);
  if (current != null && last != null) return current < last;
  return count >= perPage;
}

/// A note on a student (`GET /v1/student/{id}/notes`).
class StaffStudentNote {
  StaffStudentNote(Map<String, dynamic> d)
      : id = (d['id'] ?? '').toString(),
        body = (d['body'] ?? '').toString(),
        createdAt = staffDate(d['created_at']),
        authorName = _str(_map(d['author'])['name']),
        authorRole = _str(_map(d['author'])['role']),
        canDelete = d['can_delete'] == true;

  final String id;
  final String body;
  final DateTime? createdAt;
  final String? authorName;

  /// owner | admin | supervisor | instructor
  final String? authorRole;
  final bool canDelete;
}

/// `bound_device_info` / `pending_device_info`.
class StaffDeviceInfo {
  StaffDeviceInfo(Map<String, dynamic> d)
      : device = _str(d['device']),
        browser = _str(d['browser']),
        identifier = _str(d['identifier']),
        ip = _str(d['ip']),
        at = staffDate(d['at']);

  static StaffDeviceInfo? from(dynamic v) => v is Map && v.isNotEmpty ? StaffDeviceInfo(_map(v)) : null;

  final String? device;
  final String? browser;
  final String? identifier;
  final String? ip;
  final DateTime? at;

  String get label => [device, browser].whereType<String>().join(' · ');
}

/// `GET /v1/student/{id}/devices`.
class StaffStudentDevices {
  StaffStudentDevices(Map<String, dynamic> d)
      : bound = StaffDeviceInfo.from(d['bound_device']),
        pending = StaffDeviceInfo.from(d['pending_device']),
        requestsSent = _int(d['requests_sent']),
        changesUsed = _int(d['changes_used']),
        changesLimit = _int(d['changes_limit'], 2),
        changesRemaining = _int(d['changes_remaining']);

  final StaffDeviceInfo? bound;
  final StaffDeviceInfo? pending;
  final int requestsSent;
  final int changesUsed;
  final int changesLimit;
  final int changesRemaining;
}

/// One lesson in `GET /v1/student/{id}/views`.
class StaffChapterViews {
  StaffChapterViews(Map<String, dynamic> d)
      : chapter = (d['chapter'] ?? '—').toString(),
        lecture = _str(d['lecture']),
        course = _str(d['course']),
        count = _int(d['count']),
        maxViews = _int(d['max_views']),
        remaining = _intOrNull(d['remaining_views']),
        lastViewedAt = staffDate(d['last_viewed_at']);

  final String chapter;
  final String? lecture;
  final String? course;
  final int count;

  /// 0 = no limit.
  final int maxViews;
  final int? remaining;
  final DateTime? lastViewedAt;
}

class StaffStudentViews {
  StaffStudentViews(Map<String, dynamic> d)
      : totalViews = _int(d['total_views']),
        chapters = (d['chapters'] is List ? d['chapters'] as List : const [])
            .whereType<Map>()
            .map((e) => StaffChapterViews(_map(e)))
            .toList();

  final int totalViews;
  final List<StaffChapterViews> chapters;
}

/// A student asking to move to a new device (`GET /v1/owner/device-transfers`).
class StaffDeviceTransfer {
  StaffDeviceTransfer(Map<String, dynamic> d)
      : id = (d['id'] ?? '').toString(),
        name = [d['first_name'], d['last_name']].where((p) => p != null && p.toString().trim().isNotEmpty).join(' '),
        phone = _str(d['phone']),
        current = StaffDeviceInfo.from(d['current_device']),
        requested = StaffDeviceInfo.from(d['requested_device']),
        transferCount = _int(d['device_transfer_count']),
        remaining = _intOrNull(d['remaining_device_transfers']),
        requestCount = _int(d['device_request_count']);

  final String id;
  final String name;
  final String? phone;
  final StaffDeviceInfo? current;
  final StaffDeviceInfo? requested;
  final int transferCount;

  /// Changes left of the 2 allowed; 0 = approving is refused.
  final int? remaining;
  final int requestCount;
}

/// Lecturers' join requests from the landing page.
class StaffSubscriptionRequest {
  StaffSubscriptionRequest(Map<String, dynamic> d)
      : id = (d['id'] ?? '').toString(),
        name = (d['name'] ?? '').toString(),
        phone = (d['phone'] ?? '').toString(),
        email = _str(d['email']),
        university = _str(d['university']),
        faculty = _str(d['faculty']),
        subjects = _str(d['subjects']),
        studentsCount = _intOrNull(d['students_count']),
        message = _str(d['message']),
        planName = _str(d['plan_name']),
        planPrice = d['plan_price'] is num ? d['plan_price'] as num : num.tryParse('${d['plan_price'] ?? ''}'),
        planMaxStudents = _intOrNull(d['plan_max_students']),
        status = (d['status'] ?? 'new').toString(),
        ownerNotes = _str(d['owner_notes']),
        contactedAt = staffDate(d['contacted_at']),
        createdAt = staffDate(d['created_at']);

  static const statuses = ['new', 'contacted', 'subscribed', 'rejected'];

  final String id;
  final String name;
  final String phone;
  final String? email;
  final String? university;
  final String? faculty;
  final String? subjects;
  final int? studentsCount;
  final String? message;
  final String? planName;
  final num? planPrice;
  final int? planMaxStudents;
  final String status;
  final String? ownerNotes;
  final DateTime? contactedAt;
  final DateTime? createdAt;

  /// wa.me link like the website's `whatsappLink`: local 01xxxxxxxxx gets 20.
  String get whatsapp {
    var digits = phone.replaceAll(RegExp(r'[^\d+]'), '');
    if (digits.startsWith('+')) {
      digits = digits.substring(1);
    } else if (digits.startsWith('00')) {
      digits = digits.substring(2);
    } else if (RegExp(r'^01\d{9}$').hasMatch(digits)) {
      digits = '2$digits';
    }
    return 'https://wa.me/$digits';
  }
}

/// `GET /v1/owner/subscription-requests`: a Laravel page plus `counts`.
class StaffSubscriptionPage {
  StaffSubscriptionPage(this.rows, this.hasMore, this.counts);

  factory StaffSubscriptionPage.fromBody(dynamic body) {
    final m = _map(body);
    final data = m['data'];
    final rows = data is List ? data.whereType<Map>().map((e) => StaffSubscriptionRequest(_map(e))).toList() : <StaffSubscriptionRequest>[];
    final counts = <String, int>{};
    _map(m['counts']).forEach((k, v) => counts[k] = _int(v));
    return StaffSubscriptionPage(rows, staffHasMore(m, rows.length, 20), counts);
  }

  final List<StaffSubscriptionRequest> rows;
  final bool hasMore;
  final Map<String, int> counts;

  int get total => counts.values.fold(0, (a, b) => a + b);
}
