import 'package:clock/clock.dart' as clk;
import 'dart:math' as math;

import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/app/intelligence_data_source.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/deterministic_analysis.dart';
import 'package:xc_coach/intelligence/models.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';

import 'coach_store.dart';
import 'garmin_personal.dart';
import 'training_targets.dart';

/// A personal race time estimate from the athlete's own race-like efforts.
///
/// Basis is the best ski effort on snow of the last 18 months that was run
/// like a race (≥ 15 km, average heart rate ≥ 85 % HFmax, plausible speed).
/// It is carried over to the race distance with Riegel's endurance formula
/// t₂ = t₁ · (d₂ / d₁)^1.06 and then scaled with the form change since that
/// day (XC-FORM-1): first the athlete's own lactate step tests (LT1/LT2
/// load of a comparable test near the basis against a recent one; time ∝ 1 /
/// threshold load), otherwise Garmin's VO₂max (time ∝ 1 / VO₂max, running
/// and cycling compared separately). Since XC-KONTROLLE-3 the control test
/// series carries the most recent stretch (power at equal heart rate).
/// Course, snow and wax are not modelled.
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

  /// Form marker at the basis ÷ form marker now (1: unchanged or unknown):
  /// threshold load of the step tests, else Garmin VO₂max.
  final double formFactor;

  /// «Stufentest Rad LT1 150 → 160 W, LT2 200 → 210 W» or «VO₂max Laufen
  /// 55,2 → 53,9» etc.; null without comparable values.
  final String? formNote;

  /// A step test is in this many days of the basis or of today to describe
  /// the form then or now: six to twelve weeks of training move the
  /// thresholds measurably (Faude et al. 2009), so an older test describes an
  /// earlier form. Product parameter, same horizon as «Reif / Gültig».
  static const testWindowDays = 84;

  /// Races of at least this duration are run between LT1 and LT2, shorter
  /// ones near LT2 (Joyner & Coyle 2008; Faude et al. 2009).
  static const longRaceSeconds = 90 * 60;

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
    final moment = now ?? clk.clock.now();
    final maxHr = IntensityReferences.load(store, athlete, now: moment).maxHr;
    if (maxHr == null || distanceKm <= 0) return null;
    return _at(
      store,
      athlete,
      _sessions(store, athlete, moment.subtract(_window), moment),
      _tests(store, athlete),
      maxHr,
      distanceKm,
      targetSeconds,
      moment,
      controls: store.controlTests(athlete),
      recoveryOn: _recoveryOn(store, athlete),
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
    final tests = _tests(store, athlete);
    final controls = store.controlTests(athlete);
    final recoveryOn = _recoveryOn(store, athlete);
    return [
      for (
        var d = to;
        !d.isBefore(from);
        d = d.subtract(Duration(days: stepDays))
      )
        (
          d,
          _at(
            store,
            athlete,
            sessions,
            tests,
            maxHr,
            distanceKm,
            targetSeconds,
            d,
            controls: controls,
            recoveryOn: recoveryOn,
          ),
        ),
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
    final moment = now ?? clk.clock.now();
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

  static ObjectiveRecoveryStatus? Function(CalendarDay) _recoveryOn(
    CoachStore store,
    String athlete,
  ) =>
      (d) => store.today.recoveryOf?.call(athlete, d)?.status;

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

  /// The athlete's evaluated step tests (LaLa), newest first.
  static List<IntelligenceTest> _tests(CoachStore store, String athlete) =>
      GiuliaIntelligenceDataSource(
        database: store.db,
        platform: store.platform,
        organizationId: organization,
        userId: owner,
      ).getTests(athlete, limit: 200);

  static RaceEstimate? _at(
    CoachStore store,
    String athlete,
    List<NormalizedSession> sessions,
    List<IntelligenceTest> tests,
    int maxHr,
    double distanceKm,
    int? targetSeconds,
    DateTime moment, {
    List<ControlTestResult> controls = const [],
    ObjectiveRecoveryStatus? Function(CalendarDay day)? recoveryOn,
  }) {
    final fromUs = moment.subtract(_window).microsecondsSinceEpoch;
    final toUs = moment.microsecondsSinceEpoch;
    RaceEstimate? best;
    for (final s in sessions) {
      if (s.startedAtUtcUs < fromUs || s.startedAtUtcUs > toUs) continue;
      final e = _candidate(s, maxHr, distanceKm, targetSeconds);
      if (e != null && (best == null || e.seconds < best.seconds)) best = e;
    }
    if (best == null) return null;
    final basisDay = CalendarDay.ofLocal(best.basis.startedAtLocal);
    final today = CalendarDay.ofLocal(moment);
    final form = formSince(
      tests: tests,
      garmin: GarminArchive(store, athlete),
      controls: controls,
      recoveryOn: recoveryOn,
      basis: basisDay,
      today: today,
      longRace: best.seconds >= longRaceSeconds,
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

  /// XC-FORM-1 + XC-KONTROLLE-3 · Die Form heute gegenüber [basis].
  ///
  /// Der direkteste Marker zuerst: ein Stufentestpaar, dessen neuer Test
  /// nach dem jüngsten Kontrolltest liegt, misst die Schwellen selbst. Sonst
  /// trägt die Kontrolltest-Reihe die jüngste Strecke (erster Test → heute)
  /// und der Stufentest bzw. das VO₂max der Uhr die Strecke davor
  /// (Basis → erster Test): factor = davor × Reihe. Ohne Reihe wie bisher.
  static ({double factor, String note})? formSince({
    required List<IntelligenceTest> tests,
    required GarminArchive garmin,
    required List<ControlTestResult> controls,
    required CalendarDay basis,
    required CalendarDay today,
    required bool longRace,
    ObjectiveRecoveryStatus? Function(CalendarDay day)? recoveryOn,
  }) {
    final step = testForm(tests, basis, today, longRace: longRace);
    final series = ControlTestForm.of(
      controls,
      until: today,
      recoveryOn: recoveryOn,
    );
    if (series == null ||
        !basis.isBefore(series.first.day) ||
        (step != null && !step.day.isBefore(series.latest.day))) {
      if (step != null) return (factor: step.factor, note: step.note);
      return _form(garmin, basis, today);
    }
    final from = series.first.day;
    final stepBefore = testForm(tests, basis, from, longRace: longRace);
    final ({double factor, String note})? before = stepBefore == null
        ? _form(garmin, basis, from)
        : (factor: stepBefore.factor, note: stepBefore.note);
    final factor = ((before?.factor ?? 1) * series.factor).clamp(.9, 1.1);
    return (factor: factor, note: [?before?.note, series.note].join('; '));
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

  /// XC-FORM-1 · Form change from the own step tests: per sport the newest
  /// test of the last [testWindowDays] days after the basis against the
  /// comparable test (same sport, load unit, load definition and step
  /// structure, LaLa's rule) closest to the basis within [testWindowDays].
  /// Factor = threshold load then ÷ now (time ∝ 1 / sustainable load); long
  /// races use the geometric mean of LT1 and LT2, shorter ones LT2. Sports
  /// are averaged like the VO₂max values. Null without such a pair.
  static ({double factor, String note, CalendarDay day})? testForm(
    List<IntelligenceTest> tests,
    CalendarDay basis,
    CalendarDay today, {
    required bool longRace,
  }) {
    CalendarDay dayOf(IntelligenceTest t) => CalendarDay.ofLocal(
      DateTime.fromMicrosecondsSinceEpoch(t.startedAtUtcUs),
    );
    const compare = LongitudinalIntelligence();
    final ratios = <double>[];
    final notes = <String>[];
    final seen = <String>{};
    CalendarDay? newest;
    for (final now in tests) {
      final day = dayOf(now);
      final age = day.daysUntil(today);
      if (age < 0 || age > testWindowDays || !basis.isBefore(day)) continue;
      final faster = switch (now.loadUnit) {
        'W' || 'km/h' || 'm/s' => true,
        'pace_s_per_km' => false,
        _ => null,
      };
      if (faster == null || seen.contains(now.sportKey)) continue;
      IntelligenceTest? then;
      for (final t in tests) {
        if (t.id == now.id || t.sportKey != now.sportKey) continue;
        final d = dayOf(t);
        if (!d.isBefore(day) || basis.daysUntil(d).abs() > testWindowDays) {
          continue;
        }
        if (!compare.compare(t, now).comparable) continue;
        if (then == null ||
            basis.daysUntil(d).abs() < basis.daysUntil(dayOf(then)).abs()) {
          then = t;
        }
      }
      if (then == null) continue;
      final parts = <String>[];
      var logSum = 0.0;
      var count = 0;
      for (final type in longRace ? const ['lt1', 'lt2'] : const ['lt2']) {
        final a = then.threshold(type)?.load, b = now.threshold(type)?.load;
        if (a == null || b == null || a <= 0 || b <= 0) continue;
        logSum += math.log(faster ? a / b : b / a);
        count++;
        parts.add('${type.toUpperCase()} ${_load(a)} → ${_load(b)}');
      }
      if (count == 0) continue;
      seen.add(now.sportKey);
      if (newest == null || newest.isBefore(day)) newest = day;
      ratios.add(math.exp(logSum / count));
      notes.add(
        'Stufentest ${_sportLabel(now.sportKey)} ${parts.join(', ')} '
        '${now.loadUnit == 'pace_s_per_km' ? 's/km' : now.loadUnit}',
      );
    }
    if (ratios.isEmpty) return null;
    // Like the VO₂max: more than ±10 % in one season is not plausible for a
    // trained athlete; beyond that a protocol difference is likelier.
    final factor = (ratios.reduce((x, y) => x + y) / ratios.length).clamp(
      .9,
      1.1,
    );
    return (factor: factor, note: notes.join('; '), day: newest!);
  }

  static String _load(double v) => v == v.roundToDouble()
      ? '${v.round()}'
      : v.toStringAsFixed(1).replaceAll('.', ',');

  static String _sportLabel(String key) => switch (key) {
    'cycling' => 'Rad',
    'running' => 'Laufen',
    'ercolina' => 'Ercolina',
    'langlauf' => 'Ski',
    _ => key,
  };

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
