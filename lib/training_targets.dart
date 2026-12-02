/// Personal targets for each section of a planned session: heart rate (bpm),
/// power (W) and lactate (mmol/L), with steering, deviation rules, source and
/// the next calibration step.
///
/// Numbers come only from the athlete's own references:
/// - Cycling: the latest step test with lactate (LTP1/LTP2: heart rate,
///   lactate, power). While the test is current (84 days) its own watts lead;
///   an older test keeps the heart rate, which changes less with fitness than
///   power, and steady recent rides convert it to today's watts (XC-RADWATT-1,
///   [bikePowerOf]).
/// - Running: heart rate of the latest run step test.
/// - Ercolina: the device threshold from the best recent effort and the
///   step percentages of the canonical workout.
/// - Skating / other: heart rate from HFmax (Olympiatoppen scale) only.
/// Without a personal lactate curve for a sport there is no lactate target;
/// the card names the calibration instead of a generic table value.
library;

import 'package:clock/clock.dart';
import 'dart:convert';
import 'dart:math' as math;

import 'package:xc_coach/app/ercolina_calibration.dart';
import 'package:xc_coach/app/threshold_field_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/database/session_repository.dart';
import 'package:xc_coach/app/training_profiles.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/long_tempo.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/workout_engine/ercolina_canonical_library.dart';

import 'coach_store.dart';
import 'scout_samples.dart';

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
    this.seconds,
  });
  final String name;

  /// Minutes of one repetition.
  final int minutes;
  final int repeats;
  final TargetBand band;

  /// Exact length of one repetition when it is not whole minutes (Ercolina
  /// activations 20 s / 40 s); [minutes] is then the rounded value.
  final int? seconds;

  int get totalMinutes => minutes * repeats;

  /// One repetition as shown: «8 min», «20 s», «1:30 min».
  String get durationLabel {
    final s = seconds;
    if (s == null || s % 60 == 0) return '${s == null ? minutes : s ~/ 60} min';
    if (s < 60) return '$s s';
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')} min';
  }

  /// One repetition in seconds (for proportions and order).
  int get secondsEach => seconds ?? minutes * 60;

  /// A work phase whose repetitions alternate with a recovery.
  bool get isInterval => name.startsWith('Intervall');

  Map<String, Object?> toJson() => {
    'name': name,
    'min': minutes,
    'rep': repeats,
    'sec': ?seconds,
    'band': band.toJson(),
  };

  static TargetPhase fromJson(Map<String, dynamic> j) => TargetPhase(
    name: j['name'] as String,
    minutes: j['min'] as int,
    repeats: j['rep'] as int? ?? 1,
    seconds: j['sec'] as int?,
    band: TargetBand.fromJson(j['band'] as Map<String, dynamic>),
  );
}

/// XC-INTERVALL-FOLGE-1 · A section as it is done: a phase and, for
/// intervals, the recovery after each repetition. The stored phases keep
/// work and recovery apart («Intervall 4 × 8», «Pause 3 × 3»); every view
/// that shows a session reads them through [targetBlocks] or
/// [targetTimeline], so the recovery never ends up after all intervals.
class TargetBlock {
  const TargetBlock(this.phase, [this.rest]);
  final TargetPhase phase;

  /// Recovery after each repetition of [phase] (not after the last one when
  /// it has one repetition fewer).
  final TargetPhase? rest;

  int get repeats => phase.repeats;
}

/// Phases in order, each interval paired with the recovery that follows it.
List<TargetBlock> targetBlocks(List<TargetPhase> phases) {
  final out = <TargetBlock>[];
  for (var i = 0; i < phases.length; i++) {
    final p = phases[i];
    final next = i + 1 < phases.length ? phases[i + 1] : null;
    if (p.isInterval &&
        p.repeats > 1 &&
        next != null &&
        next.name == 'Pause' &&
        next.repeats <= p.repeats) {
      out.add(TargetBlock(p, next));
      i++;
    } else {
      out.add(TargetBlock(p));
    }
  }
  return out;
}

/// Every repetition in the order it is done: Intervall, Pause, Intervall …
List<TargetPhase> targetTimeline(List<TargetPhase> phases) => [
  for (final b in targetBlocks(phases))
    if (b.rest == null && b.phase.repeats > 1 && !b.phase.isInterval)
      TargetPhase(
        name: b.phase.name,
        minutes: b.phase.totalMinutes,
        band: b.phase.band,
        seconds: b.phase.seconds == null
            ? null
            : b.phase.seconds! * b.phase.repeats,
      )
    else
      for (var r = 0; r < b.phase.repeats; r++) ...[
        _single(b.phase),
        if (b.rest case final rest? when r < rest.repeats) _single(rest),
      ],
];

TargetPhase _single(TargetPhase p) => p.repeats == 1
    ? p
    : TargetPhase(
        name: p.name,
        minutes: p.minutes,
        band: p.band,
        seconds: p.seconds,
      );

class TrainingTargets {
  const TrainingTargets({
    required this.phases,
    required this.steering,
    required this.deviations,
    required this.sources,
    this.lactateCheck,
    this.calibration,
    this.lactate,
  });

  /// Whether, when and how to react to a lactate sample.
  final LactateAdvice? lactate;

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

  int get totalMinutes =>
      (phases.fold(0, (a, p) => a + p.secondsEach * p.repeats) / 60).round();

  /// The section that carries the stimulus: the «Hauptteil», else the
  /// interval set with the most work (E10: the 5 × 5 min, not the three
  /// 20 s activations before it).
  TargetPhase? get mainPhase {
    TargetPhase? best;
    for (final p in phases) {
      if (p.name == 'Hauptteil') return p;
      if (p.isInterval &&
          (best == null ||
              p.secondsEach * p.repeats > best.secondsEach * best.repeats)) {
        best = p;
      }
    }
    return best;
  }

  String encode() => jsonEncode({
    'phases': [for (final p in phases) p.toJson()],
    'steering': steering,
    'deviations': deviations,
    'lactateCheck': lactateCheck,
    'lactate': lactate?.toJson(),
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
      lactate: j['lactate'] is Map
          ? LactateAdvice.fromJson(j['lactate'] as Map<String, dynamic>)
          : null,
      sources: [for (final s in j['sources'] as List) s as String],
      calibration: j['calibration'] as String?,
    );
  }
}

/// Lactate in one session: measure or not, when, and what a value above or
/// below the target means.
class LactateAdvice {
  const LactateAdvice({
    required this.measure,
    required this.why,
    this.when,
    this.ifHigh,
    this.ifLow,
  });

  /// 'ja', 'optional' or 'nein'.
  final String measure;
  final String why;
  final String? when, ifHigh, ifLow;

  Map<String, Object?> toJson() => {
    'measure': measure,
    'why': why,
    'when': when,
    'high': ifHigh,
    'low': ifLow,
  };

  static LactateAdvice fromJson(Map<String, dynamic> j) => LactateAdvice(
    measure: j['measure'] as String? ?? 'optional',
    why: j['why'] as String? ?? '',
    when: j['when'] as String?,
    ifHigh: j['high'] as String?,
    ifLow: j['low'] as String?,
  );
}

const _techniqueAdvice = LactateAdvice(
  measure: 'nein',
  why:
      'Technik und Ökonomie: Laktat sagt hier nichts über den Reiz. Achte auf '
      'saubere, gleichmäßige Bewegungen.',
);

