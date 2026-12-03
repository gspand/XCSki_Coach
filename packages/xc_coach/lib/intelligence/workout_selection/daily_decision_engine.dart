/// Deterministische Workout-Auswahl- und Coaching-Entscheidungs-Engine (Schritt 5).
///
/// WICHTIGE SPORTWISSENSCHAFTLICHE LEITPLANKEN:
/// - Beantwortet die zentrale Frage: «Was soll der Athlet heute trainieren – und warum?»
/// - Architektur der Pipeline:
///   1. Hard Constraints & Safety Filter (Infekte, Schmerzen, Überlastung)
///   2. User Override Context (Athleten-Vorgaben, Ruhetagswunsch, muskuläre Schwere)
///   3. Feasibility Filter (Zeitbudget heute, Equipment, Umgebung)
///   4. Look-Ahead Scheduling (Verschiebung langer Einheiten auf spätere Zeitfenster)
///   5. Contextual Stimulus Spacing & RecentStimulusContext (Kein starres 48h-Gate;
///      zwei intensive Tage in Folge möglich, wenn Blocktraining aktiv und Evidenz erlaubt)
///   6. Multi-Objective Scoring (Need-Match, Spezifität zum Wettkampfziel, Vorlieben)
///      -> Begründungen ohne interne Fantasiepunkte ("+30 Pkt" gehört nicht in Athletentext!)
///   7. Evidenzbasierte Intensitätsauflösung (Diagnostik-Referenz statt erfundener Zahlen)
///   8. Transparente Begründung, Heute-Karte und lückenloser Rückwärts-Trace.
library;

import 'dart:math' as math;

import '../planning/week_composer.dart';

import '../../domain/training_plan.dart';
import '../../domain/xc_modality.dart';
import '../female_athlete/female_athlete_models.dart';
import '../load/stimulus_models.dart';
import '../training_need/need_types.dart';
import '../training_need/safety_constraint.dart';
import '../training_need/training_need.dart';
import '../training_need/training_need_result.dart';
import '../xc_athlete_state/data_coverage_state.dart';
import '../xc_athlete_state/ski_exposure_state.dart';
import '../xc_athlete_state/xc_athlete_state.dart';
import 'availability_context.dart';
import 'daily_coaching_decision.dart';
import 'ercolina_focus.dart';
import 'intensity_prescription.dart';
import 'objective_recovery.dart';
import 'user_override_context.dart';
import '../training_need/transfer_model.dart';
import 'modality_dose.dart';
import 'personal_rule_adjuster.dart';
import '../personal_rules/personal_training_rules.dart';
import 'workout_candidate.dart';
import 'workout_family.dart';
import 'workout_prescription.dart';

/// Kontextueller Reiz- und Erholungsabstand der jüngsten Trainingseinheiten.
class RecentStimulusContext {
  const RecentStimulusContext({
    required this.hoursSinceVo2,
    required this.hoursSinceThreshold,
    required this.hoursSinceLongEndurance,
    this.lastIntenseModality,
    this.plannedTrainingBlockContext,
    this.perceivedRecovery,
    this.unusualFatigue = false,
  });

  final int hoursSinceVo2;
  final int hoursSinceThreshold;
  final int hoursSinceLongEndurance;
  final XcModality? lastIntenseModality;
  final String? plannedTrainingBlockContext;
  final double? perceivedRecovery;
  final bool unusualFatigue;

  /// Gibt an, ob ein expliziter Trainingsblock aktiv ist.
  bool get hasPlannedTrainingBlock =>
      plannedTrainingBlockContext != null &&
      plannedTrainingBlockContext!.isNotEmpty;

  /// Rückwärtskompatibler Getter.
  bool get allowConsecutiveHardDays => hasPlannedTrainingBlock;
  bool get isBlockTraining => hasPlannedTrainingBlock;

  /// Bewertet kontextuell, ob ein intensiver Folgereiz im aktuellen Belastungs- und Erholungskontext
  /// sportwissenschaftlich sinnvoll und vertretbar ist.
  bool isConsecutiveHardPermissible({
    required StimulusType proposedStimulus,
    required XcModality proposedModality,
    required bool isUpperBodyDominant,
    required bool isLowerBodyDominant,
  }) {
    // Wenn starke Erschöpfung oder hohe vegetative Ermüdung vorliegt, keinen zweiten intensiven Reiz setzen
    if (perceivedRecovery != null && perceivedRecovery! <= 3.0) return false;
    if (unusualFatigue) return false;

    // Positiver Trainingsblock-Kontext (z. B. Blocktraining-Wochenende)
    if (hasPlannedTrainingBlock) return true;

    // Kein lokaler Muskelketten-Überlapp (z. B. gestern Ercolina-Doppelstock Oberkörper, heute Skating Unterkörper)
    final hadUpperBodyLast =
        lastIntenseModality == XcModality.ercolinaDoublePoling;
    if (hadUpperBodyLast &&
        !isUpperBodyDominant &&
        (perceivedRecovery ?? 7.0) >= 6.0) {
      return true;
    }

    // Bei guter Erholung und genügend Reizabstand (> 36 h bei VO2max, > 20 h bei Schwellenbereich)
    final minSpacingHours = proposedStimulus == StimulusType.vo2max ? 36 : 20;
    final relevantHours = proposedStimulus == StimulusType.vo2max
        ? hoursSinceVo2
        : hoursSinceThreshold;
    if (relevantHours >= minSpacingHours && (perceivedRecovery ?? 7.0) >= 6.5) {
      return true;
    }

    return false;
  }
}

class DailyDecisionEngine {
  const DailyDecisionEngine({
    this.intensityResolver = const IntensityResolver(),
    this.doseModel = const ModalityDoseModel(),
    this.transferEvaluator = const TrainingTransferEvaluator(),
  });

  final IntensityResolver intensityResolver;

  /// Bewertet Transfer und Spezifität einer Modalität zum Ziel.
  final TrainingTransferEvaluator transferEvaluator;

  /// Die plausible Dosis je Modalität — eine Stelle, benannt und versioniert.
  final ModalityDoseModel doseModel;

  /// The dose ceiling, lifted to the day's target when the athlete switched
  /// the Steigerungsgrenze off (XC-UMFANG-4) – not under a moderate or
  /// stronger safety constraint (pain, illness).
  static int _doseCeiling(
    int ceiling,
    DayAvailability availability,
    List<SafetyConstraint> constraints, {
    XcModality? modality,
  }) {
    // XC-ERCOLINA-4: the athlete's own Ercolina duration replaces the dose
    // from the history (the coach recommends, the athlete decides).
    if (modality == XcModality.ercolinaDoublePoling &&
        availability.ercolinaMinutes != null &&
        !constraints.any(
          (c) => c.severity >= SafetyConstraintSeverity.moderate,
        )) {
      return availability.ercolinaMinutes!;
    }
    final target = availability.targetMinutes;
    // XC-ERCOLINA-3: the Ercolina dose holds even with the athlete's own
    // volume. It grows in planned steps (30, 35 … 55 min), and the week
    // plan shows it. On a new phone without history the trainer day became
    // the 105-min E7 programme (gate, 30.11.2026).
    if (modality == XcModality.ercolinaDoublePoling ||
        !availability.doseFollowsTarget ||
        target == null ||
        target <= ceiling ||
        constraints.any(
          (c) => c.severity >= SafetyConstraintSeverity.moderate,
        )) {
      return ceiling;
    }
    return target;
  }

  /// [ceiling], or the athlete's own Ercolina duration (XC-ERCOLINA-4).
  static int _ownErcolina(
    int ceiling,
    XcModality modality,
    DayAvailability availability,
  ) => modality == XcModality.ercolinaDoublePoling
      ? availability.ercolinaMinutes ?? ceiling
      : ceiling;

  /// Die plausible Obergrenze dieser Modalität in Minuten.
  ///
  /// Hier stand eine Lauf-Sonderlogik mit den Faktoren 1,25 und 1,4 und einem
  /// Rückgabewert von 360 Minuten für *jede* andere Modalität. Beides ist in
  /// [ModalityDoseModel] zusammengefasst, das alle Modalitäten gleich
  /// behandelt und fehlende Daten nicht großzügiger macht als bekannte
  /// geringe Exposition.
  int computeMaxSafeModalityMinutes(
    XcModality modality,
    SkiModalityExposure exposure,
    DataCoverageState dataCoverage,
  ) => doseModel
      .doseFor(modality: modality, exposure: exposure, coverage: dataCoverage)
      .ceilingMinutes;

  /// XC-SPEZ-1: imitation on foot (Skigang, Sprunggang with poles).
  static bool isImitation(WorkoutPrescription p) =>
      p.id.startsWith('fam_run_skiwalk');

  /// The margin by which imitation beats the plain run of the same need.
  static const imitationPoints = 0.5;

  /// XC-RENNTECHNIK-1: skating or classic of a ski modality, null for
  /// anything else.
  static bool? isClassicTechnique(XcModality? m) => switch (m) {
    XcModality.skiClassic || XcModality.rollerSkiClassic => true,
    XcModality.skiSkating || XcModality.rollerSkiSkating => false,
    _ => null,
  };

  /// Race pace is practised in the race technique of the goal; without a
  /// goal technique every technique fits.
  static bool sameTechnique(XcModality session, XcModality? goal) {
    final want = isClassicTechnique(goal);
    return want == null || isClassicTechnique(session) == want;
  }

