/// Personal targets for each section of a planned session: heart rate (bpm),
/// power (W) and lactate (mmol/L), with steering, deviation rules, source and
/// the next calibration step.
///
/// Numbers come only from the athlete's own references:
/// - Cycling: the latest step test with lactate (LTP1/LTP2: heart rate,
///   lactate) and the current power↔heart-rate relation of recent rides with
///   power meter. Heart rate at the thresholds changes less with fitness than
///   power, so the test anchors the heart rate and the recent rides convert it
///   to today's watts.
/// - Running: heart rate of the latest run step test.
/// - Ercolina: the device threshold from the best recent effort and the
///   step percentages of the canonical workout.
/// - Skating / other: heart rate from HFmax (Olympiatoppen scale) only.
/// Without a personal lactate curve for a sport there is no lactate target;
/// the card names the calibration instead of a generic table value.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:xc_coach/app/training_profiles.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/workout_engine/ercolina_canonical_library.dart';

import 'coach_store.dart';

class TargetBand {
  const TargetBand({
    this.hrLow,
    this.hrHigh,
    this.wattLow,
    this.wattHigh,
    this.lactateLow,
    this.lactateHigh,
  });
  final int? hrLow, hrHigh, wattLow, wattHigh;
  final double? lactateLow, lactateHigh;

  Map<String, Object?> toJson() => {
    'hr': [hrLow, hrHigh],
    'w': [wattLow, wattHigh],
    'la': [lactateLow, lactateHigh],
  };

  static TargetBand fromJson(Map<String, dynamic> j) {
    List<dynamic> p(String k) => (j[k] as List?) ?? const [null, null];
    return TargetBand(
      hrLow: p('hr')[0] as int?,
      hrHigh: p('hr')[1] as int?,
      wattLow: p('w')[0] as int?,
      wattHigh: p('w')[1] as int?,
      lactateLow: (p('la')[0] as num?)?.toDouble(),
      lactateHigh: (p('la')[1] as num?)?.toDouble(),
    );
  }
}

class TargetPhase {
  const TargetPhase({
    required this.name,
    required this.minutes,
    required this.band,
    this.repeats = 1,
  });
  final String name;

  /// Minutes of one repetition.
  final int minutes;
  final int repeats;
  final TargetBand band;

  int get totalMinutes => minutes * repeats;

  Map<String, Object?> toJson() => {
    'name': name,
    'min': minutes,
    'rep': repeats,
    'band': band.toJson(),
  };

  static TargetPhase fromJson(Map<String, dynamic> j) => TargetPhase(
    name: j['name'] as String,
    minutes: j['min'] as int,
    repeats: j['rep'] as int? ?? 1,
    band: TargetBand.fromJson(j['band'] as Map<String, dynamic>),
  );
}

class TrainingTargets {
  const TrainingTargets({
    required this.phases,
    required this.steering,
    required this.deviations,
    required this.sources,
    this.lactateCheck,
    this.calibration,
  });

  final List<TargetPhase> phases;

  /// Which value sets the load.
  final String steering;

  /// What to do when values disagree.
  final List<String> deviations;

  /// When and where a lactate sample belongs to the target.
  final String? lactateCheck;

  /// Source, date and method of every number shown.
  final List<String> sources;

  /// The next calibration step, if a reference is missing or old.
  final String? calibration;

  int get totalMinutes => phases.fold(0, (a, p) => a + p.totalMinutes);

  String encode() => jsonEncode({
    'phases': [for (final p in phases) p.toJson()],
    'steering': steering,
    'deviations': deviations,
    'lactateCheck': lactateCheck,
    'sources': sources,
    'calibration': calibration,
  });

  static TrainingTargets? decode(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final j = jsonDecode(raw) as Map<String, dynamic>;
    return TrainingTargets(
      phases: [
        for (final p in j['phases'] as List)
          TargetPhase.fromJson(p as Map<String, dynamic>),
      ],
      steering: j['steering'] as String,
      deviations: [for (final d in j['deviations'] as List) d as String],
      lactateCheck: j['lactateCheck'] as String?,
      sources: [for (final s in j['sources'] as List) s as String],
      calibration: j['calibration'] as String?,
    );
  }
}

