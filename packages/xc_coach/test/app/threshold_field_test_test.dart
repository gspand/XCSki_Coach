// XC-SCHWELLE-1: LT2 from the heart rate of a 30-minute field test.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/threshold_field_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';

/// 20 min at 130, 30 min rising 160 → 172 (pacing drift), 20 min at 125;
/// one sample every 5 s.
List<(double, double)> session({double gapAt = -1}) => [
  for (var t = 0.0; t < 70 * 60; t += 5)
    if (gapAt < 0 || t < gapAt || t > gapAt + 60)
      (
        t,
        t < 1200
            ? 130
            : t < 3000
            ? 160 + 12 * (t - 1200) / 1800
            : 125,
      ),
];

void main() {
  test('LT2 is the mean of the last 20 of the hardest 30 minutes', () {
    final lt2 = ThresholdFieldTest.lt2From(session(), maxHr: 190);
    // Last 20 of 30 min: 164 → 172, mean 168.
    expect(lt2, inInclusiveRange(167, 169));
  });

  test('a gap, too little effort or too short gives no result', () {
    // The effort broken by a gap: the windows left are not hard enough.
    expect(
      ThresholdFieldTest.lt2From(session(gapAt: 2000), maxHr: 190),
      isNull,
    );
    expect(ThresholdFieldTest.lt2From(session(), maxHr: 220), isNull);
    expect(
      ThresholdFieldTest.lt2From([
        for (var t = 0.0; t < 25 * 60; t += 5) (t, 170.0),
      ]),
      isNull,
    );
  });

  test('LT1 from the own ratio, otherwise 90 %', () {
    expect(ThresholdFieldTest.lt1From(170, ownRatio: .9), 153);
    expect(ThresholdFieldTest.lt1From(170, ownRatio: .88), 150);
    expect(ThresholdFieldTest.lt1From(170, ownRatio: .5), 153);
    expect(ThresholdFieldTest.lt1From(170), 153);
  });

  test('a test counts twelve weeks', () {
    final r = ThresholdFieldResult(
      day: const CalendarDay(2026, 10, 1),
      sport: 'ski',
      lt2Hr: 170,
      lt1Hr: 153,
      lt1Basis: '',
    );
    final all = ThresholdFieldResult.decodeAll(
      ThresholdFieldResult.encodeAll([r]),
    );
    expect(all.single.lt2Hr, 170);
    expect(
      ThresholdFieldTest.current(all, 'ski', const CalendarDay(2026, 12, 1)),
      isTrue,
    );
    expect(
      ThresholdFieldTest.current(all, 'ski', const CalendarDay(2027, 1, 1)),
      isFalse,
    );
    expect(
      ThresholdFieldTest.current(
        all,
        'running',
        const CalendarDay(2026, 12, 1),
      ),
      isFalse,
    );
  });

  test('the prescription describes the whole test', () {
    final p = ThresholdFieldTest.prescription(XcModality.skiSkating);
    expect(ThresholdFieldTest.isFieldTest(p), isTrue);
    expect(p.totalDurationMinutes, 90);
    expect(p.testProtocol, contains('letzten 20 min'));
    expect(
      ThresholdFieldTest.prescription(XcModality.cycling).totalDurationMinutes,
      70,
    );
  });
}
