/// Objektive Erholungssignale einer Nacht im Vergleich zur persönlichen Basis.
///
/// Regel XC-ERHOLUNG-2 (Praxisheuristik). HRV wird ln-transformiert gegen
/// Mittelwert und Standardabweichung der vorangegangenen Messtage geprüft,
/// wie es für die tägliche Steuerung mit nächtlicher HRV beschrieben ist
/// (Plews et al. 2013; Buchheit 2014). Ruhepuls und Schlafdauer gelten als
/// ergänzende Signale. Ein einzelnes leicht auffälliges Signal ändert die
/// Entscheidung nicht; erst mehrere oder ein deutliches Signal tun das.
/// Fehlt die Basis (weniger als sieben Messtage), wird nichts abgeleitet.
///
/// Dazu der Sieben-Tage-Trend (Audit 29.11.2026): Einzelne Nächte schwanken
/// stark (Tag-zu-Tag-CV der HRV rund 7–10 %), eine aufsummierte Ermüdung
/// zeigt sich zuerst im gleitenden Sieben-Tage-Mittel von ln HRV (Plews et
/// al. 2012, doi:10.1007/s00421-012-2354-4; Plews et al. 2013,
/// doi:10.1007/s40279-013-0071-8). HRV-gesteuerte Studien trainieren locker,
/// sobald dieses Mittel unter die kleinste relevante Änderung (Basis −
/// 0,5 SD) fällt (Vesterinen et al. 2016, doi:10.1249/MSS.0000000000000910;
/// Javaloyes et al. 2019, doi:10.1123/ijspp.2018-0122). Basis sind die
/// acht Wochen vor dem Sieben-Tage-Fenster, damit ein anhaltender Abfall die
/// Basis nicht nach drei Wochen zur neuen Normalität macht (die Simulation
/// zeigte sonst nach 20 Tagen mit −20 % HRV wieder einen Stufentest); mindestens 4 von 7 Nächten (Plews et al. 2014,
/// doi:10.1123/ijspp.2013-0455: ab 3 Messungen pro Woche valide).
/// Einzelnacht und Trend sind ein Signal (beide HRV): Liegen beide unter der
/// Basis, zählt das wie ein deutliches Signal.
///
/// XC-ERHOLUNG-4 (11.12.2026) · Zwei tiefe Nächte in Folge: Liegen die HRV
/// der Nacht und die der Nacht davor beide mehr als 1 SD unter der Basis
/// und fällt der 7-Tage-Schnitt unter das Basismittel, hält das die harte
/// Einheit zurück, auch wenn keine Nacht allein «sehr tief» ist und der
/// Schnitt die kleinste relevante Änderung noch nicht unterschreitet. Eine
/// einzelne tiefe Nacht ist Rauschen (7–10 % Tag-zu-Tag-Schwankung), eine
/// zweite in Folge bei fallendem Schnitt ist der Beginn des Abfalls, den
/// der 7-Tage-Schnitt erst Tage später zeigt (Plews et al. 2012, 2013).
/// Ohne HRV gilt dasselbe für den Ruhepuls: zwei Morgen in Folge mindestens
/// 3 bpm über dem eigenen Median (Buchheit 2014). Die Schwellen 1 SD und
/// 3 bpm über zwei Tage sind Trainingspraxis.
library;

import 'dart:math' as math;

enum RecoverySignalLevel { normal, low, veryLow }

enum ObjectiveRecoveryStatus { unknown, normal, strained, severe }

class ObjectiveRecoverySignal {
  const ObjectiveRecoverySignal({
    required this.label,
    required this.value,
    required this.baseline,
    required this.level,
    this.isHrv = false,
  });

  final String label;

  /// Nightly HRV and its seven-day trend are one physiological signal.
  final bool isHrv;
  final String value;
  final String baseline;
  final RecoverySignalLevel level;

  String get summary => '$label $value (Basis $baseline)';
}

class ObjectiveRecoveryContext {
  const ObjectiveRecoveryContext({
    required this.signals,
    this.source = 'Garmin',
    this.hrvLowTwice = false,
    this.pulseHighTwice = false,
  });