/// Personal reference values of one athlete, read once per plan calculation.
class IntensityReferences {
  IntensityReferences({
    required this.maxHr,
    required this.maxHrEstimated,
    required this.tests,
    required this.bike,
    required this.ercolinaThreshold,
    required this.ercolinaDate,
    required this.today,
  });

  final int? maxHr;
  final bool maxHrEstimated;
  final Map<String, StepTestReference> tests;
  final PowerHeartRelation? bike;
  final double? ercolinaThreshold;
  final DateTime? ercolinaDate;
  final DateTime today;

  static IntensityReferences load(
    CoachStore store,
    String athlete, {
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final raw = store.db.raw;
    final maxRow = raw
        .select(
          '''SELECT value_numeric, source FROM athlete_attribute
          WHERE athlete_id = ? AND attribute = ?
          ORDER BY effective_from_utc_us DESC, recorded_at_utc_us DESC LIMIT 1''',
          [athlete, AthleteAttribute.maxHeartRateBpm.name],
        )
        .firstOrNull;
    final tests = <String, StepTestReference>{};
    for (final sport in ['cycling', 'running']) {
      final t = StepTestReference.latest(store, athlete, sport);
      if (t != null) tests[sport] = t;
    }
    final estimate = PerformanceEstimate.decode(
      store.platform.appState('profile.$athlete.estimate'),
    );
    return IntensityReferences(
      maxHr: (maxRow?['value_numeric'] as num?)?.round(),
      maxHrEstimated: maxRow?['source'] == 'xc-estimate',
      tests: tests,
      bike: PowerHeartRelation.fromRides(store, athlete, today),
      ercolinaThreshold: estimate?.watt,
      ercolinaDate: estimate == null
          ? null
          : DateTime.fromMicrosecondsSinceEpoch(estimate.sessionStartedAtUtcUs),
      today: today,
    );
  }
}

class StepTestReference {
  const StepTestReference({
    required this.id,
    required this.date,
    required this.sport,
    required this.lt1Hr,
    required this.lt2Hr,
    required this.lt1Lactate,
    required this.lt2Lactate,
    required this.baselineLactate,
    required this.lt1Load,
    required this.lt2Load,
    required this.unit,
    required this.method,
    this.confirmed = false,
  });
  final String id, sport, unit, method;

  /// The athlete confirmed that this test is theirs
  /// (`xc.test.<id>.confirmed`).
  final bool confirmed;
  final DateTime date;
  final int lt1Hr, lt2Hr;
  final double lt1Lactate, lt2Lactate, baselineLactate, lt1Load, lt2Load;

  /// Imported findings whose owner is not confirmed carry this marker.
  bool get unconfirmed => id.startsWith('import-demo') && !confirmed;

  double ageYears(DateTime now) => now.difference(date).inDays / 365.25;

