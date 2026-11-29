/// Zielzeit und Trainingsumfang: wie sich eine Zielzeit verschiebt, wenn sich
/// die Trainingsstunden pro Woche ändern.
///
/// Die Zielzeit eines Athleten gilt immer für einen bestimmten Umfang
/// ([TrainingGoal.referenceWeeklyMinutes]). Ändert sich der Umfang, rechnet
/// dieses Modell die Zielzeit deterministisch und mit Unsicherheitsband um.
///
/// ## Modell
///
/// 1. **Dosis-Wirkung mit abnehmendem Grenznutzen.** Die Form stammt aus dem
///    Vorhersagemodell von Tanda (2011, J Hum Sport Exerc 6(3), n = 46,
///    SEE 4 min) für Ausdauerwettkämpfe:
///    `Zeit ∝ A + B · exp(−k · Umfang)`. Tanda: `17,1 + 140 · exp(−0,0053 · K)
///    + 0,55 · P` mit K in km/Woche und P in s/km. Mit einer typischen
///    Trainingspace von 330 s/km ist A/B ≈ 1,42; mit ≈ 11 km pro
///    Trainingsstunde wird k ≈ 0,058 pro Wochenstunde. Mehr Stunden machen
///    schneller, jede zusätzliche Stunde aber etwas weniger.
/// 2. **Anpassung braucht Zeit.** Nur der bis zum Wettkampf wirksame Anteil
///    zählt: `1 − exp(−Wochen / τ)` mit τ = 6 Wochen, der Zeitkonstante der
///    Fitnesskomponente im Impuls-Wirkungs-Modell (Banister et al. 1975;
///    Busso 2003: ≈ 40–45 Tage).
/// 3. **Weniger Umfang kostet weniger als mehr Umfang bringt.** Bei einer
///    Reduktion um bis zu zwei Drittel bleibt die Ausdauerleistung bis zu
///    15 Wochen weitgehend erhalten, solange die Intensität gehalten wird
///    (Spiering, Mujika et al. 2021, J Strength Cond Res 35(5); Mujika &
///    Padilla 2000). Dann reicht das Band von «kein Verlust» bis zum vollen
///    Gleichgewichtsverlust.
///
/// ## Was das Modell nicht ist
///
/// - Tandas Zusammenhang ist **querschnittlich** und am Marathonlauf
///   gemessen: Wer mehr trainiert, ist auch aus anderen Gründen schneller.
///   Für den Skilanglauf ist die Übertragung eine Annahme. Deshalb wird nie
///   ein Punktwert ohne Band ausgegeben (±50 % des Effekts).
/// - Es ersetzt keine Leistungsdiagnostik. Es beantwortet nur: «Was bedeutet
///   die Änderung meiner Stunden für die Zielzeit, die ich mir für meinen
///   bisherigen Umfang gesetzt habe?»
/// - Schnee, Wachs, Strecke und Tagesform sind nicht enthalten.
library;

import 'dart:math' as math;

import '../../domain/training_plan.dart';
import '../planning/planning_models.dart';

/// Wie belastbar eine Umrechnung ist.
enum VolumeProjectionEvidence {
  /// Keine Änderung des Umfangs: die Zielzeit bleibt.
  unchanged,

  /// Umfangsreduktion im Erhaltungsbereich (≥ ⅓ des bisherigen Umfangs,
  /// ≤ 15 Wochen): Verlust zwischen null und Gleichgewicht.
  maintenanceRange,

  /// Übertragenes Dosis-Wirkungs-Modell mit ±50 % Band.
  transferredDoseResponse,
}

class VolumeProjection {
  const VolumeProjection({
    required this.referenceSeconds,
    required this.referenceWeeklyHours,
    required this.plannedWeeklyHours,
    required this.weeksToRace,
    required this.projectedSeconds,
    required this.fastestSeconds,
    required this.slowestSeconds,
    required this.equilibriumChange,
    required this.realizedFraction,
    required this.evidence,
  });

  /// Zielzeit, die für [referenceWeeklyHours] gesetzt wurde.
  final int referenceSeconds;
  final double referenceWeeklyHours;
  final double plannedWeeklyHours;
  final double weeksToRace;

