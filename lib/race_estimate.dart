import 'dart:math' as math;

import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'training_targets.dart';

/// A personal race time estimate from the athlete's own race-like efforts.
///
/// Basis is the best ski effort on snow of the last 18 months that was run
/// like a race (≥ 15 km, average heart rate ≥ 85 % HFmax, plausible speed).
/// It is carried over to the race distance with Riegel's endurance formula
/// t₂ = t₁ · (d₂ / d₁)^1.06. Course, snow and wax are not modelled.
class RaceEstimate {
  const RaceEstimate({
    required this.seconds,
    required this.basis,
    required this.basisSeconds,
    required this.basisKm,
    required this.basisHeartRatePercent,
    required this.basisClimbMetres,
    this.targetSeconds,
  });

  static const exponent = 1.06;
  static const minKm = 15.0;
  static const minHeartRateShare = .85;

  final int seconds;
  final NormalizedSession basis;
  final int basisSeconds;
  final double basisKm;
  final int basisHeartRatePercent;
  final double? basisClimbMetres;
  final int? targetSeconds;

  /// Seconds the target is faster than the estimate (negative: slower).
  int? get gapSeconds => targetSeconds == null ? null : seconds - targetSeconds!;

  /// Required speed-up in percent of the estimated time.
  double? get gapPercent =>
      gapSeconds == null ? null : 100 * gapSeconds! / seconds;

  /// Riegel's formula.
  static int carryOver(int seconds, double fromKm, double toKm) =>
      (seconds * math.pow(toKm / fromKm, exponent)).round();

  static RaceEstimate? of(
    CoachStore store,
    String athlete, {
    required double distanceKm,
    int? targetSeconds,
    DateTime? now,
  }) {
    final moment = now ?? DateTime.now();
    final maxHr = IntensityReferences.load(store, athlete, now: moment).maxHr;
    if (maxHr == null || distanceKm <= 0) return null;
    final from = moment.subtract(const Duration(days: 548));
    RaceEstimate? best;
    for (final s in store.storage.loadNormalizedSessions(
      athlete,
      fromUtcUs: from.microsecondsSinceEpoch,
      toUtcUs: moment.microsecondsSinceEpoch,
      limit: null,
    )) {
      final e = _candidate(s, maxHr, distanceKm, targetSeconds);
      if (e != null && (best == null || e.seconds < best.seconds)) best = e;
    }
    return best;
  }

  static RaceEstimate? _candidate(
    NormalizedSession s,
    int maxHr,
    double distanceKm,
    int? targetSeconds,
  ) {
    final m = s.modality;
    // Snow only: roller skis and the Ercolina run at different speeds.
    if (!m.isSkiing || m.isErcolina || m.isRollerSkiing) {
      return null;
    }
    final km = (s.distanceMetres ?? 0) / 1000;
    final hr = s.internalMetrics.averageHeartRateBpm;
    if (km < minKm || hr == null) return null;
    // A race is timed from start to finish; long stops mean training.
    final elapsed = s.durationSeconds;
    final moving = s.movingTimeSeconds;
    if (elapsed <= 0 || moving <= 0 || elapsed > moving * 1.1) return null;
    final kmh = km / (elapsed / 3600);
    if (kmh < 8 || kmh > 28) return null; // GPS errors and transport
    if (hr < minHeartRateShare * maxHr) return null;
    return RaceEstimate(
      seconds: carryOver(elapsed, km, distanceKm),
      basis: s,
      basisSeconds: elapsed,
      basisKm: km,
      basisHeartRatePercent: (100 * hr / maxHr).round(),
      basisClimbMetres: s.elevationGainMetres,
      targetSeconds: targetSeconds,
    );
  }

  /// «2:34:06»
  static String clock(int seconds) =>
      '${seconds ~/ 3600}:${((seconds % 3600) ~/ 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';

  String get basisLabel {
    final d = CalendarDay.ofLocal(basis.startedAtLocal);
    return '${d.day}.${d.month}.${d.year}: ${basisKm.toStringAsFixed(1).replaceAll('.', ',')} km in ${clock(basisSeconds)}'
        ' bei Ø $basisHeartRatePercent % HFmax'
        '${basisClimbMetres == null ? '' : ', ${basisClimbMetres!.round()} Hm'}';
  }

  /// A short assessment of the gap; the thresholds are a product rule.
  String get verdict {
    final p = gapPercent;
    if (p == null) return 'Keine Zielzeit gesetzt.';
    final gap = gapSeconds!.abs();
    final minutes = (gap / 60).round();
    if (p <= 0) {
      return 'Zielzeit liegt $minutes min über der Schätzung – mit heutiger Form erreichbar.';
    }
    final need =
        'Für die Zielzeit ${clock(targetSeconds!)} fehlen rund $minutes min '
        '(${p.toStringAsFixed(0)} % schneller).';
    if (p <= 4) return '$need Knapp – mit gezieltem Aufbau realistisch.';
    if (p <= 8) return '$need Ambitioniert – braucht deutliche Formsteigerung.';
    return '$need Sehr ambitioniert gegenüber der Form der Referenz.';
  }
}
