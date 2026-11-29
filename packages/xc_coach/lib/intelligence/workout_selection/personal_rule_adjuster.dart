/// Wendet persönliche Trainingsregeln auf die bereits gewählte Einheit an.
///
/// Die Auswahl (Sportart, Reiz, Familie) bleibt Sache der
/// [DailyDecisionEngine]. Hier wird nur die Dauer verschoben, und zwar so
/// katalogtreu wie möglich:
///
/// 1. Zuerst die passende Stufe derselben Familie (eine echte Variante der
///    Bibliothek, bei Ercolina ein ausführbares Geräteprogramm).
/// 2. Bleibt eine Lücke und hat die Einheit keine feste Gerätestruktur, wird
///    sie im lockeren Teil geschlossen: Bei Dauereinheiten im Hauptteil, bei
///    Intervallen über Ein- und Auslaufen. Die Intervalle selbst bleiben
///    unberührt — eine Regel über Minuten ist keine Regel über Intensität.
///
/// Vorrang siehe [PersonalRuleSet]: Schutz und Zeitfenster stehen über jeder
/// Regel.
library;

import '../../domain/training_plan.dart';
import '../personal_rules/personal_training_rules.dart';
import '../xc_athlete_state/diagnostics_state.dart';
import 'intensity_prescription.dart';
import 'workout_family.dart';
import 'workout_prescription.dart';

class PersonalRuleOutcome {
  const PersonalRuleOutcome({
    required this.prescription,
    required this.evaluation,
    this.reason,
    this.limitations = const [],
  });

  final WorkoutPrescription prescription;
  final PersonalRuleEvaluation evaluation;

  /// Ein Satz für die Begründung, wenn eine Regel gegriffen hat.
  final String? reason;

  /// Was die Regeln verlangt hätten, aber nicht durften oder konnten.
  final List<String> limitations;

  bool get changed =>
      prescription.totalDurationMinutes != evaluation.baseMinutes;
}

class PersonalRuleAdjuster {
  const PersonalRuleAdjuster({
    this.intensityResolver = const IntensityResolver(),
  });

  final IntensityResolver intensityResolver;

  /// Mindestens so lang bleiben Ein- und Auslaufen beim Kürzen.
  static const minWarmupMinutes = 10;
  static const minCooldownMinutes = 5;
  static const minWorkMinutes = 10;

  static const _continuous = {
    WorkoutFamilyType.easyBase,
    WorkoutFamilyType.longEndurance,
    WorkoutFamilyType.activeRecovery,
  };

  PersonalRuleOutcome apply({
    required PersonalRuleSet rules,
    required WorkoutPrescription prescription,
    required CalendarDay day,
    required int availableMinutes,
    required DiagnosticsState diagnostics,
    int? doseCeilingMinutes,
    bool allowIncrease = true,
    WorkoutFamily? family,
  }) {
    final evaluation = rules.evaluate(prescription, day);
    if (evaluation.applied.isEmpty) {
      return PersonalRuleOutcome(
        prescription: prescription,
        evaluation: evaluation,
      );
    }
    final base = evaluation.baseMinutes;
    final limitations = <String>[?evaluation.conflict];
    var target = evaluation.targetMinutes;

    if (target > base && !allowIncrease) {
      limitations.add(
        'Deine Mindestdauer ist heute ausgesetzt: Es gelten '
        'Schutzeinschränkungen, verlängert wird erst wieder ohne sie.',
      );
      target = base;
    }
    if (target > availableMinutes) {
      limitations.add(
        'Deine Regel verlangt $target min, heute stehen nur '
        '$availableMinutes min zur Verfügung.',
      );
      target = availableMinutes < base ? base : availableMinutes;
    }
    if (target > base &&
        doseCeilingMinutes != null &&
        target > doseCeilingMinutes) {
      limitations.add(
        'Die Dauer liegt über der Dosis, die deine bisherigen Einheiten in '
        'dieser Sportart belegen ($doseCeilingMinutes min) — auf deinen '
        'Wunsch. Auf Ermüdung achten.',
      );
    }

    final adjusted = target == base
        ? prescription
        : _reshape(prescription, target, family, diagnostics, limitations);
    final summaries = evaluation.applied.map((r) => r.summary).join('; ');
    final reason = adjusted.totalDurationMinutes == base
        ? null
        : 'Persönliche Regel ($summaries): ${adjusted.totalDurationMinutes} '
              'statt $base min.';
    return PersonalRuleOutcome(
      prescription: adjusted,
      evaluation: evaluation,
      reason: reason,
      limitations: List.unmodifiable(limitations),
    );
  }