  /// Mittlere Schätzung für [plannedWeeklyHours].
  final int projectedSeconds;

  /// Untere und obere Grenze des Bandes (schnellste / langsamste Zeit).
  final int fastestSeconds;
  final int slowestSeconds;

  /// Relative Zeitänderung, wenn der neue Umfang voll angepasst wäre
  /// (negativ = schneller).
  final double equilibriumChange;

  /// Anteil davon, der bis zum Wettkampf wirksam wird (0..1).
  final double realizedFraction;
  final VolumeProjectionEvidence evidence;

  /// Mittlere relative Zeitänderung (negativ = schneller).
  double get relativeChange => projectedSeconds / referenceSeconds - 1;

  int get deltaSeconds => projectedSeconds - referenceSeconds;

  bool get isUnchanged => evidence == VolumeProjectionEvidence.unchanged;

  /// Kurze Begründung für die Oberfläche.
  String get explanation {
    final from = formatWeeklyHours(referenceWeeklyHours);
    final to = formatWeeklyHours(plannedWeeklyHours);
    if (isUnchanged) {
      return 'Die Zielzeit gilt für $from pro Woche – unverändert.';
    }
    final realized = (realizedFraction * 100).round();
    final weeks = weeksToRace.round();
    final base =
        'Zielzeit für $from pro Woche gesetzt, jetzt $to. '
        'Bis zum Wettkampf ($weeks Wochen) wird etwa $realized % der '
        'vollen Anpassung wirksam.';
    return switch (evidence) {
      VolumeProjectionEvidence.maintenanceRange =>
        '$base Bei gehaltener Intensität bleibt die Ausdauer trotz '
            'weniger Stunden oft weitgehend erhalten – daher reicht das Band '
            'von «kein Verlust» bis zum vollen Verlust.',
      _ =>
        '$base Mehr Stunden wirken mit abnehmendem Grenznutzen; das Band '
            'zeigt die Unsicherheit der Übertragung aus Studien auf dich.',
    };
  }
}

class VolumePerformanceModel {
  const VolumePerformanceModel({
    this.decayPerWeeklyHour = 0.0053 * 11.0,
    this.volumeInsensitiveShare = 1.42,
    this.adaptationTimeConstantWeeks = 6.0,
    this.maintenanceVolumeFraction = 1 / 3,
    this.maintenanceWeeks = 15,
    this.maxCountedWeeklyHours = 20,
    this.effectUncertainty = 0.5,
  });

  /// k: Tanda 0,0053 pro km/Woche × ≈ 11 km pro Trainingsstunde.
  final double decayPerWeeklyHour;

  /// A/B aus Tanda (17,1 + 0,55 · 330 s/km) / 140.
  final double volumeInsensitiveShare;

  /// τ der Fitnesskomponente (Banister; Busso 2003).
  final double adaptationTimeConstantWeeks;

  /// Erhaltungsbereich nach Spiering, Mujika et al. 2021.
  final double maintenanceVolumeFraction;
  final double maintenanceWeeks;

  /// Über diesem Umfang trägt das Modell nicht (Breitensport-Daten).
  final double maxCountedWeeklyHours;

  /// Relatives Band um den Effekt (0,5 = ±50 %).
  final double effectUncertainty;

  double _shape(double hours) =>
      volumeInsensitiveShare +
      math.exp(-decayPerWeeklyHour * hours.clamp(0, maxCountedWeeklyHours));