/// Advice by intensity level; [unit] names what to reduce («5–10 W», «Tempo»).
LactateAdvice _advice(
  _Level level, {
  required String? when,
  required String less,
  required String more,
}) => switch (level) {
  _Level.easy => const LactateAdvice(
    measure: 'nein',
    why:
        'Regeneration: Puls und Gefühl reichen, eine Probe bringt hier nichts.',
  ),
  _Level.base || _Level.long => LactateAdvice(
    measure: 'optional',
    why:
        'Prüft, ob die Grundlage wirklich unter der ersten Schwelle liegt – '
        'etwa jede zweite Woche einmal, besonders nach Pausen oder bei neuer Sportart.',
    when: when,
    ifHigh:
        '$less und nach 10 min erneut messen. Bleibt der Wert hoch, ist die '
        'Ermüdung größer als gedacht: locker beenden statt verlängern.',
    ifLow: 'Passt – Grundlage darf niedrig sein. Nicht schneller werden.',
  ),
  _Level.threshold => LactateAdvice(
    measure: 'ja',
    why:
        'Schwellenreiz wirkt nur im richtigen Bereich – darüber wird es ein '
        'harter Reiz mit langer Erholung, darunter nur Grundlage.',
    when: when,
    ifHigh:
        'Nächstes Intervall $less, Pause um 1 min verlängern. Zwei Intervalle '
        'hintereinander zu hoch: ein Intervall streichen.',
    ifLow:
        'Nächstes Intervall $more. Puls und Gefühl trotzdem im Blick – bei '
        'schweren Beinen lieber so lassen.',
  ),
  _Level.hard => LactateAdvice(
    measure: 'ja',
    why:
        'Zeigt, ob die Intervalle wirklich über der Schwelle lagen – der Puls '
        'hinkt bei kurzen Intervallen hinterher.',
    when: when,
    ifHigh:
        'Hoch ist hier gewollt. Bricht die Leistung bzw. das Tempo ein: '
        'letzte Wiederholung streichen und locker ausfahren.',
    ifLow:
        'Die Intervalle waren zu leicht: beim nächsten Mal $more oder die '
        'Pause kürzen. Fühlst du dich leer, ist niedriges Laktat ein '
        'Ermüdungszeichen – dann Pause statt mehr Druck.',
  ),
};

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
    this.lactate = const {},
    this.lactatePower = const {},
    this.lactateChecks = const {},
    this.fields = const {},
    this.ercolinaPeakHr,
  });

  /// XC-SCHWELLE-1: the latest current threshold field test per sport
  /// ('ski', 'ercolina', 'running', 'cycling'), as a reference without
  /// lactate.
  final Map<String, StepTestReference> fields;

  /// XC-ERCOLINA-PULS-1: highest Ercolina session peak of the last year,
  /// confirmed by three sessions within ±2 bpm; null: not enough data.
  final int? ercolinaPeakHr;

  /// XC-LAKTAT-3: recent single lactate samples per sport that place LT1
  /// below the reference (only for sports without an own lactate curve).
  final Map<String, LactateCheck> lactateChecks;

  /// Power ↔ lactate per sport ('cycling', 'ercolina') from training
  /// samples with power.
  final Map<String, LactateHeartRelation> lactatePower;

  final int? maxHr;

  /// Personal heart rate ↔ lactate relation per sport from the lactate
  /// samples taken in training ('ski', 'ercolina', 'running', 'cycling').
  final Map<String, LactateHeartRelation> lactate;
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
    final today = now ?? clock.now();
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
    // XC-ERCOLINA-KALIB-1: a stored threshold only counts when its session
    // was recorded with calibrated firmware (older values are off by up to
    // 20 %); the next start or import rebuilds it from calibrated sessions.
    final stored = PerformanceEstimate.decode(
      store.platform.appState('profile.$athlete.estimate'),
    );
    final estimate =
        stored != null &&
            ercolinaPowerCalibrated(
              SessionRepository(
                store.db,
              ).sessionById(stored.sessionId)?.firmwareVersion,
            )
        ? stored
        : null;
    final lactate = LactateHeartRelation.load(store, athlete);
    final reference = tests['cycling'] ?? tests['running'];
    final day = CalendarDay.ofLocal(today);
    final fields = <String, StepTestReference>{};
    for (final r in store.fieldTests(athlete)) {
      if (day.isBefore(r.day) ||
          r.day.daysUntil(day) > ThresholdFieldTest.validDays) {
        continue;
      }
      fields[r.sport] = _fromField(r, reference);
    }
    return IntensityReferences(
      fields: fields,
      maxHr: (maxRow?['value_numeric'] as num?)?.round(),
      maxHrEstimated: maxRow?['source'] == 'xc-estimate',
      tests: tests,
      bike: PowerHeartRelation.fromRides(store, athlete, today),
      ercolinaThreshold: estimate?.watt,
      ercolinaPeakHr: _ercolinaPeak(store, athlete, today),
      lactate: lactate,
      lactatePower: LactateHeartRelation.loadPower(store, athlete),
      lactateChecks: LactateCheck.load(
        store,
        athlete,
        tests: tests,
        fitted: lactate.keys.toSet(),
        today: today,
      ),
      ercolinaDate: estimate == null
          ? null
          : DateTime.fromMicrosecondsSinceEpoch(estimate.sessionStartedAtUtcUs),
      today: today,
    );
  }
}

/// XC-LAKTAT-3 · single lactate samples between two step tests.
///
/// A steady-state sample (occasion «Belastung», ≥ 10 min into the session,
/// lactate ≤ the LT2 lactate) tells where LT1 lies today: lactate rises
/// about exponentially with the load between LT1 and LT2, so with the
/// slope k = ln(La₂/La₁) / (HR₂ − HR₁) of the own step test the heart rate at
/// the LT1 lactate is HR − ln(La / La₁) / k. A value above La₁ is first
/// reduced by the meter error (0,3 mmol/L) so noise alone never moves the
/// zones. The median over the samples of the last 28 days is the current LT1;
/// it only ever lowers the reference (safe direction), by at most 15 bpm,
/// and expires with the samples or when four samples form an own curve
/// (XC-LAKTAT-1).
int? _ercolinaPeak(CoachStore store, String athlete, DateTime today) {
  final peaks =
      store.db.raw
          .select(
            r"""SELECT CAST(json_extract(COALESCE(analysis_json, data_json),
                     '$.internalMetrics.peakHeartRateBpm') AS INTEGER) AS p
                  FROM xc_normalized_session
                 WHERE athlete_id = ? AND modality = ? AND started_at_utc_us >= ?
                   AND p BETWEEN 100 AND 230""",
            [
              athlete,
              XcModality.ercolinaDoublePoling.key,
              today.subtract(const Duration(days: 365)).microsecondsSinceEpoch,
            ],
          )
          .map((r) => r['p'] as int)
          .toList()
        ..sort((a, b) => b.compareTo(a));
  for (final p in peaks) {
    if (peaks.where((q) => (q - p).abs() <= 2).length >= 3) return p;
  }
  return null;
}

class LactateCheck {
  const LactateCheck({
    required this.sport,
    required this.lt1Hr,
    required this.lt1Lactate,
    required this.samples,
    required this.slopeSource,
    this.lt1Watt,
  });
  final String sport;

  /// Heart rate at the LT1 lactate implied by the samples (median).
  final double lt1Hr;

  /// Power at the LT1 lactate implied by samples with power (bike only).
  final double? lt1Watt;
  final double lt1Lactate;

  /// The samples behind it: (time, mmol/L, bpm, W).
  final List<({DateTime at, double lactate, double hr, double? watt})> samples;

  /// Where the slope comes from (own test or typical value).
  final String slopeSource;

  /// The latest sample.
  ({DateTime at, double lactate, double hr, double? watt}) get latest =>
      samples.reduce((a, b) => a.at.isAfter(b.at) ? a : b);

