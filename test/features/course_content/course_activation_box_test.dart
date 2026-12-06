import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/course_content/domain/chapter_access.dart';
import 'package:learnoo/features/course_content/presentation/widgets/course_activation_box.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The "Activate course" box of a locked course, as on the website course
/// page (`courses.studentCourseCard.activateToAccess` / `activateCourse`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const texts = {
    'en': (hint: 'Activate to access', button: 'Activate Course'),
    'ar': (hint: 'فعّل للوصول', button: 'تفعيل المادة'),
  };

  for (final language in texts.keys) {
    final t = texts[language]!;

    testWidgets('shows the website wording and opens activation in $language', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
      var opened = 0;
      await tester.pumpWidget(
        EasyLocalization(
          supportedLocales: const [Locale('en'), Locale('ar')],
          startLocale: Locale(language),
          saveLocale: false,
          path: 'assets/translations',
          assetLoader: const _TestTranslations(),
          child: Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: Scaffold(
                body: Column(
                  children: [CourseActivationBox(onActivate: () => opened++)],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(t.hint), findsOneWidget);
      await tester.tap(find.text(t.button));
      expect(opened, 1);
    });
  }

  test('only an explicit is_locked from the server locks the course', () {
    expect(courseIsLocked({'attributes': {'is_locked': true}}), isTrue);
    expect(courseIsLocked({'attributes': {'is_locked': '1'}}), isTrue);
    expect(courseIsLocked({'attributes': {'is_locked': false}}), isFalse);
    expect(courseIsLocked({'attributes': <String, dynamic>{}}), isFalse);
    expect(courseIsLocked({'attributes': {'is_locked': null}}), isFalse);
    expect(courseIsLocked(null), isFalse);
  });
}

class _TestTranslations extends AssetLoader {
  const _TestTranslations();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    return jsonDecode(
          File('$path/${locale.languageCode}.json').readAsStringSync(),
        )
        as Map<String, dynamic>;
  }
}
