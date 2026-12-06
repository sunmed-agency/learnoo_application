import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/services/app_config_service.dart';
import 'package:learnoo/features/home/domain/home_sections.dart';

void main() {
  test('the default list is the order the home screen always had', () {
    expect(homeBlocksFor(AppConfig.defaultHomeSections), [
      HomeBlock.continueWatching,
      HomeBlock.subjects,
      HomeBlock.courses,
      HomeBlock.latestPosts,
      HomeBlock.latestExams,
      HomeBlock.liveClasses,
      HomeBlock.notes,
      HomeBlock.libraries,
      HomeBlock.schedules,
    ]);
  });

  test('the server order is followed; a section not listed is hidden', () {
    expect(homeBlocksFor(['live_classes', 'subjects', 'notes']), [
      HomeBlock.liveClasses,
      HomeBlock.subjects,
      HomeBlock.courses,
      HomeBlock.notes,
      HomeBlock.schedules,
    ]);
  });

  test('unknown and repeated names are ignored', () {
    expect(homeBlocksFor(['banners', 'notes', 'notes', 'courses']), [
      HomeBlock.notes,
      HomeBlock.courses,
      HomeBlock.schedules,
    ]);
  });

  test('my courses and the schedule stay when the subjects are hidden', () {
    expect(homeBlocksFor(['latest_exams']), [
      HomeBlock.latestExams,
      HomeBlock.courses,
      HomeBlock.schedules,
    ]);
  });
}
