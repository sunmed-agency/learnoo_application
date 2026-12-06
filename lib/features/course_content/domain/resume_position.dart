/// Progress below this is not saved: a player that has only just started, or
/// was just rebuilt, is still in its first seconds.
const int minSavedProgressSeconds = 5;

/// Where a lesson that is being opened should carry on from, or null to play
/// from where the player already is.
///
/// [savedSeconds] is the place the server kept for the student. It is ignored
/// when it is only a few seconds in, when the lesson was watched to (about)
/// its end — opening it again then starts over — and when the student has
/// already moved the player themselves ([currentSeconds]).
Duration? resumePositionFor({
  required int savedSeconds,
  required int durationSeconds,
  required int currentSeconds,
}) {
  if (savedSeconds < 10) return null;
  if (durationSeconds > 0 && savedSeconds >= durationSeconds - 15) return null;
  if (currentSeconds > 10) return null;
  return Duration(seconds: savedSeconds);
}