  static const window = Duration(days: 28);
  static const meterError = .3;
  static const maxDropBpm = 15;

  /// Typical slope of ln(lactate) per bpm between LT1 and LT2 when no own
  /// test exists (Trainingspraxis: ≈ 4 % more lactate per beat).
  static const typicalSlope = .04;

  /// Heart rate (or power with [slope] per W) at [la1] implied by one
  /// sample at [load] with [lactate].
  static double implied(double load, double lactate, double la1, double slope) {
    final la = lactate > la1 ? math.max(la1, lactate - meterError) : lactate;
    return load - math.log(la / la1) / slope;
  }

  static Map<String, LactateCheck> load(
    CoachStore store,
    String athlete, {
    required Map<String, StepTestReference> tests,
    required Set<String> fitted,
    required DateTime today,
  }) {
    final reference = tests['cycling'] ?? tests['running'];
    final bySport =
        <
          String,
          List<({DateTime at, double lactate, double hr, double? watt})>
        >{};
    for (final d in currentScoutSamples(store, athlete)) {
      final sport = d['sport'] as String?;
      final at = d['sampledAtUs'] as int?;
      final la = (d['number'] as num?)?.toDouble();
      final hr = (d['heartRate'] as num?)?.toDouble();
      final minute = (d['minute'] as num?)?.toDouble();
      if (sport == null || fitted.contains(sport) || d['kind'] != 'exact') {
        continue;
      }
      if (at == null || la == null || la <= 0 || hr == null || hr <= 0) {
        continue;
      }
      if ((d['occasion'] as String? ?? 'Belastung') != 'Belastung') continue;
      if (minute != null && minute < 10) continue;
      final time = DateTime.fromMicrosecondsSinceEpoch(at);
      if (time.isAfter(today.add(const Duration(days: 1))) ||
          today.difference(time) > window) {
        continue;
      }
      final test = tests[sport] ?? reference;
      if (la > math.max(4.0, test?.lt2Lactate ?? 4.0)) continue;
      final w = (d['powerW'] as num?)?.toDouble();
      bySport.putIfAbsent(sport, () => []).add((
        at: time,
        lactate: la,
        hr: hr,
        watt: w != null && w > 0 ? w : null,
      ));
    }
    final out = <String, LactateCheck>{};
    for (final MapEntry(key: sport, value: samples) in bySport.entries) {
      final own = tests[sport];
      final test = own ?? reference;
      final la1 = test?.lt1Lactate ?? 2.0;
      final la2 = test?.lt2Lactate ?? 4.0;
      final k = test != null && test.lt2Hr > test.lt1Hr && la2 > la1
          ? math.log(la2 / la1) / (test.lt2Hr - test.lt1Hr)
          : typicalSlope;
      double median(List<double> v) {
        v.sort();
        final m = v.length ~/ 2;
        return v.length.isOdd ? v[m] : (v[m - 1] + v[m]) / 2;
      }

      // A sample within the meter error of La₁ only shows LT1 is not
      // lower: it counts as the reference LT1 (or higher).
      bool high(double la) => la > la1 + meterError;
      final hr = median([
        for (final s in samples)
          high(s.lactate) || test == null
              ? implied(s.hr, s.lactate, la1, k)
              : math.max(
                  implied(s.hr, s.lactate, la1, k),
                  test.lt1Hr.toDouble(),
                ),
      ]);
      double? watt;
      if (own != null &&
          own.unit == 'W' &&
          own.lt2Load > own.lt1Load &&
          la2 > la1) {
        final kw = math.log(la2 / la1) / (own.lt2Load - own.lt1Load);
        final ws = [
          for (final s in samples)
            if (s.watt != null)
              high(s.lactate)
                  ? implied(s.watt!, s.lactate, la1, kw)
                  : math.max(implied(s.watt!, s.lactate, la1, kw), own.lt1Load),
        ];
        if (ws.isNotEmpty) watt = median(ws);
      }
      out[sport] = LactateCheck(
        sport: sport,
        lt1Hr: hr,
        lt1Watt: watt,
        lt1Lactate: la1,
        samples: samples,
        slopeSource: test == null
            ? 'typische Steigung (≈ 4 % mehr Laktat je Schlag, Trainingspraxis)'
            : 'Steigung aus deinem ${test.sport == 'cycling' ? 'Rad' : 'Lauf'}test '
                  '${_date(test.date)}',
      );
    }
    return out;
  }
}

/// Sport key of a modality for lactate relations.
String lactateSportOf(XcModality m) => m.isErcolina
    ? 'ercolina'
    : switch (m.sportGroup) {
        'skiing' => 'ski',
        'cycling' => 'cycling',
        'running' => 'running',
        _ => 'other',
      };

/// ln(lactate) = alpha + beta · load, fitted to the lactate samples of one
/// sport – load is the heart rate (bpm) or, on the bike and the Ercolina,
/// the power (W). Needs ≥ 4 exact samples spread over ≥ 12 bpm (or ≥ 15 %
/// of the mean power) with a lactate ratio ≥ 1.8. Lactate rises
/// exponentially with the load; on a log scale the relation is close to
/// linear in the range measured.
class LactateHeartRelation {
  const LactateHeartRelation({
    required this.sport,
    required this.alpha,
    required this.beta,
    required this.n,
    required this.minLactate,
    required this.maxLactate,
    required this.last,
    this.first,
    this.unit = 'bpm',
    this.points = const [],
  });
  final String sport, unit;
  final double alpha, beta, minLactate, maxLactate;
  final int n;
  final DateTime last;

  /// The oldest sample of the fit; null counts as older than any test.
  final DateTime? first;

  /// The samples behind the fit: (load, mmol/L).
  final List<(double, double)> points;

  /// Load (bpm or W) at [lactate] mmol/L, or null far outside the measured
  /// range.
  double? loadAt(double lactate) {
    if (lactate < minLactate / 1.5 || lactate > maxLactate * 1.5) return null;
    return (math.log(lactate) - alpha) / beta;
  }

  int? hrAt(double lactate) => loadAt(lactate)?.round();

  double lactateAt(double load) => math.exp(alpha + beta * load);

  static LactateHeartRelation? fit(
    String sport,
    List<({double hr, double lactate, DateTime at})> samples,
  ) => _fit(sport, 'bpm', [for (final s in samples) (s.hr, s.lactate, s.at)]);

  static LactateHeartRelation? fitPower(
    String sport,
    List<({double watt, double lactate, DateTime at})> samples,
  ) => _fit(sport, 'W', [for (final s in samples) (s.watt, s.lactate, s.at)]);

  static LactateHeartRelation? _fit(
    String sport,
    String unit,
    List<(double, double, DateTime)> samples,
  ) {
    if (samples.length < 4) return null;
    final xs = [for (final s in samples) s.$1];
    final ys = [for (final s in samples) math.log(s.$2)];
    final las = [for (final s in samples) s.$2];
    final span = xs.reduce(math.max) - xs.reduce(math.min);
    final mx = xs.reduce((a, b) => a + b) / xs.length;
    final laLow = las.reduce(math.min), laHigh = las.reduce(math.max);
    final minSpan = unit == 'W' ? math.max(10.0, .15 * mx) : 12.0;
    if (span < minSpan || laHigh / laLow < 1.8) return null;
    final my = ys.reduce((a, b) => a + b) / ys.length;
    var sxy = 0.0, sxx = 0.0;
    for (var i = 0; i < xs.length; i++) {
      sxy += (xs[i] - mx) * (ys[i] - my);
      sxx += (xs[i] - mx) * (xs[i] - mx);
    }
    final beta = sxy / sxx;
    if (!beta.isFinite || beta <= 0) return null;
    return LactateHeartRelation(
      sport: sport,
      unit: unit,
      alpha: my - beta * mx,
      beta: beta,
      n: samples.length,
      minLactate: laLow,
      maxLactate: laHigh,
      last: samples.map((s) => s.$3).reduce((a, b) => a.isAfter(b) ? a : b),
      first: samples.map((s) => s.$3).reduce((a, b) => a.isBefore(b) ? a : b),
      points: [for (final s in samples) (s.$1, s.$2)],
    );
  }

