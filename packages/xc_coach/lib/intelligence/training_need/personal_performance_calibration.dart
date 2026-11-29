/// Persönliche Kalibrierung der Zielzeit-Prognose aus eigenen Rennen und
/// Zeitläufen.
///
/// Ohne eigene Ergebnisse kann GIULIA eine Zielzeit nur relativ umrechnen
/// ([VolumePerformanceModel], Populationsdaten aus dem Marathonlauf). Mit
/// jedem eigenen Rennen wird daraus eine **absolute, persönliche Prognose**,
/// deren Spanne mit der Zahl und Qualität der Ergebnisse schrumpft.
///
/// ## Modell (Bayes'sche lineare Regression, geschlossen gelöst)
///
/// Für jedes Ergebnis i:
///
///     y_i = ln T_i + r · ln(D* / D_i)          Riegel-Normierung auf die Zieldistanz
///     y_i = c + s · (g(H_i) − g(H*)) + ε_i
///     g(H) = ln(A + exp(−k·H))                 Populationsform (Tanda 2011)
///
/// - c: persönliches Leistungsniveau bei den Stunden H*, für die prognostiziert
///   wird. Vage Priorverteilung, wird allein von deinen Ergebnissen bestimmt.
/// - s: persönliche Umfangsempfindlichkeit relativ zur Population.
///   Prior s ~ N(1; 0,5²): ohne Gegenbeleg reagierst du wie der Durchschnitt.
///   Erst Ergebnisse mit unterschiedlichen Wochenstunden verschieben s.
/// - ε_i ~ N(0; σ_i²): Rennbedingungen (Schnee, Wachs, Profil, Tagesform)
///   plus Zusatzunsicherheit für Distanzumrechnung, andere Technik, Alter des
///   Ergebnisses und unbekannte Trainingsstunden.
///
/// Die Prognose am Renntag enthält zusätzlich die Bedingungen des Renntags
/// selbst (σ_cond) – deshalb wird die Spanne nie null, auch mit vielen
/// Rennen nicht. Das ist ehrlich: Kein Skimarathon ist wie der andere.
///
/// ## Annahmen, die mit Daten überprüft werden sollten [HYPOTHESE]
/// - σ_cond = 4 % Renn-zu-Renn-Streuung bei gleicher Leistungsfähigkeit.
/// - Riegel-Exponent r = 1,06 (aus dem Laufen, Riegel 1981); für Langlauf
///   nicht validiert, daher Distanzzuschlag σ_dist.
/// - Trainingsstunden vor einem Rennen = Mittel der 12 Wochen davor.
/// - Mehr Umfang wird höchstens um 10 % pro Woche aufgebaut.
library;

import 'dart:math' as math;

import '../../domain/training_plan.dart';
import '../planning/planning_models.dart';
import 'volume_performance_model.dart';

/// Rennen oder Zeitlauf (Test über eine feste Strecke).
enum RaceResultKind {
  race('Rennen'),
  timeTrial('Zeitlauf');

  const RaceResultKind(this.label);
  final String label;
}

/// Ein eigenes Ergebnis, mit dem die Prognose kalibriert wird.
class RaceResult {
  const RaceResult({
    required this.id,
    required this.name,
    required this.day,
    required this.modality,
    required this.distanceKm,
    required this.seconds,
    this.kind = RaceResultKind.race,
    this.weeklyHoursOverride,
  });

  final String id;
  final String name;
  final CalendarDay day;
  final TrainingModality modality;
  final double distanceKm;
  final int seconds;
  final RaceResultKind kind;

  /// Selbst angegebene Trainingsstunden pro Woche vor dem Rennen. Hat
  /// Vorrang vor den Trainingsdaten, wenn diese lückenhaft sind.
  final double? weeklyHoursOverride;
}

/// Trainingsstunden pro Woche vor einem Ergebnis und woher sie stammen.
class WeeklyHoursEvidence {
  const WeeklyHoursEvidence({required this.hours, required this.source});

  final double? hours;
  final WeeklyHoursSource source;
}

enum WeeklyHoursSource {
  /// Vom Athleten angegeben.
  entered,

  /// Aus den Trainingsdaten, ausreichend abgedeckt.
  measured,

  /// Unbekannt: Die aktuellen Stunden werden mit Zuschlag angenommen.
  unknown,
}

