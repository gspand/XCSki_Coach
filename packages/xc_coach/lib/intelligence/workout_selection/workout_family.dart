/// Trainingsfamilien für Skilanglauf und Cross-Training (Workout Family System).
///
/// WICHTIGE SPORTWISSENSCHAFTLICHE LEITPLANKEN:
/// - Statt kontinuierlicher freier Mathematik werden konkrete, sportwissenschaftlich
///   geprüfte Einheiten-Varianten (AllowedWorkoutVariants) hinterlegt.
/// - Jede Familie deklariert diskrete Varianten mit definierten Wiederholungszahlen,
///   Belastungs- und Pausenzeiten.
/// - Ercolina-Einheiten sind KEINE parallele Schattenbibliothek, sondern referenzieren
///   als Source of Truth direkt die kanonischen IDs aus workoutCatalogue und workoutLibrary
///   (z. B. reg, eb6, eb10, vo2-3, vo2-30-30, speed, base-45, tech-doublepole).
library;

import '../../domain/xc_modality.dart';
import '../../training/technique_focus.dart';
import '../../workout_engine/ercolina_canonical_library.dart';
import '../load/stimulus_models.dart';
import '../training_need/need_types.dart';
import '../xc_athlete_state/diagnostics_state.dart';
import 'intensity_prescription.dart';
import 'specific_families.dart';
import 'workout_prescription.dart';

/// Diskrete, sportwissenschaftlich definierte Ausführungsvariante innerhalb einer Familie.
class WorkoutVariant {
  const WorkoutVariant({
    required this.id,
    required this.name,
    required this.totalDurationMinutes,
    required this.warmupMinutes,
    required this.workMinutes,
    required this.cooldownMinutes,
    required this.structureDescription,
    this.templateId,
    this.blueprintId,
    this.progressionVariant,
    this.regressionVariant,
    this.terrainGuidance,
  });

  final String id;
  final String name;
  final int totalDurationMinutes;
  final int warmupMinutes;
  final int workMinutes;
  final int cooldownMinutes;
  final String structureDescription;
  final String? templateId;
  final String? blueprintId;
  final String? progressionVariant;
  final String? regressionVariant;
  final String? terrainGuidance;
}

/// Definition einer parametrisierten Trainingsfamilie.
class WorkoutFamily {
  const WorkoutFamily({
    required this.id,
    required this.name,
    required this.type,
    required this.modality,
    required this.primaryStimulus,
    required this.primaryNeed,
    required this.minDurationMinutes,
    required this.maxDurationMinutes,
    required this.recoveryCost,
    this.affectedSystems = const {TrainedSystem.systemic},
    this.allowedVariants = const [],
    this.secondaryStimuli = const [],
    this.isUpperBodyDominant = false,
    this.isLowerBodyDominant = false,
    this.isAssessmentWorkout = false,
    this.description = '',
  });

  final String id;
  final String name;
  final WorkoutFamilyType type;
  final XcModality modality;
  final StimulusType primaryStimulus;
  final TrainingNeedType primaryNeed;
  final int minDurationMinutes;
  final int maxDurationMinutes;
  final RecoveryCost recoveryCost;
  final Set<TrainedSystem> affectedSystems;
  final List<WorkoutVariant> allowedVariants;
  final List<StimulusType> secondaryStimuli;
  final bool isUpperBodyDominant;
  final bool isLowerBodyDominant;
  final bool isAssessmentWorkout;
  final String description;

  /// Die Varianten einer Ercolina-Familie — aus der kanonischen Bibliothek.
  ///
  /// E0 bis E14 sind die Quelle der Wahrheit: Die Firmware liest sie von der
  /// SD-Karte, und der Coach darf nur verschreiben, was das Gerät kennt. Hier
  /// steht deshalb keine zweite Liste von Dauern, sondern eine Auswahl nach
  /// Reiztyp aus [ercolinaCanonicalLibrary].
  ///
  /// Die Familie beschreibt den **Zweck**, die Bibliothek die **Einheit**.
  /// Ihr Aufbau — Intervalle, Zonen, Hinweise — steht in der CSV und wird
  /// hier nicht nachgebaut; die Beschreibung verweist darauf.
  static List<WorkoutVariant> ercolinaVariantsOfTypes(Set<String> types) {
    final matching =
        ercolinaCanonicalLibrary
            .where((w) => types.contains(w.type))
            // Winter-spezifische Einheiten nur, wenn ausdruecklich gewuenscht.
            .where((w) => w.season == 'common')
            .toList()
          ..sort((a, b) => a.minutes.compareTo(b.minutes));
    return [
      for (final w in matching)
        WorkoutVariant(
          id: w.id,
          name: w.title,
          totalDurationMinutes: w.minutes,
          // Die Aufteilung steht in der CSV. Hier wird sie nicht erfunden:
          // Die Gesamtdauer ist, was der Coach fuer die Dosis braucht.
          warmupMinutes: 0,
          workMinutes: w.minutes,
          cooldownMinutes: 0,
          structureDescription:
              '${w.title} — kanonische Gerätebibliothek (${w.file}).',
          // Die ausfuehrbare Einheit ist die Einheit selbst.
          //
          // Hier stand eine Zuordnung von Reiztyp zu einer handgeschriebenen
          // Einheit: TECH fuehrte auf `technique-doublepoling`. Der Coach
          // verschrieb dann «E1, 25 min» und startete dreiunddreissig
          // Minuten mit anderer Struktur. `blueprintById` loest kanonische
          // IDs jetzt direkt auf, also genuegt die ID.
          templateId: w.id,
          blueprintId: w.id,
        ),
    ];
  }

  /// Die kürzeste Schwellen-Einheit der Geräteprogramme (E2, 40 min).
  static final int ercolinaShortestThresholdProgramme =
      ercolinaVariantsOfTypes(const {
        'EB',
        'TEMPO',
        'THRESHOLD',
        'OVERUNDER',
        'PROGRESSION',
      }).map((v) => v.totalDurationMinutes).reduce((a, b) => a < b ? a : b);

  /// XC-SCHWELLE-2: die Schwelle am Zuggerät, auf eine Dosis unter dem
  /// kürzesten Geräteprogramm skaliert. Vorbild ist E2 (10 min einrollen,
  /// 5 × 3 min EB bei 108 % / 2 min locker bei 60 %, 5 min ausrollen):
  /// gleiche Intensität, gleiches Verhältnis 3:2, weniger Wiederholungen.
  /// Mit 35 min Dosis lief ein Block «Schwelle entwickeln» sonst Woche für
  /// Woche als VO₂max (Audit 01.12.2026). Die Skalierung ist Trainingspraxis.
  /// Freies Fahren, ohne Geräte-ID; die Stufen 25/30/35 min sind schon
  /// Stufen des Dosismodells (E1, lockere Varianten) und fügen keine hinzu.
  static List<WorkoutVariant> ercolinaScaledThresholdVariants() => [
    for (final minutes in const [25, 30, 35])
      if (minutes < ercolinaShortestThresholdProgramme)
        _scaledThreshold(minutes),
  ];

  static WorkoutVariant _scaledThreshold(int minutes) {
    const warmup = 10, cooldown = 5;
    final reps = (minutes - warmup - cooldown) ~/ 5;
    // The last 2 easy minutes belong to the cool-down.
    final work = reps * 5 - 2;
    return WorkoutVariant(
      id: 'ercolina_free_threshold_$minutes',
      name: 'Doppelstock Schwelle $reps × 3 min, $minutes min (freies Fahren)',
      totalDurationMinutes: minutes,
      warmupMinutes: warmup,
      workMinutes: work,
      cooldownMinutes: minutes - warmup - work,
      structureDescription:
          'Ohne Geräteprogramm, im freien Fahren. Ziel: Leistung an der '
          'zweiten Schwelle (LT2) im Doppelstock, die skispezifischste harte '
          'Arbeit ohne Schnee. 10 min einrollen: lockere Züge bei etwa '
          '65 Prozent deiner Ercolina-Schwellenleistung, in den letzten '
          '2 Minuten zweimal 15 Sekunden zügiger. Hauptteil $reps × 3 min, '
          'dazwischen je 2 min locker: 3 min zügig und gleichmäßig bei etwa '
          '105 bis 110 Prozent deiner Ercolina-Schwellenleistung, der Puls '
          'steigt bis an deine zweite Schwelle, du sprichst nur noch '
          'einzelne Wörter; danach 2 min ganz locker bei etwa 60 Prozent. '
          'Alle Wiederholungen mit derselben Leistung; fällt sie in der '
          'letzten um mehr als 5 Prozent, war der Anfang zu schnell. '
          'Zum Schluss ausrollen mit sehr leichten Zügen. Wird die Technik '
          'unsauber, Leistung senken, nicht abbrechen. Aufgebaut wie das '
          'Geräteprogramm E2 (fünf Wiederholungen, 40 min), auf deine '
          'Ercolina-Dosis von $minutes min skaliert: gleiche Intensität '
          '(E2: 108 Prozent), gleiches Verhältnis von Belastung zu Pause '
          '(3 zu 2), $reps statt fünf Wiederholungen. Die Skalierung ist '
          'Trainingspraxis: Für weniger Wiederholungen derselben Intervalle '
          'gibt es keine eigene Studie.',
    );
  }