  /// Exact samples with a sport, time and [key] ('heartRate' or 'powerW').
  static Map<String, List<(double, double, DateTime)>> samplesBySport(
    CoachStore store,
    String athlete,
    String key,
  ) {
    final bySport = <String, List<(double, double, DateTime)>>{};
    for (final d in currentScoutSamples(store, athlete)) {
      final x = (d[key] as num?)?.toDouble();
      final la = (d['number'] as num?)?.toDouble();
      final sport = d['sport'] as String?;
      final at = d['sampledAtUs'] as int?;
      if (d['kind'] != 'exact' || x == null || x <= 0 || la == null) continue;
      if (la <= 0 || sport == null || at == null) continue;
      bySport.putIfAbsent(sport, () => []).add((
        x,
        la,
        DateTime.fromMicrosecondsSinceEpoch(at),
      ));
    }
    return bySport;
  }

  static Map<String, LactateHeartRelation> load(
    CoachStore store,
    String athlete,
  ) => {
    for (final e in samplesBySport(store, athlete, 'heartRate').entries)
      if (_fit(e.key, 'bpm', e.value) case final r?) e.key: r,
  };

  /// Power ↔ lactate per sport (cycling, Ercolina).
  static Map<String, LactateHeartRelation> loadPower(
    CoachStore store,
    String athlete,
  ) => {
    for (final e in samplesBySport(store, athlete, 'powerW').entries)
      if (_fit(e.key, 'W', e.value) case final r?) e.key: r,
  };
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

/// Linear relation power = a + b · heart rate: from a step test (the line
/// through LTP1 and LTP2), from lactate samples or from recent steady rides
/// (≥ 30 min, power meter and heart rate, last 180 days).
class PowerHeartRelation {
  const PowerHeartRelation({
    required this.a,
    required this.b,
    required this.sd,
    required this.n,
    required this.from,
    required this.maxHr,
    this.fromLactate = false,
    this.fromTest = false,
  });
  final double a, b, sd;
  final int n;
  final DateTime from;

  /// Built from lactate samples in training (power and heart rate at the
  /// same lactate), not from whole rides.
  final bool fromLactate;

  /// The line through LTP1 and LTP2 of the step test itself.
  final bool fromTest;

  /// Highest average heart rate inside the data; above it is extrapolated.
  final double maxHr;

  int watts(num hr) => (a + b * hr).round();

  static PowerHeartRelation? ofTest(StepTestReference? t) {
    if (t == null || t.unit != 'W') return null;
    if (t.lt2Hr <= t.lt1Hr || t.lt2Load <= t.lt1Load) return null;
    final b = (t.lt2Load - t.lt1Load) / (t.lt2Hr - t.lt1Hr);
    return PowerHeartRelation(
      a: t.lt1Load - b * t.lt1Hr,
      b: b,
      sd: 0,
      n: 0,
      from: t.date,
      maxHr: t.lt2Hr.toDouble(),
      fromTest: true,
    );
  }

  /// Only rides whose normalized power is at most this multiple of the
  /// average power count as steady (variability index, Allen & Coggan 2010).
  /// Coasting and stops pull the average power of a whole ride far below the
  /// power that belongs to its heart rate.
  static const steadyVariability = 1.05;

