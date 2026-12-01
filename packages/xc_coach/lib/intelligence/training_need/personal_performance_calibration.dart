/// Vom Formstand zur Zielzeit: Was ist am Renntag mit den eingetragenen
/// Wochenstunden realistisch, und wie viele Stunden bräuchte die Zielzeit?
///
/// Die **Form heute** kommt aus der einen Rennzeitschätzung der App (beste
/// rennähnliche Skieinheit, Riegel, VO₂max-Verlauf). Dieses Modell rechnet
/// sie nur in die Zukunft weiter – es gibt keine zweite Formschätzung.
///
/// ## Modell
///
/// Zeit am Renntag = Form heute · exp(s · (g(H_wirksam) − g(H_jetzt)))
///
/// - g(H) = ln(A + exp(−k·H)): Dosis-Wirkung mit abnehmendem Grenznutzen,
///   Form aus Tanda (2011): A = 1,42, k = 0,0053/km · 11 km/h ≈ 0,058 pro
///   Wochenstunde; über 20 h trägt das Modell nicht.
/// - H_wirksam: Fitness als exponentiell gewichtete Summe der Wochen bis zum
///   Rennen (Banister 1975; Busso 2003: τ ≈ 6 Wochen). Mehr Umfang wird mit
///   höchstens +10 % pro Woche aufgebaut, weniger gilt sofort. Wird um
///   höchstens zwei Drittel reduziert und sind es ≤ 15 Wochen, bleibt «kein
///   Verlust» möglich (Spiering, Mujika et al. 2021).
/// - s: deine Umfangsempfindlichkeit relativ zur Studienpopulation. Start
///   N(1; 0,5²); deine eigenen rennähnlichen Einheiten bei unterschiedlichen
///   Wochenstunden verschieben s (Bayes'sche Regression, geschlossen gelöst).
///
/// Unsicherheit (80-%-Spanne): Formschätzung 3 %, Renntag-Bedingungen 4 %
/// (Schnee, Wachs, Profil, Tagesform) und die Unsicherheit von s. Diese
/// Werte sind Annahmen, die mit Daten geprüft werden sollten.
library;

import 'dart:math' as math;

import '../../domain/training_plan.dart';
import '../planning/planning_models.dart';

/// Eine eigene rennähnliche Einheit: Grundlage, um s zu lernen.
class RaceResult {
  const RaceResult({
    required this.id,
    required this.day,
    required this.distanceKm,
    required this.seconds,
  });

  final String id;
  final CalendarDay day;
  final double distanceKm;
  final int seconds;
}

/// Durchschnittliche Trainingsstunden pro Woche in den [weeks] Wochen vor
/// [day]. [sessions] sind (startUtcUs, Dauer in s) ohne Duplikate. Null,
/// wenn weniger als die Hälfte der Wochen Daten hat – dann ist eine
/// Datenlücke wahrscheinlicher als eine Trainingspause.
///
/// [timeConstantWeeks]: weighted like the Banister kernel of
/// [GoalForecastModel] (week k before [day] with e^(−k/τ)), so the hours
/// that built today's form count most. Flat without it. XC-PROGNOSE-3
/// (real data 01.12.2026): two almost empty months before four weeks of
/// 5–7 h gave a flat Ist of 2,7 h; the forecast then credited the plan
/// with a jump from 2,7 h it never makes and promised 21 minutes on 50 km.
double? weeklyHoursBefore(
  CalendarDay day,
  Iterable<(int startedAtUtcUs, int durationSeconds)> sessions, {
  int weeks = 12,
  double? timeConstantWeeks,
}) {
  final end = DateTime.utc(day.year, day.month, day.day);
  final start = end.subtract(Duration(days: 7 * weeks));
  final perWeek = List<double>.filled(weeks, 0);
  final activeWeeks = <int>{};
  for (final (startedAt, duration) in sessions) {
    final time = DateTime.fromMicrosecondsSinceEpoch(startedAt, isUtc: true);
    if (time.isBefore(start) || !time.isBefore(end)) continue;
    final k = time.difference(start).inDays ~/ 7;
    perWeek[k] += duration / 3600;
    activeWeeks.add(k);
  }
  if (activeWeeks.length * 2 < weeks) return null;
  var sum = 0.0, weights = 0.0;
  for (var k = 0; k < weeks; k++) {
    // k = 0 is the oldest week.
    final w = timeConstantWeeks == null
        ? 1.0
        : math.exp(-(weeks - 1 - k) / timeConstantWeeks);
    sum += w * perWeek[k];
    weights += w;
  }
  return sum / weights;
}