  /// XC-SCHAERFE-1: short intervals (30/15) for the last weeks before the
  /// race.
  static bool isSharpening(String familyOrPrescriptionId) =>
      familyOrPrescriptionId.contains('_vo2short');

  /// Days before the race from which short intervals replace the long
  /// VO₂max form: the last five weeks, until five days before.
  static const sharpeningDays = 35;

  /// Art einer Einheit für die Abwechslungsregel XC-WOCHE-2. Lockere
  /// Grundlage, Langzeitausdauer und Regeneration dürfen sich wiederholen.
  /// Calm Doppelstock-Grundlage on the Ercolina (E4, E6) counts as
  /// Grundlage: for an athlete whose weekdays only allow the Ercolina, the
  /// third easy Ercolina day of a week became the 25-min technique unit
  /// (Release-Gate, 30.11.2026).
  static String? kindOf(WorkoutPrescription p) => switch (p.family) {
    WorkoutFamilyType.easyBase ||
    WorkoutFamilyType.longEndurance ||
    WorkoutFamilyType.activeRecovery => null,
    WorkoutFamilyType.doublePolingSpecific
        when p.primaryNeedAddressed == TrainingNeedType.doublePolingEndurance =>
      null,
    _ => '${p.family.name}/${p.primaryNeedAddressed.name}',
  };