  static PowerHeartRelation? fromRides(
    CoachStore store,
    String athlete,
    DateTime today,
  ) {
    final from = today.subtract(const Duration(days: 180));
    final rows = store.db.raw.select(
      r'''SELECT json_extract(COALESCE(analysis_json, data_json), '$.externalMetrics.averagePowerWatt') AS p,
                 json_extract(COALESCE(analysis_json, data_json), '$.externalMetrics.normalizedPowerWatt') AS np,
                 json_extract(COALESCE(analysis_json, data_json), '$.internalMetrics.averageHeartRateBpm') AS h
            FROM xc_normalized_session
           WHERE athlete_id = ? AND modality = 'cycling' AND moving_time_seconds >= 1800
             AND started_at_utc_us >= ? AND p > 0 AND h > 0
             AND np > 0 AND np <= p * ?''',
      [athlete, from.microsecondsSinceEpoch, steadyVariability],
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

/// The athlete's heart rate at the first and second lactate threshold for
/// one sport, exactly as the plan's targets use them: the sport's own step
/// test, else thresholds from the lactate samples taken in training, with
/// LT1 lowered by recent single samples (XC-LAKTAT-3). Null: no personal
/// thresholds for this sport (the plan then uses % HFmax).
class HeartThresholds {
  const HeartThresholds({
    required this.lt1,
    required this.lt2,
    required this.test,
    this.lowered = false,
    this.transferred,
  });
  final int lt1, lt2;

  /// XC-ERCOLINA-PULS-1: where transferred thresholds come from; null:
  /// measured in this sport.
  final String? transferred;
  final StepTestReference test;

  /// LT1 lies below the test because of recent lactate samples.
  final bool lowered;

  /// Where the numbers come from, in one sentence.
  String get origin => transferred != null
      ? 'übertragen aus deinem ${transferred!} (keine eigene Laktatprobe auf der Ercolina)'
      : test.method == _fieldMethod
      ? 'aus deinem Schwellentest ohne Laktat vom ${_date(test.date)}'
      : test.method == _trainingMethod
      ? 'aus deinen Laktatproben im Training (zuletzt ${_date(test.date)})'
      : 'aus deinem Stufentest vom ${_date(test.date)}'
            '${lowered ? ', LT1 nach neuen Laktatproben gesenkt' : ''}';
}

HeartThresholds? heartThresholdsOf(IntensityReferences refs, XcModality m) {
  final reference = refs.tests['cycling'] ?? refs.tests['running'];
  final sport = lactateSportOf(m);
  final own =
      switch (m) {
        XcModality.cycling => refs.tests['cycling'],
        XcModality.running => refs.tests['running'],
        _ => null,
      } ??
      _fromTraining(refs.lactate[sport], reference);
  // XC-SCHWELLE-1: a current field test newer than the lactate values of
  // this sport moves the thresholds (the newer measurement wins).
  final field = refs.fields[sport];
  final test = field != null && (own == null || field.date.isAfter(own.date))
      ? field
      : own;
  if (test == null && m.isErcolina) {
    final t = ercolinaTransfer(refs);
    if (t == null) return null;
    final from = refs.tests['running'] ?? refs.tests['cycling']!;
    return HeartThresholds(
      lt1: t.lt1,
      lt2: t.lt2,
      test: from,
      transferred:
          '${refs.tests['running'] != null ? 'Lauftest' : 'Radtest'} vom ${_date(from.date)}',
    );
  }
  if (test == null) return null;
  final check = refs.lactateChecks[sport];
  final l2 = test.lt2Hr;
  final checked = check == null || check.lt1Hr >= test.lt1Hr - 1
      ? null
      : math.min(
          l2 - 6,
          math.max(test.lt1Hr - LactateCheck.maxDropBpm, check.lt1Hr.round()),
        );
  return HeartThresholds(
    lt1: checked ?? test.lt1Hr,
    lt2: l2,
    test: test,
    lowered: checked != null,
  );
}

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
  // XC-EINHEIT-1: Tempoteil der langen Einheit (Zone 2) und Endspurt
  // (Zone 3), je mit eigenem Bereich.
  late TargetBand tempo, finish;

  final reference = refs.tests['cycling'] ?? refs.tests['running'];
  final relation = refs.lactate[lactateSportOf(p.modality)];
  final thresholds = heartThresholdsOf(refs, p.modality);
  final test = thresholds?.test;
  final check = refs.lactateChecks[lactateSportOf(p.modality)];
  final easyLevel =
      level == _Level.easy || level == _Level.base || level == _Level.long;
  if (test != null) {
    // Hofmann model: base below LTP1, development zone between LTP1 and LTP2.
    final l2 = thresholds!.lt2;
    // XC-LAKTAT-3: recent samples above the LT1 lactate lower LT1.
    final checked = thresholds.lowered ? thresholds.lt1 : null;
    final l1 = thresholds.lt1;
    final bike = p.modality == XcModality.cycling
        ? bikePowerOf(refs, thresholds: test)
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
    // Power at LT1 from the samples themselves (bike with a watt test).
    final stepTest = refs.tests['cycling'];
    final wattCap =
        checked != null &&
            check!.lt1Watt != null &&
            p.modality == XcModality.cycling &&
            stepTest?.unit == 'W'
        ? (math.max(.8 * stepTest!.lt1Load, check.lt1Watt!) * .97 / 5).round() *
              5
        : null;
    TargetBand capped(TargetBand b) =>
        wattCap == null || b.wattHigh == null || b.wattHigh! <= wattCap
        ? b
        : TargetBand(
            hrLow: b.hrLow,
            hrHigh: b.hrHigh,
            wattLow: math.min(b.wattLow ?? wattCap - 15, wattCap - 15),
            wattHigh: wattCap,
            lactateLow: b.lactateLow,
            lactateHigh: b.lactateHigh,
          );
    main = switch (level) {
      _Level.easy => capped(band(l1 - 30, l1 - 18, null, base + .3)),
      _Level.base => capped(
        band(l1 - 16, l1 - 3, math.max(.8, base - .3), la1),
      ),
      _Level.long => capped(
        band(l1 - 20, l1 - 5, math.max(.8, base - .3), la1),
      ),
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
    tempo = band((l1 + .6 * (l2 - l1)).round(), l2 - 3, null, null);
    finish = band(
      l2 + 3,
      refs.maxHr == null ? l2 + 14 : math.min(l2 + 14, refs.maxHr! - 4),
      null,
      null,
    );
    final age = test.ageYears(refs.today);
    if (thresholds.transferred != null) {
      final t = ercolinaTransfer(refs);
      if (t != null) sources.add(t.source);
    }
    sources.add(
      test.method == _fieldMethod
          ? 'Schwellentest ohne Laktat ${_date(test.date)} '
                '(${p.modality.label}): LT2 ${test.lt2Hr} bpm = mittlerer Puls '
                'der letzten 20 von 30 min, LT1 ${test.lt1Hr} bpm daraus '
                'abgeleitet (Friel 2009; McGehee et al. 2005). Eine Schätzung, '
                'ungenauer als ein Stufentest mit Laktat.'
          : test.method == _trainingMethod
          ? 'Puls aus ${relation!.n} eigenen Laktatproben im Training '
                '(${p.modality.label}, zuletzt ${_date(relation.last)}): '
                '${_d(test.lt1Lactate)} mmol/L bei ${test.lt1Hr} bpm, '
                '${_d(test.lt2Lactate)} mmol/L bei ${test.lt2Hr} bpm.'
          : '${p.modality == XcModality.cycling ? 'Radtest' : 'Lauftest'} '
                '${_date(test.date)}: LTP1 ${test.lt1Hr} bpm / ${_d(test.lt1Lactate)} mmol/L, '
                'LTP2 ${test.lt2Hr} bpm / ${_d(test.lt2Lactate)} mmol/L, '
                'Ruhelaktat im Test ${_d(test.baselineLactate)} mmol/L (Auswertung ${test.method})'
                '${test.unconfirmed
                    ? '; importierter Befund, Zuordnung zu dir nicht bestätigt'
                    : test.confirmed
                    ? '; dein eigener Test (bestätigt)'
                    : ''}.',
    );
    if (checked != null) {
      sources.insert(0, _checkSource(check!, test.lt1Hr, checked, wattCap));
      deviations.add(_checkDeviation(check));
    }
    if (bike != null && bike.fromLactate) {
      sources.add(
        'Watt aus ${bike.n} eigenen Laktatproben mit Leistung im Training '
        '(zuletzt ${_date(bike.from)}): Watt und Puls beim selben Laktat.',
      );
    } else if (bike != null && bike.fromTest) {
      final step = refs.tests['cycling']!;
      sources.add(
        'Watt aus dem Radtest ${_date(step.date)}: LTP1 ${step.lt1Load.round()} W '
        'bei ${step.lt1Hr} bpm, LTP2 ${step.lt2Load.round()} W bei ${step.lt2Hr} bpm; '
        'dazwischen nach dem Puls geteilt.',
      );
    } else if (bike != null) {
      sources.add(
        'Watt aus ${bike.n} eigenen gleichmäßigen Fahrten mit Leistungsmessung seit '
        '${_date(bike.from)}: Leistung ≈ ${bike.a.round()} + ${_d(bike.b)} × Puls '
        '(Streuung ±${bike.sd.round()} W). Der Puls an den Schwellen ändert sich '
        'mit der Form weniger als die Leistung; die aktuellen Fahrten rechnen ihn in Watt um.'
        '${main.hrHigh! > bike.maxHr ? ' Oberhalb von ${bike.maxHr.round()} bpm hochgerechnet.' : ''}',
      );
    }
    if (age > 1 &&
        test.method != _trainingMethod &&
        test.method != _fieldMethod) {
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
          '${_d(main.lactateHigh!)} mmol/L.';
    }
  } else {
    // No personal step test for this sport: heart rate from HFmax only.
    final mx = refs.maxHr;
    final la = _lactateRange(level, reference);
    TargetBand pct(
      double lo,
      double hi, [
      (double?, double?) l = (null, null),
    ]) => TargetBand(
      hrLow: mx == null ? null : (mx * lo).round(),
      hrHigh: mx == null ? null : (mx * hi).round(),
      lactateLow: l.$1,
      lactateHigh: l.$2,
    );
    easy = pct(.60, .68);
    pause = pct(.60, .70);
    tempo = pct(.82, .87);
    finish = pct(.87, .92);
    main = switch (level) {
      _Level.easy => pct(.60, .68, la),
      _Level.base => pct(.65, .72, la),
      _Level.long => pct(.64, .72, la),
      _Level.threshold => pct(.82, .87, la),
      _Level.hard => pct(.87, .92, la),
    };
    // XC-LAKTAT-3 without a test for this sport: the samples cap the top
    // of the easy bands directly.
    if (check != null && easyLevel && main.hrHigh != null) {
      final top = math.max(
        main.hrHigh! - LactateCheck.maxDropBpm,
        check.lt1Hr.round() - 3,
      );
      if (top < main.hrHigh!) {
        final before = main.hrHigh!;
        main = TargetBand(
          hrLow: math.min(main.hrLow!, top - 12),
          hrHigh: top,
          lactateLow: main.lactateLow,
          lactateHigh: main.lactateHigh,
        );
        sources.insert(0, _checkSource(check, before + 3, top + 3, null));
        deviations.add(_checkDeviation(check));
      }
    }
    sources.add(
      reference == null
          ? 'Laktatbereich nach der Olympiatoppen-Intensitätsskala (I1–I5).'
          : 'Laktatbereich aus deinem ${reference.sport == 'cycling' ? 'Rad' : 'Lauf'}test '
                '${_date(reference.date)}; Laktatwerte an den Schwellen übertragen sich '
                'zwischen Sportarten besser als der Puls.',
    );
    steering = level == _Level.threshold || level == _Level.hard
        ? 'Laktat und Puls geben die Belastung vor; der Puls ist für '
              '${p.modality.label} nur aus HFmax geschätzt.'
        : 'Puls und Sprechtest geben die Belastung vor, Laktat bestätigt: '
              'ganze Sätze sprechen können.';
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
        'Für ${p.modality.label} gibt es noch keine persönliche Laktatkurve. '
        'Jede Laktatprobe, die du in einer Einheit mit Puls erfasst, zählt: Ab vier '
        'Proben über verschiedene Intensitäten rechnet der Coach Puls und Laktat '
        'für ${p.modality.label} selbst um.';
  }
  if (main.lactateHigh != null || main.lactateLow != null) {
    lactateCheck ??= level == _Level.hard
        ? 'Lactate Scout: eine Probe 1 min nach dem letzten Intervall. Erwartet '
              '≥ ${_d(main.lactateLow ?? 4)} mmol/L.'
        : 'Lactate Scout: eine Probe nach ${math.min(30, structure.main ~/ 2 + 10)} min '
              'im Hauptteil, ohne lange anzuhalten. Ziel '
              '${main.lactateLow == null ? '≤ ' : '${_d(main.lactateLow!)}–'}'
              '${_d(main.lactateHigh ?? main.lactateLow!)} mmol/L.';
  }
  final power = p.modality == XcModality.cycling && main.wattLow != null;

  // XC-EINHEIT-1: Die lange Einheit mit Tempoteil ist kein Intervall
  // («2 × 25 min» im Text): Grundteil in Zone 1, Tempo in Zone 2, Endspurt
  // in Zone 3, je mit eigenem Bereich.
  final z = p.longTempoZoneMinutes;
  // Der Planer legt den lockeren Umfang teils in Ein- und Auslaufen; die
  // Ansicht zeigt kurze Ränder und den Rest als Grundteil.
  final warmLong = math.min(p.warmupMinutes, 15);
  final coolLong = math.min(p.cooldownMinutes, 10);
  final easyLong =
      p.totalDurationMinutes - warmLong - coolLong - z.mid - z.high;
  final phases = p.hasLongTempo && easyLong > 0
      ? <TargetPhase>[
          if (warmLong > 0)
            TargetPhase(name: 'Einrollen', minutes: warmLong, band: easy),
          TargetPhase(name: 'Hauptteil', minutes: easyLong, band: main),
          if (p.longTempoBlockMinutes > 0)
            TargetPhase(
              name: 'Tempo',
              minutes: p.longTempoBlockMinutes,
              repeats: 2,
              band: tempo,
            )
          else if (z.mid > 0)
            TargetPhase(name: 'Tempo', minutes: z.mid, band: tempo),
          if (z.high > 0)
            TargetPhase(name: 'Endspurt', minutes: z.high, band: finish),
          if (coolLong > 0)
            TargetPhase(name: 'Ausrollen', minutes: coolLong, band: easy),
        ]
      : <TargetPhase>[
          if (structure.warmup > 0)
            TargetPhase(
              name: 'Einrollen',
              minutes: structure.warmup,
              band: easy,
            ),
          if (structure.reps > 1) ...[
            TargetPhase(
              name: structure.series == null
                  ? 'Intervall'
                  : 'Intervall (${structure.series})',
              minutes: structure.work,
              seconds: structure.workSeconds,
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
            TargetPhase(
              name: 'Ausrollen',
              minutes: structure.cooldown,
              band: easy,
            ),
        ];
  return TrainingTargets(
    phases: phases,
    steering: steering,
    deviations: deviations,
    lactateCheck: lactateCheck,
    sources: sources,
    calibration: calibration,
    lactate: p.family == WorkoutFamilyType.techniqueFocus
        ? _techniqueAdvice
        : _advice(
            level,
            when: lactateCheck == null
                ? null
                : '$lactateCheck Probe mit Puls in der Einheit erfassen.',
            less: power ? '10–15 W weniger' : 'etwas langsamer',
            more: power ? '5–10 W mehr' : 'etwas schneller',
          ),
  );
}

const _trainingMethod = 'Laktatproben im Training';

/// XC-SCHWELLE-1: a 30-minute field test without lactate.
const _fieldMethod = 'Feldtest ohne Laktat';

/// A field test as a reference: the heart rates of the test, the lactate
/// of the own step test (or 2 and 4 mmol/L) only as orientation for the
/// lactate bands, which come from the step test anyway.
StepTestReference _fromField(
  ThresholdFieldResult r,
  StepTestReference? reference,
) => StepTestReference(
  id: 'field-${r.sport}-${r.day.key}',
  date: DateTime(r.day.year, r.day.month, r.day.day),
  sport: r.sport,
  lt1Hr: r.lt1Hr,
  lt2Hr: r.lt2Hr,
  lt1Lactate: reference?.lt1Lactate ?? 2.0,
  lt2Lactate: reference?.lt2Lactate ?? 4.0,
  baselineLactate: reference?.baselineLactate ?? 1.0,
  lt1Load: 0,
  lt2Load: 0,
  unit: '',
  method: _fieldMethod,
  confirmed: true,
);

String _checkSource(LactateCheck c, int before, int after, int? wattCap) {
  final l = c.latest;
  final more = c.samples.length > 1
      ? ' Median aus ${c.samples.length} Proben der letzten 28 Tage.'
      : '';
  return 'Laktatprobe ${_date(l.at)}: ${_d(l.lactate)} mmol/L bei '
      '${l.hr.round()} bpm${l.watt == null ? '' : ' / ${l.watt!.round()} W'} – '
      '${l.lactate > c.lt1Lactate ? 'über' : 'unter'} deinem LT1-Laktat ${_d(c.lt1Lactate)} mmol/L. '
      'Laktat steigt exponentiell mit der Belastung (${c.slopeSource}); abzüglich '
      '0,3 mmol/L Messfehler liegt deine erste Schwelle damit derzeit bei '
      '≈ $after bpm statt $before bpm${wattCap == null ? '' : ', die Grundlage höchstens bei $wattCap W'}. '
      'Alle lockeren und Grundlageneinheiten sind darum abgesenkt.$more';
}

String _checkDeviation(LactateCheck c) =>
    'Gegenprobe: in der nächsten Grundlageneinheit nach 30 min wieder messen. '
    'Liegt der Wert dann bei höherem Puls unter ${_d(c.lt1Lactate)} mmol/L, '
    'hebt der Coach die Grenze wieder an; ohne neue Probe gilt die Absenkung 28 Tage. '
    'Probe von trockener, abgewischter Fingerkuppe nehmen: Schweiß verfälscht nach oben.';

/// XC-RADWATT-1 · which measurement converts bike heart rate to watts:
/// the newest own measurement of power at the thresholds first – lactate
/// samples in training all taken after the step test, else the step test while it
/// is current (84 days: six to twelve weeks of training shift the thresholds
/// measurably, Faude et al. 2009; the same span as the field test). After
/// that older samples, then steady rides, then the old test.
PowerHeartRelation? bikePowerOf(
  IntensityReferences refs, {
  StepTestReference? thresholds,
}) {
  final step = refs.tests['cycling'];
  final own = thresholds ?? step;
  final fromTest = PowerHeartRelation.ofTest(step);
  final fromLactate = own == null ? null : _bikeFromLactate(refs, own);
  final current =
      step != null &&
      refs.today.difference(step.date).inDays <= ThresholdFieldTest.validDays;
  // One new sample does not renew an old curve: all samples of the fit
  // must be newer than the test.
  final samplesNewer =
      step != null &&
      fromLactate != null &&
      (refs.lactatePower['cycling']?.first?.isAfter(step.date) ?? false);
  if (fromTest != null && current && !samplesNewer) return fromTest;
  return fromLactate ?? refs.bike ?? fromTest;
}

/// Bike power ↔ heart rate through lactate: power and heart rate at the
/// LT1 and LT2 lactate of the athlete's own training samples.
PowerHeartRelation? _bikeFromLactate(
  IntensityReferences refs,
  StepTestReference test,
) {
  final power = refs.lactatePower['cycling'];
  final heart = refs.lactate['cycling'];
  if (power == null) return null;
  final w1 = power.loadAt(test.lt1Lactate), w2 = power.loadAt(test.lt2Lactate);
  final h1 = heart?.loadAt(test.lt1Lactate) ?? test.lt1Hr.toDouble();
  final h2 = heart?.loadAt(test.lt2Lactate) ?? test.lt2Hr.toDouble();
  if (w1 == null || w2 == null || h2 <= h1 || w2 <= w1) return null;
  final b = (w2 - w1) / (h2 - h1);
  return PowerHeartRelation(
    a: w1 - b * h1,
    b: b,
    sd: 0,
    n: power.n,
    from: power.last,
    maxHr: h2,
    fromLactate: true,
  );
}

/// Thresholds from training samples: heart rate at the lactate of the
/// athlete's own step test (or 2 and 4 mmol/L without one).
StepTestReference? _fromTraining(
  LactateHeartRelation? relation,
  StepTestReference? reference,
) {
  if (relation == null) return null;
  final la1 = reference?.lt1Lactate ?? 2.0;
  final la2 = reference?.lt2Lactate ?? 4.0;
  final hr1 = relation.hrAt(la1), hr2 = relation.hrAt(la2);
  if (hr1 == null || hr2 == null || hr2 <= hr1) return null;
  return StepTestReference(
    id: 'training-${relation.sport}',
    date: relation.last,
    sport: relation.sport,
    lt1Hr: hr1,
    lt2Hr: hr2,
    lt1Lactate: la1,
    lt2Lactate: la2,
    baselineLactate: reference?.baselineLactate ?? 1.0,
    lt1Load: 0,
    lt2Load: 0,
    unit: '',
    method: _trainingMethod,
    confirmed: true,
  );
}

/// Lactate range of a level: personal from a step test, otherwise the
/// Olympiatoppen intensity scale (I1 0,8–1,5 · I2 1,5–2,5 · I3 2,5–4 ·
/// I4 4–6 mmol/L).
(double?, double?) _lactateRange(_Level level, StepTestReference? t) {
  if (t == null) {
    return switch (level) {
      _Level.easy => (null, 1.5),
      _Level.base => (null, 2.0),
      _Level.long => (null, 2.0),
      _Level.threshold => (2.5, 4.0),
      _Level.hard => (4.0, null),
    };
  }
  return switch (level) {
    _Level.easy => (null, t.baselineLactate + .3),
    _Level.base || _Level.long => (null, t.lt1Lactate),
    _Level.threshold => (t.lt1Lactate + 1, t.lt2Lactate - .5),
    _Level.hard => (t.lt2Lactate, null),
  };
}

typedef _Structure = ({
  int warmup,
  int main,
  int reps,
  int work,
  int pause,
  int cooldown,
  // Serien kurzer Intervalle (30/15): Länge einer Serie in Sekunden und
  // ihr Inhalt, z. B. «13 × 30/15 s».
  int? workSeconds,
  String? series,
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
  // «3 Serien zu je 13 × (30 s sehr hart / 15 s locker), zwischen den
  // Serien 3 min locker».
  final series = RegExp(
    r'(\d+)\s*Serien\s+zu\s+je\s+(\d+)\s*[×x]\s*\(\s*(\d+)\s*s[^/)]*/\s*(\d+)\s*s',
  ).firstMatch(p.structureDescription);
  if (series != null) {
    final n = int.parse(series[1]!), k = int.parse(series[2]!);
    final on = int.parse(series[3]!), off = int.parse(series[4]!);
    final between =
        int.tryParse(
          RegExp(
                r'zwischen\s+den\s+Serien\s+(\d+)\s*min',
              ).firstMatch(p.structureDescription)?[1] ??
              '',
        ) ??
        0;
    final workSeconds = k * (on + off);
    final main = ((n * workSeconds + (n - 1) * between * 60) / 60).round();
    cooldown += total - warmup - cooldown - main;
    if (cooldown < 0) {
      warmup += cooldown;
      cooldown = 0;
    }
    return (
      warmup: warmup,
      main: main,
      reps: n,
      work: (workSeconds / 60).round(),
      pause: between,
      cooldown: cooldown,
      workSeconds: workSeconds,
      series: '$k × $on/$off s',
    );
  }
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
      workSeconds: null,
      series: null,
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
    workSeconds: null,
    series: null,
  );
}

/// XC-ERCOLINA-PULS-1: Ercolina heart rate at LT1 and LT2 transferred from
/// the nearest tested sport (running first: whole body, like skiing; else
/// cycling), as long as there are no own Ercolina lactate samples with
/// heart rate. Null: no tested sport.
({int lt1, int lt2, String source})? ercolinaTransfer(
  IntensityReferences refs,
) {
  final sport = refs.tests['running'] != null ? 'running' : 'cycling';
  final t = refs.tests[sport];
  if (t == null || t.lt2Hr <= t.lt1Hr) return null;
  final mx = refs.maxHr, peak = refs.ercolinaPeakHr;
  // Own peak only when it comes from real efforts (≥ 85 % HFmax); the ratio
  // stays between 88 and 100 %.
  final measured = mx != null && peak != null && peak >= .85 * mx;
  final ratio = measured ? (peak / mx).clamp(.88, 1.0) : .95;
  final lt1 = (t.lt1Hr * ratio).round(), lt2 = (t.lt2Hr * ratio).round();
  if (lt2 - lt1 < 5) return null;
  final pct = ((1 - ratio) * 100).round();
  final name = sport == 'running' ? 'Lauftest' : 'Radtest';
  return (
    lt1: lt1,
    lt2: lt2,
    source:
        'Puls übertragen aus deinem $name vom ${_date(t.date)} '
        '(LT1 ${t.lt1Hr}, LT2 ${t.lt2Hr} bpm), $pct % tiefer: '
        '${measured ? 'dein höchster Ercolina-Puls $peak bpm gegenüber HFmax $mx bpm' : 'der Oberkörper erreicht einen tieferen Höchstpuls (Hansen et al. 2021; Abschlag Trainingspraxis)'}. '
        'Übertragen, nicht gemessen: eine Laktatprobe mit Puls auf der '
        'Ercolina ersetzt das.',
  );
}

/// Ercolina: device threshold × step percentages of the canonical workout.
TrainingTargets? _ercolina(WorkoutPrescription p, IntensityReferences refs) {
  final workout = ercolinaCanonicalLibrary
      .where((w) => w.title == p.title || w.id == p.templateId)
      .firstOrNull;
  if (workout == null) return null;
  final mx = refs.maxHr;
  final reference = refs.tests['cycling'] ?? refs.tests['running'];
  final relation = refs.lactate['ercolina'];
  final la1 = reference?.lt1Lactate ?? 2.0, la2 = reference?.lt2Lactate ?? 4.0;
  // XC-LAKTAT-2: power at the LT2 lactate of own Ercolina samples replaces
  // the estimate from the best sustained power.
  final power = refs.lactatePower['ercolina'];
  final lactateFtp = power?.loadAt(la2);
  final ftp = lactateFtp ?? refs.ercolinaThreshold;
  final own1 = relation?.hrAt(la1), own2 = relation?.hrAt(la2);
  final ownCalibrated = own1 != null && own2 != null && own2 > own1;
  // XC-ERCOLINA-PULS-1: without own samples the thresholds come from the
  // nearest tested sport, lowered by the athlete's Ercolina peak against
  // HFmax (else 5 %): the upper body reaches a lower peak heart rate, and
  // at the same lactate its relative heart rate is not higher (Hansen,
  // Sandbakk, Ettema & Baumgart 2021). The 5 % is Trainingspraxis.
  final transfer = ownCalibrated ? null : ercolinaTransfer(refs);
  final hr1 = ownCalibrated ? own1 : transfer?.lt1;
  final hr2 = ownCalibrated ? own2 : transfer?.lt2;
  final calibrated = hr1 != null && hr2 != null && hr2 > hr1;
  TargetBand band(int percent, int seconds) {
    // Under 3 min a step is over before lactate reflects it.
    final la = seconds < 180
        ? (null, null)
        : percent >= 115
        ? (la2, null)
        : percent >= 100
        ? (la1 + 1, la2 - .5)
        : percent >= 80
        ? (null, la1)
        : (null, null);
    // VO2max steps (≥ 115 %) sit higher than threshold steps; the upper
    // body alone rarely reaches the running HFmax.
    final hr = percent >= 115
        ? (.85, .92)
        : percent >= 100
        ? (.80, .87)
        : percent >= 80
        ? (.72, .82)
        : (.60, .70);
    // Own lactate samples on the Ercolina place the pulse personally:
    // threshold steps between LT1 and LT2, VO2max above LT2.
    final own = !calibrated
        ? null
        : percent >= 115
        ? (hr2 + 3, mx == null ? hr2 + 14 : math.min(hr2 + 14, mx - 4))
        : percent >= 100
        ? ((hr1 + .6 * (hr2 - hr1)).round(), hr2 - 3)
        : percent >= 80
        ? (hr1 - 16, hr1 - 3)
        : (hr1 - 35, hr1 - 18);
    return TargetBand(
      wattLow: ftp == null ? null : (ftp * (percent - 5) / 100).round(),
      wattHigh: ftp == null ? null : (ftp * (percent + 5) / 100).round(),
      hrLow: own?.$1 ?? (mx == null ? null : (mx * hr.$1).round()),
      hrHigh: own?.$2 ?? (mx == null ? null : (mx * hr.$2).round()),
      lactateLow: la.$1,
      lactateHigh: la.$2,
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
              seconds: s.seconds % 60 == 0 ? null : s.seconds,
              repeats: reps + (trailing ? 1 : 0),
              band: band(s.percentFtp, s.seconds),
            ),
          )
          ..add(
            TargetPhase(
              name: 'Pause',
              minutes: (next.seconds / 60).round(),
              seconds: next.seconds % 60 == 0 ? null : next.seconds,
              repeats: reps,
              band: band(next.percentFtp, next.seconds),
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
        seconds: s.seconds % 60 == 0 ? null : s.seconds,
        band: band(s.percentFtp, s.seconds),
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
      lactateFtp != null
          ? 'Ercolina-Schwelle ${lactateFtp.round()} W: Leistung bei '
                '${_d(la2)} mmol/L aus ${power!.n} eigenen Laktatproben '
                '(zuletzt ${_date(power.last)})'
                '${refs.ercolinaThreshold == null ? '' : '; die Schätzung aus der Dauerleistung lag bei ${refs.ercolinaThreshold!.round()} W'}; '
                'Prozentwerte aus dem Ercolina-Protokoll ${workout.id}.'
          : ftp == null
          ? 'Keine Ercolina-Schwelle bestimmt: Sie entsteht aus Einheiten mit '
                'kalibrierter Sensor-Firmware (ab $ercolinaCalibratedSinceFirmware) '
                'der letzten 6 Wochen; bis dahin gibt es keine Wattvorgabe.'
          : 'Ercolina-Schwelle ${ftp.round()} W aus der besten Dauerleistung '
                '(90 % der besten 8 min bzw. 95 % der besten 20 min)'
                '${refs.ercolinaDate == null ? '' : ' am ${_date(refs.ercolinaDate!)}'}; '
                'Prozentwerte aus dem Ercolina-Protokoll ${workout.id}.',
      if (transfer != null)
        transfer.source
      else if (calibrated)
        'Puls aus ${relation!.n} eigenen Laktatproben auf der Ercolina '
            '(zuletzt ${_date(relation.last)}): ${_d(la1)} mmol/L bei $hr1 bpm, '
            '${_d(la2)} mmol/L bei $hr2 bpm.'
      else if (mx != null)
        'Puls aus HFmax $mx bpm nach Olympiatoppen-Skala; noch ohne eigene '
            'Laktatproben auf der Ercolina.',
      if (phases.any(
        (p) => p.band.lactateLow != null || p.band.lactateHigh != null,
      ))
        reference == null
            ? 'Laktatbereich nach der Olympiatoppen-Intensitätsskala.'
            : 'Laktatbereich aus deinem ${reference.sport == 'cycling' ? 'Rad' : 'Lauf'}test '
                  '${_date(reference.date)}.',
    ],
    lactate: p.family == WorkoutFamilyType.techniqueFocus
        ? _techniqueAdvice
        : _advice(
            // Strength endurance above the threshold (E2): a threshold stimulus
            // (XC-INT-EB).
            p.family == WorkoutFamilyType.doublePolingSpecific &&
                    workout.steps.any((s) => s.percentFtp >= 100)
                ? _Level.threshold
                : _levelOf(p),
            when: phases.any((p) => p.band.lactateLow != null)
                ? 'Am Ende eines Intervalls und 1 min nach dem letzten; Probe mit Puls '
                      'in der Einheit erfassen.'
                : 'Nach 20 min, Ziel ≤ ${_d(la1)} mmol/L; Probe mit Puls in der Einheit erfassen.',
            less: '5–10 W weniger',
            more: '5 W mehr',
          ),
    lactateCheck: phases.any((p) => p.band.lactateLow != null)
        ? 'Lactate Scout: eine Probe am Ende eines Intervalls (Belastung) und eine '
              '1 min nach dem letzten. Probe mit Puls in der Einheit erfassen – sie '
              'kalibriert deine Ercolina-Bereiche.'
        : 'Lactate Scout: eine Probe nach 20 min, Ziel ≤ ${_d(la1)} mmol/L. Probe '
              'mit Puls in der Einheit erfassen – sie kalibriert deine Ercolina-Bereiche.',
    calibration: ownCalibrated
        ? null
        : lactateFtp != null
        ? 'Watt-Schwelle aus deinen Laktatproben. Für die Pulsbereiche fehlt der '
              'Puls bei den Proben – mit Brustgurt fahren.'
        : 'Noch keine persönliche Laktatkurve auf der Ercolina. Ab vier Proben mit '
              'Puls über verschiedene Intensitäten rechnet der Coach Puls und Laktat '
              'für die Ercolina selbst um; ein Stufentest (5 × 4 min steigend) geht schneller.',
  );
}

/// Heart-rate zone label of a band center, for the same wording as analyses.
String zoneOf(TargetBand b, int? maxHr) {
  if (b.hrLow == null || b.hrHigh == null || maxHr == null) return '';
  return 'Z${heartRateZoneOf((b.hrLow! + b.hrHigh!) / 2, maxHr) + 1}';
}