/// Eine Zeit mit 80-%-Spanne.
class TimeRange {
  const TimeRange(this.seconds, this.fastest, this.slowest);

  final int seconds;
  final int fastest;
  final int slowest;
}

/// Form heute → Renntag → Lücke zur Zielzeit.
class GoalOutlook {
  const GoalOutlook({
    required this.currentForm,
    required this.raceDay,
    required this.plannedWeeklyHours,
    this.currentWeeklyHours = 0,
    required this.effectiveWeeklyHours,
    required this.sensitivity,
    required this.sensitivitySd,
    required this.effortCount,
    this.targetSeconds,
    this.targetProbability,
    this.requiredWeeklyHours,
  });

  final TimeRange currentForm;
  final TimeRange raceDay;
  final double plannedWeeklyHours;

  /// Wochenstunden der letzten Wochen (Ist), von denen die Prognose ausgeht.
  final double currentWeeklyHours;

  /// Stunden, die bis zum Rennen tatsächlich wirksam werden.
  final double effectiveWeeklyHours;

  /// Persönliche Umfangsempfindlichkeit (1 = Studiendurchschnitt).
  final double sensitivity;
  final double sensitivitySd;

  /// Rennähnliche Einheiten mit bekannten Wochenstunden, aus denen s gelernt
  /// wurde.
  final int effortCount;
  final int? targetSeconds;

  /// Wahrscheinlichkeit, die Zielzeit zu erreichen oder zu unterbieten.
  final double? targetProbability;

  /// Stunden ab heute, mit denen die mittlere Prognose die Zielzeit trifft.
  /// Null mit Zielzeit: bis zum Renntag auch mit 20 h nicht erreichbar.
  final double? requiredWeeklyHours;

  /// Lücke zwischen Prognose am Renntag und Zielzeit (positiv = zu langsam).
  int? get gapSeconds =>
      targetSeconds == null ? null : raceDay.seconds - targetSeconds!;

  bool get targetOutOfReach =>
      targetSeconds != null && requiredWeeklyHours == null;

  bool get needsMoreHours =>
      requiredWeeklyHours != null &&
      requiredWeeklyHours! > plannedWeeklyHours + 0.05;

  /// s ist durch eigene Daten messbar eingegrenzt (SD < 0,4 statt 0,5).
  bool get sensitivityLearned => sensitivitySd < 0.4;
}

class GoalForecastModel {
  const GoalForecastModel({
    this.volumeInsensitiveShare = 1.42,
    this.decayPerWeeklyHour = 0.0053 * 11.0,
    this.maxWeeklyHours = 20,
    this.adaptationTimeConstantWeeks = 6,
    this.maxWeeklyRamp = 0.10,
    this.maintenanceVolumeFraction = 1 / 3,
    this.maintenanceWeeks = 15,
    this.formSd = 0.03,
    this.conditionSd = 0.04,
    this.sensitivityPriorSd = 0.5,
    this.riegelExponent = 1.06,
  });

  final double volumeInsensitiveShare;
  final double decayPerWeeklyHour;
  final double maxWeeklyHours;
  final double adaptationTimeConstantWeeks;
  final double maxWeeklyRamp;
  final double maintenanceVolumeFraction;
  final double maintenanceWeeks;
  final double formSd;
  final double conditionSd;
  final double sensitivityPriorSd;
  final double riegelExponent;