  DailyCoachingDecision decide({
    required XCAthleteState state,
    required TrainingNeedResult needResult,
    required DayAvailability availability,
    DayLookAheadContext? lookAhead,
    UserOverrideContext? userOverride,
    FemaleAthleteContext? femaleContext,
    PlannedWorkout? plannedWorkout,
    ObjectiveRecoveryContext? objectiveRecovery,
    PersonalRuleSet personalRules = PersonalRuleSet.empty,
    String? intensityBlockReason,
    String? longBlockReason,
    Set<String> repeatBlockedKinds = const {},
    String? repeatBlockReason,
    Set<WorkoutFamilyType>? slotFamilies,
    bool slotWantsHard = false,
    String? slotReason,
  }) {
    final asOf = state.asOf;
    final athleteId = state.athleteId;
    final safetyConstraints = List<SafetyConstraint>.from(
      needResult.safetyConstraints,
    );
    final dataLimitations = <String>[
      if (availability.assumption != null) availability.assumption!,
    ];
    final backwardTrace = <String, String>{};
    final rejectedAlternatives = <RejectedAlternative>[];
    final recoveryStatus =
        objectiveRecovery?.status ?? ObjectiveRecoveryStatus.unknown;
    if (objectiveRecovery != null) {
      backwardTrace['Erholung objektiv'] = objectiveRecovery.explanation;
    }

    // Effektives Zeitbudget unter Berücksichtigung von User Override
    final effectiveAvailableMinutes =
        (userOverride?.maxAvailableMinutes != null &&
            userOverride!.maxAvailableMinutes! < availability.availableMinutes)
        ? userOverride.maxAvailableMinutes!
        : availability.availableMinutes;

    // -------------------------------------------------------------------------
    // 0. DATENLIMITIERUNGEN & TRANSPARENZ
    // -------------------------------------------------------------------------
    var decisionConfidence = NeedConfidence.high;
    if (state.dataCoverage.unknownDays28d > 3) {
      decisionConfidence = state.dataCoverage.unknownDays28d > 5
          ? NeedConfidence.moderate
          : NeedConfidence.high;
      dataLimitations.add(
        'Datenabdeckung der letzten 28 Tage unvollständig (${state.dataCoverage.unknownDays28d} Tage ohne Synchronisation). Trainingsentscheidung basiert auf beobachteter Historie; es werden keine phantomhaften Trainingsdefizite angenommen.',
      );
    }
    if (!state.diagnostics.hasCurrentSkatingDiagnostics &&
        (state.goal?.modality == XcModality.skiSkating ||
            availability.hasSnow)) {
      dataLimitations.add(
        'Keine sportspezifische Skating-Schwelle gemessen; Intensitäten werden qualitativ über RPE, Sprechtest und % HRmax gesteuert.',
      );
    }

    // Subjektiver Schlafkontext als Information, NICHT als pauschales Sicherheits-Gate
    if (state.subjectiveReadiness.sleepQuality != null &&
        state.subjectiveReadiness.sleepQuality! <= 3.0) {
      dataLimitations.add(
        'Athlet berichtet über schlechte Schlafqualität (${state.subjectiveReadiness.sleepQuality!.toStringAsFixed(1)}/10). Intensitätssteuerung und Tagesform aufmerksam beobachten.',
      );
    }

    // Modalitätsspezifische Exposition (Laufen): Hinweis auf dünne oder fehlende Historie
    final runExposure = state.skiExposure.exposureOf(XcModality.running);
    if (runExposure.sessionCount90d <= 3 &&
        availability.isModalityFeasible(XcModality.running)) {
      if (runExposure.sessionCount90d == 0) {
        dataLimitations.add(
          'Keine Laufhistorie in den letzten 90 Tagen vorhanden. Zur Vermeidung von Überlastungsschäden der Sehnen und Gelenke wird die maximale Laufdauer strikt limitiert.',
        );
      } else {
        dataLimitations.add(
          'Sehr geringe Laufexposition (${runExposure.sessionCount90d} Einheiten in 90 Tagen). Laufdauer wird orthopädisch konservativ dosiert.',
        );
      }
    }

    // -------------------------------------------------------------------------
    // 1. HARD SAFETY CONSTRAINTS & INFEKTSCHUTZ (STÄRKER ALS JEDER PLAN)
    // -------------------------------------------------------------------------
    final severeConstraints = safetyConstraints
        .where((c) => c.severity >= SafetyConstraintSeverity.severe)
        .toList();
    if (state.subjectiveReadiness.hasIllnessSymptoms ||
        severeConstraints.isNotEmpty) {
      backwardTrace['Regel'] =
          'XC-SCHUTZ-1 · Vorrang einer gemeldeten Einschränkung (Produktregel)';
      final symptomList = state.subjectiveReadiness.illnessSymptoms.join(', ');
      final reason = symptomList.isNotEmpty
          ? 'Athlet berichtet über Infekt-/Krankheitssymptome ($symptomList). Körperliche Ruhe hat absolute Priorität zum Schutz vor myokardialen und systemischen Risiken.'
          : (severeConstraints.first.reason);

      backwardTrace['decision'] =
          'RestDay -> Ursache: Severe Safety Constraint -> $reason';

      return DailyCoachingDecision(
        decisionDate: asOf,
        athleteId: athleteId,
        actionType: CoachingActionType.restDay,
        coachingReason: reason,
        safetyConstraintsApplied: safetyConstraints,
        dataLimitations: dataLimitations,
        confidence: NeedConfidence.high,
        backwardTrace: backwardTrace,
      );
    }

    // -------------------------------------------------------------------------
    // 1b. AKUTE SCHWERE ZYKLUSSYMPTOME (STÄRKER ALS JEDER PLAN)
    // -------------------------------------------------------------------------
    final activeSymptoms = femaleContext?.isTrackingActive == true
        ? femaleContext?.todaysSymptoms
        : null;
    if (activeSymptoms != null && activeSymptoms.isSevere) {
      backwardTrace['Regel'] =
          'XC-SYMPTOM-1 · Heute gemeldete Beschwerden (vorsorgliche Produktregel)';
      final symptomDesc = activeSymptoms.describeActiveSymptoms().join(', ');
      final reason =
          'Akute ausgeprägte Beschwerden gemeldet ($symptomDesc). Zum Schutz des Körpers steht Erholung an erster Stelle.';
      backwardTrace['decision'] =
          'RestDay -> Ursache: Akute schwere Symptome -> $symptomDesc';

      final symptomConstraint = SafetyConstraint(
        id: 'safety_severe_cycle_symptoms',
        severity: SafetyConstraintSeverity.severe,
        reason: 'Akute schwere Zyklus-Symptome: $symptomDesc',
        evidence:
            'Selbstauskunft Athletin am ${asOf.toIso8601String().split('T').first}',
      );

      return DailyCoachingDecision(
        decisionDate: asOf,
        athleteId: athleteId,
        actionType: CoachingActionType.restDay,
        coachingReason: reason,
        safetyConstraintsApplied: [...safetyConstraints, symptomConstraint],
        dataLimitations: dataLimitations,
        confidence: NeedConfidence.high,
        backwardTrace: backwardTrace,
      );
    }

    // -------------------------------------------------------------------------
    // 2. USER OVERRIDE: ERZWUNGENER RUHETAG
    // -------------------------------------------------------------------------
    if (userOverride != null && userOverride.forcedRestDay) {
      backwardTrace['Regel'] = 'XC-RUHE-1 · Persönlicher Ruhetagswunsch';
      backwardTrace['decision'] =
          'RestDay -> Ursache: User Override (Athlet wünscht Ruhetag)';
      return DailyCoachingDecision(
        decisionDate: asOf,
        athleteId: athleteId,
        actionType: CoachingActionType.restDay,
        coachingReason:
            'Vom Athleten erbetener Ruhetag. Regeneration und Entspannung stehen heute im Vordergrund.',
        safetyConstraintsApplied: safetyConstraints,
        dataLimitations: dataLimitations,
        confidence: NeedConfidence.high,
        backwardTrace: backwardTrace,
      );
    }

    // -------------------------------------------------------------------------
    // 3. RECOVERY NEED (AKUTE ERSCHÖPFUNG / ÜBERLASTUNGSSCHUTZ)
    //    WICHTIG: Schlechter Schlaf allein ist kein Trainingsverbot, sondern Evidence
    //    im Verbund mit Erschöpfung oder hoher Vorbelastung!
    // -------------------------------------------------------------------------
    final hasCriticalRecovery = needResult.immediateOpportunities.any(
      (n) =>
          n.type == TrainingNeedType.recovery &&
          n.priority >= NeedPriority.high,
    );
    final isSeverelyFatigued =
        (state.subjectiveReadiness.perceivedRecovery != null &&
            state.subjectiveReadiness.perceivedRecovery! <= 3.0 &&
            state.subjectiveReadiness.unusualFatigue == true) ||
        (state.subjectiveReadiness.perceivedRecovery != null &&
            state.subjectiveReadiness.perceivedRecovery! <= 2.0) ||
        (activeSymptoms != null &&
            activeSymptoms.hasRelevantSymptoms &&
            (activeSymptoms.energyLevel != null &&
                activeSymptoms.energyLevel! <= 3.0));

    final objectiveSevere = recoveryStatus == ObjectiveRecoveryStatus.severe;

    if (hasCriticalRecovery || isSeverelyFatigued || objectiveSevere) {
      backwardTrace['Regel'] =
          objectiveSevere && !hasCriticalRecovery && !isSeverelyFatigued
          ? 'XC-ERHOLUNG-2 · Objektive Erholungssignale unter der persönlichen Basis (Praxisheuristik)'
          : 'XC-ERHOLUNG-1 · Zeitfenster und subjektive Erholung (Trainerheuristik)';
      final recNeed = needResult.immediateOpportunities.firstWhere(
        (n) => n.type == TrainingNeedType.recovery,
        orElse: () => TrainingNeed(
          id: 'need_rec_adhoc',
          type: TrainingNeedType.recovery,
          category: NeedCategory.immediateOpportunity,
          priority: NeedPriority.high,
          reasons: [
            if (objectiveSevere)
              'Deutlich unter der persönlichen Basis: ${objectiveRecovery!.flagged.map((s) => s.summary).join(', ')}'
            else
              'Subjektive Erschöpfung oder hohe Vorbelastung',
          ],
          confidence: NeedConfidence.high,
        ),
      );
      final recoveryReason = objectiveSevere
          ? 'Deine Erholungswerte der letzten Nacht liegen deutlich unter deiner Basis '
                '(${objectiveRecovery!.flagged.map((s) => s.summary).join(', ')}).'
          : 'Hohe Vorbelastung oder verminderte Erholung gemeldet.';

      final canActiveRec =
          effectiveAvailableMinutes >= 20 &&
          !state.subjectiveReadiness.hasPainSymptoms;
      if (canActiveRec) {
        final recPrescription = WorkoutFamily.standardFamilies
            .firstWhere((f) => f.type == WorkoutFamilyType.activeRecovery)
            .buildPrescription(
              availableMinutes: effectiveAvailableMinutes.clamp(20, 35),
              diagnostics: state.diagnostics,
              intensityResolver: intensityResolver,
            );

        backwardTrace['decision'] =
            'ActiveRecovery -> Bedarf: ${recNeed.type.label} -> Evidenz: ${recNeed.reasons.join("; ")}';

        return DailyCoachingDecision(
          decisionDate: asOf,
          athleteId: athleteId,
          actionType: CoachingActionType.activeRecovery,
          prescribedWorkout: recPrescription,
          primaryNeed: recNeed,
          coachingReason:
              '$recoveryReason Der Coach schlägt für heute aktive Erholung vor.',
          safetyConstraintsApplied: safetyConstraints,
          dataLimitations: dataLimitations,
          confidence: decisionConfidence,
          backwardTrace: backwardTrace,
        );
      } else {
        backwardTrace['decision'] =
            'RestDay -> Bedarf: ${recNeed.type.label} -> Evidenz: ${recNeed.reasons.join("; ")}';

        return DailyCoachingDecision(
          decisionDate: asOf,
          athleteId: athleteId,
          actionType: CoachingActionType.restDay,
          coachingReason:
              '$recoveryReason Der Coach schlägt für heute einen Ruhetag vor.',
          primaryNeed: recNeed,
          safetyConstraintsApplied: safetyConstraints,
          dataLimitations: dataLimitations,
          confidence: decisionConfidence,
          backwardTrace: backwardTrace,
        );
      }
    }

    // -------------------------------------------------------------------------
    // 4. CANDIDATE GENERATION AUS ERLAUBTEN VARIANTEN
    // -------------------------------------------------------------------------
    final candidates = <WorkoutCandidate>[];

    // Renntempo gehört in die wettkampfspezifische Phase: die letzten acht
    // Wochen vor dem Rennen, nicht in die Woche direkt davor (Konzept,
    // Abschnitt 4; Trainingspraxis).
    final daysToRace = state.goal?.daysUntilGoal(asOf: asOf);
    final racePaceWindow =
        daysToRace != null && daysToRace >= 5 && daysToRace <= 56;
    for (final family in WorkoutFamily.standardFamilies) {
      if (family.type == WorkoutFamilyType.activeRecovery) continue;
      if (family.primaryStimulus == StimulusType.raceSpecific &&
          (!racePaceWindow ||
              !sameTechnique(family.modality, state.goal?.modality))) {
        continue;
      }
      if (isSharpening(family.id) &&
          (daysToRace == null ||
              daysToRace < 5 ||
              daysToRace > sharpeningDays)) {
        continue;
      }

      // Zwei getrennte Obergrenzen: wie viel Zeit da ist, und was diese
      // Modalitaet fuer diesen Athleten derzeit hergibt. Beide sind Grenzen,
      // keine Ziele — die Variante waehlt die Familie innerhalb davon.
      final dose = doseModel.doseFor(
        modality: family.modality,
        exposure: state.skiExposure.exposureOf(family.modality),
        coverage: state.dataCoverage,
      );

      final cap = availability.minuteCaps[family.modality];
      final available = cap != null && cap < effectiveAvailableMinutes
          ? cap
          : effectiveAvailableMinutes;
      // XC-FOLGE-1: the dose is the whole session, warm-up and cool-down
      // of intervals included.
      final ceiling = _doseCeiling(
        dose.ceilingMinutes,
        availability,
        safetyConstraints,
        modality: family.modality,
      );
      // XC-SCHWELLE-2: the scaled threshold only where no device programme
      // fits the dose.
      if (family.id == WorkoutFamily.scaledErcolinaThresholdFamilyId &&
          math.min(available, ceiling) >=
              WorkoutFamily.ercolinaShortestThresholdProgramme) {
        continue;
      }
      final prescription = family.buildPrescription(
        availableMinutes: available,
        doseCeilingMinutes: ceiling,
        targetMinutes: availability.targetMinutes,
        diagnostics: state.diagnostics,
        intensityResolver: intensityResolver,
        minMinutes: ModalityDoseModel.isSnow(family.modality)
            ? availability.snowMinimumMinutes
            : 0,
      );

      candidates.add(
        WorkoutCandidate(
          prescription: prescription,
          origin: CandidateOrigin.workoutFamily,
        ),
      );
    }

    // -------------------------------------------------------------------------
    // 5. FILTERSTUFE A: SICHERHEITSEINSCHRÄNKUNGEN & LOKALE ERMÜDUNG (OVERRIDE / PAIN)
    // -------------------------------------------------------------------------
    final painSymptoms = state.subjectiveReadiness.painSymptoms
        .map((s) => s.toLowerCase())
        .toList();
    final hasUpperBodyPain = painSymptoms.any(
      (p) =>
          p.contains('trizeps') ||
          p.contains('schulter') ||
          p.contains('arm') ||
          p.contains('ellenbogen') ||
          p.contains('latissimus') ||
          p.contains('brust'),
    );
    final hasLowerBodyPain = painSymptoms.any(
      (p) =>
          p.contains('knie') ||
          p.contains('achilles') ||
          p.contains('schienbein') ||
          p.contains('sprunggelenk') ||
          p.contains('quadrizeps') ||
          p.contains('oberschenkel') ||
          p.contains('wade') ||
          p.contains('bein') ||
          p.contains('doms') ||
          p.contains('muskelkater'),
    );

    final heavyArms = userOverride?.heavyArms ?? false;
    final heavyLegs = userOverride?.heavyLegs ?? false;

    for (final candidate in candidates) {
      final fam = WorkoutFamily.standardFamilies.firstWhere(
        (f) =>
            f.type == candidate.prescription.family &&
            f.modality == candidate.prescription.modality,
        orElse: () => WorkoutFamily.standardFamilies.first,
      );

      if ((hasUpperBodyPain || heavyArms) &&
          (candidate.prescription.modality == XcModality.ercolinaDoublePoling ||
              fam.isUpperBodyDominant)) {
        final reason = hasUpperBodyPain
            ? 'Akute Beschwerden im Oberkörper/Armbereich (${state.subjectiveReadiness.painSymptoms.join(", ")}) schließen Doppelstock- und Zuggerätbelastung heute aus.'
            : 'Vom Athleten gemeldete starke muskuläre Ermüdung im Oberkörper schließt Ercolina-Belastung heute aus.';
        candidate.reject(stage: RejectionStage.safetyFilter, reason: reason);
      } else if ((hasLowerBodyPain || heavyLegs) &&
          (candidate.prescription.modality == XcModality.skiSkating ||
              candidate.prescription.modality == XcModality.skiClassic ||
              candidate.prescription.modality == XcModality.running)) {
        final reason = hasLowerBodyPain
            ? 'Akute Beschwerden in der unteren Extremität (${state.subjectiveReadiness.painSymptoms.join(", ")}) schließen Skating und Laufen heute aus.'
            : 'Vom Athleten gemeldete muskuläre Ermüdung in den Beinen schließt Skating und Laufen heute aus.';
        candidate.reject(stage: RejectionStage.safetyFilter, reason: reason);
      }
    }

    // -------------------------------------------------------------------------
    // 6. FILTERSTUFE B: LOOK-AHEAD SCHEDULING (VERSCHIEBUNG LANGER EINHEITEN)
    // -------------------------------------------------------------------------
    final hasLongEnduranceNeed = needResult.developmentNeeds.any(
      (n) => n.type == TrainingNeedType.longEndurance,
    );
    final isShortDay = effectiveAvailableMinutes < 90;
    final hasUpcomingLongDay =
        lookAhead != null && lookAhead.hasUpcomingLongWindow(120);

    if (hasLongEnduranceNeed && isShortDay && hasUpcomingLongDay) {
      final nextLongDay = lookAhead.findNextLongWindow(120);
      final nextDayDesc = nextLongDay != null
          ? 'in ${nextLongDay.availableMinutes} min Zeitfenster'
          : 'am Wochenende';

      for (final candidate in candidates.where((c) => !c.isRejected)) {
        if (candidate.prescription.family == WorkoutFamilyType.longEndurance ||
            candidate.prescription.primaryNeedAddressed ==
                TrainingNeedType.longEndurance) {
          candidate.reject(
            stage: RejectionStage.lookAheadDeferred,
            reason:
                'Lange Ausdauereinheit heute auf Grund des kurzen Zeitfensters ($effectiveAvailableMinutes min) verschoben; wird für ein größeres Zeitfenster ($nextDayDesc) reserviert.',
          );
        }
      }
    }

    // -------------------------------------------------------------------------
    // 7. FILTERSTUFE C: MACHBARKEIT (ZEITBUDGET, EQUIPMENT, UMGEBUNG, USER EXCLUSION)
    // -------------------------------------------------------------------------
    for (final candidate in candidates.where((c) => !c.isRejected)) {
      final p = candidate.prescription;

      // 7.1 Vom User explizit ausgeschlossene Modalität
      if (userOverride != null &&
          userOverride.excludedModalities.contains(p.modality)) {
        candidate.reject(
          stage: RejectionStage.feasibilityFilter,
          reason:
              'Modalität ${p.modality.label} heute vom Athleten explizit ausgeschlossen.',
        );
        continue;
      }

      // 7.2 Machbarkeit von Modalität und Equipment
      if (!availability.isModalityFeasible(p.modality)) {
        candidate.reject(
          stage: RejectionStage.feasibilityFilter,
          reason:
              'Modalität ${p.modality.label} heute mangels Schnee, Equipment oder Umgebung nicht machbar.',
        );
        continue;
      }

      // 7.3 Zeitbudget
      if (p.totalDurationMinutes > effectiveAvailableMinutes) {
        candidate.reject(
          stage: RejectionStage.feasibilityFilter,
          reason: ModalityDoseModel.isSnow(p.modality)
              ? 'Auf Schnee mindestens ${availability.snowMinimumMinutes} min, damit sich die Anfahrt lohnt; heute stehen nur $effectiveAvailableMinutes min zur Verfügung.'
              : 'Erfordert ${p.totalDurationMinutes} min, heute stehen jedoch nur $effectiveAvailableMinutes min zur Verfügung.',
        );
        continue;
      }
      if (ModalityDoseModel.isSnow(p.modality) &&
          p.totalDurationMinutes < availability.snowMinimumMinutes) {
        candidate.reject(
          stage: RejectionStage.feasibilityFilter,
          reason:
              'Auf Schnee mindestens ${availability.snowMinimumMinutes} min, '
              'damit sich die Anfahrt lohnt.',
        );
        continue;
      }
      final personalCap = availability.minuteCaps[p.modality];
      if (personalCap != null && p.totalDurationMinutes > personalCap) {
        candidate.reject(
          stage: RejectionStage.feasibilityFilter,
          reason:
              'Erfordert ${p.totalDurationMinutes} min ${p.modality.label}; deine persönliche Obergrenze dafür ist $personalCap min.',
        );
        continue;
      }
    }

    // -------------------------------------------------------------------------
    // 7b. FILTERSTUFE C2: MODALITÄTSSPEZIFISCHE EXPOSITION & BELASTUNGSTOLERANZ
    // -------------------------------------------------------------------------
    for (final candidate in candidates.where((c) => !c.isRejected)) {
      final p = candidate.prescription;
      // Die plausible Dosis begrenzt, **wie weit über die kleinste Einheit
      // hinaus** gegangen wird — sie verbietet nicht die kleinste Einheit
      // selbst.
      //
      // Ohne diese Unterscheidung verwarf dieser Filter eine
      // Fünfundvierzig-Minuten-Intervalleinheit, weil die Dauertoleranz bei
      // vierzig Minuten lag: fünf Minuten, und das Produkt bietet nichts
      // Kürzeres dieser Art an. Eine Einheit abzulehnen, die die Bibliothek
      // als kleinste Form dieses Reizes kennt, heisst, einen Reiz
      // unerreichbar zu machen — das ist keine Dosisentscheidung, sondern
      // ein Loch im Angebot. Die Dauertoleranz beschreibt lange Arbeit, nicht
      // die Struktur eines Intervalls.
      final maxSafe = _doseCeiling(
        _ceilingForPrescription(p, state),
        availability,
        safetyConstraints,
        modality: p.modality,
      );
      // Bei Intervallen ist ein Teil der Gesamtdauer lockeres Ein- und
      // Ausfahren. Bis zu 15 min davon gelten nicht als belegte Dauerarbeit.
      final isInterval =
          const {
            WorkoutFamilyType.thresholdIntervals,
            WorkoutFamilyType.vo2maxIntervals,
            WorkoutFamilyType.speedNeuromuscular,
          }.contains(p.family) ||
          (p.family == WorkoutFamilyType.doublePolingSpecific &&
              p.intendedStimuli.any(
                (s) =>
                    s == StimulusType.vo2max ||
                    s == StimulusType.threshold ||
                    s == StimulusType.doublePolingPower ||
                    s == StimulusType.muscularEndurance,
              ) &&
              !p.intendedStimuli.contains(StimulusType.aerobicBase));
      // XC-ERCOLINA-4: on the Ercolina the dose is the whole session, warm-up
      // included (Jan, 1.12.2026: «als grenze 50 min und heute sagt er 1h»).
      final allowed = isInterval && !p.modality.isErcolina
          ? maxSafe + 15
          : maxSafe;

      if (p.totalDurationMinutes > allowed) {
        final exp = state.skiExposure.exposureOf(p.modality);
        final reason =
            '${p.totalDurationMinutes} min ${p.modality.label} liegen über dem, '
            'was deine Trainingsblöcke der letzten 90 Tage belegen '
            '(längster ${exp.longestMinutes90d} min, wiederholt belegt bis '
            '$maxSafe min). Die Dauer wird schrittweise gesteigert.';
        candidate.reject(
          stage: RejectionStage.exposureTolerance,
          reason: reason,
        );
      }
    }

    // -------------------------------------------------------------------------
    // 8. FILTERSTUFE D: RECENT STIMULUS CONTEXT & KONTEXTUELLE REIZSPATIERUNG
    //    (KEIN STARRES 48-H-GATE: BLOCKTRAINING ODER UNTERSCHIEDLICHE MUSKELKETTEN ERLAUBT)
    // -------------------------------------------------------------------------
    final lastVo2 =
        state.stimulusHistory.entries[StimulusType.vo2max]?.lastObservedAt;
    final hoursSinceVo2 = lastVo2 != null
        ? asOf.difference(lastVo2).inHours
        : 999;

    final lastThresh =
        state.stimulusHistory.entries[StimulusType.threshold]?.lastObservedAt;
    final hoursSinceThresh = lastThresh != null
        ? asOf.difference(lastThresh).inHours
        : 999;

    final lastLong = state
        .stimulusHistory
        .entries[StimulusType.fatigueResistance]
        ?.lastObservedAt;
    final hoursSinceLong = lastLong != null
        ? asOf.difference(lastLong).inHours
        : 999;

    final mostRecentIntenseType =
        lastVo2 != null && (lastThresh == null || lastVo2.isAfter(lastThresh))
        ? StimulusType.vo2max
        : StimulusType.threshold;
    final lastIntenseModality =
        state.stimulusHistory.entries[mostRecentIntenseType]?.sourceModality;

    final stimulusContext = RecentStimulusContext(
      hoursSinceVo2: hoursSinceVo2,
      hoursSinceThreshold: hoursSinceThresh,
      hoursSinceLongEndurance: hoursSinceLong,
      lastIntenseModality: lastIntenseModality,
      plannedTrainingBlockContext:
          userOverride?.plannedTrainingBlockContext ??
          (userOverride?.hasPlannedTrainingBlock == true
              ? 'Explicit planned training block'
              : null),
      perceivedRecovery: state.subjectiveReadiness.perceivedRecovery,
      unusualFatigue: state.subjectiveReadiness.unusualFatigue == true,
    );

    for (final candidate in candidates.where((c) => !c.isRejected)) {
      final p = candidate.prescription;
      final fam = WorkoutFamily.standardFamilies.firstWhere(
        (f) =>
            f.type == candidate.prescription.family &&
            f.modality == candidate.prescription.modality,
        orElse: () => WorkoutFamily.standardFamilies.first,
      );

      if (p.intendedStimuli.contains(StimulusType.vo2max) &&
          hoursSinceVo2 < 48) {
        final isPermissible = stimulusContext.isConsecutiveHardPermissible(
          proposedStimulus: StimulusType.vo2max,
          proposedModality: p.modality,
          isUpperBodyDominant: fam.isUpperBodyDominant,
          isLowerBodyDominant: fam.isLowerBodyDominant,
        );
        if (!isPermissible) {
          candidate.reject(
            stage: RejectionStage.recoveryContext,
            reason:
                'Letzter VO2max-Reiz vor < 48 h ($hoursSinceVo2 h her). Ausreichend Erholung zur kardiovaskulären Superkompensation einhalten.',
          );
        }
      } else if (p.intendedStimuli.contains(StimulusType.threshold) &&
          hoursSinceThresh < 24) {
        final isPermissible = stimulusContext.isConsecutiveHardPermissible(
          proposedStimulus: StimulusType.threshold,
          proposedModality: p.modality,
          isUpperBodyDominant: fam.isUpperBodyDominant,
          isLowerBodyDominant: fam.isLowerBodyDominant,
        );
        if (!isPermissible) {
          candidate.reject(
            stage: RejectionStage.recoveryContext,
            reason:
                'Schwellenreiz vor < 24 h ($hoursSinceThresh h her) absolviert. Ohne Blocktraining-Vorgabe wird ein zweiter harter Reiz zur Vermeidung von Überlastung vermieden.',
          );
        }
      }
    }

    // XC-ERHOLUNG-2: erhöhte objektive Belastung erlaubt lockeres Training,
    // aber keinen intensiven Reiz. Dieselbe Sperre setzt die Wochenplanung,
    // um Reizabstände über mehrere Tage einzuhalten.
    final blockReasons = <String>[
      if (recoveryStatus == ObjectiveRecoveryStatus.strained)
        'Erholungswerte der letzten Nacht unter deiner Basis '
            '(${objectiveRecovery!.flagged.map((s) => s.summary).join(', ')}). Heute kein intensiver Reiz.',
      ?intensityBlockReason,
    ];
    if (recoveryStatus == ObjectiveRecoveryStatus.strained) {
      backwardTrace['Regel XC-ERHOLUNG-2'] =
          'Erhöhte objektive Belastung: ${objectiveRecovery!.flagged.map((s) => s.summary).join(', ')}';
    }
    if (intensityBlockReason != null) {
      backwardTrace['Wochenplanung'] = intensityBlockReason;
    }
    if (longBlockReason != null) {
      backwardTrace['Wochenplanung lang'] = longBlockReason;
      for (final candidate in candidates.where((c) => !c.isRejected)) {
        // Long = two hours or more, as in the week planning.
        if (candidate.prescription.family == WorkoutFamilyType.longEndurance &&
            candidate.prescription.totalDurationMinutes >= 120) {
          candidate.reject(
            stage: RejectionStage.recoveryContext,
            reason: longBlockReason,
          );
        }
      }
    }
    if (repeatBlockedKinds.isNotEmpty) {
      backwardTrace['Wochenplanung Abwechslung'] =
          repeatBlockReason ?? 'Gleiche Einheit zu oft in dieser Woche.';
      for (final candidate in candidates.where((c) => !c.isRejected)) {
        if (repeatBlockedKinds.contains(kindOf(candidate.prescription))) {
          candidate.reject(
            stage: RejectionStage.recoveryContext,
            reason:
                repeatBlockReason ?? 'Gleiche Einheit zu oft in dieser Woche.',
          );
        }
      }
    }
    if (blockReasons.isNotEmpty) {
      for (final candidate in candidates.where((c) => !c.isRejected)) {
        final stimuli = candidate.prescription.intendedStimuli;
        if (stimuli.contains(StimulusType.vo2max) ||
            stimuli.contains(StimulusType.threshold) ||
            stimuli.contains(StimulusType.speedNeuromuscular) ||
            stimuli.contains(StimulusType.raceSpecific)) {
          candidate.reject(
            stage: RejectionStage.recoveryContext,
            reason: blockReasons.join(' '),
          );
        }
      }
    }

    // Kein harter Reiz ohne begründeten Bedarf dieses Typs. Ohne Ziel oder
    // bei unbekannter Belastung entsteht sonst Intensität allein aus der
    // Spezifitätswertung.
    final justified = {
      for (final n in [
        ...needResult.developmentNeeds,
        ...needResult.maintenanceNeeds,
        ...needResult.immediateOpportunities,
      ])
        n.type,
      ?userOverride?.focusNeed,
    };
    // Ein ausdrücklich geplanter Plantag ist eine bewusste Vorgabe.
    for (final candidate in candidates.where(
      (c) => !c.isRejected && plannedWorkout == null && !slotWantsHard,
    )) {
      final p = candidate.prescription;
      // Dieselbe Definition von «intensiv» wie die Wochenplanung (CoachDay).
      final hard = p.intendedStimuli.any(
        (s) =>
            s == StimulusType.vo2max ||
            s == StimulusType.threshold ||
            s == StimulusType.raceSpecific ||
            s == StimulusType.speedNeuromuscular ||
            s == StimulusType.doublePolingPower,
      );
      if (hard && !justified.contains(p.primaryNeedAddressed)) {
        candidate.reject(
          stage: RejectionStage.lowerNeedPriority,
          reason:
              'Kein belegter Bedarf für ${p.primaryNeedAddressed.label}; '
              'ein harter Reiz braucht eine Begründung aus Ziel und Daten.',
        );
      }
    }

    // XC-PLAN-2: Der Wochenplan gibt den Platz des Tages vor (locker, lang,
    // Schwelle, VO₂max). Die Engine wählt die Einheit innerhalb dieses
    // Platzes. Passt keine machbare Einheit (Dosis, Zeit, Sportart), bleibt
    // die freie Wahl – das steht in der Spur.
    if (slotFamilies != null) {
      final open = candidates.where((c) => !c.isRejected).toList();
      bool hard(WorkoutCandidate c) => c.prescription.intendedStimuli.any(
        (s) =>
            s == StimulusType.vo2max ||
            s == StimulusType.threshold ||
            s == StimulusType.raceSpecific ||
            s == StimulusType.doublePolingPower,
      );
      final fitting = [
        for (final c in open)
          if (slotFamilies.contains(c.prescription.family) &&
              hard(c) == slotWantsHard)
            c,
      ];
      if (fitting.isNotEmpty) {
        for (final c in open) {
          if (!fitting.contains(c)) {
            c.reject(
              stage: RejectionStage.lowerNeedPriority,
              reason: slotReason ?? 'Passt nicht zum Platz im Wochenplan.',
            );
          }
        }
        if (slotReason != null) backwardTrace['Wochenplan'] = slotReason;
      } else {
        backwardTrace['Wochenplan'] =
            'Keine machbare Einheit für den geplanten Platz; freie Wahl.';
      }
    }

    // -------------------------------------------------------------------------
    // 9. MULTI-OBJECTIVE SCORING (OHNE PSEUDO-PUNKTE IM ATHLETENTEXT)
    // -------------------------------------------------------------------------
    // Ohne Ziel gilt die am meisten genutzte Modalität, keine Annahme.
    final habitual = _habitualModality(state);
    final targetModality =
        userOverride?.preferredModality ??
        state.goal?.modality ??
        habitual ??
        XcModality.skiSkating;
    // The athlete-facing text compares with the race, not the preference.
    final raceModality =
        state.goal?.modality ?? habitual ?? XcModality.skiSkating;

    final race = state.stimulusHistory.entries[StimulusType.raceSpecific];
    final lastRace = [race?.lastObservedAt, race?.lastPlannedAt].nonNulls
        .fold<DateTime?>(null, (a, b) => a == null || b.isAfter(a) ? b : a);
    final racePaceDue =
        lastRace == null || asOf.difference(lastRace).inDays >= 6;
    for (final candidate in candidates.where((c) => !c.isRejected)) {
      final p = candidate.prescription;
      var score = 0.0;
      final matchReasons = <String>[];

      // A. Passung zu Entwicklungsbedarfen (Development Needs)
      final devNeed = needResult.developmentNeeds
          .where((n) => n.type == p.primaryNeedAddressed)
          .firstOrNull;
      if (devNeed != null) {
        final prioPoints = devNeed.priority == NeedPriority.critical
            ? 60.0
            : (devNeed.priority == NeedPriority.high ? 45.0 : 30.0);
        score += prioPoints;
        matchReasons.add(_needReason(devNeed));
      }

      // B. Passung zu Erhaltungsbedarfen (Maintenance Needs)
      final maintNeed = needResult.maintenanceNeeds
          .where((n) => n.type == p.primaryNeedAddressed)
          .firstOrNull;
      if (maintNeed != null) {
        score += 20.0;
        matchReasons.add(
          'Dient dem Erhalt vorhandener Fähigkeiten: ${maintNeed.type.label}',
        );
      }

      // C. Transfer und Spezifität zur Zielmodalität
      //
      // Hier standen drei feste Boni: 25 für die Zielmodalität, 15 für
      // Rollski und Ercolina, 5 für alles andere. Das beantwortete «wie nah
      // ist das am Ziel» mit einer Liste statt mit einem Modell — und
      // unabhaengig vom Bedarf. [TrainingTransferEvaluator] war dafuer
      // laengst da und hatte keinen einzigen Aufrufer.
      //
      // Jetzt zaehlt der Transfer in der Dimension, die der Bedarf verlangt.
      // Cross-Training bleibt fuer aerobe Bedarfe eine ernsthafte
      // Moeglichkeit und verliert nur dort, wo Spezifitaet gefragt ist.
      final transfer = transferEvaluator.evaluateTransfer(
        trainingModality: p.modality,
        targetModality: targetModality,
        needType: p.primaryNeedAddressed,
      );
      score += _specificityPoints(
        transfer: transfer,
        need: p.primaryNeedAddressed,
        modality: p.modality,
        target: targetModality,
      );
      matchReasons.add(_transferReason(transfer, p.modality, raceModality));

      // D. Vorliebenbonus
      final preferred =
          userOverride?.preferredModality ?? availability.preferredModality;
      if (preferred != null && p.modality == preferred) {
        score += 15.0;
        matchReasons.add('Entspricht Athleten-Präferenz');
      }

      // E. Die Dauer ist kein Selbstzweck.
      //
      // Hier gab es zehn Punkte dafuer, dass eine Einheit 75 bis 100 Prozent
      // des Zeitfensters fuellte — «Nutzt verfuegbares Zeitfenster optimal
      // aus» stand dann in der Begruendung, die der Athlet liest. Damit
      // gewann die laengere Einheit, weil sie laenger war.
      //
      // Es gibt keinen Dauerbonus mehr. Die Dauer ist bereits zweifach
      // begrenzt: durch die Verfuegbarkeit und durch die plausible Dosis
      // dieser Modalitaet. Eine Einheit, die kuerzer ist als das Zeitfenster,
      // ist dadurch nicht schlechter — die uebrige Zeit bleibt frei. Dass die
      // Dosis begrenzt hat, steht in der Begruendung, aber ohne Punkte.
      final dose = doseModel.doseFor(
        modality: p.modality,
        exposure: state.skiExposure.exposureOf(p.modality),
        coverage: state.dataCoverage,
      );
      // Der Athlet liest einen Satz, nicht die Ableitung. Die vollstaendige
      // Begruendung samt Signalen gehoert in die Spur, die Replay und Debug
      // lesen — nicht in den Text auf dem Bildschirm.
      backwardTrace['dose_${p.modality.key}'] =
          '${dose.ceilingMinutes} min (${dose.evidence.name}, '
          '${dose.confidence.name}) — ${dose.reason} '
          '[${dose.signals.join(", ")}]';
      final ceiling = _doseCeiling(
        dose.ceilingMinutes,
        availability,
        safetyConstraints,
        modality: p.modality,
      );
      if (ceiling < effectiveAvailableMinutes &&
          p.totalDurationMinutes >= ceiling) {
        matchReasons.add(
          'Dauer an die aktuelle ${p.modality.label}-Exposition angepasst',
        );
      } else if (p.totalDurationMinutes > dose.ceilingMinutes &&
          _ownErcolina(-1, p.modality, availability) == -1) {
        matchReasons.add(
          'Länger als deine bisherigen ${p.modality.label}-Einheiten '
          '(${dose.ceilingMinutes} min), weil du die Steigerungsgrenze '
          'ausgeschaltet hast. Auf Ermüdung achten',
        );
      }

      // E2. Die Exposition gehoert in die Rangfolge, nicht nur in den Deckel.
      //
      // Vorher trennte der Dauerbonus die Faelle: Eine Modalitaet mit viel
      // Exposition durfte lang werden und bekam dafuer Punkte, eine kaum
      // trainierte blieb kurz und ging leer aus. Faellt der Bonus weg,
      // stehen beide gleich da — und eine Modalitaet, die der Athlet seit
      // Monaten nicht angefasst hat, kann einen aeroben Bedarf gewinnen,
      // nur weil sie ihn *abstrakt* erfuellt.
      //
      // Darum zaehlt die Belastbarkeit selbst: Was belegt ist, rangiert vor
      // dem, was nur moeglich waere. Das ist keine Sicherheitsgrenze — die
      // Modalitaet bleibt waehlbar, sie gewinnt nur nicht ohne Grundlage.
      score += switch (dose.evidence) {
        ExposureEvidence.established => 20.0,
        ExposureEvidence.limited => 8.0,
        ExposureEvidence.none => 0.0,
        ExposureEvidence.unknown => 0.0,
      };

      // E3. Zieldauer aus dem Wochenbudget (XC-UMFANG-1).
      //
      // Ohne diesen Term gewann an einem Tag mit zwei Stunden eine
      // 25-Minuten-Technikeinheit, und die Woche blieb bei der Hälfte des
      // Budgets. Ruhige Einheiten nahe der Zieldauer rangieren vorn; harte
      // Einheiten haben ihre Dauer aus der Struktur und erhalten den vollen
      // Wert, damit der Term nur zwischen ruhigen Einheiten entscheidet.
      final target = availability.targetMinutes;
      final hard =
          p.intendedStimuli.contains(StimulusType.vo2max) ||
          p.intendedStimuli.contains(StimulusType.threshold) ||
          p.intendedStimuli.contains(StimulusType.speedNeuromuscular);
      if (target != null && target >= 20 && hard) {
        // Neutral: the volume term must not push a needed hard session out.
        score += 45;
      } else if (target != null && target >= 20) {
        final t = target < effectiveAvailableMinutes
            ? target
            : effectiveAvailableMinutes;
        final fit = (1 - (p.totalDurationMinutes - t).abs() / t).clamp(
          -1.0,
          1.0,
        );
        score += 45 * fit;
        if (fit > .8 && p.totalDurationMinutes >= 90) {
          matchReasons.add('Nutzt das Zeitfenster des Tages im Wochenbudget');
        }
      }
      if (dose.evidence == ExposureEvidence.unknown) {
        // Nur bei echter Unkenntnis einen Satz — «nicht beobachtet» steht
        // schon in der angepassten Dauer und braucht keine zweite Zeile.
        matchReasons.add(
          'Belastbarkeit für ${p.modality.label} derzeit nicht beurteilbar',
        );
      }

      // E4. Renntempo in der wettkampfspezifischen Phase (Kandidat nur im
      // Fenster, siehe oben): einmal pro Woche vor der reinen Schwelle,
      // sonst Schwelle und VO₂max wie gewohnt (Trainingspraxis).
      if (p.intendedStimuli.first == StimulusType.raceSpecific && racePaceDue) {
        score += 12.0;
        matchReasons.add(
          'Noch $daysToRace Tage bis zum Rennen: Renntempo in der Renntechnik üben',
        );
      }

      // F. User Override Trainingsfokus (z. B. Blocktraining-Ziel)
      if (userOverride?.focusNeed != null &&
          p.primaryNeedAddressed == userOverride!.focusNeed) {
        score += 50.0;
        matchReasons.add(
          'Entspricht dem geplanten Schwerpunkt (${userOverride.focusNeed!.label})',
        );
      }

      // F2. Passung zur heutigen Trainingsplanung (Plan alignment)
      if (plannedWorkout != null) {
        final planSport = plannedWorkout.sport.toLowerCase();
        final matchesSport =
            (planSport.contains('skat') &&
                p.modality == XcModality.skiSkating) ||
            (planSport.contains('classic') &&
                p.modality == XcModality.skiClassic) ||
            (planSport.contains('ercolina') &&
                p.modality == XcModality.ercolinaDoublePoling) ||
            (planSport.contains('run') && p.modality == XcModality.running) ||
            (planSport.contains('bike') && p.modality == XcModality.cycling);

        if (matchesSport) {
          score += 40.0;
          matchReasons.add(
            'Entspricht der für heute im Wochenplan vorgesehenen Einheit (${plannedWorkout.goal})',
          );
        }
      }

      // G. Schlaf- und Erholungs-Dämpfung bei intensiven Einheiten (Evidence, kein harter Crash)
      if (state.subjectiveReadiness.sleepQuality != null &&
          state.subjectiveReadiness.sleepQuality! <= 3.5) {
        if (p.intendedStimuli.contains(StimulusType.vo2max) ||
            p.intendedStimuli.contains(StimulusType.threshold)) {
          score -=
              15.0; // Dämpft intensiven Reiz leicht ab, lässt ihn aber prinzipiell wählbar
        }
      }

      // H. Wiederholt bestätigte persönliche CycleResponseEvidence (Ebene 5)
      // WICHTIG: Nur wenn das Muster 'repeated' oder 'strongPersonalEvidence' ist UND
      // die Athletin heute dieselben Beschwerden/Kontexte meldet!
      if (femaleContext != null &&
          femaleContext.isTrackingActive &&
          activeSymptoms != null &&
          activeSymptoms.hasRelevantSymptoms) {
        for (final pattern in femaleContext.evidence.patterns) {
          if (pattern.confidence.isActionable) {
            if (pattern.outcome == PatternOutcome.higherRpeForSameLoad ||
                pattern.outcome == PatternOutcome.lowerErcolinaPower ||
                pattern.outcome == PatternOutcome.sessionAbortionOrStruggle) {
              // Intensive Einheiten (VO2max / HIT) leicht dämpfen, lockere Einheiten priorisieren
              if (p.intendedStimuli.contains(StimulusType.vo2max) ||
                  p.intendedStimuli.contains(StimulusType.threshold)) {
                score -= 20.0;
              } else if (p.intendedStimuli.contains(StimulusType.aerobicBase) ||
                  p.intendedStimuli.contains(StimulusType.recovery)) {
                score += 15.0;
                matchReasons.add(
                  'Berücksichtigt bestätigtes persönliches Erholungs-Muster bei aktiven Symptomen',
                );
              }
            }
          }
        }
      }

      candidate.score = score;
      candidate.matchReasons.addAll(matchReasons);
    }

    // XC-SPEZ-1: a hard session on foot is done as imitation – the Skigang
    // with poles uphill brings arms and trunk in, as in the diagonal stride
    // (Sandbakk & Holmberg 2017; Solli et al. 2017). It wins the tie against
    // the plain run of the same need, and only that: the ranking against
    // other sports and easy sessions stays as scored. The plain run stays
    // selectable.
    for (final c in candidates.where(
      (c) => !c.isRejected && isImitation(c.prescription),
    )) {
      final plain = candidates
          .where(
            (o) =>
                !o.isRejected &&
                !isImitation(o.prescription) &&
                o.prescription.modality == c.prescription.modality &&
                o.prescription.primaryNeedAddressed ==
                    c.prescription.primaryNeedAddressed,
          )
          .map((o) => o.score)
          .fold(double.negativeInfinity, math.max);
      if (plain >= c.score) {
        c.score = plain + imitationPoints;
        c.matchReasons.add(
          'Skigang mit Stöcken bergauf: Arme und Rumpf arbeiten wie im '
          'Diagonalschritt',
        );
      }
    }

    // XC-SCHAERFE-1: in the last five weeks before the race the VO₂max
    // session comes as short intervals (30/15) in the same sport: the same
    // or a larger VO₂max effect at lower strain than 4–5 × 4 min
    // (Rønnestad et al. 2015, 2020, in cyclists; the transfer to skiing and
    // the placement before the race are Trainingspraxis). Ties only: the
    // ranking against other sessions stays as scored.
    for (final c in candidates.where(
      (c) => !c.isRejected && isSharpening(c.prescription.id),
    )) {
      final long = candidates
          .where(
            (o) =>
                !o.isRejected &&
                !isSharpening(o.prescription.id) &&
                o.prescription.modality == c.prescription.modality &&
                o.prescription.family == WorkoutFamilyType.vo2maxIntervals,
          )
          .map((o) => o.score)
          .fold(double.negativeInfinity, math.max);
      if (long >= c.score) {
        c.score = long + imitationPoints;
        c.matchReasons.add(
          'Noch $daysToRace Tage bis zum Rennen: kurze Intervalle schärfen '
          'die Spitze bei weniger Ermüdung',
        );
      }
    }

    // Sammle abgelehnte Kandidaten für Dokumentation
    for (final c in candidates.where((c) => c.isRejected)) {
      rejectedAlternatives.add(c.toRejectedAlternative());
    }

    // -------------------------------------------------------------------------
    // 10. AUSWAHL DES GEWINNERS & BILDUNG DER DECISION
    // -------------------------------------------------------------------------
    final validCandidates = candidates.where((c) => !c.isRejected).toList()
      ..sort((a, b) => b.score.compareTo(a.score));

    if (validCandidates.isEmpty) {
      return DailyCoachingDecision(
        decisionDate: asOf,
        athleteId: athleteId,
        actionType: CoachingActionType.restDay,
        coachingReason:
            'Aufgrund der heutigen Einschränkungen (Zeitbudget, Umfeld oder Erholungskontext) ist heute ein vollständiger Ruhetag die sinnvollste Entscheidung.',
        safetyConstraintsApplied: safetyConstraints,
        rejectedAlternatives: rejectedAlternatives,
        dataLimitations: dataLimitations,
        confidence: decisionConfidence,
        backwardTrace: {
          'decision':
              'RestDay -> Keine machbaren Trainingskandidaten nach Filterung',
        },
      );
    }

    // Wenn heute im Wochenplan eine machbare Einheit vorgesehen ist, hat diese
    // Vorgabe Priorität gegenüber freier Neuberechnung, damit Plan, Coach und HEUTE
    // zu 100% konsistent sind (sofern kein akuter Sicherheits- oder Zeitfilter greift).
    WorkoutCandidate? plannedWinner;
    if (plannedWorkout != null) {
      final planSport = plannedWorkout.sport.toLowerCase();
      plannedWinner = validCandidates.where((c) {
        final p = c.prescription;
        final matchesSport =
            (planSport.contains('skat') &&
                p.modality == XcModality.skiSkating) ||
            (planSport.contains('classic') &&
                p.modality == XcModality.skiClassic) ||
            (planSport.contains('ercolina') &&
                p.modality == XcModality.ercolinaDoublePoling) ||
            (planSport.contains('run') && p.modality == XcModality.running) ||
            (planSport.contains('bike') && p.modality == XcModality.cycling);
        return matchesSport;
      }).firstOrNull;
    }

    final winner = plannedWinner ?? validCandidates.first;

    for (final runnerUp in validCandidates) {
      if (runnerUp == winner) continue;
      runnerUp.reject(
        stage: RejectionStage.lowerNeedPriority,
        reason:
            'Geringere Passung zu den heutigen Prioritäten und Randbedingungen.',
      );
      rejectedAlternatives.add(runnerUp.toRejectedAlternative());
    }

    final primaryNeed =
        needResult.developmentNeeds
            .where((n) => n.type == winner.prescription.primaryNeedAddressed)
            .firstOrNull ??
        needResult.maintenanceNeeds
            .where((n) => n.type == winner.prescription.primaryNeedAddressed)
            .firstOrNull;

    var coachingReason = winner.matchReasons.isNotEmpty
        ? winner.matchReasons.join('. ')
        : 'Optimale Passung zu den aktuellen Trainingsbedarfen und Rahmenbedingungen.';

    // -------------------------------------------------------------------------
    // 11. PERSÖNLICHE REGELN DES ATHLETEN
    //     Nur die Dauer der gewählten Einheit. Schutzregeln, Zeitfenster,
    //     persönliche Obergrenzen je Sportart und die Dosis gehen vor. Ohne
    //     Regeln bleibt die Vorgabe unverändert.
    // -------------------------------------------------------------------------
    var prescribed = winner.prescription;
    if (!personalRules.isEmpty) {
      final cap = availability.minuteCaps[prescribed.modality];
      final outcome = PersonalRuleAdjuster(intensityResolver: intensityResolver)
          .apply(
            rules: personalRules,
            prescription: prescribed,
            day: CalendarDay.ofLocal(availability.date.toLocal()),
            availableMinutes: cap != null && cap < effectiveAvailableMinutes
                ? cap
                : effectiveAvailableMinutes,
            diagnostics: state.diagnostics,
            doseCeilingMinutes: _ownErcolina(
              doseModel
                  .doseFor(
                    modality: prescribed.modality,
                    exposure: state.skiExposure.exposureOf(prescribed.modality),
                    coverage: state.dataCoverage,
                  )
                  .ceilingMinutes,
              prescribed.modality,
              availability,
            ),
            allowIncrease: !safetyConstraints.any(
              (c) => c.severity >= SafetyConstraintSeverity.moderate,
            ),
            family: WorkoutFamily.standardFamilies
                .where(
                  (f) =>
                      f.type == prescribed.family &&
                      f.modality == prescribed.modality,
                )
                .firstOrNull,
          );
      prescribed = outcome.prescription;
      dataLimitations.addAll(outcome.limitations);
      if (outcome.evaluation.applied.isNotEmpty) {
        backwardTrace['Persönliche Regeln'] =
            '${outcome.evaluation.applied.map((r) => r.summary).join('; ')} '
            '-> ${outcome.evaluation.baseMinutes} min Vorgabe, '
            '${prescribed.totalDurationMinutes} min verschrieben';
      }
      if (outcome.reason case final reason?) {
        coachingReason =
            '$coachingReason${coachingReason.endsWith('.') ? '' : '.'} $reason';
      }
    }

    // XC-UMFANG-4: the athlete's own weekly volume without Steigerungsgrenze
    // – the unit fills the day's share of it, not only the longest library
    // step. Not for tests and device programmes (fixed protocol) and not
    // under a moderate or stronger safety constraint.
    // XC-GATE-1: also without own volume, the unit fills the minutes the
    // week plan gave the day, within the dose of the sport – the easy part
    // grows, the intervals stay. Before, a 75-min threshold day showed the
    // 50-min library unit and the week lost 25 min (Release-Gate).
    final stretchTarget = availability.targetMinutes;
    if (stretchTarget != null &&
        !prescribed.isAssessmentWorkout &&
        prescribed.blueprintId == null &&
        !safetyConstraints.any(
          (c) => c.severity >= SafetyConstraintSeverity.moderate,
        )) {
      final cap = availability.minuteCaps[prescribed.modality];
      var target = math.min(stretchTarget, effectiveAvailableMinutes);
      if (cap != null) target = math.min(target, cap);
      if (!availability.doseFollowsTarget) {
        target = math.min(
          target,
          _ownErcolina(
            doseModel
                .doseFor(
                  modality: prescribed.modality,
                  exposure: state.skiExposure.exposureOf(prescribed.modality),
                  coverage: state.dataCoverage,
                )
                .ceilingMinutes,
            prescribed.modality,
            availability,
          ),
        );
      }
      if (target >= prescribed.totalDurationMinutes + 10) {
        final before = prescribed.totalDurationMinutes;
        prescribed = PersonalRuleAdjuster(intensityResolver: intensityResolver)
            .stretchTo(
              prescribed,
              target,
              family: WorkoutFamily.standardFamilies
                  .where(
                    (f) =>
                        f.type == prescribed.family &&
                        f.modality == prescribed.modality,
                  )
                  .firstOrNull,
              diagnostics: state.diagnostics,
            );
        if (prescribed.totalDurationMinutes > before) {
          backwardTrace[availability.doseFollowsTarget
                  ? 'Eigener Wochenumfang'
                  : 'Wochenplan'] =
              '$before -> ${prescribed.totalDurationMinutes} min';
          coachingReason =
              '$coachingReason${coachingReason.endsWith('.') ? '' : '.'} '
              '${prescribed.totalDurationMinutes} statt $before min für '
              '${availability.doseFollowsTarget ? 'deinen eigenen Wochenumfang' : 'die Minuten, die der Wochenplan diesem Tag gibt'}.';
        }
      }
    }

    // XC-SKI-AUTO: ski on a day whose weekday names no ski sport says why.
    if (availability.skiAutoNote case final note?
        when ModalityDoseModel.isSnow(prescribed.modality)) {
      backwardTrace['Ski ohne Wochentag'] = note;
      coachingReason =
          '$coachingReason${coachingReason.endsWith('.') ? '' : '.'} $note';
    }
    // A long session right after a hard day says why (week plan).
    if (slotReason case final r?
        when r.contains(WeekComposer.longAfterHardMarker)) {
      final note = r.substring(r.indexOf(WeekComposer.longAfterHardMarker));
      coachingReason =
          '$coachingReason${coachingReason.endsWith('.') ? '' : '.'} $note';
    }
    if (availability.indoorRide) prescribed = prescribed.onTrainer();
    if (availability.ercolinaFocus case final n?) {
      prescribed = prescribed.withErcolinaFocus(
        n,
        diagonal: availability.diagonal,
      );
    }
    backwardTrace['decision'] =
        '${prescribed.title} (${prescribed.modality.label})';
    if (primaryNeed != null) {
      backwardTrace['need'] =
          '${primaryNeed.type.label} (${primaryNeed.priority.label}) -> ${primaryNeed.reasons.firstOrNull ?? ""}';
      if (primaryNeed.sourceEvidenceIds.isNotEmpty) {
        backwardTrace['evidence'] = primaryNeed.sourceEvidenceIds.join(', ');
      }
    }

    return DailyCoachingDecision(
      decisionDate: asOf,
      athleteId: athleteId,
      actionType: CoachingActionType.prescribedWorkout,
      prescribedWorkout: prescribed,
      primaryNeed: primaryNeed,
      secondaryNeeds: needResult.developmentNeeds
          .where((n) => n != primaryNeed)
          .toList(),
      coachingReason: coachingReason,
      safetyConstraintsApplied: safetyConstraints,
      rejectedAlternatives: rejectedAlternatives,
      dataLimitations: dataLimitations,
      confidence: decisionConfidence,
      backwardTrace: backwardTrace,
      femaleContext: femaleContext,
    );
  }
}

