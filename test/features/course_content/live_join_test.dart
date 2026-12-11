import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/course_content/data/models/live_join.dart';
import 'package:learnoo/features/course_content/domain/live_meeting_config.dart';

void main() {
  test('the join answer gives the room, the token and the server', () {
    final join = LiveJoin.fromJson({
      'domain': 'meet.learnoo.app',
      'room': 'learnooroom7',
      'jwt': 'abc',
      'moderator': false,
      'enable_chat': false,
    });
    expect(join.serverUrl, 'https://meet.learnoo.app');
    expect(join.room, 'learnooroom7');
    expect(join.jwt, 'abc');
    expect(join.enableChat, isFalse);
  });

  test('no token yet means none is sent to Jitsi', () {
    final join = LiveJoin.fromJson({'domain': '', 'room': 'learnooroom7', 'jwt': null});
    expect(join.jwt, isNull);
    expect(join.domain, 'meet.learnoo.app');
    final options = LiveMeetingConfig.studentMeetingOptions(
      roomId: '7', displayName: 'A', chatEnabled: true, roomName: join.room, jwt: join.jwt);
    expect(options.containsKey('jwt'), isFalse);
  });

  test('the token goes into the meeting options', () {
    final options = LiveMeetingConfig.studentMeetingOptions(
      roomId: '7', displayName: 'A', chatEnabled: true, roomName: 'learnooroom7', jwt: 'abc');
    expect(options['jwt'], 'abc');
    expect(options['roomName'], 'learnooroom7');
  });
}
