import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:shimmer/shimmer.dart';

import '../../data/discussion_repository.dart';
import '../../domain/discussion_reactions.dart';

/// Sends the viewer's emoji for a discussion; answers like
/// [DiscussionRepository.reactToDiscussion].
typedef DiscussionReactor = Future<Map<String, dynamic>> Function(
  int discussionId,
  String emoji,
);

class DiscussionPanel extends StatefulWidget {
  final int currentPositionSeconds;
  final bool isLoading;
  final List<dynamic> discussions;
  final String currentTab;
  final bool isRecording;

  /// "All discussions": read only, no comment / voice / reply.
  final bool browseOnly;

  /// Opened from a question in the lesson's card: shown and opened at once.
  final String? focusDiscussionId;
  final Duration recordDuration;
  final String? recordedPath;
  final ValueNotifier<Duration> recordedPosition;
  final ValueNotifier<Duration> recordedTotalDuration;
  final String? currentlyPlayingUrl;
  final ValueNotifier<Duration> listAudioPosition;
  final ValueNotifier<Duration> listAudioDuration;
  final VoidCallback onClose;
  final Function(String tab) onTabChanged;
  final TextEditingController commentController;
  final FocusNode? commentFocusNode;
  final VoidCallback onPost;
  final VoidCallback onStartRecording;
  final VoidCallback onStopRecording;
  final VoidCallback onDeleteRecorded;
  final Function(String url) onPlayPauseAudio;
  final Future<void> Function() onPlayRecorded;
  final VoidCallback onAddReply;
  
  /// Called when user submits a reply. [parentId] is the root discussion ID.
  final Future<void> Function(int parentId, String content) onPostReply;
  
  /// Frame snapshotted when the student tapped "ask about this moment".
  final File? momentFrame;
  
  /// True while the frame is being captured.
  final bool isCapturingFrame;
  
  /// Drops the attached frame; the comment then posts without an image.
  final VoidCallback? onDismissFrame;
  
  /// Base URL for resolving relative image paths returned by the API.
  final String apiBaseUrl;

  /// Sends an emoji reaction. Defaults to the API; tests pass their own.
  final DiscussionReactor? onReact;

  const DiscussionPanel({
    super.key,
    required this.currentPositionSeconds,
    required this.isLoading,
    required this.discussions,
    required this.currentTab,
    required this.isRecording,
    this.browseOnly = false,
    this.focusDiscussionId,
    this.recordDuration = Duration.zero,
    this.recordedPath,
    required this.recordedPosition,
    required this.recordedTotalDuration,
    this.currentlyPlayingUrl,
    required this.listAudioPosition,
    required this.listAudioDuration,
    required this.onClose,
    required this.onTabChanged,
    required this.commentController,
    this.commentFocusNode,
    required this.onPost,
    required this.onStartRecording,
    required this.onStopRecording,
    required this.onDeleteRecorded,
    required this.onPlayPauseAudio,
    required this.onPlayRecorded,
    required this.onAddReply,
    required this.onPostReply,
    this.momentFrame,
    this.isCapturingFrame = false,
    this.onDismissFrame,
    this.apiBaseUrl = 'https://api.learnoo.app',
    this.onReact,
  });

  @override
  State<DiscussionPanel> createState() => _DiscussionPanelState();
}

class _DiscussionPanelState extends State<DiscussionPanel> {
  final Set<String> _expandedReplies = {};
  final Set<String> _showReplyInput = {};
  final Map<String, GlobalKey> _itemKeys = {};
  String? _focusHandled;
  final Map<String, TextEditingController> _replyControllers = {};
  final Set<String> _postingReply = {};

  /// Reactions changed in this panel, by discussion id: the optimistic state
  /// while the request is out, then the server's answer.
  final Map<String, DiscussionReactionState> _reactionOverrides = {};

  /// The message whose emoji row is open, if any.
  String? _reactionPickerFor;

  /// Messages with a reaction request in flight (one at a time per message).
  final Set<String> _reacting = {};

  /// Only messages the server knows can be reacted to — a comment still
  /// waiting in the offline queue has a local, non-numeric id.
  static int? _serverIdOf(dynamic discussion) {
    if (discussion is! Map) return null;
    final id = discussion['id'];
    if (id is int) return id;
    return int.tryParse(id?.toString().trim() ?? '');
  }

  DiscussionReactionState _reactionsOf(dynamic discussion) {
    final id = discussion is Map ? discussion['id']?.toString() : null;
    return _reactionOverrides[id] ??
        DiscussionReactionState.fromDiscussion(discussion);
  }