/// Punkte aus Transfer und Spezifität, je nach Bedarf.
///
/// Die Größenordnung entspricht den drei festen Boni, die hier vorher standen
/// (25 / 15 / 5) — damit die übrigen Gewichte des Scorings gültig bleiben.
/// Neu ist, *woraus* sie entstehen: aus der Dimension, die der Bedarf
/// verlangt, statt aus einer Liste von Modalitäten.
double _transferPoints(TrainingTransfer transfer, TrainingNeedType need) {
  double points(TransferLevel level) => switch (level) {
    TransferLevel.high => 25.0,
    TransferLevel.moderate => 15.0,
    TransferLevel.low => 7.0,
    TransferLevel.minimal => 2.0,
    // Unbekannter Transfer ist kein Argument — in keine Richtung.
    TransferLevel.unknown => 5.0,
  };

  return switch (need) {
    // Technik und Wettkampfspezifität fragen nach dem Bewegungsablauf.
    TrainingNeedType.technique || TrainingNeedType.skatingSpecificity =>
      (points(transfer.movementSpecificity) +
              points(transfer.technicalSpecificity)) /
          2,
    // Doppelstock fragt nach der Muskelkette.
    TrainingNeedType.doublePolingPower ||
    TrainingNeedType.doublePolingEndurance =>
      (points(transfer.muscularSpecificity) +
              points(transfer.movementSpecificity)) /
          2,
    // Alles Übrige ist in erster Linie eine physiologische Frage — darum
    // bleibt Cross-Training für aerobe Bedarfe eine ernsthafte Möglichkeit.
    _ =>
      points(transfer.physiologicalTransfer) * 0.7 +
          points(transfer.muscularSpecificity) * 0.3,
  };
}

