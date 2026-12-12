/// What `POST /v1/live-room/{id}/join` hands back: the LiveKit server, a
/// token whose grants LiveKit enforces, and the session rules.
class LiveJoin {
  const LiveJoin({
    required this.url,
    required this.token,
    required this.room,
    this.identity,
    this.name,
    this.role = 'student',
    this.moderator = false,
    this.enableChat = true,
    this.waiting = false,
    this.canSpeak = false,
    this.breakout,
    this.started = false,
    this.waitingRoom = false,
    this.watermark,
  });

  final String url;
  final String token;
  final String room;
  final String? identity;
  final String? name;
  final String role;
  final bool moderator;
  final bool enableChat;
  final bool waiting;
  final bool canSpeak;
  final int? breakout;
  final bool started;
  final bool waitingRoom;

  /// Name and phone drawn over the student's view.
  final String? watermark;

  bool get isHost => role == 'host';

  factory LiveJoin.fromJson(Map<String, dynamic> json) {
    String? text(String key) {
      final value = json[key]?.toString().trim();
      return value == null || value.isEmpty ? null : value;
    }

    return LiveJoin(
      url: text('url') ?? '',
      token: text('token') ?? '',
      room: json['room']?.toString() ?? '',
      identity: text('identity'),
      name: text('name'),
      role: text('role') ?? 'student',
      moderator: json['moderator'] == true,
      enableChat: json['enable_chat'] != false,
      waiting: json['waiting'] == true,
      canSpeak: json['can_speak'] == true,
      breakout: json['breakout'] is num ? (json['breakout'] as num).toInt() : int.tryParse('${json['breakout'] ?? ''}'),
      started: json['started'] == true,
      waitingRoom: json['waiting_room'] == true,
      watermark: text('watermark'),
    );
  }
}

/// The server said no: [code] is one of not_activated, not_started,
/// join_closed, full, ended, removed, no_breakout, unavailable (or null).
class LiveJoinRefused implements Exception {
  const LiveJoinRefused(this.code, this.message);

  final String? code;
  final String message;

  @override
  String toString() => message;
}

/// A quick question the teacher asks during the session.
class LivePoll {
  const LivePoll({required this.id, required this.question, required this.options, required this.isOpen, this.myAnswer, this.counts, this.total});

  final int id;
  final String question;
  final List<String> options;
  final bool isOpen;
  final int? myAnswer;

  /// Shown once the teacher closes the poll.
  final List<int>? counts;
  final int? total;

  factory LivePoll.fromJson(Map<String, dynamic> json) => LivePoll(
        id: (json['id'] as num).toInt(),
        question: json['question']?.toString() ?? '',
        options: (json['options'] as List? ?? const []).map((e) => e.toString()).toList(),
        isOpen: json['is_open'] == true,
        myAnswer: json['my_answer'] is num ? (json['my_answer'] as num).toInt() : null,
        counts: json['counts'] is List ? (json['counts'] as List).map((e) => (e as num).toInt()).toList() : null,
        total: json['total'] is num ? (json['total'] as num).toInt() : null,
      );
}
