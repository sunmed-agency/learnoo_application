import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnoo/features/course_content/data/discussion_repository.dart';
import 'package:learnoo/features/course_content/domain/discussion_reactions.dart';
import 'package:learnoo/features/course_content/presentation/widgets/discussion_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Emoji reactions on lesson discussions, as on the website
/// (`components/discussions/DiscussionReactions.tsx`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('reaction parsing', () {
    test('the emoji set and order are the server\'s', () {
      expect(kReactionEmojis, ['👍', '❤️', '😂', '😮', '😢', '🙏']);
    });

    test('reads the server shape', () {
      final state = DiscussionReactionState.fromDiscussion({
        'id': '5',
        'attributes': {
          'reactions': [
            {'emoji': '👍', 'count': 3, 'mine': false, 'users': ['A B', 'C']},
            {'emoji': '😂', 'count': 1, 'mine': true, 'users': ['Me']},
          ],
          'my_reaction': '😂',
        },
      });
      expect(state.reactions.map((r) => '${r.emoji}${r.count}${r.mine}'), [
        '👍3false',
        '😂1true',
      ]);
      expect(state.reactions.first.users, ['A B', 'C']);
      expect(state.mine, '😂');
    });

    test('tolerates missing, null, string-typed and unknown values', () {
      expect(DiscussionReactionState.fromDiscussion(null).reactions, isEmpty);
      expect(DiscussionReactionState.fromDiscussion('x').reactions, isEmpty);
      expect(DiscussionReactionState.fromDiscussion({'id': 1}).mine, isNull);
      expect(
        DiscussionReactionState.fromDiscussion({
          'attributes': {'reactions': 'none', 'my_reaction': ''},
        }).reactions,
        isEmpty,
      );

      final state = DiscussionReactionState.fromDiscussion({
        'attributes': {
          'reactions': [
            {'emoji': '👍', 'count': '2', 'mine': '1', 'users': null},
            {'emoji': '🔥', 'count': 1, 'mine': 0},
            {'emoji': null, 'count': 4},
            {'emoji': '😢', 'count': 0},
            {'emoji': '😮', 'count': 'many'},
            'junk',
            null,
          ],
        },
      });
      expect(state.reactions.map((r) => '${r.emoji}${r.count}${r.mine}'), [
        '👍2true',
        '🔥1false',
      ]);
      // No `my_reaction` sent: the entry flagged as mine says which one it is.
      expect(state.mine, '👍');
    });
  });

  group('toggle', () {
    const base = DiscussionReactionState(
      reactions: [
        ReactionSummary(emoji: '👍', count: 2, mine: false),
        ReactionSummary(emoji: '😢', count: 1, mine: true),
      ],
      mine: '😢',
    );

    String show(DiscussionReactionState s) =>
        '${s.reactions.map((r) => '${r.emoji}${r.count}${r.mine ? '*' : ''}').join(' ')}'
        ' | ${s.mine}';

    test('the same emoji takes mine off', () {
      expect(show(base.toggled('😢')), '👍2 | null');
    });

    test('another emoji replaces mine', () {
      expect(show(base.toggled('👍')), '👍3* | 👍');
    });

    test('a new emoji is added in picker order', () {
      expect(show(base.toggled('❤️')), '👍2 ❤️1* | ❤️');
      expect(
        show(const DiscussionReactionState().toggled('🙏')),
        '🙏1* | 🙏',
      );
    });

    test('the server answer replaces the optimistic state', () {
      final optimistic = base.toggled('👍');
      final confirmed = DiscussionReactionState.fromResponse({
        'reactions': [
          {'emoji': '👍', 'count': 7, 'mine': true, 'users': []},
        ],
        'my_reaction': '👍',
      }, optimistic);
      expect(show(confirmed), '👍7* | 👍');

      final cleared = DiscussionReactionState.fromResponse({
        'reactions': [],
        'my_reaction': null,
      }, optimistic);
      expect(show(cleared), ' | null');

      // An answer without a list keeps what is on screen.
      expect(
        DiscussionReactionState.fromResponse(null, optimistic),
        same(optimistic),
      );
      expect(
        DiscussionReactionState.fromResponse({'ok': true}, optimistic),
        same(optimistic),
      );
    });

    test('writeInto stores the state back in the discussion', () {
      final discussion = <String, dynamic>{
        'id': '5',
        'attributes': <String, dynamic>{'content': 'hi'},
      };
      expect(base.toggled('👍').writeInto(discussion), isTrue);
      final again = DiscussionReactionState.fromDiscussion(discussion);
      expect(show(again), '👍3* | 👍');
      expect(base.writeInto(const <String, dynamic>{}), isFalse);
      expect(base.writeInto(null), isFalse);
    });
  });

  group('request', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({'auth_token': 'tok'});
    });

    test('posts the emoji to /v1/discussion/{id}/reaction', () async {
      late http.Request sent;
      final result = await http.runWithClient(
        () => DiscussionRepository().reactToDiscussion(42, '❤️'),
        () => MockClient((request) async {
          sent = request;
          return http.Response.bytes(
            utf8.encode(jsonEncode({
              'data': {
                'reactions': [
                  {'emoji': '❤️', 'count': 1, 'mine': true, 'users': ['Me']},
                ],
                'my_reaction': '❤️',
              },
            })),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      );

      expect(sent.method, 'POST');
      expect(sent.url.path, '/v1/discussion/42/reaction');
      expect(jsonDecode(utf8.decode(sent.bodyBytes)), {'emoji': '❤️'});
      expect(sent.headers['Authorization'], 'Bearer tok');
      expect(result['success'], isTrue);
      expect(
        DiscussionReactionState.fromPayload(result['data']).mine,
        '❤️',
      );
    });

    test('a refusal and a broken answer are failures, not crashes', () async {
      final refused = await http.runWithClient(
        () => DiscussionRepository().reactToDiscussion(42, '👍'),
        () => MockClient(
          (_) async => http.Response(jsonEncode({'message': 'Forbidden'}), 403),
        ),
      );
      expect(refused['success'], isFalse);
      expect(refused['message'], 'Forbidden');

      final broken = await http.runWithClient(
        () => DiscussionRepository().reactToDiscussion(42, '👍'),
        () => MockClient((_) async => http.Response('<html>', 502)),
      );
      expect(broken['success'], isFalse);

      final offline = await http.runWithClient(
        () => DiscussionRepository().reactToDiscussion(42, '👍'),
        () => MockClient((_) async => throw http.ClientException('down')),
      );
      expect(offline['success'], isFalse);
    });
  });

  group('panel', () {
    Map<String, dynamic> discussion() => {
          'id': '9',
          'attributes': <String, dynamic>{
            'type': 'text',
            'content': 'What does this mean?',
            'moment': 12,
            'parent_id': null,
            'created_at': '2026-11-01T10:00:00+00:00',
            'user': {
              'data': {
                'attributes': {'first_name': 'Sara', 'last_name': 'Ali'},
              },
            },
            'reactions': [
              {'emoji': '👍', 'count': 2, 'mine': false, 'users': ['A', 'B']},
            ],
            'my_reaction': null,
          },
        };

    Future<void> pump(
      WidgetTester tester,
      List<dynamic> discussions,
      DiscussionReactor onReact,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DiscussionPanel(
              currentPositionSeconds: 0,
              isLoading: false,
              discussions: discussions,
              currentTab: 'all',
              isRecording: false,
              recordedPosition: ValueNotifier(Duration.zero),
              recordedTotalDuration: ValueNotifier(Duration.zero),
              listAudioPosition: ValueNotifier(Duration.zero),
              listAudioDuration: ValueNotifier(Duration.zero),
              onClose: () {},
              onTabChanged: (_) {},
              commentController: TextEditingController(),
              onPost: () {},
              onStartRecording: () {},
              onStopRecording: () {},
              onDeleteRecorded: () {},
              onPlayPauseAudio: (_) {},
              onPlayRecorded: () async {},
              onAddReply: () {},
              onPostReply: (_, _) async {},
              onReact: onReact,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    const chip = ValueKey('reaction-chip-9-👍');

    testWidgets('shows the server counts and reacts optimistically', (
      tester,
    ) async {
      final list = [discussion()];
      final calls = <String>[];
      final answer = Completer<Map<String, dynamic>>();
      await pump(tester, list, (id, emoji) {
        calls.add('$id $emoji');
        return answer.future;
      });

      expect(find.text('👍'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      // The picker is closed until the smiley is tapped.
      expect(find.byKey(const ValueKey('reaction-pick-9-❤️')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('reaction-button-9')));
      await tester.pump();
      for (final emoji in kReactionEmojis) {
        expect(find.byKey(ValueKey('reaction-pick-9-$emoji')), findsOneWidget);
      }

      await tester.tap(find.byKey(const ValueKey('reaction-pick-9-👍')));
      await tester.pump();
      // Shown at once, before the server answers; the picker closes.
      expect(calls, ['9 👍']);
      expect(find.text('3'), findsOneWidget);
      expect(find.byKey(const ValueKey('reaction-pick-9-👍')), findsNothing);

      // A second tap while the first is out is ignored.
      await tester.tap(find.byKey(chip));
      await tester.pump();
      expect(calls, ['9 👍']);

      answer.complete({
        'success': true,
        'data': {
          'reactions': [
            {'emoji': '👍', 'count': 5, 'mine': true, 'users': []},
          ],
          'my_reaction': '👍',
        },
      });
      await tester.pump();
      await tester.pump();
      // The server's count wins, and the list keeps it.
      expect(find.text('5'), findsOneWidget);
      expect(DiscussionReactionState.fromDiscussion(list.first).mine, '👍');
    });

    testWidgets('tapping my emoji again takes it off', (tester) async {
      final item = discussion();
      (item['attributes'] as Map)['reactions'] = [
        {'emoji': '😂', 'count': 1, 'mine': true, 'users': ['Me']},
      ];
      (item['attributes'] as Map)['my_reaction'] = '😂';
      final calls = <String>[];
      await pump(tester, [item], (id, emoji) async {
        calls.add('$id $emoji');
        return {
          'success': true,
          'data': {'reactions': [], 'my_reaction': null},
        };
      });

      await tester.tap(find.byKey(const ValueKey('reaction-chip-9-😂')));
      await tester.pump();
      await tester.pump();
      expect(calls, ['9 😂']);
      expect(find.byKey(const ValueKey('reaction-chip-9-😂')), findsNothing);
    });

    testWidgets('a failed reaction goes back to what was shown', (
      tester,
    ) async {
      final list = [discussion()];
      final answer = Completer<Map<String, dynamic>>();
      await pump(tester, list, (_, _) => answer.future);

      await tester.tap(find.byKey(chip));
      await tester.pump();
      expect(find.text('3'), findsOneWidget);

      answer.complete({'success': false, 'message': 'Too many attempts'});
      await tester.pump();
      await tester.pump();
      expect(find.text('2'), findsOneWidget);
      expect(find.text('3'), findsNothing);
      expect(find.text('Too many attempts'), findsOneWidget);
      expect(DiscussionReactionState.fromDiscussion(list.first).mine, isNull);
    });

    testWidgets('a comment still waiting to be sent cannot be reacted to', (
      tester,
    ) async {
      final pending = discussion()..['id'] = 'comment_3_1700000000000';
      (pending['attributes'] as Map)['reactions'] = null;
      await pump(tester, [pending], (_, _) async => {'success': true});

      expect(find.byIcon(Icons.add_reaction_outlined), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