/// Durchschnittliche Trainingsstunden pro Woche in den [weeks] Wochen vor
/// [day]. [sessions] sind (startUtcUs, Dauer in s) bereits ohne Duplikate.
/// Null, wenn weniger als die Hälfte der Wochen Trainingsdaten hat – dann ist
/// eine Lücke in den Daten wahrscheinlicher als eine Trainingspause.
double? weeklyHoursBefore(
  CalendarDay day,
  Iterable<(int startedAtUtcUs, int durationSeconds)> sessions, {
  int weeks = 12,
}) {
  final end = DateTime.utc(day.year, day.month, day.day);
  final start = end.subtract(Duration(days: 7 * weeks));
  var seconds = 0;
  final activeWeeks = <int>{};
  for (final (startedAt, duration) in sessions) {
    final time = DateTime.fromMicrosecondsSinceEpoch(startedAt, isUtc: true);
    if (time.isBefore(start) || !time.isBefore(end)) continue;
    seconds += duration;
    activeWeeks.add(time.difference(start).inDays ~/ 7);
  }
  if (activeWeeks.length * 2 < weeks) return null;
  return seconds / 3600 / weeks;
}

/// Ergebnis der persönlichen Kalibrierung.
class PersonalPrediction {
  const PersonalPrediction({
    required this.projectedSeconds,
    required this.fastestSeconds,
    required this.slowestSeconds,
    required this.resultCount,
    required this.sensitivity,
    required this.sensitivitySd,
    required this.plannedWeeklyHours,
    required this.effectiveWeeklyHours,
    this.targetSeconds,
    this.targetProbability,
  });

  /// Mittlere Prognose (Median der Lognormalverteilung).
  final int projectedSeconds;

  /// 80-%-Intervall: 10. und 90. Perzentil.
  final int fastestSeconds;
  final int slowestSeconds;
  final int resultCount;

  /// Persönliche Umfangsempfindlichkeit relativ zur Population (1 = gleich).
  final double sensitivity;
  final double sensitivitySd;
  final double plannedWeeklyHours;

  /// Stunden, die bis zum Rennen tatsächlich wirksam werden.
  final double effectiveWeeklyHours;
  final int? targetSeconds;

  /// Wahrscheinlichkeit, die Zielzeit zu erreichen oder zu unterbieten.
  final double? targetProbability;

  /// Ob die eigenen Daten die Empfindlichkeit schon messbar eingegrenzt
  /// haben (Posterior-SD mindestens 20 % kleiner als Prior-SD).
  bool get sensitivityLearned => sensitivitySd < 0.4;

  /// Halbe Breite des 80-%-Intervalls relativ zur Prognose.
  double get relativeHalfWidth =>
      (slowestSeconds - fastestSeconds) / 2 / projectedSeconds;
}

class PersonalPerformanceCalibration {
  const PersonalPerformanceCalibration({
    this.population = const VolumePerformanceModel(),
    this.riegelExponent = 1.06,
    this.conditionSd = 0.04,
    this.distanceSdPerLogRatio = 0.05,
    this.otherTechniqueSd = 0.04,
    this.otherSportSd = 0.10,
    this.ageSdPerYear = 0.02,
    this.unknownHoursSd = 0.03,
    this.timeTrialSd = 0.02,
    this.sensitivityPriorSd = 0.5,
    this.maxWeeklyRamp = 0.10,
  });

  final VolumePerformanceModel population;
  final double riegelExponent;
  final double conditionSd;
  final double distanceSdPerLogRatio;
  final double otherTechniqueSd;
  final double otherSportSd;
  final double ageSdPerYear;
  final double unknownHoursSd;

  /// Zeitläufe sind kein Rennen: Taktik, Feld und Motivation fehlen.
  final double timeTrialSd;
  final double sensitivityPriorSd;

  /// Höchste Umfangssteigerung pro Woche. Verbreitete Praxisregel
  /// («10-%-Regel»); ihre Schutzwirkung ist nicht belegt (Buist et al. 2008),
  /// als Obergrenze für realistische Planung aber konservativ. [HYPOTHESE]
  final double maxWeeklyRamp;

  static const _z80 = 1.2815515655446004;

  double _g(double hours) => math.log(
    population.volumeInsensitiveShare +
        math.exp(
          -population.decayPerWeeklyHour *
              hours.clamp(0, population.maxCountedWeeklyHours),
        ),
  );

