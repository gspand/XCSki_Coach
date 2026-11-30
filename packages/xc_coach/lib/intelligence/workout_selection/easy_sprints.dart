import '../../domain/xc_modality.dart';
import '../load/stimulus_models.dart';
import 'specific_families.dart';
import 'workout_prescription.dart';

/// XC-SPRINT-1 · Kurze Sprints in einer lockeren Einheit: einmal pro Woche
/// trägt eine lockere Ski-, Rollski- oder Rad-Einheit 6–8 Sprints von
/// 10–12 s mit 2–3 min locker dazwischen.
///
/// Warum: Weltklasse-Langstreckenläufer setzen 5–10 Sprints von 10–15 s in
/// lockere Einheiten: Schnelligkeit und Kraft für Antritte, ohne die
/// Erholung eines harten Tages (Torvik, Solli & Sandbakk 2021; Fragebogen,
/// beschreibend). Sprints unter 15 s bleiben im Kreatinphosphat-System und
/// heben den Puls kaum; die Einheit bleibt locker und zählt nicht als harte
/// Einheit. Anzahl und Länge je Phase sind Trainingspraxis.
///
/// Nicht zu Fuß (XC-LAUFHART-1) und nicht auf der Ercolina: sie fährt feste
/// Programme (Schnelligkeit dort: E3, E12).
extension EasySprintsPrescription on WorkoutPrescription {
  static const idSuffix = '_sprints';

  /// Mindestlänge der lockeren Einheit.
  static const minMinutes = 45;

  bool get hasSprints => id.contains(idSuffix);

  /// Anzahl und Länge der Sprints [daysToRace] Tage vor dem Rennen.
  static ({int n, int seconds}) doseFor(int? daysToRace) =>
      daysToRace == null || daysToRace > 42
      ? (n: 6, seconds: 10)
      : daysToRace > 10
      ? (n: 8, seconds: 12)
      : (n: 6, seconds: 12);

  /// Diese lockere Einheit mit Sprints; andere bleiben, wie sie sind.
  WorkoutPrescription withSprints({int? daysToRace}) {
    if (hasSprints ||
        isAssessmentWorkout ||
        totalDurationMinutes < minMinutes ||
        modality.isErcolina ||
        !(modality.isSkiing || modality == XcModality.cycling)) {
      return this;
    }
    if (family != WorkoutFamilyType.easyBase &&
        family != WorkoutFamilyType.longEndurance) {
      return this;
    }
    if (intendedStimuli.any(
      (s) =>
          s == StimulusType.threshold ||
          s == StimulusType.vo2max ||
          s == StimulusType.raceSpecific ||
          s == StimulusType.speedNeuromuscular,
    )) {
      return this;
    }
    final dose = doseFor(daysToRace);
    final ski = modality.isSkiing;
    final how = ski
        ? 'aus vollem Lauf so schnell wie möglich mit sauberer Technik, '
              'abwechselnd flach (Doppelstock) und leicht bergauf'
        : 'im Sitzen mit hoher Trittfrequenz, kräftig gegen einen großen '
              'Gang oder Widerstand';
    final safety = modality.isRollerSkiing ? ' $rollerSkiSafety' : '';
    final base = title.replaceFirst(RegExp(r' \(.*\)$'), '');
    return WorkoutPrescription(
      id: '$id$idSuffix${dose.n}x${dose.seconds}',
      title: '$base mit Sprints (${dose.n} × ${dose.seconds} s)',
      modality: modality,
      family: family,
      totalDurationMinutes: totalDurationMinutes,
      warmupMinutes: warmupMinutes,
      workMinutes: workMinutes,
      cooldownMinutes: cooldownMinutes,
      structureDescription:
          '$structureDescription Nach 20 min Einfahren ${dose.n} Sprints '
          'von ${dose.seconds} s: $how. Zwischen den Sprints 2–3 min ganz '
          'locker, bis der Atem ruhig ist. Danach locker weiter wie '
          'beschrieben. Die Sprints sind kurz, der Puls steigt kaum: die '
          'Einheit bleibt locker.$safety',
      workIntensity: workIntensity,
      recoveryIntensity: recoveryIntensity,
      intendedStimuli: intendedStimuli,
      primaryNeedAddressed: primaryNeedAddressed,
      secondaryStimuli: {
        ...secondaryStimuli,
        StimulusType.speedNeuromuscular,
      }.toList(),
      recoveryCost: recoveryCost,
      recoveryDemand: recoveryDemand,
      terrainGuidance: terrainGuidance,
      templateId: templateId,
      blueprintId: blueprintId,
      progressionVariant: progressionVariant,
      regressionVariant: regressionVariant,
      isAssessmentWorkout: isAssessmentWorkout,
      testProtocol: testProtocol,
      notes: [
        ...notes,
        'Sprints in lockerer Einheit: Schnelligkeit ohne harten Tag '
            '(Torvik, Solli & Sandbakk 2021; Anzahl Trainingspraxis).',
      ],
    );
  }
}
