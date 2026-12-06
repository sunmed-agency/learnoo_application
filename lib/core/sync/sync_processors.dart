import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../local/models/pending_action.dart';
import '../network/api_constants.dart';
import '../services/chapter_watch_rules.dart';
import '../session/current_student.dart';
import '../session/session_manager.dart';
import 'sync_service.dart';

/// Collection of action processors for the sync service
/// Each processor handles a specific action type
class SyncProcessors {
  /// The token [action] may be sent with: the verified token of the account
  /// that created it, and only while that account is the one signed in.
  ///
  /// Checked before and after the token is read, so a sign-out or another
  /// account's sign-in in between can never pair this action with a token
  /// that is not its owner's. Throws [QueuedForAnotherAccount] otherwise;
  /// the action then stays queued for its own account.
  @visibleForTesting
  static Future<String?> tokenFor(PendingAction action) async {
    final account = CurrentStudent();
    if (!account.owns(action.ownerId)) throw const QueuedForAnotherAccount();
    final token = await SessionManager().getActiveToken();
    if (!account.owns(action.ownerId)) throw const QueuedForAnotherAccount();
    return token;
  }

  /// Register all processors with the sync service
  static void registerAll(SyncService syncService) {
    syncService.registerProcessor(PendingActionTypes.comment, _processComment);
    syncService.registerProcessor(PendingActionTypes.progress, _processProgress);
    syncService.registerProcessor(PendingActionTypes.post, _processPost);
    syncService.registerProcessor(PendingActionTypes.reaction, _processReaction);
    syncService.registerProcessor(PendingActionTypes.deletePost, _processDeletePost);
    syncService.registerProcessor(PendingActionTypes.updatePost, _processUpdatePost);
    syncService.registerProcessor(PendingActionTypes.chapterView, processChapterView);
  }

  /// Process a pending comment action
  static Future<bool> _processComment(PendingAction action) async {
    final token = await tokenFor(action);
    if (token == null) return false;

    final url = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.discussion}');

