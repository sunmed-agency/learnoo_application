import 'dart:convert';

import 'package:easy_localization/src/localization.dart';
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:learnoo/core/services/app_config_service.dart';
import 'package:learnoo/core/widgets/maintenance_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final translations = <String, Translations>{};
  setUpAll(() async {
    for (final code in ['en', 'ar']) {
      final raw = await rootBundle.loadString('assets/translations/$code.json');
      translations[code] = Translations(
        json.decode(raw) as Map<String, dynamic>,
      );
    }
  });

  void useLanguage(String code) => Localization.load(
    Locale(code),
    translations: translations[code],
    fallbackTranslations: translations[code],
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    useLanguage('en');
  });

  /// What the server answers next: maintenance on/off, or null = unreachable.
  Map<String, dynamic>? maintenance;
  var calls = 0;

  AppConfigService service() => AppConfigService.forTest(
    client: MockClient((_) async {
      calls++;
      final m = maintenance;
      if (m == null) return http.Response('Not Found', 404);
      return http.Response(
        jsonEncode({
          'data': {'version': 1, 'maintenance': m},
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    }),
  );

  Widget app(AppConfigService service, {String language = 'en'}) {
    return MaterialApp(
      locale: Locale(language),
      supportedLocales: const [Locale('en'), Locale('ar')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: const Scaffold(body: Text('home screen')),
      builder: (context, child) =>
          MaintenanceGate(service: service, child: child!),
    );
  }

  testWidgets('no answer or maintenance off: the app opens', (tester) async {
    for (final state in <Map<String, dynamic>?>[
      null,
      {'enabled': false},
    ]) {
      maintenance = state;
      final s = service();
      await tester.runAsync(s.refresh);
      await tester.pumpWidget(app(s));
      await tester.pumpAndSettle();
      expect(find.text('home screen'), findsOneWidget);
      expect(find.byType(MaintenanceScreen), findsNothing);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('maintenance on: only the notice, with the default text', (
    tester,
  ) async {
    maintenance = {'enabled': true};
    final s = service();
    await tester.pumpWidget(app(s));
    await tester.pumpAndSettle();
    expect(find.text('home screen'), findsOneWidget);

    await tester.runAsync(s.refresh);
    await tester.pumpAndSettle();
    expect(find.byType(MaintenanceScreen), findsOneWidget);
    expect(find.text('home screen'), findsNothing);
    expect(find.byType(Navigator), findsNothing);
    expect(find.text('Under maintenance'), findsOneWidget);
    expect(
      find.text(
        'We are improving the service and will be back shortly. '
        'Thank you for your patience.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('the owner message is shown in the language of the student', (
    tester,
  ) async {
    maintenance = {
      'enabled': true,
      'message_ar': 'صيانة لمدة ساعة',
      'message_en': 'Back in one hour',
    };
    final s = service();
    await tester.runAsync(s.refresh);

    await tester.pumpWidget(app(s));
    await tester.pumpAndSettle();
    expect(find.text('Back in one hour'), findsOneWidget);

    useLanguage('ar');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(app(s, language: 'ar'));
    await tester.pumpAndSettle();
    expect(find.text('صيانة لمدة ساعة'), findsOneWidget);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
  });

  testWidgets(
    'retry asks again: stays while on or unreachable, opens when off',
    (tester) async {
      maintenance = {'enabled': true};
      final s = service();
      await tester.runAsync(s.refresh);
      await tester.pumpWidget(app(s));
      await tester.pumpAndSettle();
      expect(find.byType(MaintenanceScreen), findsOneWidget);

      Future<void> retry() async {
        final before = calls;
        await tester.tap(find.text('Try again'));
        // The tap starts a refresh; joining it waits for that same request.
        await tester.runAsync(s.refresh);
        await tester.pumpAndSettle();
        expect(calls, before + 1);
      }

      await retry();
      expect(find.byType(MaintenanceScreen), findsOneWidget);

      // The server cannot be reached: the last answer stands.
      maintenance = null;
      await retry();
      expect(find.byType(MaintenanceScreen), findsOneWidget);

      maintenance = {'enabled': false};
      await retry();
      expect(find.byType(MaintenanceScreen), findsNothing);
      expect(find.text('home screen'), findsOneWidget);
    },
  );
}
