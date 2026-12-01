// XC-FORM-1: the own lactate step tests move the race estimate before
// Garmin's VO2max.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/app/intelligence_data_source.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/database/diagnostics_repository.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/lala/application/lala_controller.dart';
import 'package:xc_coach/lala/application/lala_test_draft.dart';
import 'package:xc_coach/measurement/contracts/test_protocol.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/race_estimate.dart';

const athlete = 'own-athlete';

typedef Step = ({double load, double lactate, int heartRate});

/// Bike ergometry 120–280 W, 20 W / 3 min (real-shaped curve).
const before = <Step>[
  (load: 120, lactate: 1.70, heartRate: 138),
  (load: 140, lactate: 1.96, heartRate: 143),
  (load: 160, lactate: 2.53, heartRate: 151),
  (load: 180, lactate: 3.28, heartRate: 159),
  (load: 200, lactate: 4.16, heartRate: 167),
  (load: 220, lactate: 5.45, heartRate: 174),
  (load: 240, lactate: 7.23, heartRate: 178),
  (load: 260, lactate: 10.50, heartRate: 184),
  (load: 280, lactate: 14.90, heartRate: 193),
];

/// The same athlete after a training block: every stage lower lactate.
const after = <Step>[
  (load: 120, lactate: 1.50, heartRate: 131),
  (load: 140, lactate: 1.72, heartRate: 138),
  (load: 160, lactate: 2.10, heartRate: 146),
  (load: 180, lactate: 2.70, heartRate: 154),
  (load: 200, lactate: 3.40, heartRate: 162),
  (load: 220, lactate: 4.40, heartRate: 170),
  (load: 240, lactate: 5.90, heartRate: 175),
  (load: 260, lactate: 8.40, heartRate: 181),
  (load: 280, lactate: 12.10, heartRate: 190),
];

const run = <Step>[
  (load: 8.0, lactate: 1.20, heartRate: 120),
  (load: 9.5, lactate: 1.35, heartRate: 130),
  (load: 11.0, lactate: 1.60, heartRate: 141),
  (load: 12.5, lactate: 2.10, heartRate: 152),
  (load: 14.0, lactate: 3.00, heartRate: 163),
  (load: 15.5, lactate: 4.40, heartRate: 172),
  (load: 17.0, lactate: 6.60, heartRate: 180),
  (load: 18.5, lactate: 9.80, heartRate: 188),
];

