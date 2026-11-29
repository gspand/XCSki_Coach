import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/coach_plan_service.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/intensity_prescription.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_description.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_family.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/diagnostics_state.dart';

/// Jede Einheit, die der Coach verschreiben kann.
List<WorkoutPrescription> everyPrescription() {
  const resolver = IntensityResolver();
  const diagnostics = DiagnosticsState();
  return [
    for (final family in WorkoutFamily.standardFamilies)
      for (final variant in family.allowedVariants)
        family.prescriptionOf(
          variant,
          workIntensity: resolver.resolveWorkIntensity(
            modality: family.modality,
            stimulus: family.primaryStimulus,
            diagnostics: diagnostics,
          ),
          recoveryIntensity: resolver.resolveRecoveryIntensity(
            modality: family.modality,
          ),
        ),
    fieldStepTest(XcModality.skiSkating),
    fieldStepTest(XcModality.skiClassic),
  ];
}

void main() {
  test('jede Einheit hat Ziel, Einlaufen, Hauptteil mit Dauer, Intensität, '
      'Pausen, Auslaufen, Material und Ort', () {
    final all = everyPrescription();
    expect(all.length, greaterThan(30));
    for (final p in all) {
      final d = describePrescription(
        p,
        blueprint: blueprintById(p.blueprintId),
      );
      expect(d.missing, isEmpty, reason: p.id);
      // Kein Englisch aus den Bibliotheken in der Anzeige.
      for (final part in d.parts) {
        expect(
          part.text,
          isNot(matches(RegExp(r'\b(easy|smooth|warmup|cooldown)\b'))),
          reason: '${p.id} ${part.label}',
        );
      }
    }
  });

  test('jede Familie hat Varianten und eine eindeutige ID', () {
    final ids = WorkoutFamily.standardFamilies.map((f) => f.id).toList();
    expect(ids.toSet(), hasLength(ids.length));
    for (final f in WorkoutFamily.standardFamilies) {
      expect(f.allowedVariants, isNotEmpty, reason: f.id);
    }
  });

  test('ein Test sagt, wie getestet und was gemessen wird', () {
    for (final modality in [XcModality.skiSkating, XcModality.skiClassic]) {
      final d = describePrescription(fieldStepTest(modality));
      expect(d.isTest, isTrue);
      expect(d.test, contains('Gemessen'));
      expect(d.test, contains('Laktat'));
      expect(d.isComplete, isTrue);
    }
    // Ohne Protokoll ist ein Test unvollständig.
    final bare = fieldStepTest(XcModality.skiSkating);
    final noProtocol = WorkoutPrescription.fromJson({
      ...bare.toJson(),
      'testProtocol': null,
    });
    expect(
      describePrescription(noProtocol).missing,
      contains('So wird getestet'),
    );
  });

  test('Beschreibung übersteht Speichern und Laden', () {
    final d = describePrescription(fieldStepTest(XcModality.skiSkating));
    final back = WorkoutDescription.fromJson(d.toJson())!;
    expect(back.parts.map((p) => p.text), d.parts.map((p) => p.text));
  });
}
