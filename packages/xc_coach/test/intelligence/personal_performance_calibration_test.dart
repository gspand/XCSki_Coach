import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/race_result_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';

const _today = CalendarDay(2026, 11, 29);
const _raceDay = CalendarDay(2027, 3, 14);

RaceResult _race(
  String id,
  int seconds, {
  double km = 42,
  CalendarDay day = const CalendarDay(2026, 3, 8),
  TrainingModality modality = TrainingModality.skiSkating,
  double? hours,
  RaceResultKind kind = RaceResultKind.race,
}) => RaceResult(
  id: id,
  name: id,
  day: day,
  modality: modality,
  distanceKm: km,
  seconds: seconds,
  kind: kind,
  weeklyHoursOverride: hours,
);

WeeklyHoursEvidence _entered(RaceResult r) => WeeklyHoursEvidence(
  hours: r.weeklyHoursOverride,
  source: r.weeklyHoursOverride == null
      ? WeeklyHoursSource.unknown
      : WeeklyHoursSource.entered,
);

void main() {
  const model = PersonalPerformanceCalibration();

  PersonalPrediction predict(
    List<RaceResult> results, {
    double planned = 5,
    double? current = 5,
    int? target,
    double km = 42,
    TrainingModality modality = TrainingModality.skiSkating,
  }) => model.predict(
    results: results,
    hoursOf: _entered,
    goalDistanceKm: km,
    goalModality: modality,
    raceDay: _raceDay,
    today: _today,
    plannedWeeklyHours: planned,
    currentWeeklyHours: current,
    targetSeconds: target,
  )!;

  test('no own results: no personal prediction', () {
    expect(
      model.predict(
        results: const [],
        hoursOf: _entered,
        goalDistanceKm: 42,
        goalModality: TrainingModality.skiSkating,
        raceDay: _raceDay,
        today: _today,
        plannedWeeklyHours: 5,
      ),
      isNull,
    );
  });

  test('one race at the same hours predicts about that time', () {
    final p = predict([_race('a', 8100, hours: 5)]);
    // Ein Jahr altes Ergebnis, gleiche Stunden: Median ≈ 2:15:00.
    expect(p.projectedSeconds, closeTo(8100, 30));
    expect(p.fastestSeconds, lessThan(8100));
    expect(p.slowestSeconds, greaterThan(8100));
    expect(p.sensitivityLearned, isFalse);
  });

  test('the band narrows with every comparable result', () {
    final one = predict([_race('a', 8100, hours: 5)]);
    final three = predict([
      _race('a', 8100, hours: 5),
      _race('b', 8000, hours: 5, day: const CalendarDay(2025, 3, 2)),
      _race('c', 8200, hours: 5, day: const CalendarDay(2026, 1, 25)),
    ]);
    expect(three.relativeHalfWidth, lessThan(one.relativeHalfWidth));
    // Der Renntag selbst bleibt unsicher: nie unter σ_cond.
    expect(three.relativeHalfWidth, greaterThan(1.28 * 0.04 * 0.95));
  });

  test('more planned hours predict a faster time than the same hours', () {
    final results = [_race('a', 8100, hours: 5)];
    final same = predict(results);
    final more = predict(results, planned: 8);
    expect(more.projectedSeconds, lessThan(same.projectedSeconds));
    expect(more.effectiveWeeklyHours, greaterThan(5));
    expect(more.effectiveWeeklyHours, lessThan(8));
  });

  test('races at different hours teach the personal sensitivity', () {
    // Synthetischer Athlet, der doppelt so stark wie die Population auf
    // Umfang reagiert. Viele Rennen, wenig Streuung.
    const k = 0.0053 * 11;
    double g(double h) => math.log(1.42 + math.exp(-k * h));
    final results = <RaceResult>[
      for (final (i, h) in [3.0, 4.0, 6.0, 8.0, 10.0, 3.0, 10.0, 6.0].indexed)
        _race(
          'r$i',
          (8100 * math.exp(2.0 * (g(h) - g(5)))).round(),
          hours: h,
          day: CalendarDay(2026, 1 + i, 10),
        ),
    ];
    final p = predict(results);
    expect(p.sensitivityLearned, isTrue);
    expect(p.sensitivity, greaterThan(1.3));
    expect(p.sensitivitySd, lessThan(0.5));
  });

  test('same-hours races leave sensitivity at the population prior', () {
    final p = predict([
      _race('a', 8100, hours: 5),
      _race('b', 8150, hours: 5, day: const CalendarDay(2025, 3, 2)),
    ]);
    expect(p.sensitivity, closeTo(1, 0.05));
    expect(p.sensitivitySd, closeTo(0.5, 0.02));
  });

  test('other distances are normalised with Riegel and count less', () {
    final half = predict([_race('a', 3900, km: 21, hours: 5)]);
    // 21 km in 1:05 → 42 km etwa 1:05 · 2^1.06 ≈ 2:13:30.
    expect(half.projectedSeconds, closeTo(3900 * math.pow(2, 1.06), 60));
    final same = predict([_race('a', 8000, hours: 5)]);
    expect(half.relativeHalfWidth, greaterThan(same.relativeHalfWidth));
  });

  test('older results, other technique and unknown hours widen the band', () {
    final base = predict([_race('a', 8100, hours: 5)]).relativeHalfWidth;
    expect(
      predict([
        _race('a', 8100, hours: 5, day: const CalendarDay(2022, 3, 8)),
      ]).relativeHalfWidth,
      greaterThan(base),
    );
    expect(
      predict([
        _race('a', 8100, hours: 5, modality: TrainingModality.skiClassic),
      ]).relativeHalfWidth,
      greaterThan(base),
    );
    expect(predict([_race('a', 8100)]).relativeHalfWidth, greaterThan(base));
  });

  test('a moderate reduction keeps "no loss" inside the band', () {
    final results = [_race('a', 8100, hours: 8)];
    final kept = predict(results, planned: 8, current: 8);
    final reduced = predict(results, planned: 5, current: 8);
    expect(reduced.fastestSeconds, lessThanOrEqualTo(kept.fastestSeconds));
    expect(reduced.projectedSeconds, greaterThan(kept.projectedSeconds));
  });

  test('target probability follows the prediction', () {
    final results = [_race('a', 8100, hours: 5)];
    expect(
      predict(results, target: 8100).targetProbability,
      closeTo(0.5, 0.05),
    );
    expect(predict(results, target: 7500).targetProbability, lessThan(0.1));
    expect(predict(results, target: 8900).targetProbability, greaterThan(0.9));
  });

  test('hours needed to close the gap to the target', () {
    final results = [_race('a', 8100, hours: 5)];
    final needed = model.requiredWeeklyHours(
      results: results,
      hoursOf: _entered,
      goalDistanceKm: 42,
      goalModality: TrainingModality.skiSkating,
      raceDay: _raceDay,
      today: _today,
      currentWeeklyHours: 5,
      targetSeconds: 7900,
    );
    expect(needed, isNotNull);
    expect(needed!, greaterThan(5));
    final check = predict(results, planned: needed, target: 7900);
    expect(check.projectedSeconds, closeTo(7900, 15));

    // Mit 3 h ist 2:15 → 1:55 in 15 Wochen nicht zu schaffen.
    expect(
      model.requiredWeeklyHours(
        results: results,
        hoursOf: _entered,
        goalDistanceKm: 42,
        goalModality: TrainingModality.skiSkating,
        raceDay: _raceDay,
        today: _today,
        currentWeeklyHours: 5,
        targetSeconds: 6900,
      ),
      isNull,
    );
    // Schon mit weniger erreichbar: 0 h ist die Untergrenze, nicht negativ.
    expect(
      model.requiredWeeklyHours(
        results: results,
        hoursOf: _entered,
        goalDistanceKm: 42,
        goalModality: TrainingModality.skiSkating,
        raceDay: _raceDay,
        today: _today,
        currentWeeklyHours: 5,
        targetSeconds: 8400,
      ),
      lessThan(5),
    );
  });

  group('weeklyHoursBefore', () {
    int at(int y, int m, int d) =>
        DateTime.utc(y, m, d, 9).microsecondsSinceEpoch;

    test('averages the 12 weeks before the race', () {
      final sessions = [
        for (var week = 0; week < 12; week++)
          (at(2026, 1, 1) + week * 7 * 86400000000, 5 * 3600),
        (at(2026, 3, 30), 50 * 3600), // nach dem Rennen: zählt nicht
      ];
      expect(
        weeklyHoursBefore(const CalendarDay(2026, 3, 26), sessions),
        closeTo(5, 0.01),
      );
    });

    test('sparse data is reported as unknown, not as a training break', () {
      final sessions = [(at(2026, 3, 20), 3 * 3600)];
      expect(
        weeklyHoursBefore(const CalendarDay(2026, 3, 26), sessions),
        isNull,
      );
    });
  });

  test('repository round-trips results', () {
    final db = GiuliaDatabase.inMemory();
    final nowUs = DateTime.utc(2026, 11, 29).microsecondsSinceEpoch;
    db.raw.execute(
      "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_1', 'Org', 'club', ?, ?)",
      [nowUs, nowUs],
    );
    db.raw.execute(
      "INSERT INTO athlete(id, organization_id, name, created_at_utc_us, updated_at_utc_us) VALUES ('ath_1', 'org_1', 'Jan', ?, ?)",
      [nowUs, nowUs],
    );
    final repo = SqliteRaceResultRepository(db);
    repo.save(
      _race('r1', 8100, hours: 5.5, kind: RaceResultKind.timeTrial),
      organizationId: 'org_1',
      athleteId: 'ath_1',
      nowUtcUs: nowUs,
    );
    final loaded = repo.resultsOf('ath_1').single;
    expect(loaded.seconds, 8100);
    expect(loaded.weeklyHoursOverride, 5.5);
    expect(loaded.kind, RaceResultKind.timeTrial);
    repo.archive('r1', nowUtcUs: nowUs);
    expect(repo.resultsOf('ath_1'), isEmpty);
  });

  group('goalOutlook', () {
    const goal = TrainingGoal(
      name: 'Engadin',
      day: _raceDay,
      modality: TrainingModality.skiSkating,
      distanceKm: 42,
      targetSeconds: 7800, // 2:10:00
    );
    final results = [_race('a', 8100, hours: 5)];

    test('3 h per week cannot close a 5-minute gap', () {
      final o = goalOutlook(
        goal: goal,
        results: results,
        hoursOf: _entered,
        plannedWeeklyHours: 3,
        currentWeeklyHours: 5,
        today: _today,
      )!;
      expect(o.currentForm.projectedSeconds, closeTo(8100, 30));
      expect(o.gapSeconds, greaterThan(300));
      expect(o.needsMoreHours, isTrue);
      expect(o.requiredWeeklyHours, greaterThan(5));
      expect(o.raceDay.targetProbability, lessThan(0.25));
    });

    test('an unreachable target is reported as out of reach', () {
      final o = goalOutlook(
        goal: goal,
        results: results,
        hoursOf: _entered,
        plannedWeeklyHours: 6,
        currentWeeklyHours: 5,
        today: _today,
        targetSeconds: 6600, // 1:50:00
      )!;
      expect(o.targetOutOfReach, isTrue);
    });

    test('no own results: no outlook', () {
      expect(
        goalOutlook(
          goal: goal,
          results: const [],
          hoursOf: _entered,
          plannedWeeklyHours: 5,
          today: _today,
        ),
        isNull,
      );
    });
  });
}