/// Die strukturelle Untergrenze der Spezifität.
///
/// ## Warum es sie gibt
///
/// [TrainingTransferEvaluator] war toter Code, und das Anschliessen hat eine
/// Lücke in seinem Inhalt sichtbar gemacht: Für ein **klassisches** Ziel gibt
/// er Laufen `physiologicalTransfer: high`, Skating, Skiroller und Ercolina
/// dagegen nur `moderate`. Sein Skating-Zweig ist ausgearbeitet, sein
/// Klassik-Zweig nicht. Allein auf seine Zahlen gestellt, gewann deshalb ein
/// Lauf gegen Skiroller — bei einem Langlaufziel.
///
/// Diese Zahlen zu ändern wäre eine sportwissenschaftliche Aussage, die ich
/// nicht erfinde. Stattdessen gilt eine strukturelle Wahrheit, die schon im
/// Modell steht: [XcModality.sportGroup]. Die Zielmodalität ist per
/// Definition maximal spezifisch, und eine Modalität derselben Sportgruppe
/// ist dem Ziel näher als eine fremde. Der Transfer kann darüber hinaus
/// erhöhen, aber nicht darunter fallen.
double _sportGroupFloor(XcModality modality, XcModality target) {
  if (modality == target) return 25.0;
  if (modality.sportGroup == target.sportGroup) return 15.0;
  return 0.0;
}