  static StepTestReference? latest(
    CoachStore store,
    String athlete,
    String sport,
  ) {
    final rows = store.db.raw.select(
      '''SELECT p.id, p.started_at_utc_us, t.threshold_type, t.heart_rate_bpm,
                t.lactate_mmol_l, t.load_value, t.load_unit, t.method
           FROM xc_performance_test p
           JOIN threshold_result t ON t.test_id = p.id AND t.is_selected_standard = 1
          WHERE p.athlete_id = ? AND p.sport = ? AND t.heart_rate_bpm IS NOT NULL
          ORDER BY p.started_at_utc_us DESC, t.method''',
      [athlete, sport],
    );
    if (rows.isEmpty) return null;
    final id = rows.first['id'] as String;
    Map<String, Object?>? of(String type) => rows
        .where((r) => r['id'] == id && r['threshold_type'] == type)
        .firstOrNull;
    final lt1 = of('lt1'), lt2 = of('lt2');
    if (lt1 == null || lt2 == null) return null;
    final base = store.db.raw.select(
      'SELECT MIN(lactate_mmol_l) AS b FROM lactate_sample WHERE test_id = ?',
      [id],
    ).single['b'];
    return StepTestReference(
      id: id,
      date: DateTime.fromMicrosecondsSinceEpoch(
        rows.first['started_at_utc_us'] as int,
      ),
      sport: sport,
      lt1Hr: lt1['heart_rate_bpm'] as int,
      lt2Hr: lt2['heart_rate_bpm'] as int,
      lt1Lactate: (lt1['lactate_mmol_l'] as num).toDouble(),
      lt2Lactate: (lt2['lactate_mmol_l'] as num).toDouble(),
      baselineLactate:
          (base as num?)?.toDouble() ??
          (lt1['lactate_mmol_l'] as num).toDouble(),
      lt1Load: (lt1['load_value'] as num).toDouble(),
      lt2Load: (lt2['load_value'] as num).toDouble(),
      unit: lt1['load_unit'] as String? ?? '',
      method: lt1['method'] as String? ?? '',
      confirmed: store.platform.appState('xc.test.$id.confirmed') == '1',
    );
  }
}

/// Linear relation power = a + b · heart rate of recent rides (≥ 30 min,
/// power meter and heart rate, last 180 days).
class PowerHeartRelation {
  const PowerHeartRelation({
    required this.a,
    required this.b,
    required this.sd,
    required this.n,
    required this.from,
    required this.maxHr,
  });
  final double a, b, sd;
  final int n;
  final DateTime from;

  /// Highest average heart rate inside the data; above it is extrapolated.
  final double maxHr;

  int watts(num hr) => (a + b * hr).round();

