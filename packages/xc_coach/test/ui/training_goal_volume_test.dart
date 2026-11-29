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
  referenceWeeklyMinutes: 300,
);

Future<TrainingGoalResult?> _pump(
  WidgetTester tester, {
  required Future<void> Function() interact,
  List<RaceResult> results = const [],
}) async {
  TrainingGoalResult? result;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            result = await Navigator.of(context).push<TrainingGoalResult>(
              MaterialPageRoute(
                builder: (_) => TrainingGoalScreen(
                  goal: _goal,
                  availability: _fiveHours(),
                  today: _today,
                  raceResults: results,
                  hoursOf: (r) => WeeklyHoursEvidence(
                    hours: r.weeklyHoursOverride,
                    source: WeeklyHoursSource.entered,
                  ),
                  currentWeeklyHours: 5,
                ),
              ),
            );
          },
          child: const Text('open'),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await interact();
  await tester.tap(find.byKey(const Key('goal-save')));
  await tester.pumpAndSettle();
  return result;
}

Future<void> _setMonday(WidgetTester tester, int minutes) async {
  final monday = find.byKey(const Key('availability-1'));
  await tester.ensureVisible(monday);
  await tester.tap(
    find.descendant(of: monday, matching: find.byType(DropdownButton<int>)),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('$minutes min').last);
  await tester.pumpAndSettle();
}

String _timeField(WidgetTester tester) => tester
    .widget<TextField>(find.byKey(const Key('goal-time')))
    .controller!
    .text;

void main() {
  void bigView(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets('more weekly hours show a realistic time, the target stays', (
    tester,
  ) async {
    bigView(tester);
    final result = await _pump(
      tester,
      interact: () async {
        expect(find.byKey(const Key('goal-volume-projection')), findsNothing);
        await _setMonday(tester, 240); // 5 h → 8 h pro Woche
        expect(_timeField(tester), '2:15:00');
        expect(find.byKey(const Key('goal-volume-projection')), findsOneWidget);
        expect(find.textContaining('8 h'), findsWidgets);
      },
    );
    expect(result!.goal.targetSeconds, 2 * 3600 + 15 * 60);
    // Die Zielzeit gilt weiter für die Stunden, für die sie gesetzt wurde.
    expect(result.goal.referenceWeeklyMinutes, 300);
  });

  testWidgets('adopting the realistic time re-anchors the target', (
    tester,
  ) async {
    bigView(tester);
    final result = await _pump(
      tester,
      interact: () async {
        await _setMonday(tester, 240);
        await tester.ensureVisible(find.byKey(const Key('goal-volume-adopt')));
        await tester.tap(find.byKey(const Key('goal-volume-adopt')));
        await tester.pumpAndSettle();
        expect(_timeField(tester), isNot('2:15:00'));
        expect(find.byKey(const Key('goal-volume-projection')), findsNothing);
      },
    );
    expect(result!.goal.referenceWeeklyMinutes, 480);
    expect(result.goal.targetSeconds, lessThan(2 * 3600 + 15 * 60));
    expect(result.goal.targetSeconds, greaterThan(2 * 3600));
  });

  testWidgets('a typed target time is anchored to the current hours', (
    tester,
  ) async {
    bigView(tester);
    final result = await _pump(
      tester,
      interact: () async {
        await _setMonday(tester, 240);
        await tester.enterText(find.byKey(const Key('goal-time')), '2:05:00');
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('goal-volume-projection')), findsNothing);
      },
    );
    expect(result!.goal.targetSeconds, 2 * 3600 + 5 * 60);
    expect(result.goal.referenceWeeklyMinutes, 480);
  });

  testWidgets('with own races the editor shows form, race day and the gap', (
    tester,
  ) async {
    bigView(tester);
    await _pump(
      tester,
      results: const [
        RaceResult(
          id: 'r1',
          name: 'Engadin 2026',
          day: CalendarDay(2026, 3, 8),
          modality: TrainingModality.skiSkating,
          distanceKm: 42,
          seconds: 2 * 3600 + 25 * 60, // 2:25:00 bei 5 h
          weeklyHoursOverride: 5,
        ),
      ],
      interact: () async {
        expect(find.byKey(const Key('goal-outlook')), findsOneWidget);
        expect(find.text('Form heute'), findsOneWidget);
        // 2:25 → 2:15 mit gleichen 5 h: Lücke bleibt, mehr Stunden nötig.
        expect(
          tester
              .widget<Text>(find.byKey(const Key('goal-outlook-verdict')))
              .data,
          contains('bräuchte es ab jetzt etwa'),
        );
        await _setMonday(tester, 0);
        // Weniger Stunden: die Prognose am Renntag wird nicht schneller.
        expect(find.byKey(const Key('goal-outlook')), findsOneWidget);
      },
    );
  });
}
