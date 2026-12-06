/// Emoji reactions on a lesson discussion message.
///
/// Mirrors `components/discussions/DiscussionReactions.tsx` on the website and
/// `DiscussionReaction::EMOJIS` on the server: one reaction per person, a new
/// emoji replaces theirs, the same one takes it off. The counts always come
/// from the server; the local change is only shown until it answers.
library;

import '../../../core/utils/coerce.dart';

/// Same list and order as the server and the website picker.
const List<String> kReactionEmojis = ['👍', '❤️', '😂', '😮', '😢', '🙏'];

/// One emoji under a message: how many reacted with it and whether I did.
class ReactionSummary {
  const ReactionSummary({
    required this.emoji,
    required this.count,
    required this.mine,
    this.users = const [],
  });

  final String emoji;
  final int count;
  final bool mine;
  final List<String> users;

  ReactionSummary copyWith({int? count, bool? mine}) => ReactionSummary(
        emoji: emoji,
        count: count ?? this.count,
        mine: mine ?? this.mine,
        users: users,
      );

  /// Reads the server's `reactions` list. Anything that is not a usable entry
  /// (no emoji, a count below one, a wrong type) is skipped, never thrown on.
  static List<ReactionSummary> parseList(dynamic raw) {
    if (raw is Map && raw['data'] is List) raw = raw['data'];
    if (raw is! List) return const [];
    final out = <ReactionSummary>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final emoji = coerceString(item['emoji']);
      final count = coercePositiveInt(item['count']);
      if (emoji == null || count == null) continue;
      final users = item['users'];
      out.add(ReactionSummary(
        emoji: emoji,
        count: count,
        mine: coerceFlag(item['mine']),
        users: users is List
            ? users
                .map((u) => coerceString(u))
                .whereType<String>()
                .toList(growable: false)
            : const [],
      ));
    }
    return out;
  }
}

/// The reactions of one message together with the viewer's own emoji.
class DiscussionReactionState {
  const DiscussionReactionState({this.reactions = const [], this.mine});

  final List<ReactionSummary> reactions;

  /// The emoji the viewer reacted with, or `null`.
  final String? mine;

  /// From a discussion as the API sends it (JSON:API item or bare attributes).
  factory DiscussionReactionState.fromDiscussion(dynamic discussion) {
    if (discussion is! Map) return const DiscussionReactionState();
    final attrs = discussion['attributes'];
    return DiscussionReactionState.fromPayload(attrs is Map ? attrs : discussion);
  }

  /// From a map holding `reactions` and `my_reaction` — a discussion's
  /// attributes, or the `data` of the reaction endpoint's answer.
  factory DiscussionReactionState.fromPayload(dynamic payload) {
    if (payload is! Map) return const DiscussionReactionState();
    final reactions = ReactionSummary.parseList(payload['reactions']);
    var mine = coerceString(payload['my_reaction']);
    if (mine == null) {
      for (final r in reactions) {
        if (r.mine) {
          mine = r.emoji;
          break;
        }
      }
    }
    return DiscussionReactionState(reactions: reactions, mine: mine);
  }

  /// What the message looks like right after the viewer taps [emoji], before
  /// the server answers — the same steps as the website's `react`.
  DiscussionReactionState toggled(String emoji) {
    final next = mine == emoji ? null : emoji;
    var list = reactions
        .map((r) => r.mine ? r.copyWith(count: r.count - 1, mine: false) : r)
        .where((r) => r.count > 0)
        .toList();
    if (next != null) {
      final index = list.indexWhere((r) => r.emoji == next);
      if (index >= 0) {
        list[index] =
            list[index].copyWith(count: list[index].count + 1, mine: true);
      } else {
        list = [...list, ReactionSummary(emoji: next, count: 1, mine: true)];
      }
      int order(ReactionSummary r) {
        final i = kReactionEmojis.indexOf(r.emoji);
        return i < 0 ? kReactionEmojis.length : i;
      }

      list.sort((a, b) => order(a).compareTo(order(b)));
    }
    return DiscussionReactionState(reactions: list, mine: next);
  }

  /// The server's answer to a reaction. When it carries no `reactions` list the
  /// optimistic state [fallback] stays, as on the website.
  static DiscussionReactionState fromResponse(
    dynamic data,
    DiscussionReactionState fallback,
  ) {
    if (data is! Map || data['reactions'] is! List) return fallback;
    final reactions = ReactionSummary.parseList(data['reactions']);
    return DiscussionReactionState(
      reactions: reactions,
      mine: coerceString(data['my_reaction']),
    );
  }

  /// Writes this state back into [discussion] so the list keeps the server's
  /// answer when the panel is closed and opened again.
  ///
  /// Returns `false` when the map could not be changed.
  bool writeInto(dynamic discussion) {
    if (discussion is! Map) return false;
    try {
      final attrs = discussion['attributes'];
      final target = attrs is Map ? attrs : discussion;
      target['reactions'] = [
        for (final r in reactions)
          {'emoji': r.emoji, 'count': r.count, 'mine': r.mine, 'users': r.users},
      ];
      target['my_reaction'] = mine;
      return true;
    } catch (_) {
      // An unmodifiable (cached) map: the caller keeps its own copy.
      return false;
    }
  }
}