double _specificityPoints({
  required TrainingTransfer transfer,
  required TrainingNeedType need,
  required XcModality modality,
  required XcModality target,
}) {
  final fromTransfer = _transferPoints(transfer, need);
  final floor = _sportGroupFloor(modality, target);
  return fromTransfer > floor ? fromTransfer : floor;
}

/// Der Bedarf mit seiner Grundlage aus den Daten, damit sichtbar ist, dass
/// er berechnet und nicht übernommen wurde.
String _needReason(TrainingNeed need) {
  final evidence = need.reasons.isEmpty
      ? ''
      : need.reasons.first
            .split(';')
            .first
            .trim()
            .replaceAll(RegExp(r'\.$'), '')
            .replaceAllMapped(RegExp(r'(\d)\.(\d)'), (m) => '${m[1]},${m[2]}');
  final unsure = need.reasons.any(
    (r) => r.contains('Datenabdeckung unzureichend'),
  );
  return 'Entwicklungsbedarf aus deinen Daten: ${need.type.label}'
      '${evidence.isEmpty ? '' : ' ($evidence${unsure ? '; unsicher, weil Trainingsdaten fehlen' : ''})'}';
}

/// Ein Satz über Transfer, ohne Punktzahlen im Athletentext.
String _transferReason(
  TrainingTransfer transfer,
  XcModality modality,
  XcModality target,
) {
  if (modality == target) {
    return 'Höchste Wettkampfspezifität (${modality.label})';
  }
  if (modality.sportGroup == target.sportGroup) {
    return 'Hohe skispezifische Verwandtschaft (${modality.label})';
  }
  if (transfer.physiologicalTransfer.isSubstantial) {
    return 'Kardiovaskuläres Cross-Training (${modality.label})';
  }
  return 'Geringer Übertrag auf das Ziel (${modality.label})';
}