  /// XC-UMFANG-4: [prescription] stretched to [target] minutes for the
  /// athlete's own weekly volume – a longer library step, else the rest in
  /// the easy part.
  WorkoutPrescription stretchTo(
    WorkoutPrescription prescription,
    int target, {
    WorkoutFamily? family,
    required DiagnosticsState diagnostics,
  }) => _reshape(
    prescription,
    target,
    family,
    diagnostics,
    <String>[],
    cause: 'an deinen Wochenumfang',
  );

  WorkoutPrescription _reshape(
    WorkoutPrescription original,
    int target,
    WorkoutFamily? family,
    DiagnosticsState diagnostics,
    List<String> limitations, {
    String cause = 'durch deine Regel',
  }) {
    final longer = target > original.totalDurationMinutes;
    var candidate = original;

    // 1. Eine Stufe der Bibliothek, wenn eine näher am Ziel liegt.
    if (family != null && family.allowedVariants.isNotEmpty) {
      final rebuilt = family.buildPrescription(
        availableMinutes: target,
        diagnostics: diagnostics,
        intensityResolver: intensityResolver,
      );
      final total = rebuilt.totalDurationMinutes;
      final better = longer
          ? total > candidate.totalDurationMinutes && total <= target
          : total < candidate.totalDurationMinutes;
      if (better) candidate = rebuilt;
    }

    // 2. Die Restlücke im lockeren Teil.
    final gap = target - candidate.totalDurationMinutes;
    if (gap == 0) return candidate;
    if (candidate.blueprintId != null) {
      limitations.add(
        '«${candidate.title}» ist ein Geräteprogramm mit fester Struktur; '
        'näher an $target min kommt die Bibliothek nicht.',
      );
      return candidate;
    }
    var warmup = candidate.warmupMinutes;
    var work = candidate.workMinutes;
    var cooldown = candidate.cooldownMinutes;
    String change;
    if (_continuous.contains(candidate.family)) {
      final newWork = work + gap;
      work = newWork < minWorkMinutes ? minWorkMinutes : newWork;
      change = 'Hauptteil $work min';
    } else if (gap > 0) {
      cooldown += gap;
      change = '+$gap min locker zum Abschluss';
    } else {
      var cut = -gap;
      final fromCooldown = _take(cooldown - minCooldownMinutes, cut);
      cooldown -= fromCooldown;
      cut -= fromCooldown;
      final fromWarmup = _take(warmup - minWarmupMinutes, cut);
      warmup -= fromWarmup;
      change = 'Einlaufen $warmup min, Auslaufen $cooldown min';
    }
    // Nicht die Summe der Abschnitte: Trabpausen zwischen Intervallen
    // zählen zur Gesamtdauer, aber zu keinem der drei Teile.
    final total =
        candidate.totalDurationMinutes +
        (warmup - candidate.warmupMinutes) +
        (work - candidate.workMinutes) +
        (cooldown - candidate.cooldownMinutes);
    if (total == candidate.totalDurationMinutes) {
      limitations.add(
        'Kürzer als ${candidate.totalDurationMinutes} min geht diese Einheit '
        'nicht, ohne den Hauptteil zu verändern'
        '${candidate.regressionVariant == null ? '' : '; leichter wäre ${candidate.regressionVariant}'}.',
      );
      return candidate;
    }
    if (total != target) {
      limitations.add(
        'Ohne Eingriff in den Hauptteil sind $total statt $target min möglich.',
      );
    }
    final old = candidate.totalDurationMinutes;
    return WorkoutPrescription(
      id: '${candidate.id}_rule${total}m',
      title: candidate.title.replaceAll('$old min', '$total min'),
      modality: candidate.modality,
      family: candidate.family,
      totalDurationMinutes: total,
      warmupMinutes: warmup,
      workMinutes: work,
      cooldownMinutes: cooldown,
      structureDescription:
          '${candidate.structureDescription} Angepasst $cause: '
          '$total min gesamt ($change).',
      workIntensity: candidate.workIntensity,
      recoveryIntensity: candidate.recoveryIntensity,
      intendedStimuli: candidate.intendedStimuli,
      secondaryStimuli: candidate.secondaryStimuli,
      primaryNeedAddressed: candidate.primaryNeedAddressed,
      recoveryCost: candidate.recoveryCost,
      recoveryDemand: candidate.recoveryDemand,
      terrainGuidance: candidate.terrainGuidance,
      templateId: candidate.templateId,
      blueprintId: candidate.blueprintId,
      progressionVariant: candidate.progressionVariant,
      regressionVariant: candidate.regressionVariant,
      isAssessmentWorkout: candidate.isAssessmentWorkout,
      testProtocol: candidate.testProtocol,
      notes: candidate.notes,
    );
  }

  static int _take(int available, int wanted) =>
      available <= 0 ? 0 : (available < wanted ? available : wanted);
}