  static PowerHeartRelation? fromRides(
    CoachStore store,
    String athlete,
    DateTime today,
  ) {
    final from = today.subtract(const Duration(days: 180));
    final rows = store.db.raw.select(
      r'''SELECT json_extract(COALESCE(analysis_json, data_json), '$.externalMetrics.averagePowerWatt') AS p,
                 json_extract(COALESCE(analysis_json, data_json), '$.internalMetrics.averageHeartRateBpm') AS h
            FROM xc_normalized_session
           WHERE athlete_id = ? AND modality = 'cycling' AND moving_time_seconds >= 1800
             AND started_at_utc_us >= ? AND p > 0 AND h > 0''',
      [athlete, from.microsecondsSinceEpoch],
    );
    final xs = [for (final r in rows) (r['h'] as num).toDouble()];
    final ys = [for (final r in rows) (r['p'] as num).toDouble()];
    if (xs.length < 5) return null;
    final mx = xs.reduce((a, b) => a + b) / xs.length;
    final my = ys.reduce((a, b) => a + b) / ys.length;
    var sxx = 0.0, sxy = 0.0;
    for (var i = 0; i < xs.length; i++) {
      sxx += (xs[i] - mx) * (xs[i] - mx);
      sxy += (xs[i] - mx) * (ys[i] - my);
    }
    if (sxx == 0) return null;
    final b = sxy / sxx;
    if (b <= 0) return null;
    final a = my - b * mx;
    var ss = 0.0;
    for (var i = 0; i < xs.length; i++) {
      final r = ys[i] - (a + b * xs[i]);
      ss += r * r;
    }
    return PowerHeartRelation(
      a: a,
      b: b,
      sd: math.sqrt(ss / math.max(1, xs.length - 2)),
      n: xs.length,
      from: from,
      maxHr: xs.reduce(math.max),
    );
  }
}

enum _Level { easy, base, long, threshold, hard }

_Level _levelOf(WorkoutPrescription p) => switch (p.family) {
  WorkoutFamilyType.activeRecovery => _Level.easy,
  WorkoutFamilyType.longEndurance => _Level.long,
  WorkoutFamilyType.thresholdIntervals => _Level.threshold,
  WorkoutFamilyType.vo2maxIntervals ||
  WorkoutFamilyType.speedNeuromuscular => _Level.hard,
  _ => _Level.base,
};

String _d(num v) => v.toStringAsFixed(1).replaceFirst('.', ',');
String _date(DateTime d) => '${d.day}.${d.month}.${d.year}';

/// Targets of one prescription for this athlete, or null without a workout.
TrainingTargets? targetsFor(WorkoutPrescription? p, IntensityReferences refs) {
  // Ein Stufentest legt seine Bereiche selbst fest; vorgegebene Zielbänder
  // würden das Ergebnis vorwegnehmen.
  if (p == null || p.isAssessmentWorkout) return null;
  if (p.modality == XcModality.ercolinaDoublePoling) {
    final e = _ercolina(p, refs);
    if (e != null) return e;
  }
  final level = _levelOf(p);
  final structure = _structure(p);
  final sources = <String>[];
  String? calibration;
  String steering;
  final deviations = <String>[];
  String? lactateCheck;
  late TargetBand easy, main, pause;

  final test = switch (p.modality) {
    XcModality.cycling => refs.tests['cycling'],
    XcModality.running => refs.tests['running'],
    _ => null,
  };
  if (test != null) {
    // Hofmann model: base below LTP1, development zone between LTP1 and LTP2.
    final l1 = test.lt1Hr, l2 = test.lt2Hr;
    final bike = p.modality == XcModality.cycling
        ? refs.bike ??
              (test.unit == 'W' && test.lt2Hr > test.lt1Hr
                  ? PowerHeartRelation(
                      b:
                          (test.lt2Load - test.lt1Load) /
                          (test.lt2Hr - test.lt1Hr),
                      a:
                          test.lt1Load -
                          (test.lt2Load - test.lt1Load) /
                              (test.lt2Hr - test.lt1Hr) *
                              test.lt1Hr,
                      sd: 0,
                      n: 0,
                      from: test.date,
                      maxHr: test.lt2Hr.toDouble(),
                    )
                  : null)
        : null;
    int? w(int hr) => bike == null ? null : (bike.watts(hr) / 5).round() * 5;
    TargetBand band(int hrLow, int hrHigh, double? laLow, double? laHigh) =>
        TargetBand(
          hrLow: hrLow,
          hrHigh: hrHigh,
          wattLow: w(hrLow),
          wattHigh: w(hrHigh),
          lactateLow: laLow,
          lactateHigh: laHigh,
        );
    final la1 = test.lt1Lactate;
    final base = test.baselineLactate;
    easy = band(l1 - 35, l1 - 18, null, null);
    pause = band(l1 - 35, l1 - 15, null, null);
    main = switch (level) {
      _Level.easy => band(l1 - 30, l1 - 18, null, base + .3),
      _Level.base => band(l1 - 16, l1 - 3, math.max(.8, base - .3), la1),
      _Level.long => band(l1 - 20, l1 - 5, math.max(.8, base - .3), la1),
      _Level.threshold => band(
        (l1 + .6 * (l2 - l1)).round(),
        l2 - 3,
        la1 + 1,
        test.lt2Lactate - .5,
      ),
      // VO2max: above the threshold. The pulse lags in 4-min intervals, so
      // on the bike the power (106–120 % of LT2) leads.
      _Level.hard => () {
        final hrHigh = refs.maxHr == null
            ? l2 + 14
            : math.min(l2 + 14, refs.maxHr! - 4);
        final b = band(l2 + 3, hrHigh, test.lt2Lactate, null);
        final lt2Watt =
            w(l2) ?? (test.unit == 'W' ? test.lt2Load.round() : null);
        return lt2Watt == null
            ? b
            : TargetBand(
                hrLow: b.hrLow,
                hrHigh: b.hrHigh,
                wattLow: (lt2Watt * 1.06 / 5).round() * 5,
                wattHigh: (lt2Watt * 1.20 / 5).round() * 5,
                lactateLow: b.lactateLow,
              );
      }(),
    };
    final age = test.ageYears(refs.today);
    sources.add(
      '${p.modality == XcModality.cycling ? 'Radtest' : 'Lauftest'} '
      '${_date(test.date)}: LTP1 ${test.lt1Hr} bpm / ${_d(test.lt1Lactate)} mmol/L, '
      'LTP2 ${test.lt2Hr} bpm / ${_d(test.lt2Lactate)} mmol/L, '
      'Ruhelaktat im Test ${_d(test.baselineLactate)} mmol/L (Auswertung ${test.method})'
      '${test.unconfirmed
          ? '; importierter Befund, Zuordnung zu dir nicht bestätigt'
          : test.confirmed
          ? '; dein eigener Test (bestätigt)'
          : ''}.',
    );
    if (bike != null && bike.n == 0) {
      sources.add('Watt aus dem Test (zwischen LTP1 und LTP2 interpoliert).');
    } else if (bike != null) {
      sources.add(
        'Watt aus ${bike.n} eigenen Fahrten mit Leistungsmessung seit '
        '${_date(bike.from)}: Leistung ≈ ${bike.a.round()} + ${_d(bike.b)} × Puls '
        '(Streuung ±${bike.sd.round()} W). Der Puls an den Schwellen ändert sich '
        'mit der Form weniger als die Leistung; die aktuellen Fahrten rechnen ihn in Watt um.'
        '${main.hrHigh! > bike.maxHr ? ' Oberhalb von ${bike.maxHr.round()} bpm hochgerechnet.' : ''}',
      );
    }
    if (age > 1) {
      calibration =
          'Der Test ist ${_d(age)} Jahre alt. Ein neuer '
          '${p.modality == XcModality.cycling ? 'Rad-Stufentest mit Favero und Lactate Scout (Start 60 W, +20 W alle 2 min, Laktat am Ende jeder Stufe)' : 'Lauf-Stufentest mit Lactate Scout'} '
          'ersetzt Puls-, Watt- und Laktatbereich durch aktuelle Werte.';
    }
    if (bike != null) {
      steering =
          'Die Leistung (Favero) gibt die Belastung vor; der Puls kontrolliert.';
      deviations.add(
        'Puls bei Zielleistung mehr als 5 bpm über ${main.hrHigh} bpm '
        '(Müdigkeit, Hitze, Infekt): Leistung senken, bis der Puls im Bereich liegt.',
      );
      deviations.add(
        'Puls deutlich unter ${main.hrLow} bpm: Leistung trotzdem höchstens '
        '${main.wattHigh} W – der Zweck der Einheit bleibt.',
      );
    } else {
      steering = 'Der Puls gibt die Belastung vor.';
      deviations.add(
        'Puls steigt bei gleichem Tempo über ${main.hrHigh} bpm: Tempo senken.',
      );
    }
    if (main.lactateHigh != null && level != _Level.hard) {
      lactateCheck =
          'Lactate Scout: eine Probe nach ${math.min(30, structure.main ~/ 2 + 10)} min '
          'im Hauptteil, ohne anzuhalten. Ziel ${main.lactateLow == null ? '≤' : '${_d(main.lactateLow!)}–'}'
          '${_d(main.lactateHigh!)} mmol/L. Höher: ${bike != null ? '10–15 W' : 'Tempo'} weniger '
          'und nach 10 min erneut messen. Ziel und gemessener Wert werden getrennt gespeichert.';
    }
  } else {
    // No personal step test for this sport: heart rate from HFmax only.
    final mx = refs.maxHr;
    TargetBand pct(double lo, double hi) => TargetBand(
      hrLow: mx == null ? null : (mx * lo).round(),
      hrHigh: mx == null ? null : (mx * hi).round(),
    );
    easy = pct(.60, .68);
    pause = pct(.60, .70);
    main = switch (level) {
      _Level.easy => pct(.60, .68),
      _Level.base => pct(.65, .72),
      _Level.long => pct(.64, .72),
      _Level.threshold => pct(.82, .87),
      _Level.hard => pct(.87, .92),
    };
    steering = level == _Level.threshold || level == _Level.hard
        ? 'Puls und Atmung geben die Belastung vor (keine Leistungsmessung).'
        : 'Puls und Sprechtest geben die Belastung vor: ganze Sätze sprechen können.';
    deviations.add(
      'Puls über ${main.hrHigh ?? '–'} bpm bei gewohntem Tempo: langsamer, '
      'besonders an Anstiegen.',
    );
    if (level == _Level.threshold) {
      deviations.add(
        'Puls erreicht ${main.hrLow ?? '–'} bpm erst am Intervallende: passt – '
        'der Puls steigt bei kurzen Intervallen verzögert.',
      );
    }
    sources.add(
      mx == null
          ? 'Keine HFmax hinterlegt.'
          : 'Puls aus HFmax $mx bpm${refs.maxHrEstimated ? ' (aus eigenen Aufzeichnungen geschätzt)' : ''} '
                'nach der Olympiatoppen-Skala; keine sportartspezifische Schwelle gemessen.',
    );
    calibration =
        'Für ${p.modality.label} gibt es keine persönliche Laktatkurve und keine '
        'Leistungsmessung. Ein Stufentest mit Lactate Scout in dieser Bewegungsform '
        '(z. B. 5 × 5 min steigend, Laktat am Ende jeder Stufe) liefert Puls- und Laktatbereiche.';
  }

