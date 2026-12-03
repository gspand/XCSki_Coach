// Mac-Gate Build 70 (30.11.2026): Jan frisch installiert, Ercolina-Dosis 50
// aus dem längsten Block. Die Entlastungswoche lag bei Ruhetag, Ruhetag,
// Ercolina 50, Ruhetag, Ruhetag – 37 min unter dem Budget. Zwei Ruhetage
// am Stück, obwohl die Woche noch Zeit hatte (WeekQuality 4).
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_coach/intelligence/planning/week_quality.dart';

void main() {
  final monday = CalendarDay(2026, 12, 21);
  const patterns = <List<int>>[
    [60, 60, 60, 60, 60, 120, 120],
    [60, 60, 45, 0, 120, 240, 240],
    [60, 60, 45, 60, 120, 240, 240],
  ];
  final faults = <String>[];
  var weeks = 0;
  for (final pattern in patterns) {
    for (final dose in [30, 50]) {
      for (final perWeek in [1, 2, 3]) {
        for (var budget = 150; budget <= 330; budget += 15) {
          for (final snow in [false, true]) {
            for (final bike in [true, false]) {
              final days = [
                for (var k = 0; k < 7; k++)
                  ComposerDay(
                    day: monday.addDays(k),
                    availableMinutes: pattern[k],
                    fixedRest: pattern[k] == 0,
                    sports: pattern[k] == 0
                        ? const {}
                        : {
                            SlotSport.ercolina,
                            SlotSport.running,
                            if (bike) SlotSport.cycling,
                            if (snow && k >= 5) SlotSport.snow,
                          },
                  ),
              ];
              final p = WeekPrescription(
                minutes: budget,
                hard: const [SlotKind.threshold],
                longMinutes: 90,
                label: 'Entlastungswoche',
                deload: true,
              );
              final slots =
                  WeekComposer(
                    ercolinaMaxMinutes: dose,
                    ercolinaPerWeek: perWeek,
                    runningFactor: bike ? null : 1.0,
                    runningFloorMinutes: 60,
                  ).compose(
                    days: days,
                    past: const [],
                    prescriptionOf: (_, _) => p,
                  );
              weeks++;
              final q = WeekQuality.of(
                slots: slots,
                days: days,
                before: const {},
                intenseBefore: const {},
                budget: budget,
                taper: false,
                fill: false,
              );
              for (final v in q.violations) {
                if (v.rule == 'ruhetage-am-stueck' && !v.byAvailability) {
                  faults.add(
                    '$pattern dose $dose ×$perWeek budget $budget '
                    'snow $snow bike $bike: ${v.text} '
                    '${slots.map((s) => '${s.kind.name}${s.totalMinutes}').join(' ')}',
                  );
                }
              }
            }
          }
        }
      }
    }
  }
  test(
    'keine zwei Ruhetage am Stück, wenn die Woche Zeit hat ($weeks Wochen)',
    () {
      expect(faults, isEmpty, reason: faults.take(10).join('\n'));
    },
  );

  // Mac-Gate Build 110 (03.12.2026): a Thursday in the current week. Six
  // trained days force Thursday's rest, the spent budget Friday's. The
  // week's total must count Monday to Wednesday, or the pair reads as a
  // planner fault although the week has no room left.
  test('the current week counts its trained days for the budget', () {
    final mon = CalendarDay(2026, 11, 30);
    final thu = mon.addDays(3);
    final days = [
      for (var k = 3; k < 7; k++)
        ComposerDay(
          day: mon.addDays(k),
          availableMinutes: 90,
          sports: const {SlotSport.ercolina},
        ),
    ];
    final slots = [
      DaySlot(day: thu, kind: SlotKind.rest, minutes: 0),
      DaySlot(day: thu.addDays(1), kind: SlotKind.rest, minutes: 0),
      DaySlot(
        day: thu.addDays(2),
        kind: SlotKind.threshold,
        minutes: 60,
        sport: SlotSport.ercolina,
      ),
      DaySlot(day: thu.addDays(3), kind: SlotKind.rest, minutes: 0),
    ];
    WeekQuality quality(Map<CalendarDay, int> trained) =>
        WeekQuality.of(slots: slots, days: days, before: trained, budget: 300);
    final spent = {
      for (var k = 0; k < 3; k++) mon.addDays(k): 80,
      for (var k = 1; k <= 3; k++) mon.addDays(-k): 60,
    };
    expect(
      quality(spent).violations.map((v) => v.rule),
      isNot(contains('ruhetage-am-stueck')),
    );
    // With budget left, the pair stays a fault.
    expect(
      quality({
        for (var k = 0; k < 3; k++) mon.addDays(k): 30,
      }).plannerFaults.map((v) => v.rule),
      contains('ruhetage-am-stueck'),
    );
  });
}