  /// Stunden, die bis zum Rennen wirksam werden.
  ///
  /// Fitness ist im Impuls-Wirkungs-Modell die exponentiell gewichtete
  /// Summe vergangener Belastung (Banister 1975): ältere Wochen zählen mit
  /// exp(−Δt/τ) weniger. Dazu kommt, dass man den Umfang nicht sprunghaft
  /// steigern kann: Mehr Stunden werden höchstens um [maxWeeklyRamp] pro
  /// Woche aufgebaut. Weniger Stunden gelten sofort. [share] < 1 schwächt
  /// den Schritt ab (Erhaltungsbereich).
  double _effectiveHours(
    double now,
    double planned,
    double weeks,
    double share,
  ) {
    final w = math.max(0, weeks).floor();
    final tau = population.adaptationTimeConstantWeeks;
    final target = now + (planned - now) * share;
    var fitness = now * math.exp(-w / tau);
    var hours = now;
    for (var t = 0; t < w; t++) {
      if (target > now) {
        hours = math.min(target, math.max(hours, 0.5) * (1 + maxWeeklyRamp));
      } else {
        hours = target;
      }
      final weight = math.exp(-(w - t - 1) / tau) - math.exp(-(w - t) / tau);
      fitness += hours * weight;
    }
    return fitness;
  }

  /// Persönliche Prognose für [goalDistanceKm] in [goalModality] am
  /// [raceDay]. Null ohne verwertbare eigene Ergebnisse.
  ///
  /// [hoursOf] liefert die Trainingsstunden vor einem Ergebnis.
  /// [currentWeeklyHours] sind die tatsächlich trainierten Stunden der
  /// letzten Wochen (null: unbekannt, dann gelten die geplanten).
  PersonalPrediction? predict({
    required List<RaceResult> results,
    required WeeklyHoursEvidence Function(RaceResult result) hoursOf,
    required double goalDistanceKm,
    required TrainingModality goalModality,
    required CalendarDay raceDay,
    required CalendarDay today,
    required double plannedWeeklyHours,
    double? currentWeeklyHours,
    int? targetSeconds,
  }) {
    if (goalDistanceKm <= 0) return null;
    final now = currentWeeklyHours ?? plannedWeeklyHours;
    final weeks = today.daysUntil(raceDay) / 7;

    // Erhaltungsbereich: weniger Stunden kosten vielleicht nichts (Spiering,
    // Mujika et al. 2021). Dann wird zwischen «voll wirksam» und «gar nicht
    // wirksam» gemittelt und das Intervall über beide Fälle gespannt.
    final maintenance =
        plannedWeeklyHours < now &&
        plannedWeeklyHours >= now * population.maintenanceVolumeFraction &&
        weeks <= population.maintenanceWeeks;
    final full = _fit(
      results: results,
      hoursOf: hoursOf,
      goalDistanceKm: goalDistanceKm,
      goalModality: goalModality,
      today: today,
      currentHours: now,
      targetHours: _effectiveHours(now, plannedWeeklyHours, weeks, 1),
    );
    if (full == null) return null;
    var (mu, variance, s, sSd, hEff) = full;
    var low = mu - _z80 * math.sqrt(variance);
    var high = mu + _z80 * math.sqrt(variance);
    if (maintenance) {
      final kept = _fit(
        results: results,
        hoursOf: hoursOf,
        goalDistanceKm: goalDistanceKm,
        goalModality: goalModality,
        today: today,
        currentHours: now,
        targetHours: now,
      )!;
      low = math.min(low, kept.$1 - _z80 * math.sqrt(kept.$2));
      high = math.max(high, kept.$1 + _z80 * math.sqrt(kept.$2));
      mu = (mu + kept.$1) / 2;
      variance = math.max(variance, kept.$2);
      hEff = (hEff + now) / 2;
    }

    double? probability;
    if (targetSeconds != null && targetSeconds > 0) {
      probability = _normalCdf(
        (math.log(targetSeconds) - mu) / math.sqrt(variance),
      );
    }
    return PersonalPrediction(
      projectedSeconds: math.exp(mu).round(),
      fastestSeconds: math.exp(low).round(),
      slowestSeconds: math.exp(high).round(),
      resultCount: _usable(results).length,
      sensitivity: s,
      sensitivitySd: sSd,
      plannedWeeklyHours: plannedWeeklyHours,
      effectiveWeeklyHours: hEff,
      targetSeconds: targetSeconds,
      targetProbability: probability,
    );
  }