  /// Shows the tap at once, then takes the server's counts; on failure the
  /// message goes back to what it showed before, with the reason.
  Future<void> _react(dynamic discussion, String emoji) async {
    final serverId = _serverIdOf(discussion);
    if (serverId == null) return;
    final key = serverId.toString();
    if (_reacting.contains(key)) return;

    final hadOverride = _reactionOverrides.containsKey(key);
    final before = _reactionsOf(discussion);
    final optimistic = before.toggled(emoji);
    setState(() {
      _reacting.add(key);
      _reactionPickerFor = null;
      _reactionOverrides[key] = optimistic;
    });

    Map<String, dynamic> result;
    try {
      final send = widget.onReact ?? DiscussionRepository().reactToDiscussion;
      result = await send(serverId, emoji);
    } catch (_) {
      result = const {'success': false};
    }

    final ok = result['success'] == true;
    final confirmed = ok
        ? DiscussionReactionState.fromResponse(result['data'], optimistic)
        : before;
    // Keep the list itself in step so the answer survives closing the panel.
    final written = ok && confirmed.writeInto(discussion);
    if (!mounted) return;
    setState(() {
      _reacting.remove(key);
      if (written || (!ok && !hadOverride)) {
        // The list now holds the truth (or never changed): read it from there,
        // so a later refresh from the server is not hidden by a stale copy.
        _reactionOverrides.remove(key);
      } else {
        _reactionOverrides[key] = confirmed;
      }
    });
    if (!ok) {
      final message = result['message']?.toString();
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            (message == null || message.trim().isEmpty)
                ? 'course_discussion.reaction_failed'.tr()
                : message,
          ),
        ),
      );
    }
  }

  @override
  void dispose() {
    for (final c in _replyControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  /// Colours for the sheet, resolved against the current theme so typed text,
  /// hints and comment bodies stay readable in dark mode.
  _DiscussionPalette get _p => _DiscussionPalette.of(context);

  TextEditingController _getReplyController(String id) =>
      _replyControllers.putIfAbsent(id, () => TextEditingController());

  static String? _parentIdOf(dynamic d) {
    if (d is! Map) return null;
    final parentId = (d['attributes'] ?? d)['parent_id'];
    final s = parentId?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  /// Roots, built like the website's `ChapterWatchView`: an item with no
  /// `parent_id` is a root, and so is a reply whose parent is not in the list
  /// (filtered or deleted) so it is not silently dropped.
  List<dynamic> _getRootDiscussions() {
    final ids = widget.discussions
        .map((d) => d is Map ? d['id']?.toString() : null)
        .whereType<String>()
        .toSet();
    return widget.discussions.where((d) {
      final parentId = _parentIdOf(d);
      return parentId == null || !ids.contains(parentId);
    }).toList();
  }

  /// Replies of [discussionId] from the flat list (`parent_id` match), which
  /// is how the website counts them (`discussionReplies(d).length`).
  List<dynamic> _getReplies(String discussionId) =>
      widget.discussions.where((d) => _parentIdOf(d) == discussionId).toList();

  /// Replies nested on the item itself, as a list or a JSON:API `{data: []}`.
  static List<dynamic> _nestedReplies(dynamic attrs) {
    if (attrs is! Map) return const [];
    final raw = attrs['replies'];
    if (raw is List) return raw;
    if (raw is Map && raw['data'] is List) return raw['data'] as List;
    return const [];
  }

  String _resolveUrl(String? url) {
    if (url == null || url.trim().isEmpty) return '';
    final clean = url.trim().replaceAll('\\', '/');
    if (clean.startsWith('http://') || clean.startsWith('https://')) return clean;
    final normalized = clean.replaceAll(RegExp(r'^/+'), '');
    if (normalized.startsWith('storage/')) {
      return '${widget.apiBaseUrl}/$normalized';
    }
    return '${widget.apiBaseUrl}/storage/$normalized';
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        // Dismiss keyboard when tapping outside the text field
        FocusScope.of(context).unfocus();
      },
      child: Container(
        color: Colors.black.withValues(alpha: 0.5),
        child: Column(
          children: [
            GestureDetector(
              onTap: widget.onClose,
              child: Container(
                height: MediaQuery.of(context).size.height * 0.15,
                color: Colors.transparent,
              ),
            ),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: _p.sheet,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
                ),
                child: Column(
                  children: [
                    const SizedBox(height: 12),
                    Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: _p.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 8, 0),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.browseOnly
                                      ? 'course.all_discussions'.tr()
                                      : 'course.ask_about_moment_title'.tr(),
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.bold,
                                    color: _p.title,
                                  ),
                                ),
                                if (!widget.browseOnly && widget.currentPositionSeconds > 0) ...[
                                  const SizedBox(height: 4),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: _p.chip,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      _formatMoment(widget.currentPositionSeconds),
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: _p.accent,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: widget.onClose,
                            icon: Icon(Icons.close, color: _p.faint),
                          ),
                        ],
                      ),
                    ),
                    if (!widget.browseOnly) ...[
                      _buildDiscussionTabs(),
                      _buildDiscussionInput(),
                    ] else
                      const SizedBox(height: 8),
                    Expanded(
                      child: widget.isLoading
                          ? _buildDiscussionSkeleton()
                          : _getRootDiscussions().isEmpty
                              ? _buildEmptyDiscussions()
                              : _buildDiscussionsList(),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDiscussionTabs() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: _p.tabsBg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          _buildTabItem('course.comment'.tr(), 'comment'),
          _buildTabItem('course.voice'.tr(), 'voice'),
        ],
      ),
    );
  }

  Widget _buildTabItem(String label, String tab) {
    final isSelected = widget.currentTab == tab;
    return Expanded(
      child: GestureDetector(
        onTap: () => widget.onTabChanged(tab),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? _p.tabSelected : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.05),
                      blurRadius: 4,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
              color: isSelected ? _p.accent : _p.muted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildDiscussionInput() {
    final isComment = widget.currentTab == 'comment' || widget.currentTab == 'text';
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _p.sheet,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _p.border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'course.about_moment'.tr(args: [_formatMoment(widget.currentPositionSeconds)]),
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: _p.title,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _p.chip,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  isComment
                      ? 'course.comment'.tr()
                      : 'course.voice'.tr(),
                  style: TextStyle(
                    color: _p.accent,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const Spacer(),
              GestureDetector(
                onTap: widget.onClose,
                child: Icon(Icons.close, size: 18, color: _p.faint),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildMomentFramePreview(),
          if (isComment)
            _buildCommentInputWithSend()
          else ...
            [_buildVoiceRecorderUI(),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: widget.onPost,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF3451E5),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
                ),
                child: Text(
                  'course.post_voice_note'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            )],
        ],
      ),
    );
  }

  /// Chat-style text input with inline send button that appears when
  /// there is text. The keyboard is dismissed when tapping outside.
  Widget _buildCommentInputWithSend() {
    return _CommentInputWithSend(
      controller: widget.commentController,
      focusNode: widget.commentFocusNode,
      onPost: widget.onPost,
      palette: _p,
    );
  }

  Widget _buildMomentFramePreview() {
    if (widget.isCapturingFrame) {
      return Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        decoration: BoxDecoration(
          color: _p.field,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF3451E5)),
            ),
            const SizedBox(width: 12),
            Text(
              'course.capturing_moment'.tr(),
              style: TextStyle(color: _p.muted, fontSize: 13),
            ),
          ],
        ),
      );
    }

    final frame = widget.momentFrame;
    if (frame == null) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: _p.field,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _p.border),
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              frame,
              width: 84,
              height: 52,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => Container(
                width: 84,
                height: 52,
                color: const Color(0xFFE5E7EB),
                child: const Icon(
                  Icons.image_not_supported_outlined,
                  size: 18,
                  color: Color(0xFF9CA3AF),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'course.frame_attached'.tr(),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _p.title,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _formatMoment(widget.currentPositionSeconds),
                  style: TextStyle(
                    fontSize: 12,
                    color: _p.muted,
                  ),
                ),
              ],
            ),
          ),
          if (widget.onDismissFrame != null)
            IconButton(
              icon: const Icon(Icons.close, size: 18),
              color: const Color(0xFF9CA3AF),
              tooltip: 'course.remove_frame'.tr(),
              onPressed: widget.onDismissFrame,
            ),
        ],
      ),
    );
  }

  Widget _buildVoiceRecorderUI() {
    if (widget.recordedPath != null) return _buildRecordedPreview();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 24),
      decoration: BoxDecoration(
        color: _p.field,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Icon(
            widget.isRecording ? Icons.mic : Icons.mic_none,
            size: 48,
            color: widget.isRecording ? _p.accent : _p.faint,
          ),
          const SizedBox(height: 12),
          if (widget.isRecording) ...[
            // Live recording timer
            _RecordingTimer(duration: widget.recordDuration, palette: _p),
            const SizedBox(height: 4),
            Text(
              'course.recording'.tr(),
              style: TextStyle(
                color: _p.accent,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          ] else
            Text(
              'course.tap_to_record'.tr(),
              style: TextStyle(
                color: _p.muted,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
          const SizedBox(height: 24),
          Center(
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: () {
                  if (widget.isRecording) {
                    widget.onStopRecording();
                  } else {
                    widget.onStartRecording();
                  }
                },
                borderRadius: BorderRadius.circular(32),
                child: Container(
                  height: 64,
                  width: 64,
                  decoration: BoxDecoration(
                    color: widget.isRecording
                        ? const Color(0xFFEF4444)
                        : const Color(0xFF3451E5),
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: (widget.isRecording
                                ? const Color(0xFFEF4444)
                                : const Color(0xFF3451E5))
                            .withValues(alpha: 0.3),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Icon(
                    widget.isRecording ? Icons.stop : Icons.mic,
                    color: Colors.white,
                    size: 32,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordedPreview() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _p.field,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: widget.onPlayRecorded,
                child: Container(
                  height: 40,
                  width: 40,
                  decoration: BoxDecoration(
                    color: _p.accent,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    widget.currentlyPlayingUrl == 'recorded'
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ValueListenableBuilder<Duration>(
                      valueListenable: widget.recordedTotalDuration,
                      builder: (context, totalDuration, child) {
                        return ValueListenableBuilder<Duration>(
                          valueListenable: widget.recordedPosition,
                          builder: (context, position, child) {
                            return ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: totalDuration.inMilliseconds > 0
                                    ? position.inMilliseconds / totalDuration.inMilliseconds
                                    : 0.0,
                                backgroundColor: _p.border,
                                valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF3451E5)),
                                minHeight: 6,
                              ),
                            );
                          },
                        );
                      },
                    ),
                    const SizedBox(height: 4),
                    // Show position / total duration below the progress bar
                    ValueListenableBuilder<Duration>(
                      valueListenable: widget.recordedTotalDuration,
                      builder: (context, totalDuration, child) {
                        return ValueListenableBuilder<Duration>(
                          valueListenable: widget.recordedPosition,
                          builder: (context, position, child) {
                            return Text(
                              '${_formatDuration(position)} / ${_formatDuration(totalDuration)}',
                              style: TextStyle(
                                color: _p.muted,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                            );
                          },
                        );
                      },
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              // Duration badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: _p.chip,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ValueListenableBuilder<Duration>(
                  valueListenable: widget.recordedTotalDuration,
                  builder: (context, totalDuration, child) {
                    final seconds = totalDuration.inSeconds;
                    return Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.mic, size: 12, color: _p.accent),
                        const SizedBox(width: 4),
                        Text(
                          '${seconds}s',
                          style: TextStyle(
                            color: _p.accent,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              IconButton(
                onPressed: widget.onDeleteRecorded,
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.red, size: 28),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: widget.onStartRecording,
                  borderRadius: BorderRadius.circular(28),
                  child: Container(
                    height: 56,
                    width: 56,
                    decoration: const BoxDecoration(
                      color: Color(0xFF3451E5),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.mic, color: Colors.white, size: 28),
                  ),
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: widget.onPost,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    height: 56,
                    width: 56,
                    decoration: BoxDecoration(
                      color: const Color(0xFF3451E5),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: const Icon(Icons.send_rounded, color: Colors.white, size: 24),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDiscussionSkeleton() {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      itemCount: 5,
      itemBuilder: (context, index) => Shimmer.fromColors(
        baseColor: _p.field,
        highlightColor: _p.border,
        child: Padding(
          padding: const EdgeInsets.only(bottom: 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const CircleAvatar(radius: 20, backgroundColor: Colors.white),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(height: 12, width: 100, color: Colors.white),
                    const SizedBox(height: 8),
                    Container(height: 10, width: double.infinity, color: Colors.white),
                    const SizedBox(height: 4),
                    Container(height: 10, width: 150, color: Colors.white),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyDiscussions() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.chat_bubble_outline, size: 48, color: _p.faint),
          const SizedBox(height: 16),
          Text('course.no_discussions_yet'.tr(),
              style: TextStyle(color: _p.muted, fontSize: 16)),
          const SizedBox(height: 8),
          Text('course.be_the_first_discussion'.tr(),
              style: TextStyle(color: _p.faint, fontSize: 13)),
        ],
      ),
    );
  }

  Widget _buildDiscussionsList() {
    final roots = _getRootDiscussions();
    final focus = widget.focusDiscussionId;
    if (focus != null &&
        _focusHandled != focus &&
        roots.any((r) => r is Map && r['id']?.toString() == focus)) {
      // The question tapped in the lesson's card: its replies open and it scrolls into view.
      _focusHandled = focus;
      _expandedReplies.add(focus);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _itemKeys[focus]?.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(ctx,
              duration: const Duration(milliseconds: 350), alignment: 0.05);
        }
      });
    }
    // Every question is built (a lesson has tens, not thousands) so the tapped
    // one can be scrolled to.
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [for (final d in roots) _buildRootDiscussionItem(d)],
      ),
    );
  }

  Widget _buildRootDiscussionItem(dynamic discussion) {
    final id = discussion['id']?.toString() ?? '';
    final attrs = discussion['attributes'] ?? {};
    final user = attrs['user']?['data']?['attributes'] ?? {};
    final firstName = (user['first_name'] ?? '').toString();
    final lastName = (user['last_name'] ?? '').toString();
    final content = (attrs['content'] ?? '').toString();
    final type = (attrs['type'] ?? 'text').toString();
    final momentRaw = attrs['moment'] ?? 0;
    final moment = momentRaw is int ? momentRaw : int.tryParse(momentRaw.toString()) ?? 0;
    final createdAt = (attrs['created_at'] ?? '').toString();
    final imageUrl = _resolveUrl(attrs['image']?.toString());

    final fromList = _getReplies(id);
    final fromAttrs = _nestedReplies(attrs);
    final allReplies = [
      ...fromList,
      ...fromAttrs.where((r) {
        final rId = r is Map ? r['id']?.toString() : null;
        if (rId == null) return true;
        return !fromList.any((lr) => lr['id']?.toString() == rId);
      }),
    ];

    final replyCount = allReplies.length;
    final isExpanded = _expandedReplies.contains(id);
    final showReplyInput = !widget.browseOnly && _showReplyInput.contains(id);
    final focused = widget.browseOnly && id.isNotEmpty && id == widget.focusDiscussionId;

    return Container(
      key: _itemKeys.putIfAbsent(id, GlobalKey.new),
      margin: const EdgeInsets.only(bottom: 24),
      padding: focused ? const EdgeInsets.all(10) : EdgeInsets.zero,
      decoration: focused
          ? BoxDecoration(
              color: _p.chip,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _p.accent.withValues(alpha: 0.4)),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildDiscussionCard(
            firstName: firstName,
            lastName: lastName,
            content: content,
            type: type,
            moment: moment,
            createdAt: createdAt,
            imageUrl: imageUrl,
          ),
          if (_reactionsOf(discussion).reactions.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 48, top: 8),
              child: _buildReactionChips(discussion),
            ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 48, top: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (!widget.browseOnly)
                _buildActionChip(
                  icon: Icons.reply,
                  label: 'course.reply'.tr(),
                  onTap: () => setState(() {
                    if (showReplyInput) {
                      _showReplyInput.remove(id);
                    } else {
                      _showReplyInput.add(id);
                    }
                  }),
                  active: showReplyInput,
                ),
                if (_serverIdOf(discussion) != null)
                  _buildReactionButton(discussion),
                if (replyCount > 0)
                  _buildActionChip(
                    icon: isExpanded ? Icons.expand_less : Icons.expand_more,
                    label: isExpanded
                        ? 'course.hide_replies'.tr()
                        : 'course_discussion.show_replies'
                            .tr(args: [replyCount.toString()]),
                    onTap: () => setState(() {
                      if (isExpanded) {
                        _expandedReplies.remove(id);
                      } else {
                        _expandedReplies.add(id);
                      }
                    }),
                    active: false,
                  ),
              ],
            ),
          ),
          if (_reactionPickerFor == id && _serverIdOf(discussion) != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 48, top: 8),
              child: _buildReactionPicker(discussion),
            ),
          if (showReplyInput) _buildReplyComposer(id),
          if (isExpanded && allReplies.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 56, top: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 2,
                    margin: const EdgeInsetsDirectional.only(end: 12, top: 4),
                    color: _p.border,
                  ),
                  Expanded(
                    child: Column(
                      children: allReplies.map((r) => _buildReplyCard(r)).toList(),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDiscussionCard({
    required String firstName,
    required String lastName,
    required String content,
    required String type,
    required int moment,
    required String createdAt,
    required String imageUrl,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CircleAvatar(
          radius: 18,
          backgroundColor: _p.border,
          child: Text(
            firstName.isNotEmpty ? firstName[0].toUpperCase() : 'U',
            style: TextStyle(
              color: _p.muted,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '$firstName $lastName'.trim().isEmpty
                          ? 'community.unknown_user'.tr()
                          : '$firstName $lastName'.trim(),
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        color: _p.title,
                      ),
                    ),
                  ),
                  Text(
                    _formatDate(createdAt),
                    style: TextStyle(color: _p.faint, fontSize: 11),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _p.chip,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _formatMoment(moment),
                  style: TextStyle(
                    color: _p.accent,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              if (type == 'text' && content.isNotEmpty)
                Text(content,
                    style: TextStyle(
                        fontSize: 14, color: _p.body, height: 1.5)),
              if (type == 'voice' && content.isNotEmpty) _buildAudioPlayer(content),
              if (type == 'voice' && content.isEmpty)
                Text('course.voice_question_linked'.tr(),
                    style: TextStyle(color: _p.muted, fontSize: 13)),
              if (imageUrl.isNotEmpty) ...[
                const SizedBox(height: 10),
                _buildNetworkImage(imageUrl, height: 160),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildReplyCard(dynamic reply) {
    final attrs = reply['attributes'] ?? reply;
    final user = attrs['user']?['data']?['attributes'] ?? {};
    final firstName = (user['first_name'] ?? '').toString();
    final lastName = (user['last_name'] ?? '').toString();
    final role = (user['role'] ?? '').toString();
    final content = (attrs['content'] ?? '').toString();
    final type = (attrs['type'] ?? 'text').toString();
    final createdAt = (attrs['created_at'] ?? '').toString();
    final imageUrl = _resolveUrl(attrs['image']?.toString());
    final isInstructor =
        role.toLowerCase() == 'admin' || role.toLowerCase() == 'instructor';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _p.replyCard,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor:
                      isInstructor ? const Color(0xFF3451E5) : _p.border,
                  child: Text(
                    firstName.isNotEmpty ? firstName[0].toUpperCase() : 'U',
                    style: TextStyle(
                      color: isInstructor ? Colors.white : _p.muted,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '$firstName $lastName'.trim().isEmpty
                        ? 'community.unknown_user'.tr()
                        : '$firstName $lastName'.trim(),
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: isInstructor ? _p.accent : _p.title,
                    ),
                  ),
                ),
                if (isInstructor)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0xFF3451E5),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text('course.instructor'.tr(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                        )),
                  ),
                const SizedBox(width: 6),
                Text(_formatDate(createdAt),
                    style: TextStyle(color: _p.faint, fontSize: 10)),
              ],
            ),
            const SizedBox(height: 8),
            if (type == 'text' && content.isNotEmpty)
              Text(content,
                  style: TextStyle(
                      fontSize: 13, color: _p.body, height: 1.5)),
            if (type == 'voice' && content.isNotEmpty) _buildAudioPlayer(content),
            if (imageUrl.isNotEmpty) ...[
              const SizedBox(height: 8),
              _buildNetworkImage(imageUrl, height: 120),
            ],
            if (_serverIdOf(reply) != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildReactionChips(reply),
                  _buildReactionButton(reply),
                ],
              ),
              if (_reactionPickerFor == _serverIdOf(reply).toString()) ...[
                const SizedBox(height: 8),
                _buildReactionPicker(reply),
              ],
            ] else if (_reactionsOf(reply).reactions.isNotEmpty) ...[
              const SizedBox(height: 8),
              _buildReactionChips(reply),
            ],
          ],
        ),
      ),
    );
  }

  /// The emoji under a message, with how many reacted; tapping one adds mine
  /// or takes it off, like the website's `ReactionChips`.
  Widget _buildReactionChips(dynamic discussion) {
    final state = _reactionsOf(discussion);
    if (state.reactions.isEmpty) return const SizedBox.shrink();
    final serverId = _serverIdOf(discussion);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        for (final r in state.reactions)
          GestureDetector(
            key: ValueKey('reaction-chip-$serverId-${r.emoji}'),
            onTap: serverId == null ? null : () => _react(discussion, r.emoji),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: r.mine ? _p.chip : _p.sheet,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: r.mine ? _p.accent : _p.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(r.emoji, style: const TextStyle(fontSize: 14)),
                  if (r.count > 1) ...[
                    const SizedBox(width: 4),
                    Text(
                      r.count.toString(),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _p.body,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }

  /// The smiley beside Reply — my own emoji once I reacted — that opens the
  /// emoji row.
  Widget _buildReactionButton(dynamic discussion) {
    final id = _serverIdOf(discussion).toString();
    final mine = _reactionsOf(discussion).mine;
    final open = _reactionPickerFor == id;
    return Semantics(
      button: true,
      label: 'course_discussion.react'.tr(),
      child: GestureDetector(
        key: ValueKey('reaction-button-$id'),
        onTap: () => setState(() => _reactionPickerFor = open ? null : id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: open ? const Color(0xFF3451E5) : _p.chip,
            borderRadius: BorderRadius.circular(20),
          ),
          child: mine != null
              ? Text(mine, style: const TextStyle(fontSize: 14, height: 1.1))
              : Icon(
                  Icons.add_reaction_outlined,
                  size: 16,
                  color: open ? Colors.white : _p.accent,
                ),
        ),
      ),
    );
  }

  /// The row of emoji to choose from, in the server's order.
  Widget _buildReactionPicker(dynamic discussion) {
    final id = _serverIdOf(discussion).toString();
    final mine = _reactionsOf(discussion).mine;
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: _p.sheet,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: _p.border),
        ),
        child: Wrap(
          spacing: 2,
          children: [
            for (final emoji in kReactionEmojis)
              GestureDetector(
                key: ValueKey('reaction-pick-$id-$emoji'),
                behavior: HitTestBehavior.opaque,
                onTap: () => _react(discussion, emoji),
                child: Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: mine == emoji ? _p.chip : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: Text(emoji, style: const TextStyle(fontSize: 20)),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReplyComposer(String discussionId) {
    final controller = _getReplyController(discussionId);
    final isPosting = _postingReply.contains(discussionId);
    final parentIdInt = int.tryParse(discussionId);

    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 48, top: 10, bottom: 4),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _p.field,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _p.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            TextField(
              controller: controller,
              maxLines: 3,
              minLines: 1,
              style: TextStyle(color: _p.title, fontSize: 13, height: 1.4),
              cursorColor: _p.accent,
              decoration: InputDecoration(
                hintText: 'course.write_reply'.tr(),
                hintStyle: TextStyle(color: _p.faint, fontSize: 13),
                filled: true,
                fillColor: _p.sheet,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: _p.border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: _p.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(color: _p.accent, width: 1.5),
                ),
                contentPadding: const EdgeInsets.all(12),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () {
                    controller.clear();
                    setState(() => _showReplyInput.remove(discussionId));
                  },
                  child: Text('course.cancel_reply'.tr(),
                      style: TextStyle(color: _p.muted)),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: (isPosting || parentIdInt == null)
                      ? null
                      : () async {
                          final text = controller.text.trim();
                          if (text.isEmpty) return;
                          setState(() => _postingReply.add(discussionId));
                          await widget.onPostReply(parentIdInt, text);
                          controller.clear();
                          if (!mounted) return;
                          setState(() {
                            _postingReply.remove(discussionId);
                            _showReplyInput.remove(discussionId);
                            _expandedReplies.add(discussionId);
                          });
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF3451E5),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    elevation: 0,
                  ),
                  child: isPosting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Text('course.post_reply'.tr(),
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudioPlayer(String url) {
    final isPlaying = widget.currentlyPlayingUrl == url;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: _p.chip,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => widget.onPlayPauseAudio(url),
            child: Container(
              height: 32,
              width: 32,
              decoration: const BoxDecoration(
                color: Color(0xFF3451E5),
                shape: BoxShape.circle,
              ),
              child: Icon(
                isPlaying ? Icons.pause : Icons.play_arrow,
                color: Colors.white,
                size: 18,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: ValueListenableBuilder<Duration>(
              valueListenable: widget.listAudioDuration,
              builder: (context, totalDuration, child) {
                return ValueListenableBuilder<Duration>(
                  valueListenable: widget.listAudioPosition,
                  builder: (context, position, child) {
                    return LinearProgressIndicator(
                      value: isPlaying && totalDuration.inMilliseconds > 0
                          ? position.inMilliseconds / totalDuration.inMilliseconds
                          : 0.0,
                      backgroundColor: Colors.white.withValues(alpha: 0.5),
                      valueColor: const AlwaysStoppedAnimation<Color>(Color(0xFF3451E5)),
                      borderRadius: BorderRadius.circular(4),
                    );
                  },
                );
              },
            ),
          ),
          const SizedBox(width: 12),
          ValueListenableBuilder<Duration>(
            valueListenable: widget.listAudioDuration,
            builder: (context, totalDuration, child) {
              return Text(
                _formatDuration(totalDuration),
                style: TextStyle(
                  color: _p.accent,
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildNetworkImage(String url, {required double height}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(
        url,
        height: height,
        width: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => const SizedBox.shrink(),
        loadingBuilder: (_, child, progress) {
          if (progress == null) return child;
          return Container(
            height: height,
            width: double.infinity,
            color: _p.field,
            child: const Center(
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Color(0xFF3451E5),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildActionChip({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    required bool active,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF3451E5) : _p.chip,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: active ? Colors.white : _p.accent),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: active ? Colors.white : _p.accent,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    return '$minutes:$seconds';
  }

  String _formatMoment(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String _formatDate(String dateStr) {
    try {
      final date = DateTime.parse(dateStr);
      return DateFormat('dd/MM/yyyy HH:mm').format(date);
    } catch (_) {
      return dateStr;
    }
  }
}

/// Live recording timer widget — ticks every second while recording.
class _RecordingTimer extends StatefulWidget {
  final Duration duration;
  final _DiscussionPalette palette;

  const _RecordingTimer({
    required this.duration,
    required this.palette,
  });

  @override
  State<_RecordingTimer> createState() => _RecordingTimerState();
}

class _RecordingTimerState extends State<_RecordingTimer> {
  late Timer _timer;
  late int _seconds;
  late DateTime _startedAt;

  @override
  void initState() {
    super.initState();
    _seconds = widget.duration.inSeconds;
    _startedAt = DateTime.now().subtract(widget.duration);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        _seconds = DateTime.now().difference(_startedAt).inSeconds;
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  String _fmt(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    final m = _fmt(_seconds ~/ 60);
    final s = _fmt(_seconds % 60);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Pulsing red dot
        TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.4, end: 1.0),
          duration: const Duration(milliseconds: 800),
          builder: (context, value, child) {
            return Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: const Color(0xFFEF4444).withValues(alpha: value),
                shape: BoxShape.circle,
              ),
            );
          },
          onEnd: () {
            // Restart the animation by rebuilding
            if (mounted) setState(() {});
          },
        ),
        const SizedBox(width: 8),
        Text(
          '$m:$s',
          style: TextStyle(
            color: widget.palette.accent,
            fontSize: 28,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// Chat-style comment input with an inline send button that appears
/// when the user types text. Tapping outside dismisses the keyboard.
class _CommentInputWithSend extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final VoidCallback onPost;
  final _DiscussionPalette palette;

  const _CommentInputWithSend({
    required this.controller,
    this.focusNode,
    required this.onPost,
    required this.palette,
  });

  @override
  State<_CommentInputWithSend> createState() => _CommentInputWithSendState();
}

class _CommentInputWithSendState extends State<_CommentInputWithSend> {
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _hasText = widget.controller.text.trim().isNotEmpty;
    widget.controller.addListener(_onChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    final hasText = widget.controller.text.trim().isNotEmpty;
    if (hasText != _hasText) setState(() => _hasText = hasText);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: TextField(
            controller: widget.controller,
            focusNode: widget.focusNode,
            maxLines: 4,
            minLines: 1,
            style: TextStyle(color: p.title, fontSize: 14, height: 1.4),
            cursorColor: p.accent,
            textInputAction: TextInputAction.newline,
            decoration: InputDecoration(
              hintText: 'course.write_comment_moment'.tr(),
              hintStyle: TextStyle(color: p.faint, fontSize: 14),
              filled: true,
              fillColor: p.field,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: p.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: p.accent, width: 1.5),
              ),
              contentPadding: const EdgeInsets.all(16),
            ),
          ),
        ),
        // Animated send button — slides in when text is non-empty
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          child: _hasText
              ? Padding(
                  padding: const EdgeInsetsDirectional.only(start: 8),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: widget.onPost,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        height: 48,
                        width: 48,
                        decoration: BoxDecoration(
                          color: const Color(0xFF3451E5),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFF3451E5).withValues(alpha: 0.3),
                              blurRadius: 8,
                              offset: const Offset(0, 3),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.send_rounded,
                          color: Colors.white,
                          size: 22,
                        ),
                      ),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

/// Theme-resolved colours for [DiscussionPanel].
class _DiscussionPalette {
  const _DiscussionPalette._(this.isDark);

  factory _DiscussionPalette.of(BuildContext context) =>
      _DiscussionPalette._(Theme.of(context).brightness == Brightness.dark);

  final bool isDark;

  Color get sheet => isDark ? const Color(0xFF1E212B) : Colors.white;
  Color get title => isDark ? const Color(0xFFF8FAFC) : const Color(0xFF1F2937);
  Color get body => isDark ? const Color(0xFFE2E8F0) : const Color(0xFF4B5563);
  Color get muted => isDark ? const Color(0xFFCBD5E1) : const Color(0xFF6B7280);
  Color get faint => isDark ? const Color(0xFF94A3B8) : const Color(0xFF9CA3AF);
  Color get field => isDark ? const Color(0xFF262A36) : const Color(0xFFF9FAFB);
  Color get border => isDark ? const Color(0xFF383E52) : const Color(0xFFE5E7EB);
  Color get chip => isDark ? const Color(0xFF2A3154) : const Color(0xFFEEF2FF);
  Color get accent => isDark ? const Color(0xFF8BA1FF) : const Color(0xFF3451E5);
  Color get tabsBg => isDark ? const Color(0xFF13151B) : const Color(0xFFF3F4F6);
  Color get tabSelected => isDark ? const Color(0xFF262A36) : Colors.white;
  Color get replyCard => isDark ? const Color(0xFF232838) : const Color(0xFFF8F9FF);
}