    try {
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(action.payload),
      );

      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      throw Exception('Failed to post comment: $e');
    }
  }

  /// Process a pending progress update action
  static Future<bool> _processProgress(PendingAction action) async {
    final token = await tokenFor(action);
    if (token == null) return false;

    final url = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.userProgress}');

    try {
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(action.payload),
      );

      // 422/404: the lesson was removed since this was queued. Sending it
      // again can never work, so it is dropped instead of being retried.
      if (response.statusCode == 422 || response.statusCode == 404) {
        debugPrint(
          '[SyncProcessors] Dropping progress the server refused (${response.statusCode})',
        );
        return true;
      }
      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      throw Exception('Failed to update progress: $e');
    }
  }

  /// Process a pending post creation action
  static Future<bool> _processPost(PendingAction action) async {
    final token = await tokenFor(action);
    if (token == null) return false;

    final url = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.posts}');

    try {
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(action.payload),
      );

      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      throw Exception('Failed to create post: $e');
    }
  }

  /// Process a pending reaction action
  static Future<bool> _processReaction(PendingAction action) async {
    final token = await tokenFor(action);
    if (token == null) return false;

    final postId = action.payload['post_id'];
    final reactionType = action.payload['type'];

    if (postId == null || reactionType == null) {
      return false;
    }

    final url = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.posts}/$postId/react');

    try {
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'type': reactionType}),
      );

      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      throw Exception('Failed to add reaction: $e');
    }
  }

  /// Process a pending post deletion action
  static Future<bool> _processDeletePost(PendingAction action) async {
    final token = await tokenFor(action);
    if (token == null) return false;

    final postId = action.payload['post_id'];
    if (postId == null) return false;

    final url = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.posts}/$postId');

    try {
      final response = await http.delete(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      return response.statusCode == 200 || response.statusCode == 204;
    } catch (e) {
      throw Exception('Failed to delete post: $e');
    }
  }

  /// Process a pending post update action
  static Future<bool> _processUpdatePost(PendingAction action) async {
    final token = await tokenFor(action);
    if (token == null) return false;

    final postId = action.payload['post_id'];
    if (postId == null) return false;

    // Remove post_id from payload before sending
    final payload = Map<String, dynamic>.from(action.payload);
    payload.remove('post_id');

    final url = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.posts}/$postId');

    try {
      final response = await http.put(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode(payload),
      );

      return response.statusCode == 200;
    } catch (e) {
      throw Exception('Failed to update post: $e');
    }
  }

  /// Sends a view queued because the lesson screen could not deliver it.
  ///
  /// The queued `view_key` is sent again, so a view the server already
  /// recorded (the first request timed out after reaching it) is not counted
  /// twice. A 4xx refusal — the limit is reached, the lesson is locked — is
  /// final: the view is dropped instead of being retried and, while it waits,
  /// counted against the student on this device.
  @visibleForTesting
  static Future<bool> processChapterView(PendingAction action) async {
    final token = await tokenFor(action);
    if (token == null) return false;

    final chapterId = action.payload['chapter_id'];
    if (chapterId == null) return true; // Invalid payload, discard

    final url = Uri.parse('${ApiConstants.baseUrl}${ApiConstants.chapters}/$chapterId/view');
    final viewKey = action.payload['view_key'];

    try {
      final response = await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: viewKey == null ? null : jsonEncode({'view_key': viewKey}),
      ).timeout(const Duration(seconds: 20));

      debugPrint('[SyncProcessors] Sent chapter view sync for chapter $chapterId -> status: ${response.statusCode}');
      final done = isFinalViewResponse(response.statusCode);
      if (done) {
        await _rememberServerCount('$chapterId', response, action.ownerId);
      }
      return done;
    } catch (e) {
      debugPrint('[SyncProcessors] Error syncing chapter view for $chapterId: $e');
      throw Exception('Failed to record chapter view: $e');
    }
  }

  /// A queued view that leaves the queue stops counting on this device, so
  /// the server's count kept here must take it over — otherwise a downloaded
  /// lesson played offline got the view back the moment it was delivered.
  static Future<void> _rememberServerCount(
    String chapterId,
    http.Response response,
    String? ownerId,
  ) async {
    try {
      // The count is the account's that watched, even if it signed out
      // while the answer was on its way.
      final store = ChapterWatchRulesStore.forOwner(ownerId);
      Object? body;
      try {
        body = jsonDecode(response.body);
      } catch (_) {}
      int? number(Object? value) =>
          value is num ? value.toInt() : int.tryParse('${value ?? ''}');

      final recorded = response.statusCode >= 200 && response.statusCode < 300;
      if (recorded) {
        // The chapter resource: `data.attributes.current_user_views`.
        final resource = body is Map ? body['data'] : null;
        final attributes = resource is Map ? resource['attributes'] : null;
        final count = attributes is Map
            ? number(attributes['current_user_views'])
            : null;
        final limit = attributes is Map ? number(attributes['max_views']) : null;
        if (count != null) {
          await store.remember(chapterId, count: count, limit: limit);
        } else {
          await store.addCountedView(chapterId);
        }
        return;
      }
      // Refused: a 403 carries the count and the limit that refused it.
      if (body is Map) {
        final count = number(body['current_views']);
        final limit = number(body['max_views']);
        if (count != null || limit != null) {
          await store.remember(chapterId, count: count, limit: limit);
        }
      }
    } catch (e) {
      debugPrint('[SyncProcessors] Could not keep the server view count: $e');
    }
  }

  /// Whether a queued view is done with after this answer: recorded (2xx) or
  /// refused for good (4xx other than an expired session, a timeout or a rate
  /// limit, which may succeed later).
  static bool isFinalViewResponse(int statusCode) {
    if (statusCode >= 200 && statusCode < 300) return true;
    if (statusCode == 401 || statusCode == 408 || statusCode == 429) return false;
    return statusCode >= 400 && statusCode < 500;
  }
}
