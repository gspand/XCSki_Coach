import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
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
  testWidgets('more weekly hours update the target time and its anchor', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final result = await _pump(
      tester,
      interact: () async {
        expect(find.byKey(const Key('goal-volume-projection')), findsNothing);
        await _setMonday(tester, 240); // 5 h → 8 h pro Woche
        expect(_timeField(tester), isNot('2:15:00'));
        expect(find.byKey(const Key('goal-volume-projection')), findsOneWidget);
        expect(find.textContaining('8 h'), findsWidgets);
      },
    );
    expect(result, isNotNull);
    expect(result!.goal.referenceWeeklyMinutes, 480);
    expect(result.goal.targetSeconds, lessThan(2 * 3600 + 15 * 60));
    expect(result.goal.targetSeconds, greaterThan(2 * 3600));
  });

  testWidgets('going back to the original hours restores the target time', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final result = await _pump(
      tester,
      interact: () async {
        await _setMonday(tester, 240);
        await _setMonday(tester, 60);
        expect(_timeField(tester), '2:15:00');
      },
    );
    expect(result!.goal.targetSeconds, 2 * 3600 + 15 * 60);
    expect(result.goal.referenceWeeklyMinutes, 300);
  });

  testWidgets('a typed target time is anchored to the current hours', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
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
}
