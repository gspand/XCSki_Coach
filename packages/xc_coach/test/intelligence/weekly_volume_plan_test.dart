/// Wochenbudget: Einstieg, Entlastungswoche, Tapering, Verteilung.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';

/// Mo–Fr 60 min, Sa 120 min, So Ruhetag: 7 h pro Woche.
final week = WeeklyAvailability([
  for (var d = 1; d <= 5; d++)
    WeekdayAvailability(
      weekday: d,
      minutes: 60,
      modalities: const {TrainingModality.skiSkating},
    ),
  const WeekdayAvailability(
    weekday: 6,
    minutes: 120,
    modalities: {TrainingModality.skiSkating},
    longDay: true,
  ),
  const WeekdayAvailability(
    weekday: 7,
    minutes: 90,
    modalities: {TrainingModality.skiSkating},
    restDay: true,
  ),
]);

const monday = CalendarDay(2026, 11, 30);

/// [minutesPerWeek] für jede der [weeks] Wochen vor [monday], gleichmäßig auf
/// Mo–Sa verteilt.
Map<CalendarDay, int> history(List<int> minutesPerWeek) {
  final result = <CalendarDay, int>{};
  for (var w = 0; w < minutesPerWeek.length; w++) {
    final start = monday.addDays(-7 * (w + 1));
    for (var d = 0; d < 6; d++) {
      result[start.addDays(d)] = (minutesPerWeek[w] / 6).round();
    }
  }
  return result;
}

WeeklyVolumePlan plan({
  Map<CalendarDay, int> minutes = const {},
  CalendarDay? today,
  List<TrainingGoal> goals = const [],
  VolumeSettings settings = VolumeSettings.defaults,
}) => WeeklyVolumePlan.compute(
  availability: week,
  today: today ?? monday,
  minutesByDay: minutes,
  goals: goals,
  settings: settings,
)!;

void main() {
  test('Wochenumfang = Trainingszeit ohne Ruhetage', () {
    expect(week.trainableMinutesPerWeek, 420);
    expect(plan(minutes: history([420, 420])).targetMinutes, 420);
  });

  test('ohne Verfügbarkeit gibt es kein Budget', () {
    expect(
      WeeklyVolumePlan.compute(
        availability: null,
        today: monday,
        minutesByDay: const {},
      ),
      isNull,
    );
  });

  group('Einstieg', () {
    test('ohne Daten: 70 %', () {
      final p = plan();
      expect(p.adjustment, VolumeAdjustment.rampUp);
      expect(p.factor, closeTo(0.70, 1e-9));
      expect(p.weekBudgetMinutes, 294);
    });

    test('nach einer Woche mit 70 %: etwa 91 %, danach voll', () {
      final second = plan(minutes: history([294]));
      expect(second.factor, closeTo(294 * 1.3 / 420, 0.01));
      final third = plan(minutes: history([382, 294]));
      expect(third.adjustment, VolumeAdjustment.none);
      expect(third.factor, 1.0);
    });

    test('eine schwache Woche allein löst keinen Einstieg aus', () {
      final p = plan(minutes: history([100, 420]));
      expect(p.factor, 1.0);
    });

    test('abschaltbar', () {
      final p = plan(settings: const VolumeSettings(autoRampUp: false));
      expect(p.factor, 1.0);
      expect(p.weekBudgetMinutes, 420);
    });
  });

  group('Entlastungswoche', () {
    test('nach drei Aufbauwochen: 65 %', () {
      final p = plan(minutes: history([420, 400, 380]));
      expect(p.adjustment, VolumeAdjustment.deload);
      expect(p.factor, WeeklyVolumePlan.deloadFactor);
    });

    test('nach der Entlastungswoche wieder voll, ohne Einstieg', () {
      final p = plan(minutes: history([273, 420, 420, 420]));
      expect(p.adjustment, VolumeAdjustment.none);
      expect(p.factor, 1.0);
    });

    test('zwei Aufbauwochen reichen nicht', () {
      expect(plan(minutes: history([420, 420, 100])).factor, 1.0);
    });
  });

  group('Tapering', () {
    TrainingGoal race(int inDays, {GoalPriority priority = GoalPriority.a}) =>
        TrainingGoal(
          name: 'Engadin',
          kind: GoalKind.values.first,
          priority: priority,
          day: monday.addDays(inDays),
          modality: TrainingModality.skiSkating,
        );

    test('8–14 Tage vorher 70 %, letzte Woche 50 %', () {
      final full = history([420, 420]);
      expect(plan(minutes: full, goals: [race(12)]).factor, 0.70);
      expect(plan(minutes: full, goals: [race(5)]).factor, 0.50);
      expect(plan(minutes: full, goals: [race(20)]).factor, 1.0);
    });

    test('nur für A-Wettkämpfe, und Tapering schlägt Entlastung', () {
      final full = history([420, 420, 420]);
      expect(
        plan(
          minutes: full,
          goals: [race(5, priority: GoalPriority.b)],
        ).adjustment,
        VolumeAdjustment.deload,
      );
      final p = plan(minutes: full, goals: [race(5)]);
      expect(p.adjustment, VolumeAdjustment.taper);
    });
  });

  group('Tagesanteil', () {
    final full = history([420, 420]);

    test('normale Woche: Montag bekommt sein Zeitfenster', () {
      expect(plan(minutes: full).todayTargetMinutes, 60);
    });

    test('Ruhetag hat keinen Anteil', () {
      expect(
        plan(minutes: full, today: monday.addDays(6)).todayTargetMinutes,
        isNull,
      );
    });

    test('ausgefallener Tag erhöht die folgenden, nie übers Zeitfenster', () {
      // Montag und Dienstag ausgefallen: Mittwoch bekommt 420 × 60/300.
      final p = plan(minutes: full, today: monday.addDays(2));
      expect(p.todayTargetMinutes, 60);
      expect(p.doneMinutes, 0);
    });

    test('Einstieg verteilt sich auf die Woche', () {
      final p = plan();
      expect(p.todayTargetMinutes, (294 * 60 / 420).round());
    });

    test('Wochenbudget erreicht: kein Anteil mehr', () {
      final minutes = {
        ...full,
        for (var d = 0; d < 4; d++) monday.addDays(d): 110,
      };
      final p = plan(minutes: minutes, today: monday.addDays(4));
      expect(p.todayTargetMinutes, 0);
    });

    test('heute schon trainiert zählt gegen heute', () {
      final p = plan(minutes: {...full, monday: 45});
      expect(p.todayTargetMinutes, 15);
    });
  });
}