/// Die Obergrenze einer Verschreibung: die plausible Dosis, ohne Ausnahme.
///
/// Hier stand eine Untergrenze — «die kleinste angebotene Form eines Reizes
/// bleibt erreichbar» —, die eine Fünfundvierzig-Minuten-Einheit auch dann
/// durchliess, wenn die Dosis dreissig Minuten ergab. Damit war
/// `doseCeilingMinutes` keine Obergrenze, sondern ein Vorschlag.
///
/// Jetzt gilt: Gibt es für einen Reiz keine Einheit innerhalb der plausiblen
/// Dosis, ist dieser Kandidat heute **nicht zulässig** — und das ist eine
/// Aussage über das Angebot, nicht über den Athleten. Eine fehlende kurze
/// Variante ist eine Lücke im Katalog und wird als solche gemeldet, nicht
/// durch Überschreiben der Dosis verdeckt.
/// Modalität mit dem größten Umfang der letzten 90 Tage, oder null.
XcModality? _habitualModality(XCAthleteState state) {
  XcModality? best;
  var most = 0.0;
  for (final e in state.skiExposure.byModality.entries) {
    final h = e.value.durationHours90d;
    if (h > most) {
      most = h;
      best = e.key;
    }
  }
  return best;
}

int _ceilingForPrescription(WorkoutPrescription p, XCAthleteState state) =>
    const ModalityDoseModel()
        .doseFor(
          modality: p.modality,
          exposure: state.skiExposure.exposureOf(p.modality),
          coverage: state.dataCoverage,
        )
        .ceilingMinutes;