  /// XC-SCHWELLE-2: the family of [ercolinaScaledThresholdVariants].
  static const scaledErcolinaThresholdFamilyId = 'fam_ercolina_threshold_scaled';

  /// Die Einheit genau dieser Variante.
  WorkoutPrescription prescriptionOf(
    WorkoutVariant selectedVariant, {
    required IntensityPrescription workIntensity,
    required IntensityPrescription recoveryIntensity,
  }) {
    return WorkoutPrescription(
      id: '${id}_${selectedVariant.id}',
      title: selectedVariant.name,
      modality: modality,
      family: type,
      totalDurationMinutes: selectedVariant.totalDurationMinutes,
      warmupMinutes: selectedVariant.warmupMinutes,
      workMinutes: selectedVariant.workMinutes,
      cooldownMinutes: selectedVariant.cooldownMinutes,
      structureDescription: selectedVariant.structureDescription,
      workIntensity: workIntensity,
      recoveryIntensity: recoveryIntensity,
      intendedStimuli: [primaryStimulus, ...secondaryStimuli],
      primaryNeedAddressed: primaryNeed,
      recoveryCost: recoveryCost,
      recoveryDemand: RecoveryDemand(
        cost: recoveryCost,
        affectedSystems: affectedSystems,
        qualitativeDescription: 'Erholungsbedarf: ${recoveryCost.label}',
      ),
      terrainGuidance:
          selectedVariant.terrainGuidance ?? workIntensity.terrainGuidance,
      templateId: selectedVariant.templateId,
      blueprintId: selectedVariant.blueprintId,
      progressionVariant: selectedVariant.progressionVariant,
      regressionVariant: selectedVariant.regressionVariant,
      isAssessmentWorkout: isAssessmentWorkout,
    );
  }

  /// Erzeugt eine Prescription innerhalb des Zeitfensters und der plausiblen
  /// Dosis.
  ///
  /// [availableMinutes] ist eine **Obergrenze**, kein Ziel: Wer vier Stunden
  /// Zeit hat, soll nicht vier Stunden verschrieben bekommen. Die zweite
  /// Obergrenze ist [doseCeilingMinutes] — was diese Modalität fuer diesen
  /// Athleten derzeit hergibt. Gewaehlt wird die laengste Variante, die unter
  /// **beiden** bleibt; der Rest der Zeit bleibt frei.
  WorkoutPrescription buildPrescription({
    required int availableMinutes,
    required DiagnosticsState diagnostics,
    IntensityResolver intensityResolver = const IntensityResolver(),
    int? doseCeilingMinutes,
    int? targetMinutes,
    int minMinutes = 0,
  }) {
    final workIntensity = intensityResolver.resolveWorkIntensity(
      modality: modality,
      stimulus: primaryStimulus,
      diagnostics: diagnostics,
    );
    final recoveryIntensity = intensityResolver.resolveRecoveryIntensity(
      modality: modality,
    );

    // 1. Suche nach der am besten passenden diskreten Variante
    //
    // Die Grenze ist das Kleinere von Zeitfenster und plausibler Dosis. Ohne
    // die zweite Grenze wuerde hier die laengste Einheit gewaehlt, die ins
    // Budget passt — und damit die Verfuegbarkeit zur Verschreibung.
    final limit = doseCeilingMinutes == null
        ? availableMinutes
        : (doseCeilingMinutes < availableMinutes
              ? doseCeilingMinutes
              : availableMinutes);
    WorkoutVariant? selectedVariant;
    // XC-SKI-MIN: nothing shorter than the athlete's minimum on snow.
    final variants = allowedVariants
        .where((v) => v.totalDurationMinutes >= minMinutes)
        .toList();
    final allowedVariantsHere = variants.isEmpty ? allowedVariants : variants;
    if (allowedVariantsHere.isNotEmpty) {
      final fittingVariants = allowedVariantsHere
          .where((v) => v.totalDurationMinutes <= limit)
          .toList();
      if (fittingVariants.isNotEmpty) {
        fittingVariants.sort(
          (a, b) => b.totalDurationMinutes.compareTo(a.totalDurationMinutes),
        );
        selectedVariant = fittingVariants.first;
        // XC-UMFANG-1: a calm family takes the variant nearest to the day's
        // target from the weekly budget, not the longest that fits – else
        // the dose became the prescription and the weekdays used up the
        // week before the long weekend session (audit 29.11.2026).
        final calm =
            type == WorkoutFamilyType.easyBase ||
            type == WorkoutFamilyType.longEndurance;
        if (calm && targetMinutes != null && targetMinutes >= 20) {
          int gap(WorkoutVariant v) =>
              (v.totalDurationMinutes - targetMinutes).abs();
          selectedVariant = fittingVariants.reduce(
            (a, b) => gap(b) < gap(a) ? b : a,
          );
        }
      } else {
        // Falls keine hineinpasst, nimm die kürzeste erlaubte Variante (wird im Feasibility-Filter gefiltert)
        final sorted = List<WorkoutVariant>.from(allowedVariantsHere)
          ..sort(
            (a, b) => a.totalDurationMinutes.compareTo(b.totalDurationMinutes),
          );
        selectedVariant = sorted.first;
      }
    }

    if (selectedVariant != null) {
      return prescriptionOf(
        selectedVariant,
        workIntensity: workIntensity,
        recoveryIntensity: recoveryIntensity,
      );
    }

    // Fallback falls keine Variantenliste deklariert ist
    final effectiveDuration = availableMinutes.clamp(
      minDurationMinutes,
      maxDurationMinutes,
    );
    final warmup = 10;
    final cooldown = 10;
    final work = effectiveDuration - warmup - cooldown;

    return WorkoutPrescription(
      id: '${id}_${effectiveDuration}m',
      title: '$name ($effectiveDuration min)',
      modality: modality,
      family: type,
      totalDurationMinutes: effectiveDuration,
      warmupMinutes: warmup,
      workMinutes: work,
      cooldownMinutes: cooldown,
      structureDescription:
          '$warmup min Einlaufen, $work min Hauptteil, $cooldown min Auslaufen.',
      workIntensity: workIntensity,
      recoveryIntensity: recoveryIntensity,
      intendedStimuli: [primaryStimulus, ...secondaryStimuli],
      primaryNeedAddressed: primaryNeed,
      recoveryCost: recoveryCost,
      recoveryDemand: RecoveryDemand(
        cost: recoveryCost,
        affectedSystems: affectedSystems,
        qualitativeDescription: 'Erholungsbedarf: ${recoveryCost.label}',
      ),
      terrainGuidance: workIntensity.terrainGuidance,
      isAssessmentWorkout: isAssessmentWorkout,
    );
  }

  /// Varianten aus dem Technikkatalog, mit dessen Übungen als Ablauf.
  static List<WorkoutVariant> techniqueVariants(TechniqueStyle style) => [
    for (final session in techniqueSessionsOf(style))
      WorkoutVariant(
        id: session.id,
        name: '${session.name} (${session.minutes} min)',
        totalDurationMinutes: session.minutes,
        warmupMinutes: TechniqueSession.warmupMinutes,
        workMinutes: session.drillMinutes + session.transferMinutes,
        cooldownMinutes: TechniqueSession.cooldownMinutes,
        structureDescription: session.structureDescription,
        blueprintId: session.id,
        terrainGuidance: session.guidance,
      ),
  ];

