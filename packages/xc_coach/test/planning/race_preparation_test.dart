// XC-RENNTECHNIK-1, XC-GENERALPROBE-1, XC-SCHAERFE-1, XC-OHNEUHR-1.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_family.dart';

void main() {
  test('Renntempo nur in der Renntechnik des Ziels', () {
    expect(
      DailyDecisionEngine.sameTechnique(
        XcModality.rollerSkiClassic,
        XcModality.skiClassic,
      ),
      isTrue,
    );
    expect(
      DailyDecisionEngine.sameTechnique(
        XcModality.skiSkating,
        XcModality.skiClassic,
      ),
      isFalse,
    );
    // Ohne Renntechnik passt jede.
    expect(
      DailyDecisionEngine.sameTechnique(XcModality.skiSkating, null),
      isTrue,
    );
  });

  test('Klassisch hat eine VO₂max-Einheit auf Schnee, jede Sportart mit '
      'Ski eine kurze 30/15-Form', () {
    final families = WorkoutFamily.standardFamilies;
    expect(families.any((f) => f.id == 'fam_classic_vo2'), isTrue);
    for (final m in [
      XcModality.skiSkating,
      XcModality.skiClassic,
      XcModality.rollerSkiSkating,
      XcModality.rollerSkiClassic,
    ]) {
      final short = families.where(
        (f) => f.modality == m && DailyDecisionEngine.isSharpening(f.id),
      );
      expect(short, hasLength(1), reason: m.name);
      final v = short.single.allowedVariants.single;
      expect(
        v.warmupMinutes + v.workMinutes + v.cooldownMinutes,
        v.totalDurationMinutes,
        reason: m.name,
      );
      expect(v.structureDescription, contains('13 × (30 s'));
    }
  });

  test('Generalprobe: Woche des Tages drei Wochen vor dem Rennen', () {
    const race = CalendarDay(2027, 1, 30);
    expect(
      CanonicalTodayService.rehearsalWeek(race, const []),
      const CalendarDay(2027, 1, 4),
    );
    // Ein B-Rennen 14–28 Tage vorher ist selbst die Generalprobe.
    expect(
      CanonicalTodayService.rehearsalWeek(race, const [
        CalendarDay(2027, 1, 10),
      ]),
      isNull,
    );
    // Ein Rennen weiter vorn ändert nichts.
    expect(
      CanonicalTodayService.rehearsalWeek(race, const [
        CalendarDay(2026, 12, 6),
      ]),
      const CalendarDay(2027, 1, 4),
    );
  });

  test('Generalprobe: Blöcke im Renntempo in der zweiten Hälfte', () {
    for (final total in [60, 90, 120, 150, 210]) {
      final b = SideRaceDay.rehearsalBlocks(total);
      expect(
        b.warm + b.n * b.block + (b.n - 1) * 5 + b.cool,
        total,
        reason: '$total',
      );
      expect(b.block, inInclusiveRange(5, 20), reason: '$total');
      expect(b.warm, greaterThanOrEqualTo(20), reason: '$total');
    }
    expect(SideRaceDay.rehearsalBlocks(210).warm, 125);
  });

  test('Ohne Uhr: sechs Tage pro Woche, Montag frei, nur im Zeitraum', () {
    const u = UntrackedTraining(
      from: CalendarDay(2026, 8, 1),
      to: CalendarDay(2026, 10, 31),
      minutesPerWeek: 600,
    );
    expect(u.minutesOn(const CalendarDay(2026, 9, 7)), 0); // Montag
    expect(u.minutesOn(const CalendarDay(2026, 9, 8)), 100);
    expect(u.minutesOn(const CalendarDay(2026, 11, 1)), 0);
    expect(u.minutesOn(const CalendarDay(2026, 7, 31)), 0);
    final back = UntrackedTraining.decode(u.encode())!;
    expect(back.from, u.from);
    expect(back.to, u.to);
    expect(back.minutesPerWeek, 600);
    expect(UntrackedTraining.decode(''), isNull);
    expect(UntrackedTraining.decode('2026-10-01|2026-08-01|600'), isNull);
    expect(UntrackedTraining.decode('x|y|z'), isNull);
  });
}
