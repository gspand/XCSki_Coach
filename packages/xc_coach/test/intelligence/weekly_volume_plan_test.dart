/// XC-UMFANG-3: Entlastungswoche nach drei Aufbauwochen; Schalter je Profil.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';

const monday = CalendarDay(2026, 11, 30);

/// [minutesPerWeek][0] ist die Woche direkt vor [monday], gleichmäßig auf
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

void main() {
  test('Montag der Woche', () {
    expect(DeloadWeek.mondayOf(const CalendarDay(2026, 12, 3)), monday);
    expect(DeloadWeek.mondayOf(const CalendarDay(2026, 12, 6)), monday);
    expect(DeloadWeek.mondayOf(monday), monday);
  });

  test('nach drei Wochen mit mindestens 80 %: Entlastung mit 65 %', () {
    final d = DeloadWeek.of(
      day: monday.addDays(2),
      weeklyBudgetMinutes: 420,
      minutesByDay: history([360, 400, 420]),
    );
    expect(d, isNotNull);
    expect(d!.weekStart, monday);
    expect(d.factor, 0.65);
    expect(d.reason, contains('273 min'));
  });

  test('zwei Aufbauwochen reichen nicht', () {
    expect(
      DeloadWeek.of(
        day: monday,
        weeklyBudgetMinutes: 420,
        minutesByDay: history([420, 420, 200]),
      ),
      isNull,
    );
  });

  test('nach der Entlastungswoche wieder voll', () {
    // Woche davor war die Entlastung (273 min < 80 %).
    expect(
      DeloadWeek.of(
        day: monday,
        weeklyBudgetMinutes: 420,
        minutesByDay: history([273, 420, 420, 420]),
      ),
      isNull,
    );
  });

  test('ohne Budget keine Entlastung', () {
    expect(
      DeloadWeek.of(
        day: monday,
        weeklyBudgetMinutes: 0,
        minutesByDay: history([420, 420, 420]),
      ),
      isNull,
    );
  });

  test('Schalter: Standard an, JSON rund', () {
    expect(VolumeSettings.defaults.isDefault, isTrue);
    const off = VolumeSettings(autoRampUp: false, deloadWeeks: false);
    expect(off.isDefault, isFalse);
    final back = VolumeSettings.fromJson(off.toJson());
    expect(back.autoRampUp, isFalse);
    expect(back.deloadWeeks, isFalse);
    expect(VolumeSettings.fromJson(null).isDefault, isTrue);
  });
}
