/// What `POST /v1/live-room/{id}/join` hands back: the Jitsi room to open and
/// the signed token the server asks for. Without the token the Jitsi server
/// turns the person away, so every way into a meeting goes through this.
class LiveJoin {
  const LiveJoin({
    required this.domain,
    required this.room,
    required this.jwt,
    required this.moderator,
    required this.enableChat,
  });

  final String domain;
  final String room;

  /// Null while the server is not asking for tokens yet.
  final String? jwt;
  final bool moderator;
  final bool enableChat;

  String get serverUrl => 'https://$domain';

  factory LiveJoin.fromJson(Map<String, dynamic> json) {
    final jwt = json['jwt']?.toString();
    return LiveJoin(
      domain: (json['domain']?.toString().trim().isNotEmpty ?? false)
          ? json['domain'].toString().trim()
          : 'meet.learnoo.app',
      room: json['room']?.toString() ?? '',
      jwt: jwt == null || jwt.isEmpty ? null : jwt,
      moderator: json['moderator'] == true,
      enableChat: json['enable_chat'] != false,
    );
  }
}

/// The server said no: [code] is one of not_activated, not_started,
/// join_closed, full, ended (or null for anything else).
class LiveJoinRefused implements Exception {
  const LiveJoinRefused(this.code, this.message);

  final String? code;
  final String message;

  @override
  String toString() => message;
}
