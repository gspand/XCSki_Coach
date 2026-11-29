import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/personal_training_rule_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';
import 'package:xc_coach/ui/plan/personal_rules_screen.dart';

void main() {
  testWidgets('Regel anlegen, bearbeiten, pausieren und löschen', (
    tester,
  ) async {
    final db = GiuliaDatabase.inMemory();
    addTearDown(db.dispose);
    final repo = PersonalTrainingRuleRepository(db);
    var changes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PersonalRulesScreen(
          athleteId: 'jan',
          athleteName: 'Jan',
          repository: repo,
          today: const CalendarDay(2026, 11, 30),
          onChanged: () => changes++,
        ),
      ),
    );
    expect(find.textContaining('Noch keine Regeln'), findsOneWidget);

    // Anlegen: Standard ist «Skilanglauf draußen, mindestens 90 min».
    await tester.tap(find.byKey(const ValueKey('add-personal-rule')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-personal-rule')));
    await tester.pumpAndSettle();
    final saved = repo.rulesOf('jan').rules.single;
    expect(saved.kind, PersonalRuleKind.minDuration);
    expect(saved.sport, RuleSportScope.snowSkiing);
    expect(saved.minutes, 90);
    expect(find.textContaining('mindestens 1,5 h'), findsOneWidget);
    expect(changes, 1);

    // Bearbeiten.
    await tester.ensureVisible(find.textContaining('mindestens 1,5 h'));
    await tester.tap(find.textContaining('mindestens 1,5 h'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('rule-minutes')), '120');
    await tester.tap(find.byKey(const ValueKey('save-personal-rule')));
    await tester.pumpAndSettle();
    expect(repo.rulesOf('jan').rules.single.minutes, 120);
    expect(find.textContaining('mindestens 2 h'), findsOneWidget);

    // Ungültige Eingabe wird nicht gespeichert.
    await tester.ensureVisible(find.textContaining('mindestens 2 h'));
    await tester.tap(find.textContaining('mindestens 2 h'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('rule-minutes')), '0');
    await tester.tap(find.byKey(const ValueKey('save-personal-rule')));
    await tester.pumpAndSettle();
    expect(find.textContaining('zwischen 5 und 600'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(repo.rulesOf('jan').rules.single.minutes, 120);

    // Pausieren.
    final toggle = find.byKey(ValueKey('rule-enabled-${saved.id}'));
    // Mitte des Bildschirms, damit der «Regel hinzufügen»-Knopf nicht
    // darüberliegt.
    await Scrollable.ensureVisible(tester.element(toggle), alignment: .4);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(repo.rulesOf('jan').rules.single.enabled, isFalse);
    expect(repo.rulesOf('jan').isEmpty, isTrue);

    // Löschen.
    await Scrollable.ensureVisible(
      tester.element(find.byTooltip('Löschen')),
      alignment: .4,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Löschen'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Löschen'));
    await tester.pumpAndSettle();
    expect(repo.rulesOf('jan').rules, isEmpty);
    expect(find.textContaining('Noch keine Regeln'), findsOneWidget);
  });

  testWidgets('Einstiegsphase anlegen', (tester) async {
    final db = GiuliaDatabase.inMemory();
    addTearDown(db.dispose);
    final repo = PersonalTrainingRuleRepository(db);
    await tester.pumpWidget(
      MaterialApp(
        home: PersonalRulesScreen(
          athleteId: 'jan',
          repository: repo,
          today: const CalendarDay(2026, 11, 30),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('add-personal-rule')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Einstiegsphase'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-personal-rule')));
    await tester.pumpAndSettle();
    final rule = repo.rulesOf('jan').rules.single;
    expect(rule.kind, PersonalRuleKind.rampUp);
    expect(rule.rampStart, const CalendarDay(2026, 11, 30));
    expect(rule.rampWeeks, 2);
    expect(rule.rampStartPercent, 70);
    expect(find.textContaining('Heute: 70 %'), findsOneWidget);

    // Entlastungswochen abschalten: nur für dieses Profil.
    final deload = find.byKey(const ValueKey('volume-deload'));
    await tester.ensureVisible(deload);
    await tester.tap(deload);
    await tester.pumpAndSettle();
    expect(repo.rulesOf('jan').volume.deloadWeeks, isFalse);
    expect(repo.rulesOf('jan').volume.autoRampUp, isTrue);
    expect(repo.rulesOf('other').volume.deloadWeeks, isTrue);
  });

  testWidgets('Mo–Fr kein Skilanglauf draußen anlegen', (tester) async {
    final db = GiuliaDatabase.inMemory();
    addTearDown(db.dispose);
    final repo = PersonalTrainingRuleRepository(db);
    await tester.pumpWidget(
      MaterialApp(
        home: PersonalRulesScreen(
          athleteId: 'jan',
          repository: repo,
          today: const CalendarDay(2026, 11, 30),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('add-personal-rule')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rule-kind-exclude')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('rule-minutes')), findsNothing);
    final workdays = find.byKey(const ValueKey('rule-weekdays-workdays'));
    await tester.ensureVisible(workdays);
    await tester.tap(workdays);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('save-personal-rule')));
    await tester.pumpAndSettle();
    final rule = repo.rulesOf('jan').rules.single;
    expect(rule.kind, PersonalRuleKind.exclude);
    expect(rule.sport, RuleSportScope.snowSkiing);
    expect(rule.weekdays, {1, 2, 3, 4, 5});
    expect(find.text('Kein Skilanglauf draußen am Mo–Fr'), findsOneWidget);
  });

  testWidgets('Stabi und Mobilisation pro Woche, dauerhaft und nächste Woche', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final db = GiuliaDatabase.inMemory();
    addTearDown(db.dispose);
    final repo = PersonalTrainingRuleRepository(db);
    const today = CalendarDay(2026, 11, 29);
    await tester.pumpWidget(
      MaterialApp(
        home: PersonalRulesScreen(
          athleteId: 'jan',
          repository: repo,
          today: today,
        ),
      ),
    );
    expect(find.text('3×'), findsOneWidget);
    expect(find.text('2×'), findsOneWidget);

    // Dauerhaft: 1× Stabi, 2× Mobilisation.
    await tester.tap(find.byKey(const ValueKey('recovery-stability-minus')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('recovery-stability-minus')));
    await tester.pump();
    var f = repo.rulesOf('jan').recovery;
    expect((f.stability, f.mobility), (1, 2));

    // Nur nächste Woche: 0× Stabi.
    await tester.tap(find.byKey(const ValueKey('recovery-next-week')));
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey('recovery-week-stability-minus')),
    );
    await tester.pump();
    f = repo.rulesOf('jan').recovery;
    final next = today.weekStart.addDays(7);
    expect(f.forWeek(next), (stability: 0, mobility: 2));
    expect(f.forWeek(next.addDays(7)), (stability: 1, mobility: 2));
    expect(f.forWeek(today), (stability: 1, mobility: 2));

    // Ohne Kraftraum: Maximalkraft aus, bleibt gespeichert.
    expect(f.strengthOn, isTrue);
    await tester.tap(find.byKey(const ValueKey('recovery-strength')));
    await tester.pump();
    f = repo.rulesOf('jan').recovery;
    expect(f.strengthOn, isFalse);
    expect(
      PersonalRuleSet.decode(repo.rulesOf('jan').encode()).recovery.strengthOn,
      isFalse,
    );
  });
}
