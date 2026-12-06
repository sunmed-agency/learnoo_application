import '../../../core/utils/coerce.dart';
import '../../course_content/domain/chapter_access.dart';

/// What the home "continue watching" card offers for a lesson.
enum ContinueWatchingAction {
  /// The lesson can be opened: the "Continue" button.
  resume,

  /// The lesson is closed until a code is entered: the reason and an
  /// "Activate lesson" button.
  activate,

  /// Not published, outside its schedule or still being prepared: a plain
  /// message and nothing to press.
  unavailable,
}

/// The verdict of the card for one lesson, from the server's
/// `watch_access_state` — the same rule as `ContinueWatchingSection.tsx` on
/// the website (`canContinue` / `canActivate` / `unavailableMessage`).
class ContinueWatchingAccess {
  const ContinueWatchingAccess._(this.action, this.messageKey, this.chapterId);

  final ContinueWatchingAction action;

  /// Translation key of the reason shown; `null` when the lesson can be opened.
  final String? messageKey;

  /// The lesson to activate; set only for [ContinueWatchingAction.activate].
  final int? chapterId;

  static const String activationRequiredKey =
      'home.continue_activation_required';
  static const String viewLimitReachedKey = 'home.continue_view_limit_reached';
  static const String notAvailableKey = 'home.continue_not_available';

  /// [chapter] is the lesson as the progress list carries it
  /// (`attributes.chapter.data`: `{id, attributes}`).
  ///
  /// A payload without `watch_access_state` (an older server, a cached list)
  /// keeps the lesson openable, as before the server sent the field; the
  /// lesson screen still asks the server before playing.
  factory ContinueWatchingAccess.of(dynamic chapter) {
    final attrs = chapterAttributes(chapter);
    final state = coerceString(attrs['watch_access_state']);
    final id = chapter is Map ? coercePositiveInt(chapter['id']) : null;

    if (state == 'activation_required' || state == 'view_limit_reached') {
      final key = state == 'activation_required'
          ? activationRequiredKey
          : viewLimitReachedKey;
      // Without an id there is nothing to activate: the reason alone.
      return id == null
          ? ContinueWatchingAccess._(
              ContinueWatchingAction.unavailable,
              key,
              null,
            )
          : ContinueWatchingAccess._(ContinueWatchingAction.activate, key, id);
    }

    if (state == null) {
      return const ContinueWatchingAccess._(
        ContinueWatchingAction.resume,
        null,
        null,
      );
    }

    // The website also needs `video_ready`; only an explicit "no" closes it.
    if (state == 'available' &&
        coerceFlagOrNull(attrs['video_ready']) != false) {
      return const ContinueWatchingAccess._(
        ContinueWatchingAction.resume,
        null,
        null,
      );
    }

    return const ContinueWatchingAccess._(
      ContinueWatchingAction.unavailable,
      notAvailableKey,
      null,
    );
  }
}
