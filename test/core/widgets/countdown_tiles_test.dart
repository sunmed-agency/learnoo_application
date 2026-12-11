import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:learnoo/core/widgets/countdown_tiles.dart';

Widget _host(Duration left) => MaterialApp(
  home: Scaffold(body: Center(child: CountdownTiles(remaining: left))),
);

void main() {
  testWidgets('days show only when a day or more is left', (tester) async {
    await tester.pumpWidget(_host(const Duration(days: 2, hours: 3, minutes: 4, seconds: 5)));
    expect(find.text('2'), findsOneWidget);
    expect(find.text('03'), findsOneWidget);
    expect(find.text('04'), findsOneWidget);
    expect(find.text('05'), findsOneWidget);

    await tester.pumpWidget(_host(const Duration(hours: 1, seconds: 9)));
    expect(find.text('01'), findsOneWidget);
    expect(find.text('00'), findsOneWidget);
    expect(find.text('09'), findsOneWidget);
    expect(find.text(':'), findsNWidgets(2));
  });

  testWidgets('a past time shows zeros', (tester) async {
    await tester.pumpWidget(_host(const Duration(seconds: -30)));
    expect(find.text('00'), findsNWidgets(3));
  });
}
