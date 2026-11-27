import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/form_compare.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/overview_insights.dart';
import 'package:xc_ski_coach/race_estimate.dart';
import 'package:xc_ski_coach/steiralauf_results.dart';
import 'package:xc_coach/domain/training_plan.dart';

const athlete = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 27, 12);
  late CoachStore store;
  var n = 0;
  void session({
    required DateTime start,
    required double km,
    required int elapsed,
    int? moving,
    double? hr,
    XcModality modality = XcModality.skiNordicUnknown,
  }) {
    n++;
    store.storage.saveNormalizedSession(
      NormalizedSession(
        id: 's$n',
        athleteId: athlete,
        source: NormalizedSessionSource.manual,
        sourceId: 's$n',
        startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
        durationSeconds: elapsed,
        movingTimeSeconds: moving ?? elapsed,
        modality: modality,
        isIndoor: false,
        title: 'Ski $n',
        distanceMetres: km * 1000,
        elevationGainMetres: 312,
        internalMetrics: SessionInternalMetrics(averageHeartRateBpm: hr),
      ),
      nowUtcUs: 1,
    );
  }

  setUp(() {
    store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    store.platform.recordAttribute(
      id: 'hf',
      athleteId: athlete,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 196,
      unit: 'bpm',
      effectiveFromUtcUs: 0,
      recordedAtUtcUs: 1,
    );
  });
  tearDown(() => store.db.dispose());

  test('the best race-like ski effort is carried over with Riegel', () {
    // The race: 32.4 km in 1:37:17 at 88 % HFmax.
    session(start: DateTime(2026, 1, 31, 11), km: 32.4, elapsed: 5837, hr: 172);
    // Not race-like: easy long run, stops, roller skis, GPS error, too short,
    // too old, Ercolina.
    session(start: DateTime(2026, 1, 1, 11), km: 50.2, elapsed: 10440, hr: 146);
    session(
      start: DateTime(2026, 2, 6, 9),
      km: 33.7,
      elapsed: 12060,
      moving: 10140,
      hr: 175,
    );
    session(
      start: DateTime(2026, 9, 1, 9),
      km: 30,
      elapsed: 4000,
      hr: 180,
      modality: XcModality.rollerSkiSkating,
    );
    session(start: DateTime(2025, 12, 29, 9), km: 38.5, elapsed: 4300, hr: 175);
    session(start: DateTime(2026, 2, 1, 9), km: 10, elapsed: 1500, hr: 185);
    session(start: DateTime(2024, 1, 20, 9), km: 50, elapsed: 8000, hr: 175);
    session(
      start: DateTime(2026, 11, 20, 9),
      km: 20,
      elapsed: 3000,
      hr: 180,
      modality: XcModality.ercolinaDoublePoling,
    );
    final e = RaceEstimate.of(
      store,
      athlete,
      distanceKm: 50,
      targetSeconds: 8100,
      now: now,
    )!;
    expect(e.basisSeconds, 5837);
    expect(e.basisHeartRatePercent, 88);
    expect(RaceEstimate.clock(e.seconds), '2:34:05');
    expect(e.gapSeconds, e.seconds - 8100);
    expect(e.verdict, contains('fehlen rund 19 min'));
    expect(e.basisLabel, startsWith('31.1.2026: 32,4 km in 1:37:17'));
  });

  test('without HFmax or a race-like effort there is no estimate', () {
    session(start: DateTime(2026, 1, 1, 11), km: 50.2, elapsed: 10440, hr: 146);
    expect(RaceEstimate.of(store, athlete, distanceKm: 50, now: now), isNull);
    expect(
      RaceEstimate.of(store, 'karina-puercher', distanceKm: 50, now: now),
      isNull,
    );
  });

  test('the estimate follows Garmin VO2max since the basis', () {
    session(start: DateTime(2026, 1, 31, 11), km: 32.4, elapsed: 5837, hr: 172);
    final garmin = GarminArchive(store, athlete);
    void vo2(String day, double run, double bike) => garmin.save(day, 'vo2', [
      {
        'generic': {'vo2MaxPreciseValue': run},
        'cycling': {'vo2MaxPreciseValue': bike},
      },
    ]);
    vo2('2026-01-28', 55.0, 56.0);
    vo2('2026-11-23', 53.9, 56.0);
    final e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    // Running 55.0 → 53.9 (+2.0 %), cycling unchanged: mean +1.0 %.
    expect(e.formFactor, closeTo(1.0102, .0005));
    expect(e.seconds, (e.basisEstimate * e.formFactor).round());
    expect(e.formNote, 'VO₂max Laufen 55,0 → 53,9, VO₂max Rad 56,0 → 56,0');
    expect(e.formChange, '+1,0 %');
    // A better VO2max today makes the estimate faster.
    vo2('2026-11-26', 57.0, 57.5);
    final better = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    expect(better.seconds, lessThan(e.basisEstimate));
  });

  test('the timeline has no estimate before the basis and follows VO2max', () {
    session(start: DateTime(2026, 1, 31, 11), km: 32.4, elapsed: 5837, hr: 172);
    final garmin = GarminArchive(store, athlete);
    garmin.save('2026-01-28', 'vo2', [
      {
        'generic': {'vo2MaxPreciseValue': 55.0},
      },
    ]);
    garmin.save('2026-06-01', 'vo2', [
      {
        'generic': {'vo2MaxPreciseValue': 57.0},
      },
    ]);
    final t = RaceEstimate.timeline(
      store,
      athlete,
      distanceKm: 50,
      from: DateTime(2026, 1, 1),
      to: DateTime(2026, 6, 20),
    );
    expect(t.first.$2, isNull);
    final feb = t.firstWhere((p) => p.$1.isAfter(DateTime(2026, 2, 5))).$2!;
    final june = t.last.$2!;
    expect(june.seconds, lessThan(feb.seconds));
    expect(june.formFactor, closeTo(55 / 57, 1e-9));
  });

  test('normal range needs two weeks of values', () {
    expect(normalRange([for (var i = 0; i < 10; i++) 50.0]), isNull);
    final r = normalRange([
      for (var i = 0; i < 20; i++) i.isEven ? 40.0 : 50.0,
      null,
    ])!;
    expect(r.mean, 45);
    expect(r.low, 40);
    expect(r.high, 50);
  });

  test('Steiralauf age group: top-3 years and median', () {
    expect(top3Years(8400), 6);
    expect(top3Years(7000), 9);
    expect(top3Years(11000), 0);
    expect(RaceEstimate.clock(medianThird()), '2:22:38');
  });

  test('form comparison sums training and averages Garmin values', () {
    session(start: DateTime(2026, 11, 20, 9), km: 20, elapsed: 3600, hr: 150);
    session(start: DateTime(2026, 10, 20, 9), km: 20, elapsed: 7200, hr: 150);
    final garmin = GarminArchive(store, athlete);
    garmin.save('2026-11-25', 'summary', {'restingHeartRate': 40});
    garmin.save('2026-11-26', 'summary', {'restingHeartRate': 44});
    final cmp = FormComparison.of(
      store,
      athlete,
      const CalendarDay(2026, 11, 27),
    );
    expect(cmp.now.trainingHours, 1);
    expect(cmp.now.skiHours, 1);
    expect(cmp.previousMonth.trainingHours, 2);
    expect(cmp.now.restingHr, 42);
    expect(cmp.previousYear.restingHr, isNull);
    expect(cmp.previousYear.end, const CalendarDay(2025, 11, 28));
  });

  test('a target slower than the estimate is called reachable', () {
    session(start: DateTime(2026, 1, 31, 11), km: 32.4, elapsed: 5837, hr: 172);
    final e = RaceEstimate.of(
      store,
      athlete,
      distanceKm: 50,
      targetSeconds: 9600,
      now: now,
    )!;
    expect(e.verdict, contains('erreichbar'));
  });
}