  /// Vordefinierte Standardfamilien für den Langlauf-Coach mit kanonischen Varianten.
  /// Die Familien des Produkts.
  ///
  /// Nicht mehr `const`: Die Ercolina-Familien holen ihre Varianten aus
  /// [ercolinaCanonicalLibrary], damit der Coach nur verschreibt, was das
  /// Gerät kennt. Eine konstante Liste könnte das nicht — und eine
  /// handgeschriebene Kopie der Dauern wäre eine zweite Wahrheit.
  static final List<WorkoutFamily> standardFamilies = [
    // -------------------------------------------------------------------------
    // SKATING AUF SCHNEE
    // -------------------------------------------------------------------------
    WorkoutFamily(
      id: 'fam_skate_thresh',
      name: 'Skating Schwellenintervalle (EB)',
      type: WorkoutFamilyType.thresholdIntervals,
      modality: XcModality.skiSkating,
      primaryStimulus: StimulusType.threshold,
      primaryNeed: TrainingNeedType.threshold,
      minDurationMinutes: 90,
      maxDurationMinutes: 100,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      secondaryStimuli: [StimulusType.technique, StimulusType.aerobicBase],
      isLowerBodyDominant: true,
      description:
          'Strukturierte Schwellenintervalle zur Verschiebung der aeroben Schwelle auf Schnee.',
      allowedVariants: [
        WorkoutVariant(
          id: '3x8',
          name: 'Skating Schwellenintervalle (3 × 8 min)',
          totalDurationMinutes: 90,
          warmupMinutes: 20,
          workMinutes: 24,
          cooldownMinutes: 40,
          structureDescription:
              '20 min Einlaufen Z1/Z2, 3 × 8 min EB (Z3) mit je 3 min Trabpause, 40 min ruhig in Zone 1/2 ausgleiten.',
          progressionVariant: '4 × 8 min',
          regressionVariant: '3 × 6 min',
          terrainGuidance:
              'Gleichmäßige moderate Steigung (2–4%) oder flacher Rundkurs; Druck über Kuppen konstant halten.',
        ),
        WorkoutVariant(
          id: '4x8',
          name: 'Skating Schwellenintervalle (4 × 8 min)',
          totalDurationMinutes: 95,
          warmupMinutes: 20,
          workMinutes: 32,
          cooldownMinutes: 34,
          structureDescription:
              '20 min Einlaufen Z1/Z2, 4 × 8 min EB (Z3) mit je 3 min Trabpause, 34 min ruhig in Zone 1/2 ausgleiten.',
          progressionVariant: '5 × 8 min',
          regressionVariant: '3 × 8 min',
          terrainGuidance:
              'Gleichmäßige moderate Steigung (2–4%) oder flacher Rundkurs.',
        ),
        WorkoutVariant(
          id: '3x10',
          name: 'Skating Schwellenintervalle (3 × 10 min)',
          totalDurationMinutes: 100,
          warmupMinutes: 20,
          workMinutes: 30,
          cooldownMinutes: 44,
          structureDescription:
              '20 min Einlaufen Z1/Z2, 3 × 10 min EB (Z3) mit je 3 min Trabpause, 44 min ruhig in Zone 1/2 ausgleiten.',
          progressionVariant: '4 × 10 min',
          regressionVariant: '4 × 8 min',
          terrainGuidance:
              'Längere Anstiegsabschnitte mit kontrollierter Rhythmusführung.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_skate_vo2',
      name: 'Skating VO2max HIT',
      type: WorkoutFamilyType.vo2maxIntervals,
      modality: XcModality.skiSkating,
      primaryStimulus: StimulusType.vo2max,
      primaryNeed: TrainingNeedType.vo2max,
      minDurationMinutes: 90,
      maxDurationMinutes: 100,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      secondaryStimuli: [StimulusType.technique],
      isLowerBodyDominant: true,
      description:
          'Hochintensive Intervalle zur Vergrößerung der maximalen Sauerstoffaufnahme.',
      allowedVariants: [
        WorkoutVariant(
          id: '4x4',
          name: 'Skating VO2max HIT (4 × 4 min HIT)',
          totalDurationMinutes: 90,
          warmupMinutes: 25,
          workMinutes: 16,
          cooldownMinutes: 40,
          structureDescription:
              '25 min Einlaufen Z1/Z2 inklusive 3 dynamischer Steigerungen, 4 × 4 min Z4 (VO2max) mit je 3 min aktiver Pause, 40 min ruhig in Zone 1/2 ausgleiten.',
          progressionVariant: '5 × 4 min',
          regressionVariant: '4 × 3 min',
          terrainGuidance:
              'Gleichmäßiger Anstieg (4–8%) für maximale Sauerstoffaufnahme bei dynamischer Skiführung.',
        ),
        WorkoutVariant(
          id: '5x4',
          name: 'Skating VO2max HIT (5 × 4 min HIT)',
          totalDurationMinutes: 100,
          warmupMinutes: 25,
          workMinutes: 20,
          cooldownMinutes: 43,
          structureDescription:
              '25 min Einlaufen Z1/Z2 inklusive 3 dynamischer Steigerungen, 5 × 4 min Z4 (VO2max) mit je 3 min aktiver Pause, 43 min ruhig in Zone 1/2 ausgleiten.',
          progressionVariant: '6 × 4 min',
          regressionVariant: '4 × 4 min',
          terrainGuidance: 'Gleichmäßiger Anstieg (4–8%) mit freier Spur.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_skate_long',
      name: 'Skating Langzeitausdauer',
      type: WorkoutFamilyType.longEndurance,
      modality: XcModality.skiSkating,
      primaryStimulus: StimulusType.fatigueResistance,
      primaryNeed: TrainingNeedType.longEndurance,
      minDurationMinutes: 90,
      maxDurationMinutes: 240,
      recoveryCost: RecoveryCost.extreme,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      secondaryStimuli: [StimulusType.aerobicBase, StimulusType.technique],
      isLowerBodyDominant: true,
      description:
          'Lange skispezifische Grundlageneinheit zur Ausbildung von Ermüdungsresistenz und Durability.',
      allowedVariants: [
        WorkoutVariant(
          id: '120m',
          name: 'Skating Langzeitausdauer (2.0 h)',
          totalDurationMinutes: 120,
          warmupMinutes: 10,
          workMinutes: 100,
          cooldownMinutes: 10,
          structureDescription:
              '10 min ruhiges Einlaufen, 100 min gleichmäßiges Gleiten in Zone 1 mit Fokus auf konstante Ökonomie und regelmäßige Verpflegung, 10 min lockeres Ausgleiten.',
          progressionVariant: '150 min Z2',
          regressionVariant: '90 min Z2',
          terrainGuidance:
              'Kupiertes Terrain; an allen Anstiegen bewusst kontrollieren, sodass der lockere Charakter der Einheit erhalten bleibt.',
        ),
        WorkoutVariant(
          id: '150m',
          name: 'Skating Langzeitausdauer (2.5 h)',
          totalDurationMinutes: 150,
          warmupMinutes: 10,
          workMinutes: 130,
          cooldownMinutes: 10,
          structureDescription:
              '10 min ruhiges Einlaufen, 130 min gleichmäßiges Gleiten in Zone 1 mit Fokus auf Durability und Verpflegungsstrategie, 10 min lockeres Ausgleiten.',
          progressionVariant: '180 min Z2',
          regressionVariant: '120 min Z2',
          terrainGuidance: 'Kupiertes Terrain mit striktem Bergauf-Pacing.',
        ),
        WorkoutVariant(
          id: '180m',
          name: 'Skating Langzeitausdauer (3.0 h)',
          totalDurationMinutes: 180,
          warmupMinutes: 10,
          workMinutes: 160,
          cooldownMinutes: 10,
          structureDescription:
              '10 min ruhiges Einlaufen, 160 min gleichmäßiges Gleiten in Zone 1 (locker), Haltbarkeit über lange Dauer, 10 min lockeres Ausgleiten.',
          regressionVariant: '150 min Z2',
          terrainGuidance: 'Kupiertes Terrain; Verpflegung alle 20–30 min.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_skate_base',
      name: 'Skating Grundlagenausdauer',
      type: WorkoutFamilyType.easyBase,
      modality: XcModality.skiSkating,
      primaryStimulus: StimulusType.aerobicBase,
      primaryNeed: TrainingNeedType.aerobicBase,
      minDurationMinutes: 60,
      maxDurationMinutes: 100,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      secondaryStimuli: [StimulusType.technique],
      description:
          'Ruhige Grundlageneinheit mit Gleitgefühl und technischer Ökonomie.',
      allowedVariants: [
        // XC-SKI-MIN: 60 min für alle mit der Loipe in der Nähe
        // (Mindestdauer auf Schnee je Athlet).
        WorkoutVariant(
          id: '60m',
          name: 'Skating Grundlagenausdauer (60 min)',
          totalDurationMinutes: 60,
          warmupMinutes: 10,
          workMinutes: 40,
          cooldownMinutes: 10,
          structureDescription:
              '10 min Einlaufen, 40 min gleichmäßig in Zone 1 mit sauberer Technik, 10 min Auslaufen.',
          terrainGuidance:
              'Kupierte Spur; Anstiege mit hoher Frequenz locker nehmen.',
        ),
        WorkoutVariant(
          id: '90m',
          name: 'Skating Grundlagenausdauer (90 min)',
          totalDurationMinutes: 90,
          warmupMinutes: 10,
          workMinutes: 70,
          cooldownMinutes: 10,
          structureDescription:
              '10 min Einlaufen, 70 min gleichmäßig in Zone 1 mit sauberer Technik, alle 20–30 min trinken, 10 min Auslaufen.',
          terrainGuidance:
              'Kupierte Spur; Anstiege mit hoher Frequenz locker nehmen.',
        ),
      ],
    ),
    // Technikfokus: Varianten kommen aus dem Technikkatalog
    // (training/technique_focus.dart), damit Übungen, Dauer und Belege an
    // einer Stelle stehen.
    WorkoutFamily(
      id: 'fam_skate_tech',
      name: 'Skating Technik & Koordination',
      type: WorkoutFamilyType.techniqueFocus,
      modality: XcModality.skiSkating,
      primaryStimulus: StimulusType.technique,
      primaryNeed: TrainingNeedType.technique,
      minDurationMinutes: 90,
      maxDurationMinutes: 90,
      recoveryCost: RecoveryCost.low,
      affectedSystems: {TrainedSystem.neuromuscular},
      description:
          'Gleiten, Gewichtsverlagerung, Zykluslänge und Gangwechsel im '
          'Gelände, mit Videoblock.',
      allowedVariants: WorkoutFamily.techniqueVariants(TechniqueStyle.skating),
    ),
    WorkoutFamily(
      id: 'fam_classic_tech',
      name: 'Klassisch Technik & Koordination',
      type: WorkoutFamilyType.techniqueFocus,
      modality: XcModality.skiClassic,
      primaryStimulus: StimulusType.technique,
      primaryNeed: TrainingNeedType.technique,
      minDurationMinutes: 90,
      maxDurationMinutes: 90,
      recoveryCost: RecoveryCost.low,
      affectedSystems: {TrainedSystem.neuromuscular},
      description:
          'Abstoss und Gleiten im Diagonalschritt, Doppelstock und '
          'Technikwahl nach Steigung, mit Videoblock.',
      allowedVariants: WorkoutFamily.techniqueVariants(TechniqueStyle.classic),
    ),

    // -------------------------------------------------------------------------
    // KLASSISCH AUF SCHNEE
    // -------------------------------------------------------------------------
    WorkoutFamily(
      id: 'fam_classic_base',
      name: 'Klassisch Grundlagenausdauer',
      type: WorkoutFamilyType.easyBase,
      modality: XcModality.skiClassic,
      primaryStimulus: StimulusType.aerobicBase,
      primaryNeed: TrainingNeedType.aerobicBase,
      minDurationMinutes: 60,
      maxDurationMinutes: 100,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      secondaryStimuli: [StimulusType.technique],
      description:
          'Ruhige Grundlage im Diagonalschritt und Doppelstock; viel Ganzkörperarbeit bei niedriger Intensität.',
      allowedVariants: [
        // XC-SKI-MIN: 60 min für alle mit der Loipe in der Nähe
        // (Mindestdauer auf Schnee je Athlet).
        WorkoutVariant(
          id: '60m',
          name: 'Klassisch Grundlagenausdauer (60 min)',
          totalDurationMinutes: 60,
          warmupMinutes: 10,
          workMinutes: 40,
          cooldownMinutes: 10,
          structureDescription:
              '10 min Einlaufen, 40 min ruhig in Zone 1 im Diagonalschritt und Doppelstock, 10 min Auslaufen.',
          terrainGuidance:
              'Leicht kupierte Spur; Anstiege im Diagonalschritt locker, flach Doppelstock.',
        ),
        WorkoutVariant(
          id: '90m',
          name: 'Klassisch Grundlagenausdauer (90 min)',
          totalDurationMinutes: 90,
          warmupMinutes: 10,
          workMinutes: 70,
          cooldownMinutes: 10,
          structureDescription:
              '10 min Einlaufen, 70 min gleichmäßig in Zone 1, alle 20–30 min trinken, 10 min Auslaufen.',
          terrainGuidance: 'Kupierte Spur; Anstiege bewusst ruhig.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_classic_long',
      name: 'Klassisch Langzeitausdauer',
      type: WorkoutFamilyType.longEndurance,
      modality: XcModality.skiClassic,
      primaryStimulus: StimulusType.fatigueResistance,
      primaryNeed: TrainingNeedType.longEndurance,
      minDurationMinutes: 120,
      maxDurationMinutes: 240,
      recoveryCost: RecoveryCost.extreme,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      secondaryStimuli: [StimulusType.aerobicBase, StimulusType.technique],
      isLowerBodyDominant: true,
      description:
          'Lange klassische Einheit für Ermüdungsresistenz; trainiert Ganzkörper-Ausdauer, die im 50-km-Skating trägt.',
      allowedVariants: [
        WorkoutVariant(
          id: '120m',
          name: 'Klassisch Langzeitausdauer (2.0 h)',
          totalDurationMinutes: 120,
          warmupMinutes: 10,
          workMinutes: 100,
          cooldownMinutes: 10,
          structureDescription:
              '10 min Einlaufen, 100 min gleichmäßig in Zone 1 mit Verpflegung wie im Rennen, 10 min Ausgleiten.',
          progressionVariant: '150 min Z2',
          regressionVariant: '90 min Z2',
          terrainGuidance:
              'Kupiert; Anstiege im Diagonalschritt kontrolliert, flach viel Doppelstock.',
        ),
        WorkoutVariant(
          id: '150m',
          name: 'Klassisch Langzeitausdauer (2.5 h)',
          totalDurationMinutes: 150,
          warmupMinutes: 10,
          workMinutes: 130,
          cooldownMinutes: 10,
          structureDescription:
              '10 min Einlaufen, 130 min Zone 1; ab der zweiten Stunde Verpflegung üben, 10 min Ausgleiten.',
          progressionVariant: '180 min Z2',
          regressionVariant: '120 min Z2',
          terrainGuidance: 'Kupiert mit striktem Bergauf-Pacing.',
        ),
        WorkoutVariant(
          id: '180m',
          name: 'Klassisch Langzeitausdauer (3.0 h)',
          totalDurationMinutes: 180,
          warmupMinutes: 10,
          workMinutes: 160,
          cooldownMinutes: 10,
          structureDescription:
              '10 min Einlaufen, 160 min Zone 1 (locker), Haltbarkeit über lange Dauer, 10 min Ausgleiten.',
          regressionVariant: '150 min Z2',
          terrainGuidance: 'Kupiert; Verpflegung alle 20–30 min.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_classic_thresh',
      name: 'Klassisch Schwellenintervalle',
      type: WorkoutFamilyType.thresholdIntervals,
      modality: XcModality.skiClassic,
      primaryStimulus: StimulusType.threshold,
      primaryNeed: TrainingNeedType.threshold,
      minDurationMinutes: 90,
      maxDurationMinutes: 90,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      secondaryStimuli: [StimulusType.technique, StimulusType.aerobicBase],
      isLowerBodyDominant: true,
      description:
          'Schwellenintervalle im Diagonalschritt am Anstieg – viel Arbeit bei kontrollierter Belastung.',
      allowedVariants: [
        WorkoutVariant(
          id: '4x6',
          name: 'Klassisch Schwellenintervalle (4 × 6 min)',
          totalDurationMinutes: 90,
          warmupMinutes: 20,
          workMinutes: 24,
          cooldownMinutes: 37,
          structureDescription:
              '20 min Einlaufen, 4 × 6 min EB (Z3) im Diagonalschritt am langen Anstieg, je 3 min locker zurück, 37 min ruhig in Zone 1/2 ausgleiten.',
          progressionVariant: '5 × 6 min',
          regressionVariant: '3 × 6 min',
          terrainGuidance:
              'Gleichmäßiger Anstieg 4–6 %; Abstoß kräftig, Puls im Schwellenbereich.',
        ),
      ],
    ),

    // -------------------------------------------------------------------------
    // ERCOLINA DOPPELSTOCK (SOURCE OF TRUTH: workoutCatalogue & workoutLibrary)
    // -------------------------------------------------------------------------
    WorkoutFamily(
      id: 'fam_ercolina_dp_power',
      name: 'Ercolina DP Kraftausdauer & Power',
      type: WorkoutFamilyType.doublePolingSpecific,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.doublePolingPower,
      primaryNeed: TrainingNeedType.doublePolingPower,
      minDurationMinutes: 25,
      maxDurationMinutes: 60,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.upperBody, TrainedSystem.neuromuscular},
      isUpperBodyDominant: true,
      description:
          'Maximale DP-Kraftübertragung und Ermüdungstoleranz für den Oberkörper.',
      allowedVariants: WorkoutFamily.ercolinaVariantsOfTypes(const {'EB'}),
    ),
    WorkoutFamily(
      id: 'fam_ercolina_dp_endurance',
      name: 'Ercolina DP Grundlagenausdauer',
      type: WorkoutFamilyType.doublePolingSpecific,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.doublePolingEndurance,
      primaryNeed: TrainingNeedType.doublePolingEndurance,
      minDurationMinutes: 30,
      maxDurationMinutes: 75,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {TrainedSystem.upperBody, TrainedSystem.systemic},
      isUpperBodyDominant: true,
      description:
          'Kontinuierliche Doppelstock-Ökonomie und Rumpfstabilität am Zuggerät.',
      // PROGRESSION (E14) gehoert hier NICHT hinein: die Einheit laeuft von
      // I1 bis I5 hoch. Als Grundlagenvariante waere sie eine versteckte
      // Intensitaetseinheit an einem ruhigen Tag. Sie steht in
      // fam_ercolina_threshold.
      allowedVariants: WorkoutFamily.ercolinaVariantsOfTypes(const {
        'BASE',
        'LONG',
      }),
    ),
    // Technik am Zuggeraet: Der Zweck ist derselbe wie beim Skating-Pendant
    // (fam_skate_tech), die Einheiten kommen aus der kanonischen Bibliothek.
    //
    // Diese Familie fehlte, obwohl E0 und E1 seit Langem auf der SD-Karte
    // liegen: zwanzig und fuenfundzwanzig Minuten Technik und Oekonomie. Ohne
    // sie war die kuerzeste erreichbare Ercolina-Einheit fuenfunddreissig
    // Minuten — und ein Athlet mit einer plausiblen Dosis von dreissig
    // Minuten bekam gar keine Ercolina-Einheit, obwohl das Geraet zwei
    // passende kennt.
    WorkoutFamily(
      id: 'fam_ercolina_tech',
      name: 'Doppelstock Technik & Oekonomie',
      type: WorkoutFamilyType.techniqueFocus,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.technique,
      primaryNeed: TrainingNeedType.technique,
      minDurationMinutes: 20,
      maxDurationMinutes: 25,
      recoveryCost: RecoveryCost.low,
      affectedSystems: {TrainedSystem.neuromuscular, TrainedSystem.upperBody},
      description:
          'Schwerpunkt auf Rumpfstabilitaet, tiefer Schulter und oekonomischem '
          'Zugweg am Doppelstockergometer.',
      allowedVariants: WorkoutFamily.ercolinaVariantsOfTypes({'TECH'}),
    ),
    // XC-ERCOLINA-3: lockerer Doppelstock am Zuggerät, frei gefahren.
    //
    // Das Gerät kennt als lockere Grundlage nur E4 (55 min), E6 (75 min)
    // und E7 (105 min). Bei einer Dosis von 30 min blieb deshalb nur die
    // Technik (20/25 min) — die Dosis konnte nie wachsen, weil der Katalog
    // keine ruhige Stufe zwischen 25 und 55 min hatte
    // (CONTENT_GAP_ERCOLINA_BASE_SHORT). Lockerer Doppelstock braucht kein
    // Programm: gleichmäßig in Zone 1, frei gefahren. Diese Varianten sind
    // ausdrücklich keine Geräteprogramme; sie tragen deshalb keine
    // Geräte-ID und kein Blueprint.
    //
    // Die Stufen 30 bis 50 min sind die Schritte des Dosismodells: Wer die
    // Stufe wiederholt, bekommt die nächste (modality_dose.dart, Regel 4/5).
    WorkoutFamily(
      id: 'fam_ercolina_dp_easy',
      name: 'Ercolina Doppelstock locker',
      type: WorkoutFamilyType.easyBase,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.doublePolingEndurance,
      primaryNeed: TrainingNeedType.doublePolingEndurance,
      minDurationMinutes: 25,
      maxDurationMinutes: 50,
      recoveryCost: RecoveryCost.low,
      affectedSystems: {TrainedSystem.upperBody, TrainedSystem.systemic},
      isUpperBodyDominant: true,
      description:
          'Gleichmäßiger, lockerer Doppelstock am Zuggerät: Ausdauer und '
          'Ökonomie des Oberkörpers ohne Intensität.',
      allowedVariants: [
        // XC-ERCOLINA-5: with a 25-min dose E1 (Technik) was the only easy
        // unit, and the variety rule (same unit at most twice in seven days)
        // turned the third easy day into a rest day. 25 min is already a
        // dose step (E1), so this adds none.
        WorkoutVariant(
          id: 'ercolina_free_dp_25',
          name: 'Doppelstock locker 25 min (freies Fahren)',
          totalDurationMinutes: 25,
          warmupMinutes: 8,
          workMinutes: 12,
          cooldownMinutes: 5,
          structureDescription:
              'Ohne Geräteprogramm, im freien Fahren. Ziel: Ausdauer von '
              'Rumpf, Schultern und Armen im Doppelstock, ganz locker. '
              '8 min einrollen: kurze, lockere Züge, Tempo langsam steigern. '
              '12 min gleichmäßig Doppelstock im Grundlagenbereich: etwa '
              '60 bis 70 Prozent deiner Ercolina-Schwellenleistung, Puls in '
              'Zone 1, du kannst ganze Sätze sprechen. In der Mitte eine '
              'Minute bewusst lang ziehen: Druck aus dem Rumpf, Hände bis '
              'hinter die Hüfte. 5 min ausrollen mit sehr leichten Zügen. '
              'Wird die Technik unsauber oder brennen die Arme, langsamer '
              'werden, nicht pausieren.',
        ),
        WorkoutVariant(
          id: 'ercolina_free_dp_30',
          name: 'Doppelstock locker 30 min (freies Fahren)',
          totalDurationMinutes: 30,
          warmupMinutes: 10,
          workMinutes: 15,
          cooldownMinutes: 5,
          structureDescription:
              'Ohne Geräteprogramm, im freien Fahren. Ziel: Ausdauer von '
              'Rumpf, Schultern und Armen im Doppelstock, ganz locker. '
              '10 min einrollen: kurze, lockere Züge, Tempo langsam steigern. '
              '15 min gleichmäßig Doppelstock im Grundlagenbereich: etwa '
              '60 bis 70 Prozent deiner Ercolina-Schwellenleistung, Puls in '
              'Zone 1, du kannst ganze Sätze sprechen. Alle 10 min eine '
              'Minute bewusst lang ziehen: Druck aus dem Rumpf, Hände bis '
              'hinter die Hüfte. 5 min ausrollen mit sehr leichten Zügen. '
              'Wird die Technik unsauber oder brennen die Arme, langsamer '
              'werden, nicht pausieren.',
        ),
        WorkoutVariant(
          id: 'ercolina_free_dp_35',
          name: 'Doppelstock locker 35 min (freies Fahren)',
          totalDurationMinutes: 35,
          warmupMinutes: 10,
          workMinutes: 20,
          cooldownMinutes: 5,
          structureDescription:
              'Ohne Geräteprogramm, im freien Fahren. Ziel: Ausdauer von '
              'Rumpf, Schultern und Armen im Doppelstock, ganz locker. '
              '10 min einrollen: kurze, lockere Züge, Tempo langsam steigern. '
              '20 min gleichmäßig Doppelstock im Grundlagenbereich: etwa '
              '60 bis 70 Prozent deiner Ercolina-Schwellenleistung, Puls in '
              'Zone 1, du kannst ganze Sätze sprechen. Alle 10 min eine '
              'Minute bewusst lang ziehen: Druck aus dem Rumpf, Hände bis '
              'hinter die Hüfte. 5 min ausrollen mit sehr leichten Zügen. '
              'Wird die Technik unsauber oder brennen die Arme, langsamer '
              'werden, nicht pausieren.',
        ),
        WorkoutVariant(
          id: 'ercolina_free_dp_40',
          name: 'Doppelstock locker 40 min (freies Fahren)',
          totalDurationMinutes: 40,
          warmupMinutes: 10,
          workMinutes: 25,
          cooldownMinutes: 5,
          structureDescription:
              'Ohne Geräteprogramm, im freien Fahren. Ziel: Ausdauer von '
              'Rumpf, Schultern und Armen im Doppelstock, ganz locker. '
              '10 min einrollen: kurze, lockere Züge, Tempo langsam steigern. '
              '25 min gleichmäßig Doppelstock im Grundlagenbereich: etwa '
              '60 bis 70 Prozent deiner Ercolina-Schwellenleistung, Puls in '
              'Zone 1, du kannst ganze Sätze sprechen. Alle 10 min eine '
              'Minute bewusst lang ziehen: Druck aus dem Rumpf, Hände bis '
              'hinter die Hüfte. 5 min ausrollen mit sehr leichten Zügen. '
              'Wird die Technik unsauber oder brennen die Arme, langsamer '
              'werden, nicht pausieren.',
        ),
        WorkoutVariant(
          id: 'ercolina_free_dp_45',
          name: 'Doppelstock locker 45 min (freies Fahren)',
          totalDurationMinutes: 45,
          warmupMinutes: 10,
          workMinutes: 30,
          cooldownMinutes: 5,
          structureDescription:
              'Ohne Geräteprogramm, im freien Fahren. Ziel: Ausdauer von '
              'Rumpf, Schultern und Armen im Doppelstock, ganz locker. '
              '10 min einrollen: kurze, lockere Züge, Tempo langsam steigern. '
              '30 min gleichmäßig Doppelstock im Grundlagenbereich: etwa '
              '60 bis 70 Prozent deiner Ercolina-Schwellenleistung, Puls in '
              'Zone 1, du kannst ganze Sätze sprechen. Alle 10 min eine '
              'Minute bewusst lang ziehen: Druck aus dem Rumpf, Hände bis '
              'hinter die Hüfte. 5 min ausrollen mit sehr leichten Zügen. '
              'Wird die Technik unsauber oder brennen die Arme, langsamer '
              'werden, nicht pausieren.',
        ),
        WorkoutVariant(
          id: 'ercolina_free_dp_50',
          name: 'Doppelstock locker 50 min (freies Fahren)',
          totalDurationMinutes: 50,
          warmupMinutes: 10,
          workMinutes: 35,
          cooldownMinutes: 5,
          structureDescription:
              'Ohne Geräteprogramm, im freien Fahren. Ziel: Ausdauer von '
              'Rumpf, Schultern und Armen im Doppelstock, ganz locker. '
              '10 min einrollen: kurze, lockere Züge, Tempo langsam steigern. '
              '35 min gleichmäßig Doppelstock im Grundlagenbereich: etwa '
              '60 bis 70 Prozent deiner Ercolina-Schwellenleistung, Puls in '
              'Zone 1, du kannst ganze Sätze sprechen. Alle 10 min eine '
              'Minute bewusst lang ziehen: Druck aus dem Rumpf, Hände bis '
              'hinter die Hüfte. 5 min ausrollen mit sehr leichten Zügen. '
              'Wird die Technik unsauber oder brennen die Arme, langsamer '
              'werden, nicht pausieren.',
        ),
      ],
    ),
    // Schwelle und Z3 am Zuggeraet. Die Einheiten lagen vollstaendig auf der
    // SD-Karte und waren aus der App nicht erreichbar, weil keine Familie
    // ihren Reiztyp genannt hat: E8 (I3, 80 min), E9 (I4, 95 min),
    // E13 (Over/Under I4-I5, 73 min), E14 (progressiv bis I5, 60 min).
    WorkoutFamily(
      id: 'fam_ercolina_threshold',
      name: 'Doppelstock Schwelle & Z3',
      type: WorkoutFamilyType.thresholdIntervals,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.threshold,
      primaryNeed: TrainingNeedType.threshold,
      minDurationMinutes: 60,
      maxDurationMinutes: 95,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.upperBody, TrainedSystem.systemic},
      isUpperBodyDominant: true,
      description:
          'Laktat-Gleichgewicht im Doppelstock: zuegiger Dauerbereich, '
          'Schwellenintervalle und Over/Under am Zuggeraet.',
      allowedVariants: WorkoutFamily.ercolinaVariantsOfTypes(const {
        'TEMPO',
        'THRESHOLD',
        'OVERUNDER',
        'PROGRESSION',
      }),
    ),
    // XC-SCHWELLE-2: Schwelle unter der Dosis des kürzesten Programms. Die
    // Engine bietet sie nur an, wenn kein Geräteprogramm in die Dosis passt.
    WorkoutFamily(
      id: scaledErcolinaThresholdFamilyId,
      name: 'Doppelstock Schwelle, auf die Dosis skaliert',
      type: WorkoutFamilyType.thresholdIntervals,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.threshold,
      primaryNeed: TrainingNeedType.threshold,
      minDurationMinutes: 25,
      maxDurationMinutes: 35,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.upperBody, TrainedSystem.systemic},
      isUpperBodyDominant: true,
      description:
          'Schwellenintervalle im Doppelstock wie E2, mit weniger '
          'Wiederholungen, wenn die Ercolina-Dosis unter 40 min liegt.',
      allowedVariants: WorkoutFamily.ercolinaScaledThresholdVariants(),
    ),
    // Schnelligkeit am Zuggeraet: E3 (Speed, 20 min) und E12 (Sprint 12x10s,
    // 61 min). Auch diese waren vorhanden und unerreichbar.
    WorkoutFamily(
      id: 'fam_ercolina_speed',
      name: 'Doppelstock Schnelligkeit',
      type: WorkoutFamilyType.speedNeuromuscular,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.speedNeuromuscular,
      primaryNeed: TrainingNeedType.speedNeuromuscular,
      minDurationMinutes: 20,
      maxDurationMinutes: 61,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {TrainedSystem.neuromuscular, TrainedSystem.upperBody},
      isUpperBodyDominant: true,
      description:
          'Maximale Zugfrequenz ueber kurze Antritte mit vollstaendiger '
          'Erholung; neuromuskulaere Ansteuerung ohne Ermuedungsaufbau.',
      allowedVariants: WorkoutFamily.ercolinaVariantsOfTypes(const {
        'SPEED',
        'SPRINT',
      }),
    ),
    WorkoutFamily(
      id: 'fam_ercolina_vo2',
      name: 'Ercolina VO2max Intervalle',
      type: WorkoutFamilyType.vo2maxIntervals,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.vo2max,
      primaryNeed: TrainingNeedType.vo2max,
      minDurationMinutes: 30,
      maxDurationMinutes: 65, // E10 5 × 5 min: 62 min
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.upperBody, TrainedSystem.systemic},
      isUpperBodyDominant: true,
      description:
          'Kurze, intensive DP-Intervalle am Ercolina-Zuggerät (z. B. 30/30 oder 4x3 min).',
      allowedVariants: WorkoutFamily.ercolinaVariantsOfTypes(const {'VO2'}),
    ),

    // -------------------------------------------------------------------------
    // CROSS-TRAINING & REGENERATION
    // -------------------------------------------------------------------------
    WorkoutFamily(
      id: 'fam_run_base',
      name: 'Lauf Grundlagenausdauer',
      type: WorkoutFamilyType.easyBase,
      modality: XcModality.running,
      primaryStimulus: StimulusType.aerobicBase,
      primaryNeed: TrainingNeedType.aerobicBase,
      minDurationMinutes: 30,
      maxDurationMinutes: 75,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {TrainedSystem.lowerBody, TrainedSystem.systemic},
      description: 'Kardiovaskuläres Grundlagenausdauertraining zu Fuß.',
      allowedVariants: [
        WorkoutVariant(
          id: '45m',
          name: 'Lauf Grundlagenausdauer (45 min)',
          totalDurationMinutes: 45,
          warmupMinutes: 5,
          workMinutes: 35,
          cooldownMinutes: 5,
          structureDescription:
              '45 min ruhiger Dauerlauf im Z2-Bereich auf weichem Untergrund.',
          terrainGuidance:
              'Flacher bis leicht welliger Wald- oder Naturweg; Anstiege bewusst verlangsamen.',
        ),
        // Audit 29.11.2026: with one variant the dose could never grow past
        // 45 min – the closed loop froze the running volume for months. The
        // 30-minute run serves tight weeks and the taper (shorter sessions,
        // same frequency).
        WorkoutVariant(
          id: '30m',
          name: 'Lauf Grundlagenausdauer (30 min)',
          totalDurationMinutes: 30,
          warmupMinutes: 5,
          workMinutes: 20,
          cooldownMinutes: 5,
          structureDescription:
              '5 min sehr locker einlaufen oder zügig gehen, 20 min ruhiger '
              'Dauerlauf im Z2-Bereich (du kannst ganze Sätze sprechen), '
              '5 min locker auslaufen oder gehen.',
          terrainGuidance:
              'Flacher bis leicht welliger Wald- oder Naturweg; Anstiege bewusst verlangsamen.',
        ),
        WorkoutVariant(
          id: '60m',
          name: 'Lauf Grundlagenausdauer (60 min)',
          totalDurationMinutes: 60,
          warmupMinutes: 10,
          workMinutes: 45,
          cooldownMinutes: 5,
          structureDescription:
              '10 min sehr locker einlaufen (Gehpausen erlaubt), 45 min ruhiger '
              'Dauerlauf im Z2-Bereich (du kannst ganze Sätze sprechen), 5 min '
              'locker auslaufen oder gehen.',
          terrainGuidance:
              'Flacher bis leicht welliger Wald- oder Naturweg; Anstiege bewusst verlangsamen.',
        ),
        WorkoutVariant(
          id: '75m',
          name: 'Lauf Grundlagenausdauer (75 min)',
          totalDurationMinutes: 75,
          warmupMinutes: 10,
          workMinutes: 60,
          cooldownMinutes: 5,
          structureDescription:
              '10 min sehr locker einlaufen, 60 min ruhiger Dauerlauf im '
              'Z2-Bereich, bergauf gehen statt schneller werden, 5 min locker '
              'auslaufen oder gehen. Trinken ab 60 min.',
          terrainGuidance:
              'Weicher Untergrund (Wald, Schotter) schont Gelenke; Anstiege gehend.',
        ),
      ],
    ),
    // VO2max für den ganzen Körper: große Muskelmasse, höchste Sauerstoff-
    // aufnahme. Ercolina-Intervalle belasten vor allem den Oberkörper und
    // erreichen dort nur einen Teil der VO2max (Doppelstock-VO2peak liegt
    // deutlich unter der Lauf-VO2max); als VO2max-Reiz bleibt Ganzkörper-
    // Training ohne Schnee deshalb Laufen bergauf oder Rad.
    WorkoutFamily(
      id: 'fam_run_vo2',
      name: 'Lauf VO2max Bergintervalle',
      type: WorkoutFamilyType.vo2maxIntervals,
      modality: XcModality.running,
      primaryStimulus: StimulusType.vo2max,
      primaryNeed: TrainingNeedType.vo2max,
      minDurationMinutes: 45,
      maxDurationMinutes: 60,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      isLowerBodyDominant: true,
      description:
          'Bergauf-Intervalle mit großer Muskelmasse – der direkteste VO2max-Reiz ohne Schnee.',
      allowedVariants: [
        WorkoutVariant(
          id: '4x4',
          name: 'Lauf VO2max Bergintervalle (4 × 4 min)',
          totalDurationMinutes: 45,
          warmupMinutes: 15,
          workMinutes: 25,
          cooldownMinutes: 5,
          structureDescription:
              '15 min Einlaufen mit 3 Steigerungen, 4 × 4 min bergauf hart (Z5, sehr schwer, aber gleichmäßig) '
              'mit je 3 min Trabpause bergab, 5 min Auslaufen.',
          progressionVariant: '5 × 4 min',
          regressionVariant: '4 × 3 min',
          terrainGuidance:
              'Gleichmäßiger Anstieg 6–10 %, 4 min durchlaufbar; mit Stöcken als Imitation möglich.',
        ),
        WorkoutVariant(
          id: '5x4',
          name: 'Lauf VO2max Bergintervalle (5 × 4 min)',
          totalDurationMinutes: 55,
          warmupMinutes: 15,
          workMinutes: 32,
          cooldownMinutes: 8,
          structureDescription:
              '15 min Einlaufen mit 3 Steigerungen, 5 × 4 min bergauf hart (Z5) '
              'mit je 3 min Trabpause bergab, 8 min Auslaufen.',
          progressionVariant: '6 × 4 min',
          regressionVariant: '4 × 4 min',
          terrainGuidance:
              'Gleichmäßiger Anstieg 6–10 %; mit Stöcken als Skigang-Imitation noch spezifischer.',
        ),
      ],
    ),
    // Schwelle ohne Schnee: Rad und Laufen. Ohne diese Familien gab es
    // ausserhalb der Ercolina (60–95 min) keinen Schwellenreiz.
    WorkoutFamily(
      id: 'fam_bike_threshold',
      name: 'Rad Schwellenintervalle',
      type: WorkoutFamilyType.thresholdIntervals,
      modality: XcModality.cycling,
      primaryStimulus: StimulusType.threshold,
      primaryNeed: TrainingNeedType.threshold,
      minDurationMinutes: 55,
      maxDurationMinutes: 75,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      isLowerBodyDominant: true,
      description:
          'Lange Intervalle knapp unter der Schwelle – hebt die Leistung an LT2.',
      allowedVariants: [
        WorkoutVariant(
          id: '3x10',
          name: 'Rad Schwellenintervalle (3 × 10 min)',
          totalDurationMinutes: 60,
          warmupMinutes: 15,
          workMinutes: 36,
          cooldownMinutes: 9,
          structureDescription:
              '15 min Einfahren, 3 × 10 min an der Schwelle (Z4, kontrolliert hart) '
              'mit je 3 min locker kurbeln, 9 min Ausfahren.',
          progressionVariant: '3 × 12 min',
          regressionVariant: '3 × 8 min',
          terrainGuidance:
              'Rolle oder langer gleichmäßiger Anstieg; Leistung über alle Blöcke gleich.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_run_threshold',
      name: 'Lauf Schwellenintervalle',
      type: WorkoutFamilyType.thresholdIntervals,
      modality: XcModality.running,
      primaryStimulus: StimulusType.threshold,
      primaryNeed: TrainingNeedType.threshold,
      minDurationMinutes: 45,
      maxDurationMinutes: 60,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      isLowerBodyDominant: true,
      description:
          'Schwellenintervalle zu Fuß, gern bergauf mit Stöcken als Skigang-Imitation.',
      allowedVariants: [
        WorkoutVariant(
          id: '4x6',
          name: 'Lauf Schwellenintervalle (4 × 6 min)',
          totalDurationMinutes: 50,
          warmupMinutes: 15,
          workMinutes: 30,
          cooldownMinutes: 5,
          structureDescription:
              '15 min Einlaufen, 4 × 6 min an der Schwelle (Z4) mit je 2 min Trabpause, 5 min Auslaufen.',
          progressionVariant: '5 × 6 min',
          regressionVariant: '3 × 6 min',
          terrainGuidance:
              'Welliges Gelände oder leichter Anstieg; Tempo so, dass der letzte Block gleich schnell ist.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_bike_vo2',
      name: 'Rad VO2max Intervalle',
      type: WorkoutFamilyType.vo2maxIntervals,
      modality: XcModality.cycling,
      primaryStimulus: StimulusType.vo2max,
      primaryNeed: TrainingNeedType.vo2max,
      minDurationMinutes: 50,
      maxDurationMinutes: 65,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      isLowerBodyDominant: true,
      description:
          'Rad-Intervalle an der VO2max – gelenkschonend, auf der Rolle exakt nach Watt steuerbar.',
      allowedVariants: [
        WorkoutVariant(
          id: '5x4',
          name: 'Rad VO2max Intervalle (5 × 4 min)',
          totalDurationMinutes: 55,
          warmupMinutes: 15,
          workMinutes: 32,
          cooldownMinutes: 8,
          structureDescription:
              '15 min Einfahren mit 3 kurzen Antritten, 5 × 4 min hart (Z5) bei 90–100 U/min '
              'mit je 3 min locker kurbeln, 8 min Ausfahren.',
          progressionVariant: '5 × 5 min',
          regressionVariant: '4 × 4 min',
          terrainGuidance:
              'Rolle oder gleichmäßiger Anstieg ohne Ampeln und Abfahrten.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_bike_base',
      name: 'Rad Grundlagenausdauer',
      type: WorkoutFamilyType.easyBase,
      modality: XcModality.cycling,
      primaryStimulus: StimulusType.aerobicBase,
      primaryNeed: TrainingNeedType.aerobicBase,
      minDurationMinutes: 45,
      maxDurationMinutes: 120,
      recoveryCost: RecoveryCost.low,
      affectedSystems: {TrainedSystem.lowerBody, TrainedSystem.systemic},
      description: 'Gelenkschonendes kardiovaskuläres Basistraining.',
      allowedVariants: [
        // Audit 29.11.2026: a short easy ride for days the running limit
        // (XC-UMFANG-LAUF) has used up and only 45–55 min are left.
        WorkoutVariant(
          id: '45m',
          name: 'Rad Grundlagenausdauer (45 min)',
          totalDurationMinutes: 45,
          warmupMinutes: 10,
          workMinutes: 30,
          cooldownMinutes: 5,
          structureDescription:
              '10 min locker einrollen, 30 min gleichmäßig im Z2-Bereich bei '
              '85–95 U/min (du kannst ganze Sätze sprechen), 5 min ganz '
              'locker ausrollen.',
          terrainGuidance:
              'Flache Strecke oder Rolle; gleichmäßiger Krafteinsatz ohne lange Tretpausen.',
        ),
        WorkoutVariant(
          id: '60m',
          name: 'Rad Grundlagenausdauer (60 min)',
          totalDurationMinutes: 60,
          warmupMinutes: 10,
          workMinutes: 45,
          cooldownMinutes: 5,
          structureDescription:
              '60 min lockeres Kurbeln im Z2-Bereich bei 85–95 U/min.',
          terrainGuidance:
              'Flache Strecke; gleichmäßiger Krafteinsatz ohne lange Tretpausen.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_bike_long',
      name: 'Rad Langzeitausdauer',
      type: WorkoutFamilyType.longEndurance,
      modality: XcModality.cycling,
      primaryStimulus: StimulusType.longEndurance,
      primaryNeed: TrainingNeedType.longEndurance,
      minDurationMinutes: 90,
      maxDurationMinutes: 240,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {TrainedSystem.systemic, TrainedSystem.lowerBody},
      secondaryStimuli: [StimulusType.aerobicBase],
      isLowerBodyDominant: true,
      description:
          'Lange gelenkschonende Grundlageneinheit für die Wettkampfdauer, solange Schnee und Skiroller fehlen.',
      allowedVariants: [
        WorkoutVariant(
          id: '90m',
          name: 'Rad Langzeitausdauer (90 min)',
          totalDurationMinutes: 90,
          warmupMinutes: 10,
          workMinutes: 75,
          cooldownMinutes: 5,
          structureDescription:
              '90 min gleichmäßig in Zone 1, alle 20–30 min trinken und essen.',
          progressionVariant: '120 min Z2',
          terrainGuidance: 'Flach bis wellig; Anstiege im Sitzen und locker.',
        ),
        WorkoutVariant(
          id: '120m',
          name: 'Rad Langzeitausdauer (2.0 h)',
          totalDurationMinutes: 120,
          warmupMinutes: 10,
          workMinutes: 105,
          cooldownMinutes: 5,
          structureDescription:
              '2 h gleichmäßig in Zone 1 mit Verpflegung wie im Wettkampf.',
          progressionVariant: '150 min Z2',
          regressionVariant: '90 min Z2',
          terrainGuidance: 'Flach bis wellig; Anstiege im Sitzen und locker.',
        ),
        WorkoutVariant(
          id: '150m',
          name: 'Rad Langzeitausdauer (2.5 h)',
          totalDurationMinutes: 150,
          warmupMinutes: 10,
          workMinutes: 135,
          cooldownMinutes: 5,
          structureDescription:
              '2,5 h in Zone 1; ab der zweiten Stunde Verpflegungsstrategie für den Wettkampf üben.',
          regressionVariant: '120 min Z2',
          terrainGuidance: 'Flach bis wellig; Anstiege im Sitzen und locker.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_active_rec',
      name: 'Aktive Erholung',
      type: WorkoutFamilyType.activeRecovery,
      modality: XcModality.ercolinaDoublePoling,
      primaryStimulus: StimulusType.recovery,
      primaryNeed: TrainingNeedType.recovery,
      minDurationMinutes: 20,
      maxDurationMinutes: 40,
      recoveryCost: RecoveryCost.low,
      affectedSystems: {TrainedSystem.systemic},
      description:
          'Ganz lockere Durchblutungsförderung zur Unterstützung der Erholung.',
      allowedVariants: [
        WorkoutVariant(
          id: '30m',
          name: 'Aktive Erholung (30 min)',
          totalDurationMinutes: 30,
          warmupMinutes: 5,
          workMinutes: 20,
          cooldownMinutes: 5,
          structureDescription:
              '30 min sehr lockere Bewegung rein in Zone 1 (RPE <= 2.5), Fokus auf Entlastung und Durchblutung.',
          // Hier stand `templateId: 'reg'`. 'reg' ist eine ID des
          // Planungskatalogs und der ausfuehrbaren Bibliothek unbekannt:
          // `blueprintById('reg')` gab null, und der Start fiel still auf
          // freies Training zurueck. Fuer aktive Erholung ist freies
          // Training das Richtige — eine vorgeschriebene Struktur waere es
          // nicht. Deshalb steht hier jetzt ausdruecklich nichts, statt
          // eines Verweises, der ins Leere zeigt.
          // CONTENT_GAP_RECOVERY_BLUEPRINT: Eine ausfuehrbare Z1-Einheit
          // gibt es in workoutLibrary nicht.
          terrainGuidance: 'Flach und widerstandsarm.',
        ),
      ],
    ),
    // Rollski, Skigang und Renntempo (specific_families.dart).
    ...rollerSkiFamilies(),
    skiWalkThresholdFamily(),
    skiWalkVo2Family(),
    ...racePaceFamilies(),
    classicVo2Family(),
    ...sharpeningFamilies(),
  ];
}