  /// Rechnet [referenceSeconds] (gesetzt für [referenceWeeklyHours]) auf
  /// [plannedWeeklyHours] um. Null, wenn die Eingaben keine Aussage tragen.
  VolumeProjection? project({
    required int referenceSeconds,
    required double referenceWeeklyHours,
    required double plannedWeeklyHours,
    required double weeksToRace,
  }) {
    if (referenceSeconds <= 0 ||
        referenceWeeklyHours <= 0 ||
        plannedWeeklyHours < 0) {
      return null;
    }
    final weeks = math.max(0.0, weeksToRace);
    final equilibrium =
        _shape(plannedWeeklyHours) / _shape(referenceWeeklyHours) - 1;
    final realized = 1 - math.exp(-weeks / adaptationTimeConstantWeeks);
    final effect = equilibrium * realized;

    if (effect.abs() * referenceSeconds < 1) {
      return VolumeProjection(
        referenceSeconds: referenceSeconds,
        referenceWeeklyHours: referenceWeeklyHours,
        plannedWeeklyHours: plannedWeeklyHours,
        weeksToRace: weeks,
        projectedSeconds: referenceSeconds,
        fastestSeconds: referenceSeconds,
        slowestSeconds: referenceSeconds,
        equilibriumChange: equilibrium,
        realizedFraction: realized,
        evidence: VolumeProjectionEvidence.unchanged,
      );
    }

    final inMaintenance =
        effect > 0 &&
        plannedWeeklyHours >=
            referenceWeeklyHours * maintenanceVolumeFraction &&
        weeks <= maintenanceWeeks;

    final double central;
    final double low;
    final double high;
    if (inMaintenance) {
      low = 0;
      high = effect;
      central = effect / 2;
    } else {
      central = effect;
      final a = effect * (1 - effectUncertainty);
      final b = effect * (1 + effectUncertainty);
      low = math.min(a, b);
      high = math.max(a, b);
    }

    int at(double change) => (referenceSeconds * (1 + change)).round();
    return VolumeProjection(
      referenceSeconds: referenceSeconds,
      referenceWeeklyHours: referenceWeeklyHours,
      plannedWeeklyHours: plannedWeeklyHours,
      weeksToRace: weeks,
      projectedSeconds: at(central),
      fastestSeconds: at(low),
      slowestSeconds: at(high),
      equilibriumChange: equilibrium,
      realizedFraction: realized,
      evidence: inMaintenance
          ? VolumeProjectionEvidence.maintenanceRange
          : VolumeProjectionEvidence.transferredDoseResponse,
    );
  }
}

/// Die Zielzeit eines Ziels bei den Stunden aus [availability]. Null, wenn
/// das Ziel keine Zielzeit, keinen Termin oder keinen Bezugsumfang hat.
VolumeProjection? projectGoalTime({
  required TrainingGoal goal,
  required WeeklyAvailability? availability,
  required CalendarDay today,
  VolumePerformanceModel model = const VolumePerformanceModel(),
}) {
  final seconds = goal.targetSeconds;
  final reference = goal.referenceWeeklyMinutes;
  final day = goal.day;
  if (seconds == null || reference == null || day == null) return null;
  if (availability == null) return null;
  return model.project(
    referenceSeconds: seconds,
    referenceWeeklyHours: reference / 60,
    plannedWeeklyHours: availability.trainableMinutesPerWeek / 60,
    weeksToRace: today.daysUntil(day) / 7,
  );
}

/// «5 h», «6,5 h», «45 min».
String formatWeeklyHours(double hours) {
  if (hours < 1) return '${(hours * 60).round()} min';
  final rounded = (hours * 2).round() / 2;
  final text = rounded == rounded.roundToDouble()
      ? '${rounded.round()}'
      : rounded.toStringAsFixed(1).replaceAll('.', ',');
  return '$text h';
}

/// Quellen für die Evidenzanzeige.
const volumePerformanceSources = <String>[
  'Tanda G. (2011) Prediction of marathon performance time on the basis of '
      'training indices. J Hum Sport Exerc 6(3), doi:10.4100/jhse.2011.63.05.',
  'Tanda G., Knechtle B. (2013) Marathon performance in relation to body fat '
      'percentage and training indices. Open Access J Sports Med 4:141–149.',
  'Banister E.W. et al. (1975) A systems model of training for athletic '
      'performance. Aust J Sports Med 7:57–61.',
  'Busso T. (2003) Variable dose-response relationship between exercise '
      'training and performance. Med Sci Sports Exerc 35(7):1188–1195.',
  'Mujika I., Padilla S. (2000) Detraining: loss of training-induced '
      'physiological and performance adaptations. Sports Med 30(2/3).',
  'Spiering B.A., Mujika I. et al. (2021) Maintaining physical performance: '
      'the minimal dose of exercise needed. J Strength Cond Res 35(5):1449–1458.',
];
