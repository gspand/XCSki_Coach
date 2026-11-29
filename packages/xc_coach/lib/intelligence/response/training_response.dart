/// XC-REAKTION-1 · Individuelle Trainingsreaktion.
///
/// Der Coach lernt aus den eigenen Nächten des Athleten, wie stark ihn eine
/// Art von Trainingstag belastet: nächtliche HRV am nächsten und
/// übernächsten Morgen, ln-transformiert gegen die persönliche Basis der
/// 28 Tage davor (Plews et al. 2013, doi:10.1007/s40279-013-0071-8;
/// Buchheit 2014, doi:10.3389/fphys.2014.00073). Kleinste bedeutsame
/// Änderung: 0,5 Standardabweichungen der Basis. Bei Langläufern zeigt die
/// HRV Belastungs- und Ermüdungsmuster individuell (Schmitt et al. 2018,
/// M17); HRV-gesteuertes Training ist im Mittel mindestens gleichwertig
/// (Düking et al. 2021, M06).
///
/// Beobachtung, kein Experiment: Ein Befund gilt erst ab [minimumN] Fällen
/// und wenn das 95-%-Konfidenzintervall eindeutig ist. Unklare Befunde
/// ändern nichts. Schlaf, Stress oder Krankheit können Werte überlagern.
library;

import 'dart:math' as math;

import '../../domain/training_plan.dart' show CalendarDay;

/// Art eines Trainingstages für die Reaktionsanalyse.
enum ResponseCategory {
  rest('Ruhetag'),
  easy('lockerer Tag'),
  long('langer Tag (ab 2 h)'),
  intense('intensiver Tag');

  const ResponseCategory(this.label);
  final String label;
}

enum ResponseVerdict {
  /// Weniger als [TrainingResponseModel.minimumN] Fälle.
  insufficient('zu wenige Fälle'),

  /// Das Konfidenzintervall schließt eine bedeutsame Senkung aus.
  tolerated('gut verkraftet'),

  /// Im Mittel bedeutsam unter der Basis, Intervall eindeutig unter null.
  costly('belastet dich spürbar'),

  /// Weder das eine noch das andere belegt.
  unclear('unklar');

  const ResponseVerdict(this.label);
  final String label;
}

/// Ein Kalendertag mit Training und Morgenwerten.
class ResponseDay {
  const ResponseDay({
    required this.day,
    this.minutes = 0,
    this.intense = false,
    this.known = true,
    this.hrvMs,
    this.restingHr,
  });

  final CalendarDay day;

  /// Aufgezeichnete Trainingsminuten (Dubletten einmal).
  final int minutes;

  /// Echter intensiver Reiz (HF, Leistung oder Selbstauskunft).
  final bool intense;

  /// Training bzw. Trainingsfreiheit ist belegt (Einheit oder laut Uhr
  /// trainingsfrei). Unbekannte Tage zählen nicht als Ruhetag.
  final bool known;

  /// Nächtliche HRV am Morgen dieses Tages (Nacht davor).
  final double? hrvMs;

  /// Ruhepuls dieses Tages.
  final double? restingHr;

  ResponseCategory? get category {
    if (!known) return null;
    if (intense) return ResponseCategory.intense;
    if (minutes >= TrainingResponseModel.longMinutes) {
      return ResponseCategory.long;
    }
    if (minutes >= TrainingResponseModel.trainedMinutes) {
      return ResponseCategory.easy;
    }
    return ResponseCategory.rest;
  }
}

/// Befund für eine Kategorie und einen Abstand (1 = nächster Morgen).
class ResponseFinding {
  const ResponseFinding({
    required this.category,
    required this.lag,
    required this.n,
    this.meanZ,
    this.ciLow,
    this.ciHigh,
    this.meanRhrDelta,
    required this.verdict,
  });

  final ResponseCategory category;
  final int lag;
  final int n;

  /// Mittlere ln-HRV-Abweichung in Standardabweichungen der Basis.
  final double? meanZ;
  final double? ciLow;
  final double? ciHigh;

  /// Mittlere Ruhepulsabweichung gegen den Basis-Median (bpm).
  final double? meanRhrDelta;
  final ResponseVerdict verdict;

  String get morning =>
      lag == 1 ? 'am nächsten Morgen' : 'am übernächsten Morgen';

