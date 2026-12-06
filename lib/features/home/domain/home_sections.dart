/// The blocks of the student home page, top to bottom.
enum HomeBlock {
  continueWatching,
  subjects,

  /// "My courses". Not a section the server orders: it stays with
  /// [subjects].
  courses,
  latestPosts,
  latestExams,
  liveClasses,
  notes,
  libraries,

  /// The schedule. Not a section the server orders: always last.
  schedules,
}

const Map<String, HomeBlock> _blockOfSection = {
  'continue_watching': HomeBlock.continueWatching,
  'subjects': HomeBlock.subjects,
  'latest_posts': HomeBlock.latestPosts,
  'latest_exams': HomeBlock.latestExams,
  'live_classes': HomeBlock.liveClasses,
  'notes': HomeBlock.notes,
  'libraries': HomeBlock.libraries,
};

/// The blocks to draw for the server's `home.sections`, in order.
///
/// A section that is not listed is hidden; a name the app does not know and a
/// repeated name are ignored. The two blocks the server does not order keep
/// their place: "my courses" directly under the subjects (after the listed
/// sections when the subjects are hidden) and the schedule at the end.
List<HomeBlock> homeBlocksFor(List<String> sections) {
  final blocks = <HomeBlock>[];
  for (final name in sections) {
    final block = _blockOfSection[name];
    if (block == null || blocks.contains(block)) continue;
    blocks.add(block);
    if (block == HomeBlock.subjects) blocks.add(HomeBlock.courses);
  }
  if (!blocks.contains(HomeBlock.courses)) blocks.add(HomeBlock.courses);
  blocks.add(HomeBlock.schedules);
  return blocks;
}
