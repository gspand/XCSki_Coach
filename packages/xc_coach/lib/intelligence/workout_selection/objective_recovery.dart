/// Objektive Erholungssignale einer Nacht im Vergleich zur persönlichen Basis.
///
/// Regel XC-ERHOLUNG-2 (Praxisheuristik). HRV wird ln-transformiert gegen
/// Mittelwert und Standardabweichung der vorangegangenen Messtage geprüft,
/// wie es für die tägliche Steuerung mit nächtlicher HRV beschrieben ist
/// (Plews et al. 2013; Buchheit 2014). Ruhepuls und Schlafdauer gelten als
/// ergänzende Signale. Ein einzelnes leicht auffälliges Signal ändert die
/// Entscheidung nicht; erst mehrere oder ein deutliches Signal tun das.
/// Fehlt die Basis (weniger als sieben Messtage), wird nichts abgeleitet.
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
  });

  final String label;
  final String value;
  final String baseline;
  final RecoverySignalLevel level;

  String get summary => '$label $value (Basis $baseline)';
}

class ObjectiveRecoveryContext {
  const ObjectiveRecoveryContext({
    required this.signals,
    this.source = 'Garmin',
  });

  static const minimumBaselineDays = 7;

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
    final hrv = _split(hrvMs);
    if (hrv != null) {
      final logs = [for (final v in hrv.baseline) math.log(v)];
      final mean = logs.reduce((a, b) => a + b) / logs.length;
      final sd = math.sqrt(
        logs.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
            (logs.length - 1),
      );
      final z = sd <= 0 ? 0.0 : (math.log(hrv.today) - mean) / sd;
      signals.add(
        ObjectiveRecoverySignal(
          label: 'HRV nachts',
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
    final pulse = _split(restingHeartRate);
    if (pulse != null) {
      final sorted = [...pulse.baseline]..sort();
      final mid = sorted.length ~/ 2;
      final median = sorted.length.isOdd
          ? sorted[mid]
          : (sorted[mid - 1] + sorted[mid]) / 2;
      final delta = pulse.today - median;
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
    return ObjectiveRecoveryContext(signals: signals);
  }

  int _count(RecoverySignalLevel level) =>
      signals.where((s) => s.level == level).length;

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

  List<ObjectiveRecoverySignal> get flagged => [
    for (final s in signals)
      if (s.level != RecoverySignalLevel.normal) s,
  ];

  String get explanation => signals.isEmpty
      ? 'Keine $source-Erholungswerte der letzten Nacht.'
      : '$source letzte Nacht: ${signals.map((s) => s.summary).join(', ')}.';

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
