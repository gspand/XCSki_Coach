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

  test('skating intervals include the breaks and no invented lactate', () {
    final p = _variant('fam_skate_thresh', '3x8');
    final t = targetsFor(p, refs)!;
    expect(t.totalMinutes, 60);
    final work = t.phases.firstWhere((s) => s.name == 'Intervall');
    expect((work.repeats, work.minutes), (3, 8));
    final pause = t.phases.firstWhere((s) => s.name == 'Pause');
    expect((pause.repeats, pause.minutes), (2, 3));
    expect((work.band.hrLow, work.band.hrHigh), (161, 171));
    expect(t.phases.every((s) => s.band.lactateHigh == null), isTrue);
    expect(t.phases.every((s) => s.band.wattLow == null), isTrue);
    expect(t.calibration, contains('Lactate Scout'));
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
  });
}
