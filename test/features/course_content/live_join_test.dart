import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/course_content/data/models/live_join.dart';

void main() {
  test("LiveKit join carries the server, token and session rules", () {
    final join = LiveJoin.fromJson({
      "provider": "livekit", "url": "wss://rtc.learnoo.app", "room": "learnoo-live-7", "token": "tok",
      "identity": "12", "name": "Sara", "role": "student", "moderator": false, "waiting": true,
      "can_speak": false, "breakout": 2, "enable_chat": false, "started": true, "waiting_room": true,
      "watermark": "Sara · 010",
    });
    expect(join.url, "wss://rtc.learnoo.app");
    expect(join.token, "tok");
    expect(join.isHost, isFalse);
    expect(join.waiting, isTrue);
    expect(join.breakout, 2);
    expect(join.enableChat, isFalse);
    expect(join.watermark, "Sara · 010");
  });

  test("an answer without a token cannot open the room", () {
    final join = LiveJoin.fromJson({"room": "learnoo-live-7"});
    expect(join.url, isEmpty);
    expect(join.token, isEmpty);
    expect(join.isHost, isFalse);
  });

  test("poll results appear once closed", () {
    final poll = LivePoll.fromJson({"id": 3, "question": "Q", "options": ["a", "b"], "is_open": false, "my_answer": 1, "counts": [2, 5], "total": 7});
    expect(poll.counts, [2, 5]);
    expect(poll.myAnswer, 1);
    expect(poll.isOpen, isFalse);
  });
}
