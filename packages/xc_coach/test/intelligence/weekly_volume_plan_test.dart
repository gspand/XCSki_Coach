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
    // 65 % des Schnitts der drei Wochen (393 min), höchstens 65 % des
    // Budgets (273 min).
    expect(d.minutes, 256);
    expect(d.reason, contains('256 min'));
  });

  test('Aufbau unter dem Budget: Entlastung auch ohne 80 % (Audit)', () {
    // Steigerungsgrenze: drei Wochen klar über den vier davor, aber weit
    // unter dem Budget von 600 min. Vorher gab es hier nie eine Entlastung.
    final d = DeloadWeek.of(
      day: monday,
      weeklyBudgetMinutes: 600,
      minutesByDay: history([360, 340, 330, 300, 300, 300, 300]),
    );
    expect(d, isNotNull);
    expect(d!.minutes, 224, reason: "65 % von (360 + 342 + 330) / 3");
    expect(d.minutes, lessThan(300), reason: 'unter den Aufbauwochen');
  });

  test('ein Plateau ist kein Aufbau', () {
    expect(
      DeloadWeek.of(
        day: monday,
        weeklyBudgetMinutes: 600,
        minutesByDay: history([300, 300, 300, 300, 300, 300, 300]),
      ),
      isNull,
    );
    // Eine einzelne höhere Woche auch nicht.
    expect(
      DeloadWeek.of(
        day: monday,
        weeklyBudgetMinutes: 600,
        minutesByDay: history([400, 300, 300, 300, 300, 300, 300]),
      ),
      isNull,
    );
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
        minutesByDay: history([273, 420, 420, 420, 420, 420, 420]),
      ),
      isNull,
    );
  });

  test('ohne Budget: nur nach einem Aufbau', () {
    expect(
      DeloadWeek.of(
        day: monday,
        minutesByDay: history([420, 420, 420, 420, 420, 420, 420]),
      ),
      isNull,
    );
    expect(
      DeloadWeek.of(
        day: monday,
        minutesByDay: history([330, 330, 330, 300, 300, 300, 300]),
      )?.minutes,
      215,
    );
  });

  test('Rückkehr nach einer Pause ist kein Aufbau (Replay 29.11.2026)', () {
    // Jans echte Wochen: September/Oktober kaum Training, dann 282, 241,
    // 347, 229 min. Das ist die Rückkehr auf das frühere Niveau, keine
    // Überlastung – keine Entlastungswoche.
    expect(
      DeloadWeek.of(
        day: monday,
        weeklyBudgetMinutes: 600,
        minutesByDay: history([229, 347, 241, 282, 22, 8, 100, 309]),
      ),
      isNull,
    );
  });

  test('keine zweite Entlastung direkt nach der ersten', () {
    // Aufbau 300, 300, 300 auf 130er-Basis: Entlastung fällig.
    expect(
      DeloadWeek.of(
        day: monday,
        minutesByDay: history([300, 300, 300, 130, 130, 130, 130]),
      ),
      isNotNull,
    );
    // Eine Woche später, die Entlastung mit 195 min gehalten: Die
    // Entlastungswoche zählt nicht als Aufbauwoche.
    expect(
      DeloadWeek.of(
        day: monday,
        minutesByDay: history([195, 300, 300, 300, 130, 130, 130, 130]),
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
