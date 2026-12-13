import 'package:easy_localization/easy_localization.dart';

import '../../../core/local/hive_boxes.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_constants.dart';
import '../../../core/offline/offline_first_repository.dart';
import '../../../core/services/server_clock.dart';

/// The student's home page, built on the server: `GET /v1/student/home`.
///
/// Every section (courses, continue watching, notes, posts, exams, library,
/// live classes) arrives narrowed to the student's own courses, ordered and cut
/// to the owner's limits, in the same rows as each list endpoint. The app only
/// draws it, so a rule about what shows changes on the server without a store
/// release. The last answer is kept for offline use.
///
/// A section the server could not build comes back `null`; the screen keeps
/// what it already shows for it.
class StudentHomeRepository with OfflineFirstRepository {
  final ApiClient _api = ApiClient();

  Future<Map<String, dynamic>> load() {
    return offlineFirstFetch(
      apiFetcher: () async {
        final payload = await _api.get(
          ApiConstants.studentHome,
          fallback: 'errors.failed_fetch_courses'.tr(),
        );
        final data = unwrapMap(payload);
        ServerClock.sync(data?['server_time']);
        return data == null
            ? {'success': false}
            : {'success': true, 'data': data};
      },
      boxName: HiveBoxes.courses,
      cacheKey: 'student_home',
      maxCacheAge: const Duration(days: 7),
    );
  }
}