  static const _z80 = 1.2815515655446004;

  double g(double hours) => math.log(
    volumeInsensitiveShare +
        math.exp(-decayPerWeeklyHour * hours.clamp(0, maxWeeklyHours)),
  );

  /// Wirksame Stunden am Renntag (Banister-Kern, Aufbau-Rampe).
  double effectiveHours(double now, double planned, double weeks) {
    final w = math.max(0, weeks).floor();
    var fitness = now * math.exp(-w / adaptationTimeConstantWeeks);
    var hours = now;
    for (var t = 0; t < w; t++) {
      hours = planned > now
          ? math.min(planned, math.max(hours, 0.5) * (1 + maxWeeklyRamp))
          : planned;
      fitness +=
          hours *
          (math.exp(-(w - t - 1) / adaptationTimeConstantWeeks) -
              math.exp(-(w - t) / adaptationTimeConstantWeeks));
    }
    return fitness;
  }

  /// Posterior von s aus eigenen Einheiten: Regression von ln(Zeit, auf die
  /// Zieldistanz normiert) auf g(Stunden davor), Niveau frei, s ~ N(1; 0,5²).
  (double mean, double sd, int count) sensitivity(
    List<RaceResult> efforts,
    double? Function(RaceResult effort) hoursOf,
    double goalDistanceKm,
  ) {
    final ys = <double>[];
    final xs = <double>[];
    for (final e in efforts) {
      final h = hoursOf(e);
      if (h == null || e.distanceKm <= 0 || e.seconds <= 0) continue;
      ys.add(
        math.log(e.seconds) +
            riegelExponent * math.log(goalDistanceKm / e.distanceKm),
      );
      xs.add(g(h));
    }
    final prior = 1 / (sensitivityPriorSd * sensitivityPriorSd);
    if (xs.length < 2) return (1, sensitivityPriorSd, xs.length);
    // Niveau herausgerechnet (zentriert): nur die Streuung der Stunden
    // informiert s.
    final xMean = xs.reduce((a, b) => a + b) / xs.length;
    final yMean = ys.reduce((a, b) => a + b) / ys.length;
    var sxx = 0.0;
    var sxy = 0.0;
    for (var i = 0; i < xs.length; i++) {
      sxx += (xs[i] - xMean) * (xs[i] - xMean);
      sxy += (xs[i] - xMean) * (ys[i] - yMean);
    }
    final noise = 1 / (conditionSd * conditionSd);
    final precision = prior + noise * sxx;
    final mean = (prior * 1 + noise * sxy) / precision;
    return (mean, math.sqrt(1 / precision), xs.length);
  }

  /// Log-Mittel und Varianz am Renntag.
  (double, double, double) _raceDay({
    required int formSeconds,
    required double now,
    required double planned,
    required double weeks,
    required double s,
    required double sSd,
  }) {
    final maintenance =
        planned < now &&
        planned >= now * maintenanceVolumeFraction &&
        weeks <= maintenanceWeeks;
    final full = effectiveHours(now, planned, weeks);
    final hEff = maintenance ? (full + now) / 2 : full;
    final dg = g(hEff) - g(now);
    final spread = maintenance ? (g(full) - g(now)) / 2 / _z80 : 0.0;
    final mu = math.log(formSeconds) + s * dg;
    final variance =
        formSd * formSd +
        conditionSd * conditionSd +
        math.pow(sSd * dg, 2) +
        math.pow(s * spread, 2);
    return (mu, variance.toDouble(), hEff);
  }

  TimeRange _range(double mu, double variance) {
    final sd = math.sqrt(variance);
    return TimeRange(
      math.exp(mu).round(),
      math.exp(mu - _z80 * sd).round(),
      math.exp(mu + _z80 * sd).round(),
    );
  }