  /// Wochenstunden ab heute, mit denen die mittlere Prognose am Renntag die
  /// Zielzeit erreicht. Null, wenn das selbst mit dem Modellmaximum
  /// ([VolumePerformanceModel.maxCountedWeeklyHours]) bis zum Renntag nicht
  /// gelingt: Dann schließt kein Trainingsplan diese Lücke rechtzeitig.
  double? requiredWeeklyHours({
    required List<RaceResult> results,
    required WeeklyHoursEvidence Function(RaceResult result) hoursOf,
    required double goalDistanceKm,
    required TrainingModality goalModality,
    required CalendarDay raceDay,
    required CalendarDay today,
    required int targetSeconds,
    double? currentWeeklyHours,
  }) {
    int? at(double hours) => predict(
      results: results,
      hoursOf: hoursOf,
      goalDistanceKm: goalDistanceKm,
      goalModality: goalModality,
      raceDay: raceDay,
      today: today,
      plannedWeeklyHours: hours,
      currentWeeklyHours: currentWeeklyHours ?? hours,
    )?.projectedSeconds;
    final max = population.maxCountedWeeklyHours;
    final best = at(max);
    if (best == null || best > targetSeconds) return null;
    if (at(0)! <= targetSeconds) return 0;
    var low = 0.0;
    var high = max;
    for (var i = 0; i < 40; i++) {
      final mid = (low + high) / 2;
      if (at(mid)! <= targetSeconds) {
        high = mid;
      } else {
        low = mid;
      }
    }
    return high;
  }

  Iterable<RaceResult> _usable(List<RaceResult> results) =>
      results.where((r) => r.distanceKm > 0 && r.seconds > 0);

  /// Posterior der Regression; liefert (μ, Prognosevarianz, s, sd(s), H*).
  (double, double, double, double, double)? _fit({
    required List<RaceResult> results,
    required WeeklyHoursEvidence Function(RaceResult result) hoursOf,
    required double goalDistanceKm,
    required TrainingModality goalModality,
    required CalendarDay today,
    required double currentHours,
    required double targetHours,
  }) {
    final usable = _usable(results).toList();
    if (usable.isEmpty) return null;
    final gStar = _g(targetHours);

    // Suffizienzstatistiken: Präzisionsmatrix [[a, b], [b, d]], Vektor (u, v).
    const cPriorVar = 1.0; // vage: ±100 % auf der log-Skala
    final sPriorVar = sensitivityPriorSd * sensitivityPriorSd;
    final ys = <double>[];
    final xs = <double>[];
    final ws = <double>[];
    for (final result in usable) {
      final evidence = hoursOf(result);
      final hours = evidence.hours ?? currentHours;
      final logRatio = math.log(goalDistanceKm / result.distanceKm);
      final years = math.max(0, result.day.daysUntil(today)) / 365.25;
      var variance =
          conditionSd * conditionSd +
          math.pow(distanceSdPerLogRatio * logRatio, 2) +
          math.pow(ageSdPerYear * years, 2);
      if (result.modality.sportKey != goalModality.sportKey) {
        variance += otherSportSd * otherSportSd;
      } else if (result.modality != goalModality) {
        variance += otherTechniqueSd * otherTechniqueSd;
      }
      if (evidence.source == WeeklyHoursSource.unknown) {
        variance += unknownHoursSd * unknownHoursSd;
      }
      if (result.kind == RaceResultKind.timeTrial) {
        variance += timeTrialSd * timeTrialSd;
      }
      ys.add(math.log(result.seconds) + riegelExponent * logRatio);
      xs.add(_g(hours) - gStar);
      ws.add(1 / variance);
    }
    // Vager Prior für c um das gewichtete Mittel der Daten (s = 1).
    var wSum = 0.0;
    var cMean = 0.0;
    for (var i = 0; i < ys.length; i++) {
      wSum += ws[i];
      cMean += ws[i] * (ys[i] - xs[i]);
    }
    cMean /= wSum;

    var a = 1 / cPriorVar;
    var b = 0.0;
    var d = 1 / sPriorVar;
    var u = cMean / cPriorVar;
    var v = 1.0 / sPriorVar;
    for (var i = 0; i < ys.length; i++) {
      a += ws[i];
      b += ws[i] * xs[i];
      d += ws[i] * xs[i] * xs[i];
      u += ws[i] * ys[i];
      v += ws[i] * xs[i] * ys[i];
    }
    final det = a * d - b * b;
    final cov00 = d / det;
    final cov11 = a / det;
    final c = (d * u - b * v) / det;
    final s = (a * v - b * u) / det;
    // Prognose bei x* = (1, 0): Varianz von c plus Bedingungen am Renntag.
    final predictive = cov00 + conditionSd * conditionSd;
    return (c, predictive, s, math.sqrt(cov11), targetHours);
  }

