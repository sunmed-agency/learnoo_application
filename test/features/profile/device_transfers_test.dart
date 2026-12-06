import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/features/profile/domain/device_transfers.dart';
import 'package:learnoo/features/profile/presentation/widgets/device_transfers_note.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// "Device changes remaining: X of Y" on the profile, as on the website
/// (`app/[locale]/student/profile/page.tsx`).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DeviceTransferAllowance.fromAttributes', () {
    test('reads the server object', () {
      final a = DeviceTransferAllowance.fromAttributes({
        'device_transfers': {
          'enabled': true,
          'used': 1,
          'limit': 2,
          'remaining': 1,
          'requests_sent': 3,
        },
      })!;
      expect(a.remaining, 1);
      expect(a.limit, 2);
      expect(a.exhausted, isFalse);
    });

    test('accepts numbers sent as strings and a missing enabled flag', () {
      final a = DeviceTransferAllowance.fromAttributes({
        'device_transfers': {'limit': '2', 'remaining': '0'},
      })!;
      expect(a.remaining, 0);
      expect(a.limit, 2);
      expect(a.exhausted, isTrue);
    });

    test('is hidden when the device lock is off', () {
      for (final off in [false, 0, '0', 'false']) {
        expect(
          DeviceTransferAllowance.fromAttributes({
            'device_transfers': {'enabled': off, 'limit': 2, 'remaining': 2},
          }),
          isNull,
          reason: 'enabled: $off',
        );
      }
    });

    test('is hidden when the server sends no numbers', () {
      for (final attributes in <dynamic>[
        null,
        'x',
        <String, dynamic>{},
        {'device_transfers': null},
        {'device_transfers': 'two'},
        {'device_transfers': <String, dynamic>{}},
        {
          'device_transfers': {'enabled': true, 'limit': 2},
        },
        {
          'device_transfers': {'enabled': true, 'remaining': 1},
        },
        {
          'device_transfers': {'limit': null, 'remaining': 'n/a'},
        },
        {
          'device_transfers': {'limit': 2, 'remaining': -1},
        },
      ]) {
        expect(
          DeviceTransferAllowance.fromAttributes(attributes),
          isNull,
          reason: '$attributes',
        );
      }
    });
  });

  const texts = {
    'en': (
      line: 'Device changes remaining: 1 of 2',
      none: 'Device changes remaining: 0 of 2',
      support:
          'To change devices after using both changes, contact administration or support.',
    ),
    'ar': (
      line: 'مرات تغيير الجهاز المتبقية: 1 من 2',
      none: 'مرات تغيير الجهاز المتبقية: 0 من 2',
      support:
          'لتغيير الجهاز بعد استهلاك المرتين، يرجى التواصل مع الإدارة أو الدعم الفني.',
    ),
  };

  for (final language in texts.keys) {
    final t = texts[language]!;

    Future<void> pump(WidgetTester tester, int remaining) async {
      SharedPreferences.setMockInitialValues({});
      await EasyLocalization.ensureInitialized();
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
                body: DeviceTransfersNote(
                  allowance: DeviceTransferAllowance(
                    remaining: remaining,
                    limit: 2,
                  ),
                  isDark: false,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows what is left in $language', (tester) async {
      await pump(tester, 1);
      expect(find.text(t.line), findsOneWidget);
      expect(find.text(t.support), findsNothing);
    });

    testWidgets('points to support once none are left in $language', (
      tester,
    ) async {
      await pump(tester, 0);
      expect(find.text(t.none), findsOneWidget);
      expect(find.text(t.support), findsOneWidget);
    });
  }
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
