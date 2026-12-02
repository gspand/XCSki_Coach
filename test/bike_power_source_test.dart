// XC-RADWATT-1: where the watts of a bike session come from. Made-up values.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_family.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/diagnostics_state.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/session_sheet.dart';
import 'package:xc_ski_coach/training_targets.dart';

const athlete = 'own-athlete';

WorkoutPrescription _threshold() {
  final f = WorkoutFamily.standardFamilies.firstWhere(
    (f) =>
        f.modality == XcModality.cycling &&
        f.allowedVariants.any((v) => v.id == '3x10'),
  );
  final v = f.allowedVariants.firstWhere((v) => v.id == '3x10');
  return f.buildPrescription(
    availableMinutes: v.totalDurationMinutes,
    diagnostics: const DiagnosticsState(),
    doseCeilingMinutes: v.totalDurationMinutes,
  );
}

void main() {
  final today = DateTime(2026, 12, 2);

  StepTestReference step(int daysAgo) => StepTestReference(
    id: 't',
    date: today.subtract(Duration(days: daysAgo)),
    sport: 'cycling',
    lt1Hr: 140,
    lt2Hr: 170,
    lt1Lactate: 1.5,
    lt2Lactate: 4,
    baselineLactate: 1,
    lt1Load: 140,
    lt2Load: 200,
    unit: 'W',
    method: 'TEST',
  );

  // Whole rides far below the threshold power.
  final rides = PowerHeartRelation(
    a: -20,
    b: 1,
    sd: 10,
    n: 12,
    from: DateTime(2026, 6, 5),
    maxHr: 130,
  );

  IntensityReferences refs(
    int daysAgo, {
    Map<String, LactateHeartRelation> power = const {},
  }) => IntensityReferences(
    maxHr: 190,
    maxHrEstimated: false,
    tests: {'cycling': step(daysAgo)},
    bike: rides,
    ercolinaThreshold: null,
    ercolinaDate: null,
    today: today,
    lactatePower: power,
  );

  TargetBand work(IntensityReferences r) => targetsFor(
    _threshold(),
    r,
  )!.phases.firstWhere((p) => p.name == 'Intervall').band;

  test('a current step test sets the watts, not the rides', () {
    final b = work(refs(20));
    expect((b.hrLow, b.hrHigh), (158, 167));
    expect((b.wattLow, b.wattHigh), (175, 195));
    expect(
      targetsFor(_threshold(), refs(20))!.sources.join(),
      contains('LTP2 200 W bei 170 bpm'),
    );
    expect(bikePowerOf(refs(84))!.fromTest, isTrue);
  });

  test('after twelve weeks the rides convert the heart rate', () {
    expect(bikePowerOf(refs(85)), same(rides));
  });

  test('lactate samples count when they are newer than the test', () {
    LactateHeartRelation power(DateTime at, [DateTime? last]) =>
        LactateHeartRelation.fitPower('cycling', [
          (watt: 120.0, lactate: 1.2, at: at),
          (watt: 150.0, lactate: 1.8, at: at),
          (watt: 180.0, lactate: 3.0, at: at),
          (watt: 200.0, lactate: 4.2, at: last ?? at),
        ])!;
    final newer = power(today.subtract(const Duration(days: 3)));
    final older = power(today.subtract(const Duration(days: 60)));
    expect(
      bikePowerOf(refs(20, power: {'cycling': newer}))!.fromLactate,
      isTrue,
    );
    expect(bikePowerOf(refs(20, power: {'cycling': older}))!.fromTest, isTrue);
    // One new sample does not renew an old curve.
    final mixed = power(
      today.subtract(const Duration(days: 60)),
      today.subtract(const Duration(days: 3)),
    );
    expect(bikePowerOf(refs(20, power: {'cycling': mixed}))!.fromTest, isTrue);
  });

  test('the session names the test and both thresholds in watts', () {
    String? basis(IntensityReferences r) => SessionSheet.of(
      description: null,
      targets: targetsFor(_threshold(), r),
      unit: null,
      modality: 'Rad',
      title: 'Rad 3 × 10 min',
      minutes: 60,
      reason: null,
    ).basis;
    expect(
      basis(refs(20)),
      'Puls aus deinem Radtest vom 12.11.2026. Watt aus dem Rad-Stufentest '
      'vom 12.11.2026: erste Schwelle (LT1) 140 W, zweite Schwelle (LT2) '
      '200 W.',
    );
    expect(basis(refs(100)), contains('gleichmäßigen Fahrten'));
    // A newer field test sets the pulse, the step test still the watts.
    final field = StepTestReference(
      id: 'f',
      date: today.subtract(const Duration(days: 5)),
      sport: 'cycling',
      lt1Hr: 143,
      lt2Hr: 172,
      lt1Lactate: 1.5,
      lt2Lactate: 4,
      baselineLactate: 1,
      lt1Load: 0,
      lt2Load: 0,
      unit: '',
      method: 'Feldtest ohne Laktat',
    );
    final r = refs(20);
    expect(
      basis(
        IntensityReferences(
          maxHr: r.maxHr,
          maxHrEstimated: false,
          tests: r.tests,
          bike: r.bike,
          ercolinaThreshold: null,
          ercolinaDate: null,
          today: today,
          fields: {'cycling': field},
        ),
      ),
      allOf(contains('Schwellentest ohne Laktat'), contains('(LT2) 200 W')),
    );
  });

  test('a test evaluated twice counts with its latest evaluation', () {
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(store.db.dispose);
    final raw = store.db.raw..execute('PRAGMA foreign_keys = OFF');
    final at = DateTime(2026, 11, 12).microsecondsSinceEpoch;
    raw.execute(
      '''INSERT INTO performance_test(id, organization_id, athlete_id, protocol,
           protocol_version, started_at_utc_us, updated_at_utc_us, sport)
         VALUES('t', 'o', ?, 'p', '1', ?, ?, 'cycling')''',
      [athlete, at, at],
    );
    void result(int run, String type, String method, double w, int hr) =>
        raw.execute(
          '''INSERT INTO threshold_result(id, athlete_id, test_id,
               threshold_type, method, method_version, power_w, load_value,
               load_unit, heart_rate_bpm, lactate_mmol_l, effective_at_utc_us,
               computed_at_utc_us, calculation_run_id, is_selected_standard)
             VALUES(?, ?, 't', ?, ?, '1', ?, ?, 'W', ?, 2.0, ?, ?, ?, 1)''',
          ['$run$type', athlete, type, method, w, w, hr, at, at + run, 'r$run'],
        );
    // The older evaluation comes first in the alphabet.
    result(1, 'lt1', 'A', 140, 140);
    result(1, 'lt2', 'A', 210, 175);
    result(2, 'lt1', 'A', 140, 140);
    result(2, 'lt2', 'M', 200, 170);
    final t = StepTestReference.latest(store, athlete, 'cycling')!;
    expect((t.lt2Hr, t.lt2Load), (170, 200.0));
  });

  test('only steady rides build the ride relation', () {
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(store.db.dispose);
    void ride(int i, {required double average, required double normalized}) {
      final at = today.subtract(Duration(days: 10 + i));
      store.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'r$i',
          athleteId: athlete,
          source: NormalizedSessionSource.manual,
          sourceId: 'r$i',
          startedAtUtcUs: at.toUtc().microsecondsSinceEpoch,
          durationSeconds: 3600,
          movingTimeSeconds: 3600,
          modality: XcModality.cycling,
          isIndoor: false,
          title: 'Rad',
          internalMetrics: SessionInternalMetrics(
            averageHeartRateBpm: 120.0 + i,
          ),
          externalMetrics: SessionExternalMetrics(
            averagePowerWatt: average,
            normalizedPowerWatt: normalized,
          ),
        ),
        nowUtcUs: today.microsecondsSinceEpoch,
      );
    }

    for (var i = 0; i < 6; i++) {
      ride(i, average: 70.0 + i, normalized: 110);
    }
    expect(PowerHeartRelation.fromRides(store, athlete, today), isNull);
    for (var i = 6; i < 12; i++) {
      ride(i, average: 120.0 + i, normalized: 122.0 + i);
    }
    final r = PowerHeartRelation.fromRides(store, athlete, today)!;
    expect(r.n, 6);
    expect(r.watts(128), 128);
  });
}