  /// Standardnormal-Verteilungsfunktion (Abramowitz & Stegun 7.1.26).
  static double _normalCdf(double z) {
    final t = 1 / (1 + 0.3275911 * z.abs() / math.sqrt2);
    final poly =
        t *
        (0.254829592 +
            t *
                (-0.284496736 +
                    t * (1.421413741 + t * (-1.453152027 + t * 1.061405429))));
    final erf = 1 - poly * math.exp(-z * z / 2);
    return z >= 0 ? (1 + erf) / 2 : (1 - erf) / 2;
  }
}

/// Kurztext für die Oberfläche.
String describePersonalPrediction(PersonalPrediction p) {
  final buffer = StringBuffer(
    'Kalibriert mit ${p.resultCount} eigenen '
    '${p.resultCount == 1 ? 'Ergebnis' : 'Ergebnissen'}. ',
  );
  buffer.write(
    'Bis zum Rennen wirken etwa '
    '${formatWeeklyHours(p.effectiveWeeklyHours)} pro Woche. ',
  );
  if (p.sensitivityLearned) {
    final percent = (p.sensitivity * 100).round();
    buffer.write(
      'Du reagierst auf Trainingsumfang mit etwa $percent % der '
      'Populationswirkung. ',
    );
  } else {
    buffer.write(
      'Wie stark du persönlich auf mehr Stunden reagierst, zeigen erst '
      'Rennen mit unterschiedlichem Umfang – bis dahin gilt der '
      'Studiendurchschnitt. ',
    );
  }
  buffer.write('Die Spanne enthält Schnee, Wachs und Tagesform am Renntag.');
  return buffer.toString();
}

/// Alles, was die Oberfläche für «Form → Zielzeit → Lücke» braucht.
class GoalOutlook {
  const GoalOutlook({
    required this.currentForm,
    required this.raceDay,
    this.requiredWeeklyHours,
    required this.targetSeconds,
  });

  /// Zeit, wenn das Rennen heute wäre.
  final PersonalPrediction currentForm;

  /// Zeit am Renntag mit den eingetragenen Stunden.
  final PersonalPrediction raceDay;

  /// Stunden ab heute, mit denen die Prognose die Zielzeit erreicht. Null:
  /// bis zum Renntag nicht erreichbar.
  final double? requiredWeeklyHours;
  final int? targetSeconds;

  /// Lücke zwischen Prognose am Renntag und Zielzeit (positiv = zu langsam).
  int? get gapSeconds =>
      targetSeconds == null ? null : raceDay.projectedSeconds - targetSeconds!;

  bool get targetOutOfReach =>
      targetSeconds != null && requiredWeeklyHours == null;

  /// Die eingetragenen Stunden reichen nicht für die Zielzeit.
  bool get needsMoreHours =>
      requiredWeeklyHours != null &&
      requiredWeeklyHours! > raceDay.plannedWeeklyHours + 0.05;
}

/// Form heute, Prognose am Renntag und benötigte Stunden für ein Ziel.
/// Null ohne Renntermin, Distanz oder eigene Ergebnisse.
GoalOutlook? goalOutlook({
  required TrainingGoal goal,
  required List<RaceResult> results,
  required WeeklyHoursEvidence Function(RaceResult result) hoursOf,
  required double plannedWeeklyHours,
  required CalendarDay today,
  double? currentWeeklyHours,
  int? targetSeconds,
  PersonalPerformanceCalibration model = const PersonalPerformanceCalibration(),
}) {
  final day = goal.day;
  final km = goal.distanceKm;
  if (day == null || km == null || km <= 0) return null;
  final target = targetSeconds ?? goal.targetSeconds;
  final now = currentWeeklyHours ?? plannedWeeklyHours;
  final form = model.predict(
    results: results,
    hoursOf: hoursOf,
    goalDistanceKm: km,
    goalModality: goal.modality,
    raceDay: today,
    today: today,
    plannedWeeklyHours: now,
    currentWeeklyHours: now,
  );
  if (form == null) return null;
  final race = model.predict(
    results: results,
    hoursOf: hoursOf,
    goalDistanceKm: km,
    goalModality: goal.modality,
    raceDay: day,
    today: today,
    plannedWeeklyHours: plannedWeeklyHours,
    currentWeeklyHours: currentWeeklyHours,
    targetSeconds: target,
  )!;
  return GoalOutlook(
    currentForm: form,
    raceDay: race,
    targetSeconds: target,
    requiredWeeklyHours: target == null
        ? null
        : model.requiredWeeklyHours(
            results: results,
            hoursOf: hoursOf,
            goalDistanceKm: km,
            goalModality: goal.modality,
            raceDay: day,
            today: today,
            currentWeeklyHours: currentWeeklyHours,
            targetSeconds: target,
          ),
  );
}
