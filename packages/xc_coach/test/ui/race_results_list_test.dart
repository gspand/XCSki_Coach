import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/race_result_repository.dart';
import 'package:xc_coach/database/training_goal_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/ui/ercolina/training_goals_list_screen.dart';

void main() {
  testWidgets('own race results feed the goal prognosis in the list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = GiuliaDatabase.inMemory();
    addTearDown(db.dispose);
    final nowUs = DateTime.utc(2026, 11, 29).microsecondsSinceEpoch;
    db.raw.execute(
      "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_1', 'Org', 'club', ?, ?)",
      [nowUs, nowUs],
    );
    db.raw.execute(
      "INSERT INTO athlete(id, organization_id, name, created_at_utc_us, updated_at_utc_us) VALUES ('ath_1', 'org_1', 'Jan', ?, ?)",
      [nowUs, nowUs],
    );
    final goals = SqliteTrainingGoalRepository(db);
    goals.saveGoal(
      const TrainingGoal(
        id: 'g1',
        name: 'Engadin 2027',
        day: CalendarDay(2027, 3, 14),
        modality: TrainingModality.skiSkating,
        distanceKm: 42,
        targetSeconds: 2 * 3600 + 15 * 60,
        referenceWeeklyMinutes: 180,
      ),
      id: 'g1',
      organizationId: 'org_1',
      athleteId: 'ath_1',
      nowUtcUs: nowUs,
    );
    goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: weekday <= 3 ? 60 : 0,
            modalities: const {TrainingModality.skiSkating},
            restDay: weekday > 3,
          ),
      ]),
      organizationId: 'org_1',
      athleteId: 'ath_1',
      nowUtcUs: nowUs,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: TrainingGoalsListScreen(
          athleteId: 'ath_1',
          organizationId: 'org_1',
          goalRepository: goals,
          today: const CalendarDay(2026, 11, 29),
        ),
      ),
    );
    expect(find.byKey(const Key('goal-outlook-g1')), findsNothing);

    await tester.tap(find.byKey(const Key('add-race-result')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('race-name')), 'Engadin 2026');
    await tester.enterText(find.byKey(const Key('race-distance')), '42');
    await tester.enterText(find.byKey(const Key('race-time')), '2:25:00');
    await tester.enterText(find.byKey(const Key('race-hours')), '3');
    await tester.tap(find.byKey(const Key('race-save')));
    await tester.pumpAndSettle();

    expect(SqliteRaceResultRepository(db).resultsOf('ath_1'), hasLength(1));
    expect(find.textContaining('3 h/Wo (angegeben)'), findsOneWidget);
    // 2:25 bei 3 h → 2:15 bei weiter 3 h: mehr Stunden nötig.
    final line = tester
        .widget<Text>(find.byKey(const Key('goal-outlook-g1')))
        .data!;
    expect(line, contains('Prognose am Renntag'));
    expect(line, contains('braucht ca.'));
  });
}