  /// XC-ERHOLUNG-4 · Zwei HRV-Nächte in Folge mehr als 1 SD unter der
  /// Basis, der 7-Tage-Schnitt unter dem Basismittel.
  final bool hrvLowTwice;

  /// XC-ERHOLUNG-4 · Zwei Morgen in Folge Ruhepuls mindestens
  /// [pulseTwiceDelta] bpm über dem eigenen Median.
  final bool pulseHighTwice;

  /// Ab dieser Abweichung (SD von ln HRV) gilt eine Nacht als tief.
  static const lowNightZ = -1.0;

  /// Ruhepuls über dem Median, der an zwei Morgen in Folge zurückhält.
  static const pulseTwiceDelta = 3.0;

  static const minimumBaselineDays = 7;

  /// Seven-day trend: window, nights needed in it, baseline nights needed.
  static const trendDays = 7;
  static const trendMinimumNights = 4;
  static const trendBaselineDays = 56;
  static const trendMinimumBaseline = 14;

  /// Smallest worthwhile change as a share of the baseline SD.
  static const swcFactor = 0.5;

  final List<ObjectiveRecoverySignal> signals;
  final String source;

  /// Builds the context from daily values, oldest first; the last entry is
  /// the night before the decision. Null marks a day without measurement.
  factory ObjectiveRecoveryContext.fromSeries({
    required List<double?> hrvMs,
    required List<double?> restingHeartRate,
    required List<double?> sleepSeconds,
  }) {
    final signals = <ObjectiveRecoverySignal>[];
    var hrvLowTwice = false;
    var pulseHighTwice = false;
    final hrv = _split(hrvMs);
    if (hrv != null) {
      final logs = [for (final v in hrv.baseline) math.log(v)];
      final mean = logs.reduce((a, b) => a + b) / logs.length;
      final sd = math.sqrt(
        logs.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
            (logs.length - 1),
      );
      final z = sd <= 0 ? 0.0 : (math.log(hrv.today) - mean) / sd;
      // XC-ERHOLUNG-4: the night before against its own baseline.
      final prior = hrvMs.length < 2
          ? null
          : _split(hrvMs.sublist(0, hrvMs.length - 1));
      if (prior != null && z < lowNightZ) {
        final pl = [for (final v in prior.baseline) math.log(v)];
        final pm = pl.reduce((a, b) => a + b) / pl.length;
        final psd = math.sqrt(
          pl.map((v) => (v - pm) * (v - pm)).reduce((a, b) => a + b) /
              (pl.length - 1),
        );
        final pz = psd <= 0 ? 0.0 : (math.log(prior.today) - pm) / psd;
        final week = [
          for (final v in hrvMs.sublist(math.max(0, hrvMs.length - trendDays)))
            if (v != null && v > 0) math.log(v),
        ];
        final weekMean = week.reduce((a, b) => a + b) / week.length;
        hrvLowTwice = pz < lowNightZ && weekMean < mean;
      }
      signals.add(
        ObjectiveRecoverySignal(
          label: hrvLabel,
          isHrv: true,
          value: '${hrv.today.round()} ms',
          baseline: '${math.exp(mean).round()} ms',
          level: z < -2
              ? RecoverySignalLevel.veryLow
              : z < -1
              ? RecoverySignalLevel.low
              : RecoverySignalLevel.normal,
        ),
      );
    }
    final trend = _trend(hrvMs);
    if (trend != null) signals.add(trend);
    final pulse = _split(restingHeartRate);
    if (pulse != null) {
      final sorted = [...pulse.baseline]..sort();
      final mid = sorted.length ~/ 2;
      final median = sorted.length.isOdd
          ? sorted[mid]
          : (sorted[mid - 1] + sorted[mid]) / 2;
      final delta = pulse.today - median;
      final yesterday = restingHeartRate.length < 2
          ? null
          : restingHeartRate[restingHeartRate.length - 2];
      pulseHighTwice =
          delta >= pulseTwiceDelta &&
          yesterday != null &&
          yesterday > 0 &&
          yesterday - median >= pulseTwiceDelta;
      signals.add(
        ObjectiveRecoverySignal(
          label: 'Ruhepuls',
          value: '${pulse.today.round()} bpm',
          baseline: '${median.round()} bpm',
          level: delta >= 8
              ? RecoverySignalLevel.veryLow
              : delta >= 5
              ? RecoverySignalLevel.low
              : RecoverySignalLevel.normal,
        ),
      );
    }
    final sleep = _split(sleepSeconds);
    final lastSleep = sleepSeconds.isEmpty ? null : sleepSeconds.last;
    if (lastSleep != null && lastSleep > 0) {
      final hours = lastSleep / 3600;
      final base = sleep == null
          ? null
          : sleep.baseline.reduce((a, b) => a + b) /
                sleep.baseline.length /
                3600;
      final relative = base == null ? 1.0 : hours / base;
      signals.add(
        ObjectiveRecoverySignal(
          label: 'Schlaf',
          value: _hours(hours),
          baseline: base == null ? 'offen' : _hours(base),
          level: hours < 5
              ? RecoverySignalLevel.veryLow
              : hours < 6 || relative < .75
              ? RecoverySignalLevel.low
              : RecoverySignalLevel.normal,
        ),
      );
    }
    return ObjectiveRecoveryContext(
      signals: signals,
      hrvLowTwice: hrvLowTwice,
      pulseHighTwice: pulseHighTwice,
    );
  }

