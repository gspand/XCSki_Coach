import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';
import 'package:xc_coach/ui/ercolina/training_goal_screen.dart';

const _today = CalendarDay(2026, 11, 29);

WeeklyAvailability _fiveHours() => WeeklyAvailability([
  for (var weekday = 1; weekday <= 7; weekday++)
    WeekdayAvailability(
      weekday: weekday,
      minutes: 60,
      modalities: const {TrainingModality.skiSkating},
      restDay: weekday > 5,
    ),
]);

const _goal = TrainingGoal(
  id: 'g1',
  name: 'Engadin',
  day: CalendarDay(2027, 3, 14),
  modality: TrainingModality.skiSkating,
  distanceKm: 42,
  targetSeconds: 2 * 3600 + 15 * 60,
);

void main() {
  testWidgets(
    'the editor shows form, race day and the hours the target needs',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 4000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final asked = <double>[];
      await tester.pumpWidget(
        MaterialApp(
          home: TrainingGoalScreen(
            goal: _goal,
            availability: _fiveHours(),
            today: _today,
            outlookOf: (goal, availability, target) {
              final hours = availability.trainableMinutesPerWeek / 60;
              asked.add(hours);
              return const GoalForecastModel().outlook(
                formSeconds: 2 * 3600 + 25 * 60, // Form heute 2:25
                goal: goal,
                plannedWeeklyHours: hours,
                currentWeeklyHours: 5,
                today: _today,
                targetSeconds: target,
              );
            },
          ),
        ),
      );

      expect(find.byKey(const Key('goal-outlook')), findsOneWidget);
      expect(find.text('Form heute'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const Key('goal-outlook-verdict'))).data,
        contains('bräuchte es ab jetzt etwa'),
      );

      // Weniger Stunden eintragen: die Prognose wird mit den neuen Stunden
      // gefragt, die Zielzeit bleibt.
      final monday = find.byKey(const Key('availability-1'));
      await tester.tap(
        find.descendant(of: monday, matching: find.byType(DropdownButton<int>)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('30 min').last);
      await tester.pumpAndSettle();
      expect(asked.last, 4.5);
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('goal-time')))
            .controller!
            .text,
        '2:15:00',
      );
    },
  );

  testWidgets('without a form estimate there is no outlook card', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: TrainingGoalScreen(
          goal: _goal,
          availability: _fiveHours(),
          today: _today,
          outlookOf: (_, _, _) => null,
        ),
      ),
    );
    expect(find.byKey(const Key('goal-outlook')), findsNothing);
  });
}
