import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/settings_page.dart';

/// Leistungsdiagnostik ist ein Kernstück: von jeder Hauptseite ein Tipp,
/// in den Einstellungen ganz oben mit dem, was gespeichert ist.
void main() {
  testWidgets('Leistungsdiagnostik is one tap away on the phone', (
    tester,
  ) async {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    await tester.pumpWidget(MaterialApp(home: CoachHome(store: s)));
    await tester.pumpAndSettle();
    for (final tab in ['Heute', 'Plan', 'Analyse']) {
      await tester.tap(find.text(tab).last);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Leistungsdiagnostik'), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Leistungsdiagnostik'));
    await tester.pumpAndSettle();
    expect(find.text('Leistungsdiagnostik'), findsWidgets);
    expect(find.text('Laktattests'), findsOneWidget);
    // Both profiles stay selectable, as before.
    expect(find.byKey(const Key('lala-athlete-selector')), findsOneWidget);
  });

  testWidgets('Mac sidebar lists Leistungsdiagnostik', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1000);
    addTearDown(tester.view.reset);
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    await tester.pumpWidget(MaterialApp(home: CoachHome(store: s)));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar-diagnostics')));
    await tester.pumpAndSettle();
    expect(find.text('Laktattests'), findsOneWidget);
  });

  test('settings name what is stored', () {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    expect(
      diagnosticsSummary(s, s.athletes.first.id),
      startsWith('Noch kein Laktattest'),
    );
  });
}