  /// Levels with nightly HRV and its trend merged into one HRV signal:
  /// the worse of the two, one step worse when both are below the baseline.
  List<RecoverySignalLevel> get _levels {
    final hrv = [
      for (final s in signals)
        if (s.isHrv) s.level,
    ];
    final other = [
      for (final s in signals)
        if (!s.isHrv) s.level,
    ];
    if (hrv.isEmpty) return other;
    final flagged = hrv.where((l) => l != RecoverySignalLevel.normal).length;
    final worst = hrv.reduce((a, b) => a.index >= b.index ? a : b);
    return [...other, flagged >= 2 ? RecoverySignalLevel.veryLow : worst];
  }

  int _count(RecoverySignalLevel level) =>
      _levels.where((l) => l == level).length;

  ObjectiveRecoveryStatus get status {
    if (signals.isEmpty) return ObjectiveRecoveryStatus.unknown;
    final veryLow = _count(RecoverySignalLevel.veryLow);
    final low = _count(RecoverySignalLevel.low);
    if (veryLow >= 2 || (veryLow == 1 && low >= 1)) {
      return ObjectiveRecoveryStatus.severe;
    }
    if (veryLow == 1 || low >= 2) return ObjectiveRecoveryStatus.strained;
    return ObjectiveRecoveryStatus.normal;
  }

  /// XC-ERHOLUNG-3 · Die Nacht spricht für eine harte Einheit: HRV der
  /// Nacht gemessen und jedes Signal (HRV, 7-Tage-Trend, Ruhepuls, Schlaf)
  /// im eigenen Normalbereich. Ohne HRV der Nacht gibt es keine Freigabe;
  /// dann gilt der geplante Abstand. HRV-gesteuertes Training legt harte
  /// Einheiten auf Tage mit HRV im Normalbereich (Kiviniemi et al. 2007,
  /// 2010; Vesterinen et al. 2016; Javaloyes et al. 2019).
  bool get releasesHard =>
      signals.any((s) => s.isHrv && s.label == hrvLabel) &&
      signals.every((s) => s.level == RecoverySignalLevel.normal);

