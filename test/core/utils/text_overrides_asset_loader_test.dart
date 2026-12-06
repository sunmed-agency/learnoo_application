import 'dart:convert';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/utils/text_overrides_asset_loader.dart';

Map<String, dynamic> bundle() => {
  'flat': 'Flat text',
  'course': {
    'watch': 'Watch',
    'views': {'one': '{} view', 'other': '{} views'},
  },
  'a.b': 'Flat key with a dot',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no overrides: the bundle as it is', () {
    final b = bundle();
    expect(identical(applyTextOverrides(b, const {}), b), isTrue);
  });

  test('replaces texts by dotted key and leaves the rest', () {
    final result = applyTextOverrides(bundle(), {
      'course.watch': 'Watch the lesson',
      'course.views.other': '{} plays',
      'flat': 'New flat',
      'a.b': 'New dotted flat',
    });
    expect(result['course']['watch'], 'Watch the lesson');
    expect(result['course']['views'], {'one': '{} view', 'other': '{} plays'});
    expect(result['flat'], 'New flat');
    expect(result['a.b'], 'New dotted flat');
  });

  test('the bundle given is not changed', () {
    final b = bundle();
    applyTextOverrides(b, {'course.watch': 'x'});
    expect(b['course']['watch'], 'Watch');
  });

  test('a broken override never removes or adds a key', () {
    final result = applyTextOverrides(bundle(), {
      // Names a group, not a text.
      'course': 'gone',
      'course.views': 'gone',
      // Not in the bundle.
      'course.missing': 'new',
      'nothing.here': 'new',
      'flat.deeper': 'new',
      // Empty.
      'course.watch': '   ',
      '': 'x',
      '.': 'x',
      'course.': 'x',
    });
    expect(result, bundle());
  });

  test(
    'the loader lays the overrides of the language over the asset',
    () async {
      final en =
          json.decode(
                await rootBundle.loadString('assets/translations/en.json'),
              )
              as Map<String, dynamic>;
      final asked = <String>[];
      final loader = TextOverridesAssetLoader((language) {
        asked.add(language);
        return {'maintenance_title': 'Back soon', 'course': 'broken'};
      });
      final loaded = (await loader.load(
        'assets/translations',
        const Locale('en'),
      ))!;
      expect(asked, ['en']);
      expect(loaded['maintenance_title'], 'Back soon');
      expect(loaded['course'], en['course']);
      expect(loaded.keys.toSet(), en.keys.toSet());
    },
  );

  test('overrides that throw leave the bundled texts', () async {
    final loader = TextOverridesAssetLoader((_) => throw StateError('bad'));
    final loaded = (await loader.load(
      'assets/translations',
      const Locale('ar'),
    ))!;
    expect(loaded['maintenance_retry'], 'إعادة المحاولة');
  });
}
