import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/onboarding.dart';

WeeklyAvailability _week() => WeeklyAvailability([
  for (var weekday = 1; weekday <= 7; weekday++)
    WeekdayAvailability(
      weekday: weekday,
      minutes: weekday == 2 || weekday == 5 ? 0 : 60,
      modalities: weekday == 2 || weekday == 5
          ? const {}
          : const {TrainingModality.skiSkating},
      restDay: weekday == 2 || weekday == 5,
    ),
]);

void main() {
  test('existing private profiles never need onboarding', () {
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(store.db.dispose);
    expect(store.needsOnboarding, isFalse);
  });

  test('a fresh archive starts empty and asks for onboarding', () {
    final dir = Directory.systemTemp.createTempSync('ski-onboarding-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/coach.db';
    initializeArchive(path, null, withPrivateProfiles: false);
    final store = CoachStore(GiuliaDatabase.open(path));
    addTearDown(store.db.dispose);
    expect(store.athletes, isEmpty);
    expect(store.needsOnboarding, isTrue);
  });

  test('onboarding stores profile, goal, times, rest days and form', () {
    final store = CoachStore(GiuliaDatabase.inMemory())
      ..createProfiles(profiles: const {});
    addTearDown(store.db.dispose);
    final id = store.completeOnboarding(
      OnboardingData(
        name: ' Lea ',
        availability: _week(),
        goal: const OnboardingGoal(
          name: 'König-Ludwig-Lauf',
          modality: TrainingModality.skiClassic,
          day: CalendarDay(2027, 2, 6),
          distanceKm: 50,
          targetSeconds: 3 * 3600,
        ),
        results: const [
          RaceResult(
            id: 'r1',
            name: 'Zeitlauf',
            day: CalendarDay(2026, 11, 1),
            modality: TrainingModality.skiClassic,
            distanceKm: 10,
            seconds: 40 * 60,
            kind: RaceResultKind.timeTrial,
            weeklyHoursOverride: 4,
          ),
        ],
      ),
    );

    expect(store.needsOnboarding, isFalse);
    expect(store.athletes.single.id, id);
    expect(store.athletes.single.name, 'Lea');
    expect(store.platform.appState('xc.active'), id);

    final goal = store.goals.goalsOf(id).single;
    expect(goal.targetSeconds, 3 * 3600);
    expect(goal.referenceWeeklyMinutes, 300); // 5 Tage à 60 min
    final availability = store.goals.availabilityOf(id)!;
    expect(availability.weekday(2).restDay, isTrue);
    expect(availability.weekday(5).restDay, isTrue);
    expect(availability.trainableMinutesPerWeek, 300);
    expect(store.raceResults.resultsOf(id).single.weeklyHoursOverride, 4);
  });

  testWidgets('the onboarding walks through all steps and creates a profile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = CoachStore(GiuliaDatabase.inMemory())
      ..createProfiles(profiles: const {});
    addTearDown(store.db.dispose);
    String? created;
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          store: store,
          today: const CalendarDay(2026, 11, 29),
          onDone: (id) => created = id,
        ),
      ),
    );

    Future<void> next() async {
      await tester.tap(find.byKey(const Key('onboarding-next')));
      await tester.pumpAndSettle();
    }

    await next();
    expect(find.byKey(const Key('onboarding-error')), findsOneWidget);
    await tester.enterText(find.byKey(const Key('onboarding-name')), 'Lea');
    await next();

    // Allgemeines Ziel: kein Datum nötig.
    await tester.tap(find.text('Allgemeines Ziel'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('onboarding-goal-name')),
      'Grundlage aufbauen',
    );
    await next();

    // Form: ohne Ergebnis weiter.
    expect(find.byKey(const Key('onboarding-has-result')), findsOneWidget);
    await next();

    // Montag zum Ruhetag machen: 4 Trainingstage à 60, 2 à 120.
    await tester.tap(find.byKey(const Key('onboarding-rest-1')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<Text>(find.byKey(const Key('onboarding-weekly-hours')))
          .data,
      contains('3 Ruhetage'),
    );
    await next();

    expect(find.text('Hallo Lea!'), findsOneWidget);
    await next();

    expect(created, isNotNull);
    final availability = store.goals.availabilityOf(created!)!;
    expect(availability.weekday(1).restDay, isTrue);
    expect(store.goals.goalsOf(created!).single.kind, GoalKind.general);
  });
}