void main() {
  final now = DateTime(2026, 11, 27, 12);
  late CoachStore store;
  late LalaController lala;
  var clock = 1_700_000_000_000_000;

  void stepTest(
    List<Step> steps,
    DateTime day, {
    String preset = 'cycling_step_120w_20w_3min',
    int seconds = 180,
  }) {
    lala.saveAndEvaluate(
      LalaTestDraft(
        athleteId: athlete,
        preset: testProtocols.firstWhere((p) => p.id == preset),
        startedAtUtcUs: day.toUtc().microsecondsSinceEpoch,
        stages: [
          for (var i = 0; i < steps.length; i++)
            LalaStageDraft(
              stageNumber: i + 1,
              load: steps[i].load,
              durationSeconds: seconds,
              heartRateBpm: steps[i].heartRate,
              lactateMmolPerLitre: steps[i].lactate,
            ),
        ],
      ),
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
    lala = LalaController(
      diagnostics: DiagnosticsRepository(store.db, platform: store.platform),
      session: LalaSession(
        userId: owner,
        organizationId: organization,
        roles: store.platform.rolesOf(
          userId: owner,
          organizationId: organization,
        ),
      ),
      clock: () => clock += 1_000_000,
    )..selectAthlete(athlete);
    // The race-like basis: 32.4 km in 1:37:17 at 88 % HFmax on 31.1.2026.
    store.storage.saveNormalizedSession(
      NormalizedSession(
        id: 'race',
        athleteId: athlete,
        source: NormalizedSessionSource.manual,
        sourceId: 'race',
        startedAtUtcUs: DateTime(
          2026,
          1,
          31,
          11,
        ).toUtc().microsecondsSinceEpoch,
        durationSeconds: 5837,
        movingTimeSeconds: 5837,
        modality: XcModality.skiNordicUnknown,
        isIndoor: false,
        title: 'Rennen',
        distanceMetres: 32400,
        internalMetrics: const SessionInternalMetrics(averageHeartRateBpm: 172),
      ),
      nowUtcUs: 1,
    );
    // Garmin says the form got worse – the lab tests say better.
    final garmin = GarminArchive(store, athlete);
    garmin.save('2026-01-28', 'vo2', [
      {
        'generic': {'vo2MaxPreciseValue': 55.0},
      },
    ]);
    garmin.save('2026-11-23', 'vo2', [
      {
        'generic': {'vo2MaxPreciseValue': 53.0},
      },
    ]);
  });
  tearDown(() {
    lala.dispose();
    store.db.dispose();
  });

  List<double> loads(String type) {
    final tests = GiuliaIntelligenceDataSource(
      database: store.db,
      platform: store.platform,
      organizationId: organization,
      userId: owner,
    ).getTests(athlete);
    return [for (final t in tests.reversed) t.threshold(type)!.load!];
  }

  test('comparable step tests near the basis and now set the form', () {
    stepTest(before, DateTime(2026, 1, 10, 9));
    stepTest(after, DateTime(2026, 11, 2, 9));
    final lt1 = loads('lt1'), lt2 = loads('lt2');
    expect(lt2[1], greaterThan(lt2[0]), reason: 'the curve shifted right');
    final e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    // 50 km takes over 90 min: geometric mean of LT1 and LT2 ratios.
    final expected = math.sqrt(lt1[0] / lt1[1] * (lt2[0] / lt2[1]));
    expect(e.formFactor, closeTo(expected.clamp(.9, 1.1), 1e-9));
    expect(e.formFactor, lessThan(1), reason: 'faster than at the basis');
    expect(e.formNote, startsWith('Stufentest Rad LT1 '));
    expect(e.formNote, contains(', LT2 '));
    expect(e.formNote, endsWith(' W'));
    expect(e.seconds, lessThan(e.basisEstimate));
  });

  test('short races use LT2 only', () {
    stepTest(before, DateTime(2026, 1, 10, 9));
    stepTest(after, DateTime(2026, 11, 2, 9));
    final lt2 = loads('lt2');
    final e = RaceEstimate.of(store, athlete, distanceKm: 15, now: now)!;
    expect(e.basisEstimate, lessThan(RaceEstimate.longRaceSeconds));
    expect(e.formFactor, closeTo((lt2[0] / lt2[1]).clamp(.9, 1.1), 1e-9));
    expect(e.formNote, isNot(contains('LT1')));
  });

  test('without a recent or a comparable pair Garmin VO2max applies', () {
    // Test near the basis, but the newer test is older than 12 weeks.
    stepTest(before, DateTime(2026, 1, 10, 9));
    stepTest(after, DateTime(2026, 8, 1, 9));
    var e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    expect(e.formNote, startsWith('VO₂max Laufen'));
    // A running test now does not compare with a bike test then.
    stepTest(run, DateTime(2026, 11, 2, 9), preset: 'running_step_1_5kmh_3min');
    e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    expect(e.formNote, startsWith('VO₂max Laufen'));
    // Another stage duration is another protocol (LaLa's comparability rule).
    stepTest(
      after,
      DateTime(2026, 11, 3, 9),
      preset: 'cycling_step_20w_2min',
      seconds: 120,
    );
    e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    expect(e.formNote, startsWith('VO₂max Laufen'));
  });

  test('a single test does not measure a change', () {
    stepTest(after, DateTime(2026, 11, 2, 9));
    final e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    expect(e.formNote, startsWith('VO₂max Laufen'));
  });

  // XC-KONTROLLE-3: the control test series carries the recent stretch.
  void control(CalendarDay day, List<int> hr) => store.saveControlTest(
    athlete,
    ControlTestResult(
      day: day,
      device: ControlTestDevice.rolle,
      watts: const [120, 150, 180],
      heartRates: hr,
    ),
  );

  test('control tests chain onto VO2max up to the first test', () {
    // VO2max 55.0 (28.1.) → 53.0 (23.11.); first control test 1.11.: the
    // watch value nearest before it is the January one.
    control(const CalendarDay(2026, 11, 1), [120, 132, 144]);
    control(const CalendarDay(2026, 11, 22), [114, 126, 138]);
    final e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    final series = ControlTestForm.of(store.controlTests(athlete))!;
    expect(series.factor, lessThan(1));
    expect(e.formNote, contains('Kontrolltest Rolle'));
    expect(e.formFactor, lessThan(1), reason: 'the series says faster');
  });

  test('a step test newer than the series wins', () {
    stepTest(before, DateTime(2026, 1, 10, 9));
    control(const CalendarDay(2026, 10, 20), [120, 132, 144]);
    control(const CalendarDay(2026, 10, 31), [126, 138, 150]);
    stepTest(after, DateTime(2026, 11, 2, 9));
    final e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    expect(e.formNote, startsWith('Stufentest Rad'));
    expect(e.formNote, isNot(contains('Kontrolltest')));
  });

  test('a series after an older step test chains onto it', () {
    stepTest(before, DateTime(2026, 1, 10, 9));
    stepTest(after, DateTime(2026, 9, 20, 9));
    control(const CalendarDay(2026, 10, 1), [120, 132, 144]);
    control(const CalendarDay(2026, 11, 20), [114, 126, 138]);
    final e = RaceEstimate.of(store, athlete, distanceKm: 50, now: now)!;
    expect(e.formNote, startsWith('Stufentest Rad'));
    expect(e.formNote, contains('Kontrolltest Rolle'));
  });
}
