import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';

/// XC-KONTROLLE-2 with synthetic values only.
void main() {
  ControlTestResult r(String day, int hr3, {double? la, List<int>? watts}) =>
      ControlTestResult(
        day: CalendarDay.parse(day),
        device: ControlTestDevice.rolle,
        watts: watts ?? const [100, 130, 160],
        heartRates: [hr3 - 20, hr3 - 10, hr3],
        lactate: la,
      );
  ControlTestTrend? trend(
    List<ControlTestResult> all, {
    ObjectiveRecoveryStatus status = ObjectiveRecoveryStatus.normal,
    int Function(CalendarDay)? minutes,
  }) => ControlTestTrend.of(
    all,
    recoveryOn: (_) => status,
    trainingBefore: minutes ?? (_) => 600,
  );

  final rising = [
    r('2026-11-01', 140),
    r('2026-11-15', 144),
    r('2026-11-29', 145),
  ];

  test('zweimal über dem Rauschen bei normaler Erholung: Hinweis', () {
    final t = trend(rising)!;
    expect(t.riseBpm, 5);
    expect(t.title, contains('+4 und +5 bpm'));
    expect(t.proposal, contains('locker'));
  });

  test('einmal höher, Rauschen oder belastete Erholung: kein Hinweis', () {
    expect(trend(rising.take(2).toList()), isNull);
    expect(
      trend([r('2026-11-01', 140), r('2026-11-15', 144), r('2026-11-29', 142)]),
      isNull,
    );
    expect(trend(rising, status: ObjectiveRecoveryStatus.strained), isNull);
  });

  test('andere Stufen beginnen eine neue Reihe', () {
    final mixed = [
      rising[0],
      r('2026-11-15', 150, watts: const [110, 140, 170]),
      rising[2],
    ];
    expect(trend(mixed), isNull);
  });

  test('weniger Umfang davor wird als Grund genannt', () {
    final t = trend(rising, minutes: (d) => d == rising[0].day ? 600 : 420)!;
    expect(t.proposal, contains('30 % weniger'));
  });

  test('Laktat, wenn eingetragen, bestätigt oder relativiert', () {
    final up = [
      r('2026-11-01', 140, la: 1.2),
      rising[1],
      r('2026-11-29', 145, la: 1.8),
    ];
    expect(trend(up)!.proposal, contains('wirklich schwerer'));
    final flat = [
      r('2026-11-01', 140, la: 1.2),
      rising[1],
      r('2026-11-29', 145, la: 1.3),
    ];
    expect(trend(flat)!.proposal, contains('nicht gestiegen'));
  });
}