  /// XC-HRV-1 · Die HRV hält die harte Einheit zurück: Der 7-Tage-Schnitt
  /// von ln HRV liegt unter dem eigenen Normalbereich (kleinste relevante
  /// Änderung, 0,5 SD), oder die Nacht liegt sehr tief (mehr als 2 SD).
  /// HRV-gesteuerte Studien trainieren dann locker (Vesterinen et al. 2016;
  /// Javaloyes et al. 2019). Eine einzelne, nur mäßig tiefe Nacht hält
  /// nicht zurück: Einzelne Nächte schwanken um 7–10 %, der gleitende
  /// Schnitt trägt die Aussage (Plews et al. 2012, 2013).
  ///
  /// XC-ERHOLUNG-4: dazu zwei tiefe Nächte in Folge bei fallendem Schnitt
  /// ([hrvLowTwice]).
  bool get holdsHard =>
      hrvLowTwice ||
      signals.any(
        (s) =>
            s.isHrv &&
            (s.label == hrvLabel
                ? s.level == RecoverySignalLevel.veryLow
                : s.level != RecoverySignalLevel.normal),
      );

  /// One sentence on the HRV of the morning, for the day's reason.
  String get hrvSummary => [
    for (final s in signals)
      if (s.isHrv) s.summary,
    if (hrvLowTwice) 'die zweite tiefe Nacht in Folge',
  ].join(', ');

  /// The resting pulse part of the morning in words, XC-ERHOLUNG-4 included.
  static const pulseTwiceText = 'den zweiten Morgen in Folge erhöht';

  static const hrvLabel = 'HRV nachts';

  List<ObjectiveRecoverySignal> get flagged => [
    for (final s in signals)
      if (s.level != RecoverySignalLevel.normal) s,
  ];

  String get explanation => signals.isEmpty
      ? 'Keine $source-Erholungswerte der letzten Nacht.'
      : '$source letzte Nacht: ${signals.map((s) => s.summary).join(', ')}.';

  /// XC-UMFANG-5: the level of the seven-day trend for a series ending
  /// with the morning in question; null without enough nights.
  static RecoverySignalLevel? trendLevel(List<double?> hrvMs) =>
      _trend(hrvMs)?.level;

  /// Seven-day rolling mean of ln HRV against the 28 days before it.
  static ObjectiveRecoverySignal? _trend(List<double?> series) {
    if (series.length < trendDays + trendMinimumBaseline) return null;
    final window = series.sublist(series.length - trendDays);
    final nights = [
      for (final v in window)
        if (v != null && v > 0) math.log(v),
    ];
    if (nights.length < trendMinimumNights) return null;
    final before = series.sublist(0, series.length - trendDays);
    final base = [
      for (final v
          in before.length > trendBaselineDays
              ? before.sublist(before.length - trendBaselineDays)
              : before)
        if (v != null && v > 0) math.log(v),
    ];
    if (base.length < trendMinimumBaseline) return null;
    final mean = base.reduce((a, b) => a + b) / base.length;
    final sd = math.sqrt(
      base.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
          (base.length - 1),
    );
    final rolling = nights.reduce((a, b) => a + b) / nights.length;
    final level = sd <= 0
        ? RecoverySignalLevel.normal
        : rolling < mean - 2 * swcFactor * sd
        ? RecoverySignalLevel.veryLow
        : rolling < mean - swcFactor * sd
        ? RecoverySignalLevel.low
        : RecoverySignalLevel.normal;
    return ObjectiveRecoverySignal(
      label: 'HRV 7-Tage-Schnitt',
      isHrv: true,
      value: '${math.exp(rolling).round()} ms',
      baseline: '${math.exp(mean).round()} ms',
      level: level,
    );
  }

  static ({double today, List<double> baseline})? _split(List<double?> series) {
    if (series.isEmpty) return null;
    final today = series.last;
    if (today == null || today <= 0) return null;
    final baseline = [
      for (final v in series.take(series.length - 1))
        if (v != null && v > 0) v,
    ];
    final recent = baseline.length > 28
        ? baseline.sublist(baseline.length - 28)
        : baseline;
    if (recent.length < minimumBaselineDays) return null;
    return (today: today, baseline: recent);
  }

  static String _hours(double h) {
    final minutes = (h * 60).round();
    return '${minutes ~/ 60} h ${(minutes % 60).toString().padLeft(2, '0')} min';
  }
}