  final phases = <TargetPhase>[
    if (structure.warmup > 0)
      TargetPhase(name: 'Einrollen', minutes: structure.warmup, band: easy),
    if (structure.reps > 1) ...[
      TargetPhase(
        name: 'Intervall',
        minutes: structure.work,
        repeats: structure.reps,
        band: main,
      ),
      TargetPhase(
        name: 'Pause',
        minutes: structure.pause,
        repeats: structure.reps - 1,
        band: pause,
      ),
    ] else
      TargetPhase(name: 'Hauptteil', minutes: structure.main, band: main),
    if (structure.cooldown > 0)
      TargetPhase(name: 'Ausrollen', minutes: structure.cooldown, band: easy),
  ];
  return TrainingTargets(
    phases: phases,
    steering: steering,
    deviations: deviations,
    lactateCheck: lactateCheck,
    sources: sources,
    calibration: calibration,
  );
}

typedef _Structure = ({
  int warmup,
  int main,
  int reps,
  int work,
  int pause,
  int cooldown,
});

/// Sections that add up to the total duration. Interval pattern from the
/// structure text, e.g. «3 × 8 min … je 3 min Trabpause».
_Structure _structure(WorkoutPrescription p) {
  final total = p.totalDurationMinutes;
  var warmup = p.warmupMinutes, cooldown = p.cooldownMinutes;
  final reps = RegExp(
    r'(\d+)\s*[×x]\s*(\d+)\s*min',
  ).firstMatch(p.structureDescription);
  // «je 3 min Trabpause», «je 3 min aktiver Pause», «je 3 min locker».
  final pauseMatch = RegExp(
    r'je\s+(\d+)\s*min\s*(?:\w+\s+)?(Trab|Pause|locker|Erholung)',
    caseSensitive: false,
  ).firstMatch(p.structureDescription);
  if (reps != null) {
    final n = int.parse(reps[1]!), work = int.parse(reps[2]!);
    final pause = pauseMatch == null ? 0 : int.parse(pauseMatch[1]!);
    final rest = total - warmup - cooldown - n * work - (n - 1) * pause;
    // Remaining minutes belong to the easy end so the sum stays exact.
    cooldown += rest;
    if (cooldown < 0) {
      warmup += cooldown;
      cooldown = 0;
    }
    return (
      warmup: warmup,
      main: n * work + (n - 1) * pause,
      reps: n,
      work: work,
      pause: pause,
      cooldown: cooldown,
    );
  }
  final main = math.max(0, total - warmup - cooldown);
  return (
    warmup: warmup,
    main: main,
    reps: 1,
    work: main,
    pause: 0,
    cooldown: total - warmup - main,
  );
}

