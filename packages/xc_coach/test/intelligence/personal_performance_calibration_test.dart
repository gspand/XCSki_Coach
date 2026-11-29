import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';

const _today = CalendarDay(2026, 11, 29);
const _raceDay = CalendarDay(2027, 3, 14); // 15 Wochen

const _goal = TrainingGoal(
  name: 'Engadin',
  day: _raceDay,
  modality: TrainingModality.skiSkating,
  distanceKm: 42,
);

void main() {
  const model = GoalForecastModel();

  GoalOutlook outlook({
    int form = 8100,
    double planned = 5,
    double? current = 5,
    int? target,
    List<RaceResult> efforts = const [],
    double? Function(RaceResult)? hoursOf,
  }) => model.outlook(
    formSeconds: form,
    goal: _goal,
    plannedWeeklyHours: planned,
    currentWeeklyHours: current,
    today: _today,
    targetSeconds: target,
    efforts: efforts,
    hoursOf: hoursOf,
  )!;

  test('no form estimate: no outlook', () {
    expect(
      model.outlook(
        formSeconds: null,
        goal: _goal,
        plannedWeeklyHours: 5,
        today: _today,
      ),
      isNull,
    );
  });

  test('form today is the race estimate, with a band', () {
    final o = outlook();
    expect(o.currentForm.seconds, 8100);
    expect(o.currentForm.fastest, lessThan(8100));
    expect(o.currentForm.slowest, greaterThan(8100));
  });

  test('same hours keep the race-day time at the current form', () {
    expect(outlook().raceDay.seconds, closeTo(8100, 1));
  });

  test('more hours make race day faster, with diminishing returns', () {
    double gain(double from) =>
        1 -
        outlook(planned: from + 1, current: from).raceDay.seconds /
            outlook(planned: from, current: from).raceDay.seconds;
    expect(outlook(planned: 8).raceDay.seconds, lessThan(8100));
    expect(gain(3), greaterThan(gain(8)));
    expect(gain(8), greaterThan(gain(14)));
  });

  test('build-up is limited: effective hours stay below a sudden jump', () {
    final o = outlook(planned: 15);
    expect(o.effectiveWeeklyHours, greaterThan(5));
    expect(o.effectiveWeeklyHours, lessThan(13));
  });

  test('3 h per week cannot close a 5-minute gap', () {
    final o = outlook(planned: 3, target: 8100 - 300);
    expect(o.gapSeconds, greaterThan(300));
    expect(o.needsMoreHours, isTrue);
    expect(o.requiredWeeklyHours, greaterThan(5));
    expect(o.targetProbability, lessThan(0.25));
    // Mit den benötigten Stunden trifft die Prognose die Zielzeit.
    expect(
      outlook(planned: o.requiredWeeklyHours!, target: 7800).raceDay.seconds,
      closeTo(7800, 10),
    );
  });

  test('a far-off target is out of reach by race day', () {
    final o = outlook(target: 6600); // 2:15 → 1:50 in 15 Wochen
    expect(o.targetOutOfReach, isTrue);
    expect(o.requiredWeeklyHours, isNull);
  });

  test('a target slower than the form needs no extra hours', () {
    final o = outlook(target: 8400);
    expect(o.needsMoreHours, isFalse);
    expect(o.targetProbability, greaterThan(0.7));
  });

  test('a moderate reduction keeps "no loss" inside the band', () {
    final o = outlook(planned: 5, current: 8);
    expect(o.raceDay.seconds, greaterThan(8100));
    expect(o.raceDay.fastest, lessThan(8100));
  });

  group('sensitivity', () {
    test('without efforts at different hours it stays at the prior', () {
      final o = outlook(
        efforts: [
          for (var i = 0; i < 4; i++)
            RaceResult(
              id: '$i',
              day: CalendarDay(2026, 1 + i, 10),
              distanceKm: 30,
              seconds: 5600,
            ),
        ],
        hoursOf: (_) => 5,
      );
      expect(o.sensitivity, 1);
      expect(o.sensitivityLearned, isFalse);
    });

    test('efforts at different hours teach a stronger response', () {
      double g(double h) => model.g(h);
      final efforts = [
        for (final (i, h) in [3.0, 4.0, 6.0, 8.0, 10.0, 3.0, 10.0, 6.0].indexed)
          RaceResult(
            id: '$i',
            day: CalendarDay(2026, 1 + i, 10),
            distanceKm: 42,
            seconds: (8100 * math.exp(2.0 * (g(h) - g(5)))).round(),
          ),
      ];
      final hours = {
        for (final (i, h) in [3.0, 4.0, 6.0, 8.0, 10.0, 3.0, 10.0, 6.0].indexed)
          '$i': h,
      };
      final o = outlook(
        planned: 8,
        efforts: efforts,
        hoursOf: (e) => hours[e.id],
      );
      expect(o.sensitivityLearned, isTrue);
      expect(o.sensitivity, greaterThan(1.3));
      expect(o.effortCount, 8);
      // Stärkere Reaktion: 8 h bringen mehr als beim Studiendurchschnitt.
      expect(o.raceDay.seconds, lessThan(outlook(planned: 8).raceDay.seconds));
    });

    test('efforts without known hours are ignored', () {
      final o = outlook(
        efforts: const [
          RaceResult(
            id: 'a',
            day: CalendarDay(2026, 1, 10),
            distanceKm: 42,
            seconds: 8000,
          ),
        ],
        hoursOf: (_) => null,
      );
      expect(o.effortCount, 0);
    });
  });

  group('weeklyHoursBefore', () {
    int at(int y, int m, int d) =>
        DateTime.utc(y, m, d, 9).microsecondsSinceEpoch;

    test('averages the 12 weeks before the day', () {
      final sessions = [
        for (var week = 0; week < 12; week++)
          (at(2026, 1, 1) + week * 7 * 86400000000, 5 * 3600),
        (at(2026, 3, 30), 50 * 3600), // danach: zählt nicht
      ];
      expect(
        weeklyHoursBefore(const CalendarDay(2026, 3, 26), sessions),
        closeTo(5, 0.01),
      );
    });

    test('sparse data is unknown, not a training break', () {
      expect(
        weeklyHoursBefore(const CalendarDay(2026, 3, 26), [
          (at(2026, 3, 20), 3 * 3600),
        ]),
        isNull,
      );
    });
  });

  test('trainable minutes skip rest days and days without a sport', () {
    final week = WeeklyAvailability(const [
      WeekdayAvailability(
        weekday: 1,
        minutes: 120,
        modalities: {TrainingModality.skiClassic},
      ),
      WeekdayAvailability(
        weekday: 2,
        minutes: 120,
        modalities: {TrainingModality.skiClassic},
        restDay: true,
      ),
      WeekdayAvailability(weekday: 3, minutes: 120, modalities: {}),
    ]);
    expect(week.trainableMinutesPerWeek, 120);
  });
}
