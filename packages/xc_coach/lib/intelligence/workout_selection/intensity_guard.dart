/// Wann heute keine harte Einheit gesetzt wird — aus zwei Gründen, die
/// beide die Intensität betreffen, nie die Sportart oder den Umfang:
///
/// ## 1. Intensitätsverteilung (≈ 80/20)
///
/// Leistungsstarke Langläufer trainieren rund 80 % ihrer Einheiten locker und
/// höchstens etwa 20 % hart (Seiler & Kjerland 2006, Scand J Med Sci Sports
/// 16(1); Seiler 2010, Int J Sports Physiol Perform 5(3); Sandbakk & Holmberg
/// 2017, Int J Sports Physiol Perform 12(8)). Gezählt wird in Einheiten
/// («session-goal approach»), nicht in Minuten: Bei einer Einheit pro Tag
/// sind das je nach Woche 1–3 harte Einheiten in sieben Tagen.
///
/// Eine Einheit gilt als hart, wenn sie mindestens 15 Minuten im Bereich ab
/// Zone 3 (Schwelle) enthält. Einheiten ohne Herzfrequenzzonen werden nicht
/// geraten, sondern als unbekannt ausgewiesen.
///
/// ## 2. Tagesform aus Messwerten (HRV, Ruhepuls, Schlaf)
///
/// HRV-gesteuertes Training — hart nur, wenn die nächtliche HRV im
/// persönlichen Normalbereich liegt — erzielt mindestens gleiche, oft bessere
/// Anpassungen als ein fester Plan (Kiviniemi et al. 2007, Eur J Appl
/// Physiol 101(6); Vesterinen et al. 2016, Med Sci Sports Exerc 48(7);
/// Javaloyes et al. 2019, Int J Sports Physiol Perform 14(2)). Referenz ist
/// der persönliche Mittelwert der letzten 28 Tage, Grenze eine halbe
/// Standardabweichung (Plews et al. 2013, Sports Med 43(9)). Ein deutlich
/// erhöhter Ruhepuls (Buchheit 2014, Front Physiol 5:73) und sehr kurzer
/// Schlaf (Fullagar et al. 2015, Sports Med 45(2)) zählen ebenfalls.
///
/// Folge ist immer nur: **hart wird locker.** Einen Ruhetag erzwingen
/// Messwerte allein nicht — das bleibt Symptomen und Schutzregeln vorbehalten.
library;

import 'dart:math' as math;

/// Harte und lockere Einheiten der letzten sieben Tage.
class IntensityBalance {
  const IntensityBalance({
    required this.hardSessions,
    required this.easySessions,
    required this.unknownSessions,
    required this.maxHardSessions,
  });

  /// Ab dieser Zeit in Zone 3 oder höher ist eine Einheit hart.
  static const hardMinutesThreshold = 15;
  static const hardShare = 0.20;

  /// [sessionsZoneSeconds]: je Einheit der letzten sieben Tage die Zeit je
  /// Zone (`z1` … `z5`); leer, wenn die Einheit keine Zonen hat.
  /// [trainingDaysPerWeek]: geplante Trainingstage der Woche.
  factory IntensityBalance.of({
    required List<Map<String, int>> sessionsZoneSeconds,
    required int trainingDaysPerWeek,
  }) {
    var hard = 0, easy = 0, unknown = 0;
    for (final zones in sessionsZoneSeconds) {
      if (zones.isEmpty) {
        unknown++;
        continue;
      }
      final intense =
          (zones['z3'] ?? 0) + (zones['z4'] ?? 0) + (zones['z5'] ?? 0);
      if (intense >= hardMinutesThreshold * 60) {
        hard++;
      } else {
        easy++;
      }
    }
    final days = trainingDaysPerWeek <= 0 ? 5 : trainingDaysPerWeek;
    return IntensityBalance(
      hardSessions: hard,
      easySessions: easy,
      unknownSessions: unknown,
      maxHardSessions: (hardShare * days).ceil().clamp(1, 3),
    );
  }

  final int hardSessions;
  final int easySessions;
  final int unknownSessions;
  final int maxHardSessions;

  bool get hardBudgetUsed => hardSessions >= maxHardSessions;

  String get reason =>
      'In den letzten 7 Tagen $hardSessions harte und $easySessions lockere '
      'Einheiten${unknownSessions == 0 ? '' : ' ($unknownSessions ohne Herzfrequenzzonen)'}; '
      'bei etwa 80/20 sind höchstens $maxHardSessions harte vorgesehen.';
}

