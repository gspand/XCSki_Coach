// XC-LAKTAT-3: one lactate sample above LT1 in an easy session lowers the
// effective LT1 for the upcoming easy and base sessions.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_family.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/diagnostics_state.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/scout_samples.dart';
import 'package:xc_ski_coach/session_analysis.dart' show sampleMinute;
import 'package:xc_ski_coach/training_targets.dart';

WorkoutPrescription _variant(String family, String variant) {
  final f = WorkoutFamily.standardFamilies.firstWhere((f) => f.id == family);
  final v = f.allowedVariants.firstWhere((v) => v.id == variant);
  return f.buildPrescription(
    availableMinutes: v.totalDurationMinutes,
    diagnostics: const DiagnosticsState(),
    doseCeilingMinutes: v.totalDurationMinutes,
  );
}

void main() {
  final today = DateTime(2026, 11, 29, 18);
  final bikeTest = StepTestReference(
    id: 'bike-2026-10',
    date: DateTime(2026, 10, 1),
    sport: 'cycling',
    lt1Hr: 141,
    lt2Hr: 176,
    lt1Lactate: 1.7,
    lt2Lactate: 5.49,
    baselineLactate: 1.41,
    lt1Load: 133,
    lt2Load: 232,
    unit: 'W',
    method: 'HOFMANN',
    confirmed: true,
  );
  final bike = PowerHeartRelation(
    a: -64.7,
    b: 1.51,
    sd: 18,
    n: 10,
    from: DateTime(2026, 5, 31),
    maxHr: 153,
  );
  IntensityReferences refs([Map<String, LactateCheck> checks = const {}]) =>
      IntensityReferences(
        maxHr: 196,
        maxHrEstimated: false,
        tests: {'cycling': bikeTest},
        bike: bike,
        ercolinaThreshold: null,
        ercolinaDate: null,
        today: today,
        lactateChecks: checks,
      );

  late CoachStore store;
  setUp(() => store = CoachStore(GiuliaDatabase.inMemory())..createProfiles());
  tearDown(() => store.db.dispose());

  void sample(
    String raw,
    DateTime at, {
    required int hr,
    int? watt,
    String sport = 'cycling',
    String occasion = 'Belastung',
    int minute = 30,
  }) => ScoutSamples(store, 'own-athlete').save(
    raw: raw,
    sampledAt: at,
    timing: 'known',
    occasion: occasion,
    context: {
      'sessionId': 's1',
      'sport': sport,
      'minute': minute,
      'heartRate': hr,
      'powerW': watt,
    },
  );

  test('3,2 mmol/L at Z1 heart rate lowers LT1 by the exponential model', () {
    // Jan, 29.11.: easy ride, sample after 30 min at 134 bpm / 140 W.
    sample('3,2', DateTime(2026, 11, 29, 10, 30), hr: 134, watt: 140);
    final checks = LactateCheck.load(
      store,
      'own-athlete',
      tests: {'cycling': bikeTest},
      fitted: const {},
      today: today,
    );
    final c = checks['cycling']!;
    // k = ln(5,49/1,7)/35; LT1 = 134 − ln(2,9/1,7)/k ≈ 118 bpm.
    final k = math.log(5.49 / 1.7) / 35;
    expect(c.lt1Hr, closeTo(134 - math.log(2.9 / 1.7) / k, 1e-9));
    expect(c.lt1Hr, inInclusiveRange(117, 120));
    expect(c.lt1Watt, isNotNull);

    final before = targetsFor(_variant('fam_bike_base', '60m'), refs())!;
    final after = targetsFor(_variant('fam_bike_base', '60m'), refs(checks))!;
    final b0 = before.phases[1].band, b1 = after.phases[1].band;
    expect(b0.hrHigh, 138);
    // Capped at 15 bpm below the test LT1: 126 − 3.
    expect(b1.hrHigh, 141 - LactateCheck.maxDropBpm - 3);
    expect(b1.wattHigh!, lessThan(b0.wattHigh!));
    // Base ceiling stays below the watt at which 3,2 mmol/L was measured.
    expect(b1.wattHigh!, lessThan(140));
    expect(after.sources.first, contains('3,2 mmol/L bei 134 bpm / 140 W'));
    expect(after.sources.first, contains('statt 141 bpm'));
    expect(after.deviations.join(), contains('Gegenprobe'));
    // Lactate target itself stays the own LT1 lactate.
    expect(b1.lactateHigh, 1.7);
  });

  test('samples inside the target and noise do not move the zones', () {
    sample('1,9', DateTime(2026, 11, 28, 10), hr: 136, watt: 140);
    final checks = LactateCheck.load(
      store,
      'own-athlete',
      tests: {'cycling': bikeTest},
      fitted: const {},
      today: today,
    );
    // 1,9 − 0,3 meter error < 1,7: LT1 implied above 136 → no change.
    final t = targetsFor(_variant('fam_bike_base', '60m'), refs(checks))!;
    expect(t.phases[1].band.hrHigh, 138);
    expect(t.sources.first, isNot(contains('Laktatprobe')));
  });

  test('interval, pause, early and old samples are ignored', () {
    sample(
      '6,0',
      DateTime(2026, 11, 27, 10),
      hr: 170,
      occasion: 'Intervallende',
    );
    sample('3,0', DateTime(2026, 11, 27, 11), hr: 120, occasion: 'Pause');
    sample('3,0', DateTime(2026, 11, 26, 10), hr: 130, minute: 5);
    sample('3,2', DateTime(2026, 10, 20, 10), hr: 134);
    expect(
      LactateCheck.load(
        store,
        'own-athlete',
        tests: {'cycling': bikeTest},
        fitted: const {},
        today: today,
      ),
      isEmpty,
    );
  });

  test('a later sound sample at a higher heart rate lifts LT1 again', () {
    sample('3,2', DateTime(2026, 11, 20, 10), hr: 134);
    sample('1,5', DateTime(2026, 11, 25, 10), hr: 132);
    sample('1,6', DateTime(2026, 11, 28, 10), hr: 135);
    final c = LactateCheck.load(
      store,
      'own-athlete',
      tests: {'cycling': bikeTest},
      fitted: const {},
      today: today,
    )['cycling']!;
    // Median of three: the two sound samples win.
    expect(c.lt1Hr, greaterThan(134));
    final t = targetsFor(
      _variant('fam_bike_base', '60m'),
      refs({'cycling': c}),
    )!;
    expect(t.phases[1].band.hrHigh, 138);
  });

  test('sport with an own lactate curve uses the curve, not the check', () {
    sample('3,2', DateTime(2026, 11, 29, 10), hr: 134);
    expect(
      LactateCheck.load(
        store,
        'own-athlete',
        tests: {'cycling': bikeTest},
        fitted: const {'cycling'},
        today: today,
      ),
      isEmpty,
    );
  });

  test('ski without own test: easy ceiling capped from the sample', () {
    sample('3,0', DateTime(2026, 11, 29, 10), hr: 140, sport: 'ski');
    final checks = LactateCheck.load(
      store,
      'own-athlete',
      tests: const {},
      fitted: const {},
      today: today,
    );
    final c = checks['ski']!;
    // Typical slope 0,04/bpm, LT1 2,0 mmol/L: 140 − ln(2,7/2)/0,04 ≈ 132,5.
    expect(c.lt1Hr, closeTo(140 - math.log(2.7 / 2) / .04, 1e-9));
    final none = IntensityReferences(
      maxHr: 196,
      maxHrEstimated: false,
      tests: const {},
      bike: null,
      ercolinaThreshold: null,
      ercolinaDate: null,
      today: today,
    );
    final own = IntensityReferences(
      maxHr: 196,
      maxHrEstimated: false,
      tests: const {},
      bike: null,
      ercolinaThreshold: null,
      ercolinaDate: null,
      today: today,
      lactateChecks: checks,
    );
    final p = _variant('fam_skate_base', '90m');
    final b0 = targetsFor(
      p,
      none,
    )!.phases.firstWhere((s) => s.name == 'Hauptteil');
    final b1 = targetsFor(
      p,
      own,
    )!.phases.firstWhere((s) => s.name == 'Hauptteil');
    expect(b0.band.hrHigh, (196 * .72).round());
    expect(b1.band.hrHigh, c.lt1Hr.round() - 3);
    expect(b1.band.hrLow!, lessThan(b1.band.hrHigh!));
  });

  test('sample time from minute or clock time', () {
    final start = DateTime(2026, 11, 29, 10, 15);
    expect(sampleMinute('30', start), 30);
    expect(sampleMinute('10:45', start), 30);
    expect(sampleMinute('10.45', start), 30);
    expect(sampleMinute('0:10', DateTime(2026, 11, 29, 23, 50)), 20);
    expect(sampleMinute('25:00', start), isNull);
    expect(sampleMinute('', start), isNull);
  });
}