/// Ercolina: device threshold × step percentages of the canonical workout.
TrainingTargets? _ercolina(WorkoutPrescription p, IntensityReferences refs) {
  final workout = ercolinaCanonicalLibrary
      .where((w) => w.title == p.title || w.id == p.templateId)
      .firstOrNull;
  if (workout == null) return null;
  final ftp = refs.ercolinaThreshold;
  final mx = refs.maxHr;
  TargetBand band(int percent) {
    // VO2max steps (≥ 115 %) sit higher than threshold steps; the upper
    // body alone rarely reaches the running HFmax.
    final hr = percent >= 115
        ? (.85, .92)
        : percent >= 100
        ? (.80, .87)
        : percent >= 80
        ? (.72, .82)
        : (.60, .70);
    return TargetBand(
      wattLow: ftp == null ? null : (ftp * (percent - 5) / 100).round(),
      wattHigh: ftp == null ? null : (ftp * (percent + 5) / 100).round(),
      hrLow: mx == null ? null : (mx * hr.$1).round(),
      hrHigh: mx == null ? null : (mx * hr.$2).round(),
    );
  }

  // Merge consecutive identical steps; repeated work/recovery pairs become
  // one interval line with its repetitions.
  final phases = <TargetPhase>[];
  final steps = workout.steps;
  var i = 0;
  while (i < steps.length) {
    final s = steps[i];
    final next = i + 1 < steps.length ? steps[i + 1] : null;
    if (next != null && s.percentFtp >= 80 && next.percentFtp < 80) {
      var reps = 0, j = i;
      while (j + 1 < steps.length &&
          steps[j].seconds == s.seconds &&
          steps[j].percentFtp == s.percentFtp &&
          steps[j + 1].seconds == next.seconds &&
          steps[j + 1].percentFtp == next.percentFtp) {
        reps++;
        j += 2;
      }
      if (reps >= 2) {
        // A trailing work step without its recovery counts as one more rep.
        final trailing =
            j < steps.length &&
            steps[j].seconds == s.seconds &&
            steps[j].percentFtp == s.percentFtp;
        phases
          ..add(
            TargetPhase(
              name: 'Intervall (${s.percentFtp} % Schwelle)',
              minutes: (s.seconds / 60).round(),
              repeats: reps + (trailing ? 1 : 0),
              band: band(s.percentFtp),
            ),
          )
          ..add(
            TargetPhase(
              name: 'Pause',
              minutes: (next.seconds / 60).round(),
              repeats: reps,
              band: band(next.percentFtp),
            ),
          );
        i = j + (trailing ? 1 : 0);
        continue;
      }
    }
    final name = i == 0
        ? 'Einrollen'
        : i == steps.length - 1
        ? 'Ausrollen'
        : 'Abschnitt (${s.percentFtp} % Schwelle)';
    phases.add(
      TargetPhase(
        name: name,
        minutes: (s.seconds / 60).round(),
        band: band(s.percentFtp),
      ),
    );
    i++;
  }
  return TrainingTargets(
    phases: phases,
    steering:
        'Die Ercolina-Leistung gibt die Belastung vor; der Puls kontrolliert. '
        'Gemeint ist die Zyklusleistung (Arbeit ÷ Zeit des Abschnitts, '
        'Rückholphase eingeschlossen), nicht die höhere Zugleistung im Display.',
    deviations: [
      'Leistung im Intervall nicht zu halten: Wiederholung beenden, Pause '
          'verlängern; nach zwei abgebrochenen Wiederholungen locker ausrollen.',
      'Puls mehr als 5 bpm über dem Bereich bei Zielleistung: nächste '
          'Wiederholung 10 % weniger Leistung.',
    ],
    sources: [
      ftp == null
          ? 'Keine Ercolina-Schwelle bestimmt.'
          : 'Ercolina-Schwelle ${ftp.round()} W aus der besten Dauerleistung '
                '(90 % der besten 8 min bzw. 95 % der besten 20 min)'
                '${refs.ercolinaDate == null ? '' : ' am ${_date(refs.ercolinaDate!)}'}; '
                'Prozentwerte aus dem Ercolina-Protokoll ${workout.id}.',
      if (mx != null)
        'Puls aus HFmax $mx bpm nach Olympiatoppen-Skala; auf der Ercolina nicht kalibriert.',
    ],
    calibration:
        'Keine persönliche Laktatkurve auf der Ercolina. Ein Ercolina-Stufentest '
        'mit Lactate Scout (z. B. 5 × 4 min steigend) liefert Laktat- und Pulsbereiche für diesen Gerätemodus.',
  );
}

/// Heart-rate zone label of a band center, for the same wording as analyses.
String zoneOf(TargetBand b, int? maxHr) {
  if (b.hrLow == null || b.hrHigh == null || maxHr == null) return '';
  return 'Z${heartRateZoneOf((b.hrLow! + b.hrHigh!) / 2, maxHr) + 1}';
}