  String get summary {
    if (meanZ == null) return '${category.label} $morning: n = $n, zu wenige Fälle';
    String f(double v) =>
        '${v >= 0 ? '+' : '−'}${v.abs().toStringAsFixed(2).replaceAll('.', ',')}';
    return '${category.label} $morning: HRV ${f(meanZ!)} SD '
        '(95-%-KI ${f(ciLow!)} bis ${f(ciHigh!)}, n = $n)'
        '${meanRhrDelta == null ? '' : ', Ruhepuls ${f(meanRhrDelta!)} bpm'}'
        ' – ${verdict.label}';
  }

  Map<String, Object?> toJson() => {
    'category': category.name,
    'lag': lag,
    'n': n,
    'meanZ': meanZ,
    'ciLow': ciLow,
    'ciHigh': ciHigh,
    'meanRhrDelta': meanRhrDelta,
    'verdict': verdict.name,
    'summary': summary,
  };
}

/// Gelernte individuelle Reaktion eines Athleten.
class TrainingResponseProfile {
  const TrainingResponseProfile({
    required this.findings,
    required this.from,
    required this.to,
    required this.nights,
  });

  static const empty = TrainingResponseProfile(
    findings: [],
    from: null,
    to: null,
    nights: 0,
  );

  final List<ResponseFinding> findings;
  final CalendarDay? from;
  final CalendarDay? to;

  /// Nächte mit HRV im Zeitraum.
  final int nights;

  ResponseFinding? of(ResponseCategory c, int lag) =>
      findings.where((f) => f.category == c && f.lag == lag).firstOrNull;

  /// Zwei Tage nach intensiven Einheiten ist die HRV noch bedeutsam
  /// gesenkt: ein dritter lockerer Tag folgt.
  bool get intenseNeedsThirdEasyDay =>
      of(ResponseCategory.intense, 2)?.verdict == ResponseVerdict.costly;

  /// Lange Tage senken die HRV am nächsten Morgen bedeutsam: danach kein
  /// intensiver Tag.
  bool get longNeedsEasyNextDay =>
      of(ResponseCategory.long, 1)?.verdict == ResponseVerdict.costly;

  String? get intenseReason => intenseNeedsThirdEasyDay
      ? 'Deine eigene Erholung (XC-REAKTION-1): '
            '${of(ResponseCategory.intense, 2)!.summary}. '
            'Darum drei statt zwei lockere Tage nach einer intensiven Einheit.'
      : null;

  String? get longReason => longNeedsEasyNextDay
      ? 'Deine eigene Erholung (XC-REAKTION-1): '
            '${of(ResponseCategory.long, 1)!.summary}. '
            'Darum nach einem langen Tag kein intensiver Reiz.'
      : null;

  Map<String, Object?> toJson() => {
    'rule': 'XC-REAKTION-1',
    'from': from?.key,
    'to': to?.key,
    'nights': nights,
    'minimumN': TrainingResponseModel.minimumN,
    'swcSd': TrainingResponseModel.swc,
    'intenseNeedsThirdEasyDay': intenseNeedsThirdEasyDay,
    'longNeedsEasyNextDay': longNeedsEasyNextDay,
    'findings': [for (final f in findings) f.toJson()],
  };
}

class TrainingResponseModel {
  const TrainingResponseModel._();

  /// Mindestanzahl Fälle für einen Befund.
  static const minimumN = 8;

  /// Kleinste bedeutsame Änderung in Standardabweichungen der ln-HRV-Basis.
  static const swc = 0.5;

  /// Basisfenster bis zum Trainingstag und Mindestanzahl Messnächte darin.
  static const baselineDays = 28;
  static const baselineMinimum = 14;

  static const trainedMinutes = 20;
  static const longMinutes = 120;

