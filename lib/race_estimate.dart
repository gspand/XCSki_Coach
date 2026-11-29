import 'dart:math' as math;

import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'training_targets.dart';

/// A personal race time estimate from the athlete's own race-like efforts.
///
/// Basis is the best ski effort on snow of the last 18 months that was run
/// like a race (≥ 15 km, average heart rate ≥ 85 % HFmax, plausible speed).
/// It is carried over to the race distance with Riegel's endurance formula
/// t₂ = t₁ · (d₂ / d₁)^1.06 and then scaled with the change of Garmin's
/// VO₂max since that day (time ∝ 1 / VO₂max, running and cycling values
/// compared separately). Every qualifying run or ride moves VO₂max and with it
/// the estimate. Course, snow and wax are not modelled.
class RaceEstimate {
  const RaceEstimate({
    required this.seconds,
    required this.basis,
    required this.basisSeconds,
    required this.basisKm,
    required this.basisHeartRatePercent,
    required this.basisClimbMetres,
    this.targetSeconds,
    this.formFactor = 1,
    this.formNote,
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

  /// VO₂max at the basis ÷ VO₂max now (1: unchanged or unknown).
  final double formFactor;

  /// «VO₂max Laufen 55,2 → 53,9» etc.; null without comparable values.
  final String? formNote;

  /// The estimate before the form adjustment.
  int get basisEstimate => (seconds / formFactor).round();

  /// Seconds the target is faster than the estimate (negative: slower).
  int? get gapSeconds =>
      targetSeconds == null ? null : seconds - targetSeconds!;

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
    return _at(
      store,
      athlete,
      _sessions(store, athlete, moment.subtract(_window), moment),
      maxHr,
      distanceKm,
      targetSeconds,
      moment,
    );
  }

  /// The estimate as it was on every [stepDays]-th day from [from] to [to]
  /// (null where no basis existed yet) – the way towards the goal.
  static List<(DateTime, RaceEstimate?)> timeline(
    CoachStore store,
    String athlete, {
    required double distanceKm,
    required DateTime from,
    required DateTime to,
    int? targetSeconds,
    int stepDays = 7,
  }) {
    final maxHr = IntensityReferences.load(store, athlete, now: to).maxHr;
    if (maxHr == null || distanceKm <= 0) return const [];
    final sessions = _sessions(store, athlete, from.subtract(_window), to);
    return [
      for (
        var d = to;
        !d.isBefore(from);
        d = d.subtract(Duration(days: stepDays))
      )
        (d, _at(store, athlete, sessions, maxHr, distanceKm, targetSeconds, d)),
    ].reversed.toList();
  }

  /// Every qualifying race-like effort of the window, oldest first, each
  /// carried over to [distanceKm] without form adjustment. The goal forecast
  /// learns from them how strongly the athlete responds to weekly hours.
  static List<RaceEstimate> efforts(
    CoachStore store,
    String athlete, {
    required double distanceKm,
    DateTime? now,
  }) {
    final moment = now ?? DateTime.now();
    final maxHr = IntensityReferences.load(store, athlete, now: moment).maxHr;
    if (maxHr == null || distanceKm <= 0) return const [];
    return [
      for (final s in _sessions(
        store,
        athlete,
        moment.subtract(_window),
        moment,
      ).reversed)
        ?_candidate(s, maxHr, distanceKm, null),
    ];
  }

  static const _window = Duration(days: 548);

  static List<NormalizedSession> _sessions(
    CoachStore store,
    String athlete,
    DateTime from,
    DateTime to,
  ) => store.storage.loadNormalizedSessions(
    athlete,
    fromUtcUs: from.microsecondsSinceEpoch,
    toUtcUs: to.microsecondsSinceEpoch,
    limit: null,
  );

  static RaceEstimate? _at(
    CoachStore store,
    String athlete,
    List<NormalizedSession> sessions,
    int maxHr,
    double distanceKm,
    int? targetSeconds,
    DateTime moment,
  ) {
    final fromUs = moment.subtract(_window).microsecondsSinceEpoch;
    final toUs = moment.microsecondsSinceEpoch;
    RaceEstimate? best;
    for (final s in sessions) {
      if (s.startedAtUtcUs < fromUs || s.startedAtUtcUs > toUs) continue;
      final e = _candidate(s, maxHr, distanceKm, targetSeconds);
      if (e != null && (best == null || e.seconds < best.seconds)) best = e;
    }
    if (best == null) return null;
    final form = _form(
      GarminArchive(store, athlete),
      CalendarDay.ofLocal(best.basis.startedAtLocal),
      CalendarDay.ofLocal(moment),
    );
    if (form == null) return best;
    return RaceEstimate(
      seconds: (best.seconds * form.factor).round(),
      basis: best.basis,
      basisSeconds: best.basisSeconds,
      basisKm: best.basisKm,
      basisHeartRatePercent: best.basisHeartRatePercent,
      basisClimbMetres: best.basisClimbMetres,
      targetSeconds: targetSeconds,
      formFactor: form.factor,
      formNote: form.note,
    );
  }

  /// Latest Garmin VO₂max of [kind] ('generic' = running, 'cycling') on or
  /// up to 45 days before [day].
  static double? _vo2(GarminArchive a, CalendarDay day, String kind) {
    for (var i = 0; i <= 45; i++) {
      final d = day.addDays(-i).key;
      final v = a.read(d, 'vo2');
      if (v is List && v.isNotEmpty && v.first is Map) {
        final m = (v.first as Map)[kind];
        final x = m is Map ? m['vo2MaxPreciseValue'] ?? m['vo2MaxValue'] : null;
        if (x is num && x > 0) return x.toDouble();
      }
      if (kind == 'generic') {
        for (final key in a.series(d)) {
          if (!key.startsWith('connectPush.userMetrics')) continue;
          final p = a.read(d, key);
          final x = p is Map ? p['vo2Max'] : null;
          if (x is num && x > 0) return x.toDouble();
        }
      }
    }
    return null;
  }

  static ({double factor, String note})? _form(
    GarminArchive a,
    CalendarDay basis,
    CalendarDay today,
  ) {
    final ratios = <double>[];
    final notes = <String>[];
    for (final (kind, label) in const [
      ('generic', 'Laufen'),
      ('cycling', 'Rad'),
    ]) {
      final then = _vo2(a, basis, kind), now = _vo2(a, today, kind);
      if (then == null || now == null) continue;
      ratios.add(then / now);
      String f(double v) => v.toStringAsFixed(1).replaceAll('.', ',');
      notes.add('VO₂max $label ${f(then)} → ${f(now)}');
    }
    if (ratios.isEmpty) return null;
    // A watch estimate; more than ±10 % in one season is not plausible.
    final factor = (ratios.reduce((x, y) => x + y) / ratios.length).clamp(
      .9,
      1.1,
    );
    return (factor: factor, note: notes.join(', '));
  }

  /// «−1,4 %» faster / «+2,4 %» slower than at the basis.
  String get formChange {
    final p = (formFactor - 1) * 100;
    return '${p >= 0 ? '+' : '−'}${p.abs().toStringAsFixed(1).replaceAll('.', ',')} %';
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
