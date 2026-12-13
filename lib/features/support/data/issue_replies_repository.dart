import '../../../core/network/api_client.dart';

/// One message on a support ticket (`/v1/issues/{id}/replies`).
class IssueReply {
  IssueReply(Map<String, dynamic> d)
      : id = (d['id'] ?? '').toString(),
        fromStaff = d['from_staff'] == true,
        mine = d['mine'] == true,
        name = (d['name'] ?? '').toString(),
        body = (d['body'] ?? '').toString(),
        createdAt = DateTime.tryParse('${d['created_at'] ?? ''}');

  final String id;
  final bool fromStaff;
  final bool mine;
  final String name;
  final String body;
  final DateTime? createdAt;
}

/// The conversation on a ticket, for the sender (student, teacher) and the support team alike.
class IssueRepliesRepository {
  IssueRepliesRepository({ApiClient? api}) : _api = api ?? ApiClient();
  final ApiClient _api;

  static List<IssueReply> parse(dynamic body) {
    final data = body is Map ? body['data'] : body;
    return data is List ? data.whereType<Map>().map((e) => IssueReply(Map<String, dynamic>.from(e))).toList() : <IssueReply>[];
  }

  Future<List<IssueReply>> list(String issueId) async => parse(await _api.get('/v1/issues/$issueId/replies'));

  Future<IssueReply> send(String issueId, String text) async {
    final body = await _api.post('/v1/issues/$issueId/replies', body: {'body': text.trim()});
    final data = body is Map ? body['data'] : null;
    return IssueReply(data is Map ? Map<String, dynamic>.from(data) : const {});
  }
}
