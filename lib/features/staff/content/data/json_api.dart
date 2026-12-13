/// Small readers for the server's JSON:API rows (`{id, type, attributes}`),
/// which also appear nested (`{data: [...]}` or a bare list) inside another
/// row's attributes. Shared by the staff content and exams screens.
library;

Map<String, dynamic> jsonMap(dynamic v) => v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

/// The attributes of one row, or the row itself when it is a plain object.
/// A `{data: {...}}` wrapper is opened first.
Map<String, dynamic> jsonAttrs(dynamic row) {
  var m = jsonMap(row);
  if (m['data'] is Map && !m.containsKey('attributes')) m = jsonMap(m['data']);
  return m['attributes'] is Map ? jsonMap(m['attributes']) : m;
}

/// The id of a row (`id` beside or inside `attributes`).
String jsonId(dynamic row) {
  var m = jsonMap(row);
  if (m['data'] is Map && !m.containsKey('attributes')) m = jsonMap(m['data']);
  final id = m['id'] ?? jsonAttrs(m)['id'];
  return id == null ? '' : id.toString();
}

/// A list of rows: a bare list, or `{data: [...]}`.
List<Map<String, dynamic>> jsonList(dynamic v) {
  final list = v is Map ? v['data'] : v;
  if (list is! List) return const [];
  return list.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
}

int? jsonInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is bool) return v ? 1 : 0;
  return v == null ? null : num.tryParse(v.toString())?.toInt();
}

double? jsonDouble(dynamic v) {
  if (v is num) return v.toDouble();
  return v == null ? null : double.tryParse(v.toString());
}

/// `true` / `false` from bool, 0/1 or "true"/"false"; `null` when unknown.
bool? jsonBool(dynamic v) {
  if (v is bool) return v;
  if (v is num) return v != 0;
  final s = v?.toString().toLowerCase();
  if (s == 'true' || s == '1') return true;
  if (s == 'false' || s == '0') return false;
  return null;
}

DateTime? jsonDate(dynamic v) => v == null ? null : DateTime.tryParse(v.toString().replaceFirst(' ', 'T'));

String jsonStr(dynamic v) => v == null ? '' : v.toString();

/// "First Last" of a user row (JSON:API or plain).
String jsonUserName(dynamic user) {
  final a = jsonAttrs(user);
  final full = jsonStr(a['full_name']).trim();
  if (full.isNotEmpty) return full;
  return [a['first_name'], a['last_name']].where((p) => p != null && p.toString().trim().isNotEmpty).join(' ');
}
