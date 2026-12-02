// XC-HRV-2: heart rate at the same load as a recovery signal when there
// are no morning values. Synthetic sessions only.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/hard_day_readiness.dart';
import 'package:xc_coach/intelligence/workout_selection/load_heart_rate.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';

void main() {
  final today = CalendarDay.ofLocal(DateTime(2026, 12, 4, 8));

  NormalizedSession run(
    CalendarDay d,
    double hr, {
    double pace = 330, // s/km
    double km = 8,
    double climb = 30,
    Map<String, int> zones = const {},
    bool indoor = false,
  }) => NormalizedSession(
    id: 'run${d.key}',
    athleteId: 'a',
    source: NormalizedSessionSource.manual,
    sourceId: 'run${d.key}',
    startedAtUtcUs: DateTime(
      d.year,
      d.month,
      d.day,
      7,
    ).toUtc().microsecondsSinceEpoch,
    durationSeconds: (pace * km).round(),
    movingTimeSeconds: (pace * km).round(),
    modality: XcModality.running,
    isIndoor: indoor,
    title: 'run',
    distanceMetres: km * 1000,
    elevationGainMetres: climb,
    internalMetrics: SessionInternalMetrics(
      averageHeartRateBpm: hr,
      timeInHrZonesSeconds: zones,
    ),
  );

  /// Eight flat easy runs over five weeks: faster pace, higher pulse.
  List<NormalizedSession> history() => [
    for (var k = 0; k < 8; k++)
      run(
        today.addDays(-3 - 4 * k),
        138 + (k % 4) * 2 - 3 + (k.isEven ? 0.5 : -0.5),
        pace: 345 - (k % 4) * 10,
      ),
  ];

  test('a flat easy run at the usual pulse releases', () {
    final c = LoadHeartRateCheck.of([
      ...history(),
      run(today.addDays(-1), 137, pace: 335),
    ], today)!;
    expect(c.modality, XcModality.running);
    expect(c.normal, isTrue, reason: c.summary);
    expect(c.summary, contains('5:35 min/km'));
    final r = HardDayReadiness.of(load: c);
    expect(r.source, ReadinessSource.loadHeartRate);
    expect(r.ready, isTrue);
    expect(r.releaseSentence, contains('Lamberts et al. 2011'));
  });

  test('a pulse well above the own line holds', () {
    final c = LoadHeartRateCheck.of([
      ...history(),
      run(today.addDays(-1), 146, pace: 335),
    ], today)!;
    expect(c.elevated, isTrue, reason: c.summary);
    final r = HardDayReadiness.of(load: c);
    expect(r.hold, isTrue);
    expect(r.holdSentence, startsWith('Heute locker: Dein Puls lag gestern'));
  });

  test('a much lower pulse neither releases nor holds', () {
    final c = LoadHeartRateCheck.of([
      ...history(),
      run(today.addDays(-1), 128, pace: 335),
    ], today)!;
    final r = HardDayReadiness.of(load: c);
    expect(r.ready, isFalse);
    expect(r.hold, isFalse);
  });

  test('no signal from hilly, indoor, hard or missing sessions', () {
    for (final yesterday in [
      run(today.addDays(-1), 137, pace: 335, climb: 150),
      run(today.addDays(-1), 137, pace: 335, indoor: true),
      run(
        today.addDays(-1),
        137,
        pace: 335,
        zones: const {'z2': 1200, 'z4': 900, 'z5': 600},
      ),
    ]) {
      expect(LoadHeartRateCheck.of([...history(), yesterday], today), isNull);
    }
    // A baseline scattering ± 10 bpm around its line decides nothing.
    final noisy = [
      for (var k = 0; k < 8; k++)
        run(
          today.addDays(-3 - 4 * k),
          138 + (k.isEven ? 10 : -10),
          pace: 345 - (k % 4) * 10,
        ),
    ];
    expect(
      LoadHeartRateCheck.of([
        ...noisy,
        run(today.addDays(-1), 146, pace: 335),
      ], today),
      isNull,
    );
    // Rest day yesterday.
    expect(LoadHeartRateCheck.of(history(), today), isNull);
    // Too little baseline.
    expect(
      LoadHeartRateCheck.of([
        ...history().take(4),
        run(today.addDays(-1), 137, pace: 335),
      ], today),
      isNull,
    );
  });

  test('morning values come first', () {
    final c = LoadHeartRateCheck.of([
      ...history(),
      run(today.addDays(-1), 146, pace: 335),
    ], today)!;
    final both = HardDayReadiness.of(
      load: c,
      checkIn: const SubjectiveReadinessState(
        perceivedRecovery: 8,
        legSoreness: 2,
      ),
    );
    expect(both.source, ReadinessSource.checkIn);
    expect(both.ready, isTrue);
    expect(HardDayReadiness.of().source, ReadinessSource.none);
  });
}