  /// Null ohne Formstand, Termin oder Distanz.
  GoalOutlook? outlook({
    required int? formSeconds,
    required TrainingGoal goal,
    required double plannedWeeklyHours,
    required CalendarDay today,
    double? currentWeeklyHours,
    int? targetSeconds,
    List<RaceResult> efforts = const [],
    double? Function(RaceResult effort)? hoursOf,
  }) {
    final day = goal.day;
    final km = goal.distanceKm;
    if (formSeconds == null || formSeconds <= 0 || day == null) return null;
    if (km == null || km <= 0) return null;
    final target = targetSeconds ?? goal.targetSeconds;
    final now = currentWeeklyHours ?? plannedWeeklyHours;
    final weeks = today.daysUntil(day) / 7;
    final (s, sSd, count) = hoursOf == null
        ? (1.0, sensitivityPriorSd, 0)
        : sensitivity(efforts, hoursOf, km);

    (double, double, double) at(double planned) => _raceDay(
      formSeconds: formSeconds,
      now: now,
      planned: planned,
      weeks: weeks,
      s: s,
      sSd: sSd,
    );

    final (mu, variance, hEff) = at(plannedWeeklyHours);
    double? probability;
    double? required;
    if (target != null && target > 0) {
      probability = _normalCdf((math.log(target) - mu) / math.sqrt(variance));
      final lnTarget = math.log(target);
      if (at(maxWeeklyHours).$1 <= lnTarget) {
        if (at(0).$1 <= lnTarget) {
          required = 0;
        } else {
          var low = 0.0;
          var high = maxWeeklyHours;
          for (var i = 0; i < 40; i++) {
            final mid = (low + high) / 2;
            if (at(mid).$1 <= lnTarget) {
              high = mid;
            } else {
              low = mid;
            }
          }
          required = high;
        }
      }
    }
    return GoalOutlook(
      currentForm: _range(
        math.log(formSeconds),
        formSd * formSd + conditionSd * conditionSd,
      ),
      raceDay: _range(mu, variance),
      plannedWeeklyHours: plannedWeeklyHours,
      currentWeeklyHours: now,
      effectiveWeeklyHours: hEff,
      sensitivity: s,
      sensitivitySd: sSd,
      effortCount: count,
      targetSeconds: target,
      targetProbability: probability,
      requiredWeeklyHours: required,
    );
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

/// Kurzbegründung für die Oberfläche.
String describeOutlook(GoalOutlook o) {
  final b = StringBuffer(
    'Bis zum Rennen wirken etwa '
    '${formatWeeklyHours(o.effectiveWeeklyHours)} pro Woche. ',
  );
  if (o.sensitivityLearned) {
    b.write(
      'Aus ${o.effortCount} eigenen rennähnlichen Einheiten: Du reagierst auf '
      'Umfang mit etwa ${(o.sensitivity * 100).round()} % der Studienwirkung. ',
    );
  } else {
    b.write(
      'Wie stark du persönlich auf mehr Stunden reagierst, lernt GIULIA aus '
      'deinen rennähnlichen Einheiten – bis dahin gilt der Studiendurchschnitt. ',
    );
  }
  b.write('Die Spanne enthält Schnee, Wachs und Tagesform am Renntag.');
  return b.toString();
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
const goalForecastSources = <String>[
  'Tanda G. (2011) Prediction of marathon performance time on the basis of '
      'training indices. J Hum Sport Exerc 6(3), doi:10.4100/jhse.2011.63.05.',
  'Banister E.W. et al. (1975) A systems model of training for athletic '
      'performance. Aust J Sports Med 7:57–61.',
  'Busso T. (2003) Variable dose-response relationship between exercise '
      'training and performance. Med Sci Sports Exerc 35(7):1188–1195.',
  'Spiering B.A., Mujika I. et al. (2021) Maintaining physical performance: '
      'the minimal dose of exercise needed. J Strength Cond Res 35(5):1449–1458.',
  'Riegel P.S. (1981) Athletic records and human endurance. Am Sci 69:285–290.',
];