  /// Analysiert [days]; fehlende Kalendertage gelten als unbekannt.
  static TrainingResponseProfile analyse(List<ResponseDay> days) {
    if (days.isEmpty) return TrainingResponseProfile.empty;
    final byDay = {for (final d in days) d.day: d};
    final sorted = [...byDay.keys]..sort();
    bool stressful(ResponseCategory? c) =>
        c == null || c == ResponseCategory.intense || c == ResponseCategory.long;
    final z = <(ResponseCategory, int), List<double>>{};
    final rhr = <(ResponseCategory, int), List<double>>{};
    for (final day in sorted) {
      final d = byDay[day]!;
      final category = d.category;
      if (category == null) continue;
      // Der Vortag darf nicht selbst belastend oder unbekannt sein, sonst
      // ist die Reaktion nicht diesem Tag zuzuordnen.
      if (stressful(byDay[day.addDays(-1)]?.category)) continue;
      final logs = <double>[];
      final pulses = <double>[];
      for (var i = baselineDays - 1; i >= 0; i--) {
        final b = byDay[day.addDays(-i)];
        if (b?.hrvMs case final v? when v > 0) logs.add(math.log(v));
        if (b?.restingHr case final v? when v > 0) pulses.add(v);
      }
      if (logs.length < baselineMinimum) continue;
      final mean = _mean(logs);
      final sd = _sd(logs, mean);
      if (sd <= 0) continue;
      final median = pulses.length < baselineMinimum ? null : _median(pulses);
      for (final lag in const [1, 2]) {
        // Für den übernächsten Morgen muss der Tag dazwischen ruhig oder
        // locker sein.
        if (lag == 2 && stressful(byDay[day.addDays(1)]?.category)) continue;
        final morning = byDay[day.addDays(lag)];
        final h = morning?.hrvMs;
        if (h == null || h <= 0) continue;
        z.putIfAbsent((category, lag), () => []).add((math.log(h) - mean) / sd);
        final p = morning?.restingHr;
        if (median != null && p != null && p > 0) {
          rhr.putIfAbsent((category, lag), () => []).add(p - median);
        }
      }
    }
    final findings = <ResponseFinding>[];
    for (final c in ResponseCategory.values) {
      for (final lag in const [1, 2]) {
        final values = z[(c, lag)] ?? const <double>[];
        final pulses = rhr[(c, lag)];
        final pulse = pulses == null || pulses.isEmpty ? null : _mean(pulses);
        if (values.length < 2) {
          findings.add(
            ResponseFinding(
              category: c,
              lag: lag,
              n: values.length,
              verdict: ResponseVerdict.insufficient,
            ),
          );
          continue;
        }
        final m = _mean(values);
        final half =
            _t95(values.length - 1) *
            _sd(values, m) /
            math.sqrt(values.length);
        final low = m - half, high = m + half;
        final verdict = values.length < minimumN
            ? ResponseVerdict.insufficient
            : (m <= -swc && high < 0)
            ? ResponseVerdict.costly
            : low > -swc
            ? ResponseVerdict.tolerated
            : ResponseVerdict.unclear;
        findings.add(
          ResponseFinding(
            category: c,
            lag: lag,
            n: values.length,
            meanZ: m,
            ciLow: low,
            ciHigh: high,
            meanRhrDelta: pulse,
            verdict: verdict,
          ),
        );
      }
    }
    return TrainingResponseProfile(
      findings: findings,
      from: sorted.first,
      to: sorted.last,
      nights: days.where((d) => (d.hrvMs ?? 0) > 0).length,
    );
  }

  static double _mean(List<double> v) => v.reduce((a, b) => a + b) / v.length;

  static double _sd(List<double> v, double mean) => v.length < 2
      ? 0
      : math.sqrt(
          v.map((x) => (x - mean) * (x - mean)).reduce((a, b) => a + b) /
              (v.length - 1),
        );

  static double _median(List<double> v) {
    final s = [...v]..sort();
    final mid = s.length ~/ 2;
    return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) / 2;
  }

  /// 97,5-%-Quantil der t-Verteilung (zweiseitiges 95-%-Intervall).
  static double _t95(int df) {
    const table = [
      12.706, 4.303, 3.182, 2.776, 2.571, 2.447, 2.365, 2.306, 2.262, 2.228, //
      2.201, 2.179, 2.160, 2.145, 2.131, 2.120, 2.110, 2.101, 2.093, 2.086, //
      2.080, 2.074, 2.069, 2.064, 2.060, 2.056, 2.052, 2.048, 2.045, 2.042, //
    ];
    if (df < 1) return double.infinity;
    if (df <= table.length) return table[df - 1];
    if (df <= 60) return 2.0;
    return 1.96;
  }
}
