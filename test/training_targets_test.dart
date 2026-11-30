import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_family.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/diagnostics_state.dart';
import 'package:xc_coach/workout_engine/ercolina_canonical_library.dart';
import 'package:xc_coach/domain/xc_modality.dart';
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
  final today = DateTime(2026, 11, 27);
  final refs = IntensityReferences(
    maxHr: 196,
    maxHrEstimated: true,
    tests: {
      'cycling': StepTestReference(
        id: 'import-demo-bike-2021-02-18',
        date: DateTime(2021, 2, 18),
        sport: 'cycling',
        lt1Hr: 141,
        lt2Hr: 176,
        lt1Lactate: 1.7,
        lt2Lactate: 5.49,
        baselineLactate: 1.41,
        lt1Load: 133,
        lt2Load: 232,
        unit: 'W',
        method: 'HOFMANN_GRAZ_RECON_V1_LTP1',
      ),
    },
    bike: PowerHeartRelation(
      a: -64.7,
      b: 1.51,
      sd: 18,
      n: 10,
      from: DateTime(2026, 5, 31),
      maxHr: 153,
    ),
    ercolinaThreshold: 84,
    ercolinaDate: DateTime(2026, 11, 17),
    today: today,
  );

  test(
    'bike base session: personal watt, heart-rate and lactate per section',
    () {
      final p = _variant('fam_bike_base', '60m');
      final t = targetsFor(p, refs)!;
      expect(t.totalMinutes, 60);
      expect(
        [for (final s in t.phases) s.name],
        ['Einrollen', 'Hauptteil', 'Ausrollen'],
      );
      final main = t.phases[1].band;
      expect((main.hrLow, main.hrHigh), (125, 138));
      expect((main.wattLow, main.wattHigh), (125, 145));
      expect(main.lactateHigh, 1.7);
      expect(t.phases.first.band.lactateHigh, isNull);
      expect(t.phases.first.band.hrHigh, lessThan(main.hrLow!));
      expect(t.steering, contains('Favero'));
      expect(t.lactateCheck, contains('1,7 mmol/L'));
      expect(t.sources.join(), contains('nicht bestätigt'));
      expect(t.calibration, contains('Jahre alt'));
      final decoded = TrainingTargets.decode(t.encode())!;
      expect(decoded.phases[1].band.wattHigh, 145);
      expect(decoded.totalMinutes, 60);
    },
  );

  test(
    'skating intervals: breaks, easy volume and lactate from the own test',
    () {
      final p = _variant('fam_skate_thresh', '3x8');
      final t = targetsFor(p, refs)!;
      // XC-SKI-90: on snow the intervals sit in at least 90 minutes.
      expect(t.totalMinutes, 90);
      final work = t.phases.firstWhere((s) => s.name == 'Intervall');
      expect((work.repeats, work.minutes), (3, 8));
      final pause = t.phases.firstWhere((s) => s.name == 'Pause');
      expect((pause.repeats, pause.minutes), (2, 3));
      expect((work.band.hrLow, work.band.hrHigh), (161, 171));
      // Lactate at the thresholds transfers between sports: LT1 + 1 to
      // LT2 − 0.5 of the bike test.
      expect(work.band.lactateLow, closeTo(2.7, 1e-9));
      expect(work.band.lactateHigh, closeTo(4.99, 1e-9));
      expect(t.phases.first.band.lactateHigh, isNull);
      expect(t.phases.every((s) => s.band.wattLow == null), isTrue);
      expect(t.lactateCheck, contains('Lactate Scout'));
      expect(t.calibration, contains('Laktatprobe'));
    },
  );

  test('own lactate samples in training place the ski heart rate', () {
    final at = DateTime(2026, 11, 20);
    final relation = LactateHeartRelation.fit('ski', [
      (hr: 130.0, lactate: 1.2, at: at),
      (hr: 142.0, lactate: 1.6, at: at),
      (hr: 155.0, lactate: 2.6, at: at),
      (hr: 168.0, lactate: 4.4, at: at),
      (hr: 174.0, lactate: 6.0, at: at),
    ])!;
    expect(relation.hrAt(1.7), inInclusiveRange(140, 148));
    final own = IntensityReferences(
      maxHr: refs.maxHr,
      maxHrEstimated: true,
      tests: refs.tests,
      bike: refs.bike,
      ercolinaThreshold: refs.ercolinaThreshold,
      ercolinaDate: refs.ercolinaDate,
      today: today,
      lactate: {'ski': relation},
    );
    final t = targetsFor(_variant('fam_skate_base', '90m'), own)!;
    final main = t.phases.firstWhere((s) => s.name == 'Hauptteil').band;
    final lt1 = relation.hrAt(1.7)!;
    expect((main.hrLow, main.hrHigh), (lt1 - 16, lt1 - 3));
    expect(main.lactateHigh, 1.7);
    expect(t.sources.join(), contains('Laktatproben im Training'));
    expect(t.calibration, isNull);
  });

  test('XC-LAKTAT-2: own Ercolina samples set the watt threshold', () {
    final at = DateTime(2026, 11, 20);
    final power = LactateHeartRelation.fitPower('ercolina', [
      (watt: 60.0, lactate: 1.3, at: at),
      (watt: 75.0, lactate: 1.9, at: at),
      (watt: 90.0, lactate: 3.0, at: at),
      (watt: 105.0, lactate: 5.0, at: at),
      (watt: 115.0, lactate: 7.0, at: at),
    ])!;
    final w2 = power.loadAt(5.49)!;
    expect(w2, inInclusiveRange(100, 112));
    final own = IntensityReferences(
      maxHr: refs.maxHr,
      maxHrEstimated: true,
      tests: refs.tests,
      bike: refs.bike,
      ercolinaThreshold: refs.ercolinaThreshold,
      ercolinaDate: refs.ercolinaDate,
      today: today,
      lactatePower: {'ercolina': power},
    );
    final f = WorkoutFamily.standardFamilies.firstWhere(
      (f) =>
          f.modality == XcModality.ercolinaDoublePoling &&
          f.allowedVariants.any(
            (v) => v.name.contains('E2 Kraftausdauer EB 40min'),
          ),
    );
    final v = f.allowedVariants.firstWhere(
      (v) => v.name.contains('E2 Kraftausdauer EB 40min'),
    );
    final p = f.buildPrescription(
      availableMinutes: v.totalDurationMinutes,
      diagnostics: const DiagnosticsState(),
      doseCeilingMinutes: v.totalDurationMinutes,
    );
    final t = targetsFor(p, own)!;
    final work = t.phases.firstWhere((s) => s.name.startsWith('Intervall'));
    // E2 steps at 108 %: ± 5 % around the lactate threshold, not 84 W.
    expect(work.band.wattLow, (w2 * 1.03).round());
    expect(t.sources.first, contains('Laktatproben'));
    expect(t.calibration, contains('Brustgurt'));
  });

  test('bike watts from lactate samples with power and heart rate', () {
    final at = DateTime(2026, 11, 20);
    final own = IntensityReferences(
      maxHr: refs.maxHr,
      maxHrEstimated: true,
      tests: refs.tests,
      bike: refs.bike,
      ercolinaThreshold: refs.ercolinaThreshold,
      ercolinaDate: refs.ercolinaDate,
      today: today,
      lactatePower: {
        'cycling': LactateHeartRelation.fitPower('cycling', [
          (watt: 120.0, lactate: 1.2, at: at),
          (watt: 160.0, lactate: 1.8, at: at),
          (watt: 200.0, lactate: 3.0, at: at),
          (watt: 240.0, lactate: 5.6, at: at),
        ])!,
      },
    );
    final t = targetsFor(_variant('fam_bike_base', '60m'), own)!;
    expect(t.sources.join(), contains('Laktatproben mit Leistung'));
    final main = t.phases[1].band;
    expect(main.wattHigh, greaterThan(main.wattLow!));
  });

  test('lactate advice: measure, when, too high, too low', () {
    final base = targetsFor(_variant('fam_bike_base', '60m'), refs)!.lactate!;
    expect(base.measure, 'optional');
    expect(base.when, contains('1,7 mmol/L'));
    expect(base.ifHigh, contains('10–15 W weniger'));
    final thr = targetsFor(_variant('fam_skate_thresh', '3x8'), refs)!;
    expect(thr.lactate!.measure, 'ja');
    expect(thr.lactate!.ifHigh, contains('etwas langsamer'));
    expect(thr.lactate!.ifLow, isNotNull);
    // Stored plans keep the advice.
    final back = TrainingTargets.decode(thr.encode())!;
    expect(back.lactate!.ifHigh, thr.lactate!.ifHigh);
    expect(back.lactate!.measure, 'ja');
  });

  test('a lactate relation needs spread', () {
    final at = DateTime(2026, 11, 20);
    expect(
      LactateHeartRelation.fit('ski', [
        for (final hr in [140.0, 142.0, 144.0, 146.0])
          (hr: hr, lactate: 1.5, at: at),
      ]),
      isNull,
    );
  });

  test('Ercolina E2 uses the device threshold and the protocol steps', () {
    final f = WorkoutFamily.standardFamilies.firstWhere(
      (f) =>
          f.modality == XcModality.ercolinaDoublePoling &&
          f.allowedVariants.any(
            (v) => v.name.contains('E2 Kraftausdauer EB 40min'),
          ),
    );
    final v = f.allowedVariants.firstWhere(
      (v) => v.name.contains('E2 Kraftausdauer EB 40min'),
    );
    final p = f.buildPrescription(
      availableMinutes: v.totalDurationMinutes,
      diagnostics: const DiagnosticsState(),
      doseCeilingMinutes: v.totalDurationMinutes,
    );
    expect(
      ercolinaCanonicalLibrary.any(
        (w) => w.title == p.title || w.id == p.templateId,
      ),
      isTrue,
      reason: p.title,
    );
    final t = targetsFor(p, refs)!;
    expect(t.totalMinutes, 40);
    final work = t.phases.firstWhere((s) => s.name.startsWith('Intervall'));
    expect((work.repeats, work.minutes), (5, 3));
    expect((work.band.wattLow, work.band.wattHigh), (87, 95));
    expect(t.lactateCheck, contains('Lactate Scout'));
  });

  group('XC-ERCOLINA-PULS-1: Ercolina-Puls aus dem nächsten Test', () {
    StepTestReference run() => StepTestReference(
      id: 'synthetic-run',
      date: DateTime(2026, 10, 1),
      sport: 'running',
      lt1Hr: 150,
      lt2Hr: 170,
      lt1Lactate: 2.0,
      lt2Lactate: 4.0,
      baselineLactate: 1.0,
      lt1Load: 10,
      lt2Load: 13,
      unit: 'km/h',
      method: 'HOFMANN_GRAZ_RECON_V1_LTP1',
    );
    IntensityReferences with_({int? peak, int? maxHr = 190}) =>
        IntensityReferences(
          maxHr: maxHr,
          maxHrEstimated: false,
          tests: {'running': run(), 'cycling': refs.tests['cycling']!},
          bike: null,
          ercolinaThreshold: 84,
          ercolinaDate: DateTime(2026, 11, 17),
          today: today,
          ercolinaPeakHr: peak,
        );

    test('ohne eigenen Höchstpuls: Lauftest 5 % tiefer, als übertragen '
        'benannt', () {
      final t = ercolinaTransfer(with_())!;
      expect((t.lt1, t.lt2), (143, 162));
      expect(t.source, contains('übertragen'));
      expect(t.source, contains('Lauftest'));
      final h = heartThresholdsOf(with_(), XcModality.ercolinaDoublePoling)!;
      expect((h.lt1, h.lt2), (143, 162));
      expect(h.origin, contains('übertragen'));
      // Andere Sportarten bleiben bei ihrem eigenen Test.
      expect(heartThresholdsOf(with_(), XcModality.running)!.lt2, 170);
    });

    test('eigener Ercolina-Höchstpuls aus harten Einheiten setzt den '
        'Abschlag', () {
      // 171 / 190 = 90 %.
      final t = ercolinaTransfer(with_(peak: 171))!;
      expect((t.lt1, t.lt2), (135, 153));
      expect(t.source, contains('171 bpm'));
      // Ein Höchstpuls nur aus lockeren Einheiten zählt nicht.
      expect(ercolinaTransfer(with_(peak: 150))!.lt2, 162);
    });

    test('Ercolina-Programm: Schwellenstufen liegen zwischen den '
        'übertragenen Schwellen', () {
      final f = WorkoutFamily.standardFamilies.firstWhere(
        (f) =>
            f.modality == XcModality.ercolinaDoublePoling &&
            f.allowedVariants.any(
              (v) => v.name.contains('E2 Kraftausdauer EB 40min'),
            ),
      );
      final v = f.allowedVariants.firstWhere(
        (v) => v.name.contains('E2 Kraftausdauer EB 40min'),
      );
      final p = f.buildPrescription(
        availableMinutes: v.totalDurationMinutes,
        diagnostics: const DiagnosticsState(),
        doseCeilingMinutes: v.totalDurationMinutes,
      );
      final t = targetsFor(p, with_())!;
      final work = t.phases.firstWhere((s) => s.name.startsWith('Intervall'));
      expect(work.band.hrLow, greaterThanOrEqualTo(143));
      expect(work.band.hrHigh, lessThanOrEqualTo(162));
      expect(t.sources.join(' '), contains('übertragen'));
      expect(t.sources.join(' '), isNot(contains('nach Olympiatoppen-Skala')));
      expect(t.calibration, isNotNull);
    });
  });
}
