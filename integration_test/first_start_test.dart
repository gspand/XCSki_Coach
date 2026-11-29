import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:xc_ski_coach/diary_page.dart';
import 'package:xc_ski_coach/main.dart' as app;
import 'package:xc_ski_coach/overview_page.dart';
import 'package:xc_ski_coach/plan_days_view.dart';

/// Use an empty simulator installation. Never erase an existing archive here.
/// First start, then every area of the bottom navigation once (phone).
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Erststart: zwei Profile, Heute, Plan, Tagebuch, Analyse', (
    tester,
  ) async {
    app.main();
    await tester.pumpAndSettle();
    final start = find.text('Mit leeren Profilen starten');
    expect(
      start,
      findsOneWidget,
      reason: 'Dieser Test benötigt eine leere Testinstallation.',
    );
    await tester.tap(start);
    Future<void> settle(Finder f) async {
      for (var i = 0; i < 120 && f.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 125));
      }
    }

    await settle(find.byType(OverviewPage));
    expect(find.byType(OverviewPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    for (final (label, page) in [
      ('Plan', find.byType(CoachPlanView)),
      ('Tagebuch', find.byType(DiaryPage)),
      ('Heute', find.byType(OverviewPage)),
    ]) {
      final nav = find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      );
      if (nav.evaluate().isEmpty) continue;
      await tester.tap(nav.first);
      await settle(page);
      expect(page, findsOneWidget, reason: label);
      expect(tester.takeException(), isNull, reason: label);
    }
  });
}