/// Messwerte einer Nacht bzw. eines Morgens.
class DailyReadinessSignals {
  const DailyReadinessSignals({
    required this.day,
    this.hrvMs,
    this.restingHeartRateBpm,
    this.sleepSeconds,
  });

  final DateTime day;
  final double? hrvMs;
  final double? restingHeartRateBpm;
  final double? sleepSeconds;
}

enum ReadinessSignalLevel { normal, caution, low }

class PhysiologicalReadiness {
  const PhysiologicalReadiness({required this.level, required this.findings});

  static const minimumBaselineDays = 7;

  /// Ruhepuls: ab +4 bpm auffällig, ab +7 bpm deutlich.
  static const restingHrCaution = 4.0;
  static const restingHrLow = 7.0;

  /// Schlaf unter 6 h auffällig, unter 5 h deutlich.
  static const sleepCautionSeconds = 6 * 3600.0;
  static const sleepLowSeconds = 5 * 3600.0;

  final ReadinessSignalLevel level;
  final List<String> findings;

  /// Hart wird locker: bei einem deutlichen oder zwei auffälligen Signalen.
  bool get avoidHardTraining => level == ReadinessSignalLevel.low;

  /// [today] sind die heutigen Werte, [history] die der vorangehenden Tage
  /// (bis 28). Fehlende Werte gelten als unbekannt, nie als gut oder schlecht.
  static PhysiologicalReadiness assess({
    required DailyReadinessSignals? today,
    required List<DailyReadinessSignals> history,
  }) {
    if (today == null) {
      return const PhysiologicalReadiness(
        level: ReadinessSignalLevel.normal,
        findings: [],
      );
    }
    var strong = 0, mild = 0;
    final findings = <String>[];

    // HRV: ln-transformiert, 7-Tage-Mittel gegen 28-Tage-Referenz.
    final hrvToday = today.hrvMs;
    final hrvHistory = [
      for (final h in history)
        if (h.hrvMs case final v? when v > 0) math.log(v),
    ];
    if (hrvToday != null &&
        hrvToday > 0 &&
        hrvHistory.length >= minimumBaselineDays) {
      final mean = _mean(hrvHistory);
      final sd = _sd(hrvHistory, mean);
      final recent = [math.log(hrvToday), ...hrvHistory.reversed.take(6)];
      final rolling = _mean(recent);
      if (sd > 0 && rolling < mean - 0.5 * sd) {
        strong++;
        findings.add(
          'HRV unter deinem Normalbereich (7-Tage-Mittel '
          '${math.exp(rolling).round()} ms, sonst ${math.exp(mean).round()} ms).',
        );
      }
    }

    final hrToday = today.restingHeartRateBpm;
    final hrHistory = [
      for (final h in history)
        if (h.restingHeartRateBpm case final v? when v > 0) v,
    ];
    if (hrToday != null && hrHistory.length >= minimumBaselineDays) {
      final delta = hrToday - _mean(hrHistory);
      if (delta >= restingHrLow) {
        strong++;
        findings.add('Ruhepuls ${delta.round()} bpm über deinem Mittel.');
      } else if (delta >= restingHrCaution) {
        mild++;
        findings.add('Ruhepuls leicht erhöht (+${delta.round()} bpm).');
      }
    }

    final sleep = today.sleepSeconds;
    if (sleep != null && sleep > 0) {
      final hours = (sleep / 3600).toStringAsFixed(1).replaceAll('.', ',');
      if (sleep < sleepLowSeconds) {
        strong++;
        findings.add('Nur $hours h geschlafen.');
      } else if (sleep < sleepCautionSeconds) {
        mild++;
        findings.add('Kurzer Schlaf ($hours h).');
      }
    }

    final level = strong > 0 || mild >= 2
        ? ReadinessSignalLevel.low
        : mild == 1
        ? ReadinessSignalLevel.caution
        : ReadinessSignalLevel.normal;
    return PhysiologicalReadiness(
      level: level,
      findings: List.unmodifiable(findings),
    );
  }

  static double _mean(List<double> v) =>
      v.fold(0.0, (a, b) => a + b) / v.length;

  static double _sd(List<double> v, double mean) => v.length < 2
      ? 0
      : math.sqrt(
          v.fold(0.0, (a, b) => a + (b - mean) * (b - mean)) / (v.length - 1),
        );
}
