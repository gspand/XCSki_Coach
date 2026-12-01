// XC-KONTROLLE-3: the control test series as a form marker.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';

ControlTestResult t(CalendarDay day, List<int> hr, {List<int>? watts}) =>
    ControlTestResult(
      day: day,
      device: ControlTestDevice.rolle,
      watts: watts ?? const [120, 150, 180],
      heartRates: hr,
    );

void main() {
  const d1 = CalendarDay(2026, 11, 1),
      d2 = CalendarDay(2026, 11, 15),
      d3 = CalendarDay(2026, 11, 29);

  test('lower heart rate at equal watts is more power at equal pulse', () {
    // Slope 0.4 bpm/W; 6 bpm lower = +15 W at equal heart rate.
    final f = ControlTestForm.of([
      t(d1, [120, 132, 144]),
      t(d2, [114, 126, 138]),
    ])!;
    expect(f.wattsChange, closeTo(15, 1e-9));
    expect(f.factor, closeTo(1 / (1 + 15 / 150), 1e-9));
    expect(f.factor, lessThan(1), reason: 'faster');
    expect(f.note, contains('Puls −6 bpm, +15 W bei gleichem Puls'));
  });

  test('three tests: the last two are averaged against the first', () {
    final f = ControlTestForm.of([
      t(d1, [120, 132, 144]),
      t(d2, [116, 128, 140]),
      t(d3, [112, 124, 136]),
    ])!;
    // Mean of −4 and −8 = −6 bpm.
    expect(f.wattsChange, closeTo(15, 1e-9));
    expect(f.tests, 3);
  });

  test('changes inside the noise leave the form unchanged', () {
    final f = ControlTestForm.of([
      t(d1, [120, 132, 144]),
      t(d2, [118, 130, 142]),
    ])!;
    expect(f.factor, 1);
    expect(f.note, contains('im Messrauschen'));
  });

  test('tests on strained mornings do not count', () {
    final f = ControlTestForm.of([
      t(d1, [120, 132, 144]),
      t(d2, [130, 142, 154]),
    ], recoveryOn: (d) => d == d2 ? ObjectiveRecoveryStatus.strained : null);
    expect(f, isNull);
  });

  test('only the comparable series counts, and only up to the day', () {
    final all = [
      t(d1, [120, 132, 144], watts: const [100, 130, 160]),
      t(d2, [120, 132, 144]),
      t(d3, [110, 122, 134]),
    ];
    expect(ControlTestForm.of(all, until: d2), isNull);
    final f = ControlTestForm.of(all)!;
    expect(f.first.day, d2);
  });

  test('implausible change is capped, a flat series is rejected', () {
    final big = ControlTestForm.of([
      t(d1, [120, 132, 144]),
      t(d2, [90, 102, 114]),
    ])!;
    expect(big.factor, closeTo(1 / 1.1, 1e-9));
    expect(
      ControlTestForm.of([
        t(d1, [130, 130, 131]),
        t(d2, [125, 125, 126]),
      ]),
      isNull,
    );
  });
}
