import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../session/current_student.dart';
import '../local/hive_service.dart';
import '../local/hive_boxes.dart';
import '../local/models/pending_action.dart';

/// Service to manage the offline action queue
/// Stores actions that need to be synced when connection is restored
class OfflineQueueService {
  static final OfflineQueueService _instance = OfflineQueueService._internal();
  factory OfflineQueueService() => _instance;
  OfflineQueueService._internal();

  final HiveService _hive = HiveService();

  /// Add a new action to the queue.
  ///
  /// The action is recorded for the signed-in account and is only ever sent
  /// with that account's token. With nobody signed in nothing is stored: an
  /// action without an owner could only be sent as somebody else.
  Future<PendingAction> enqueue({
    required String type,
    required Map<String, dynamic> payload,
    String? id,
  }) async {
    final owner = CurrentStudent().ownerKey;
    final action = PendingAction(
      id: id ?? '${type}_${DateTime.now().millisecondsSinceEpoch}_${DateTime.now().microsecond}',
      type: type,
      payload: payload,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      ownerId: owner,
    );
    if (owner == null) {
      debugPrint('[OfflineQueue] Nobody is signed in; "$type" was not queued');
      return action;
    }

    final box = _hive.getBox(HiveBoxes.pendingActions);
    await box.put(action.id, action.toJsonString());

    return action;
  }

  /// Every stored action, whoever created it. Only for moving and checking
  /// ownership: nothing is ever sent from this list.
  @visibleForTesting
  List<PendingAction> actionsOfEveryAccount() {
    final box = _hive.getBox(HiveBoxes.pendingActions);
    final actions = <PendingAction>[];

    for (final value in box.values) {
      try {
        actions.add(PendingAction.fromJsonString(value.toString()));
      } catch (e) {
        // Skip corrupted entries
        continue;
      }
    }

    // Sort by creation time (oldest first)
    actions.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    return actions;
  }

  /// Whether [action] was created by the account signed in right now.
  bool belongsToCurrentAccount(PendingAction action) =>
      CurrentStudent().owns(action.ownerId);

  /// The signed-in account's pending actions; none when nobody is signed in.
  List<PendingAction> getAllPendingActions() {
    final session = CurrentStudent();
    if (session.ownerKey == null) return <PendingAction>[];
    return actionsOfEveryAccount()
        .where((action) => session.owns(action.ownerId))
        .toList();
  }

  /// Gives the actions queued before actions had an owner to the account
  /// [id]. Actions that already have an owner are left alone.
  Future<void> adoptUnowned(String id) async {
    if (id.isEmpty) return;
    final box = _hive.getBox(HiveBoxes.pendingActions);
    for (final action in actionsOfEveryAccount()) {
      if (action.ownerId != null) continue;
      await box.put(action.id, action.copyWith(ownerId: id).toJsonString());
    }
  }

  /// Get pending actions by type
  List<PendingAction> getPendingActionsByType(String type) {
    return getAllPendingActions().where((a) => a.type == type).toList();
  }

  /// Remove a completed action from the queue
  Future<void> dequeue(String actionId) async {
    final box = _hive.getBox(HiveBoxes.pendingActions);
    await box.delete(actionId);
  }

  /// Update an action after retry attempt
  Future<void> updateAction(PendingAction action) async {
    final box = _hive.getBox(HiveBoxes.pendingActions);
    await box.put(action.id, action.toJsonString());
  }

  /// Mark action as failed with error message
  Future<void> markFailed(String actionId, String error) async {
    // Looked up among every account's actions: the account may have signed
    // out while this one was being sent, and its attempt still counts.
    PendingAction? action;
    for (final candidate in actionsOfEveryAccount()) {
      if (candidate.id == actionId) action = candidate;
    }
    if (action == null) return;

    final updated = action.markAttempted(error);
    await updateAction(updated);
  }

  /// Mark action as successful and remove from queue
  Future<void> markSuccessful(String actionId) async {
    await dequeue(actionId);
  }

  /// Get count of pending actions
  int getPendingCount() {
    return getAllPendingActions().length;
  }

  /// Check if there are any pending actions
  bool hasPendingActions() {
    return getPendingCount() > 0;
  }

  /// Clear the signed-in account's pending actions (use with caution).
  /// Another account's actions stay.
  Future<void> clearAll() async {
    for (final action in getAllPendingActions()) {
      await dequeue(action.id);
    }
  }

  /// Get actions that are ready to retry (based on backoff strategy)
  List<PendingAction> getActionsReadyForRetry() {
    return getAllPendingActions().where((a) => a.shouldRetry()).toList();
  }

  /// Remove duplicate actions (same type and comparable payload)
  Future<int> deduplicate() async {
    final actions = getAllPendingActions();
    final seen = <String>{};
    final duplicates = <String>[];

    for (final action in actions) {
      // Create a key based on type and relevant payload fields
      final key = _createDedupKey(action);

      if (seen.contains(key)) {
        duplicates.add(action.id);
      } else {
        seen.add(key);
      }
    }

    // Remove duplicates
    for (final id in duplicates) {
      await dequeue(id);
    }

    return duplicates.length;
  }

  /// Create a deduplication key for an action
  String _createDedupKey(PendingAction action) {
    // Include type and specific payload fields based on action type
    final payload = action.payload;

    switch (action.type) {
      case PendingActionTypes.progress:
        return '${action.type}_${payload['chapter_id']}';
      case PendingActionTypes.comment:
      case PendingActionTypes.post:
        return '${action.type}_${payload['content']}_${payload['lecture_id'] ?? payload['course_id']}';
      case PendingActionTypes.reaction:
        return '${action.type}_${payload['post_id']}_${payload['type']}';
      case PendingActionTypes.chapterView:
        return '${action.type}_${action.id}';
      default:
        return '${action.type}_${jsonEncode(payload)}';
    }
  }
}
