// Closed-loop simulation of the coach: every morning the athlete opens the
// app, does exactly what «Heute» prescribes, the session lands in the
// training log, and the next morning the coach decides again. This is the
// loop the athlete actually lives in – the 7/14-day outlook is only a
// forecast and is re-planned every day.
import 'dart:convert';
import 'dart:math' as math;

import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/intelligence/planning/week_quality.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const simAthlete = 'own-athlete';

class SimDay {
  SimDay(
    this.day,
    this.minutes,
    this.intense,
    this.title,
    this.phase,
    this.reason, [
    this.modality,
  ]);
  final CalendarDay day;
  final XcModality? modality;
  final int minutes;
  final bool intense;
  final String title;
  final CoachPhase phase;
  final String reason;

  /// Session-RPE load (Foster 2001): minutes × RPE; easy 3, hard 7.
  double get load => minutes * (intense ? 7.0 : 3.0);
}

class SimResult {
  SimResult(this.days, [this.quality = const {}]);
  final List<SimDay> days;

  /// XC-WOCHE-12: the quality check of each calendar week as the coach
  /// planned it on its Monday morning.
  final Map<CalendarDay, WeekQuality> quality;

  /// Mean quality score of the planned weeks (100 with none).
  double get meanQuality => quality.isEmpty
      ? 100
      : quality.values.fold(0, (a, q) => a + q.score) / quality.length;

  /// Planner faults (not forced by availability) per week.
  Map<CalendarDay, List<WeekViolation>> get plannerFaults => {
    for (final e in quality.entries)
      if (e.value.plannerFaults.isNotEmpty) e.key: e.value.plannerFaults,
  };

  List<List<SimDay>> get weeks => [
    for (var i = 0; i + 7 <= days.length; i += 7) days.sublist(i, i + 7),
  ];

  static int minutesOf(List<SimDay> w) => w.fold(0, (a, d) => a + d.minutes);

  /// Foster monotony: mean daily load / SD of daily load in one week.
  static double monotony(List<SimDay> w) {
    final loads = [for (final d in w) d.load];
    final mean = loads.reduce((a, b) => a + b) / loads.length;
    final sd = math.sqrt(
      loads.map((l) => (l - mean) * (l - mean)).reduce((a, b) => a + b) /
          loads.length,
    );
    return sd == 0 ? (mean == 0 ? 0 : double.infinity) : mean / sd;
  }

  /// Smallest gap in days between two intense days (null with < 2).
  int? get minHardGap {
    final hard = [
      for (var i = 0; i < days.length; i++)
        if (days[i].intense) i,
    ];
    if (hard.length < 2) return null;
    var gap = 1 << 30;
    for (var i = 1; i < hard.length; i++) {
      gap = math.min(gap, hard[i] - hard[i - 1]);
    }
    return gap;
  }

  Map<XcModality, int> get minutesBySport {
    final m = <XcModality, int>{};
    for (final d in days) {
      if (d.modality != null)
        m[d.modality!] = (m[d.modality!] ?? 0) + d.minutes;
    }
    return m;
  }

  /// Weekly running minutes.
  List<int> get runningWeekly => [
    for (final w in weeks)
      w
          .where((d) => d.modality == XcModality.running)
          .fold(0, (a, d) => a + d.minutes),
  ];

  /// XC-WOCHE-9: intense days whose seven-day window (the six days before
  /// and the day) has at most five training days but another intense day.
  /// XC-WOCHE-9: calendar weeks with at most four training days or under
  /// 240 min that still hold two hard days (full weeks only).
  List<CalendarDay> get lowFrequencyViolations {
    final byWeek = <CalendarDay, List<SimDay>>{};
    for (final d in days) {
      (byWeek[d.day.weekStart] ??= []).add(d);
    }
    return [
      for (final e in byWeek.entries)
        if (e.value.length == 7 &&
            e.value.where((d) => d.intense).length > 1 &&
            (e.value.where((d) => d.minutes >= 20).length <= 4 ||
                minutesOf(e.value) < 240))
          e.key,
    ];
  }

  /// Longest run of rest days outside taper and race recovery.
  int get longestRestRun {
    var best = 0, run = 0;
    for (final d in days) {
      final reduced =
          d.phase == CoachPhase.taper || d.phase == CoachPhase.recovery;
      run = d.minutes < 10 && !reduced ? run + 1 : 0;
      best = math.max(best, run);
    }
    return best;
  }

  int get longestStreak {
    var best = 0, run = 0;
    for (final d in days) {
      run = d.minutes >= 10 ? run + 1 : 0;
      best = math.max(best, run);
    }
    return best;
  }

  /// Max ratio of a calendar-aligned simulated week to the mean of the four
  /// weeks before it (history weeks included via [historyWeekly]).
  double maxWeeklyRamp(int historyWeekly) {
    final w = [for (final x in weeks) minutesOf(x)];
    var worst = 0.0;
    for (var i = 0; i < w.length; i++) {
      final prev = [
        for (var k = i - 4; k < i; k++) k < 0 ? historyWeekly : w[k],
      ];
      final chronic = prev.reduce((a, b) => a + b) / 4;
      if (chronic <= 0) continue;
      worst = math.max(worst, w[i] / chronic);
    }
    return worst;
  }

  String report(String name) {
    final b = StringBuffer('== $name ==\n');
    var i = 0;
    for (final w in weeks) {
      i++;
      final hard = w.where((d) => d.intense).length;
      b.writeln(
        'W${i.toString().padLeft(2)} ${w.first.day.key} '
        '${minutesOf(w).toString().padLeft(4)} min  hard $hard  '
        'monotony ${monotony(w).toStringAsFixed(2)}  '
        '${w.map((d) => '${d.intense ? 'H' : ''}${d.minutes}${_letter(d.modality)}').join(' ')}'
        '  [${w.first.phase.name}]'
        '${quality[w.first.day.weekStart] == null ? '' : '  q${quality[w.first.day.weekStart]!.score}'}',
      );
    }
    b.writeln(
      'quality: mean ${meanQuality.toStringAsFixed(1)}, planner faults: '
      '${plannerFaults.entries.map((e) => '${e.key.key} ${e.value.map((v) => v.rule).join('+')}').join(', ')}',
    );
    b.writeln(
      'min hard gap: $minHardGap, longest streak: $longestStreak, '
      'longest rest run: $longestRestRun, '
      'low-frequency violations: ${lowFrequencyViolations.length}',
    );
    b.writeln(
      'minutes by sport: ${{for (final e in minutesBySport.entries) e.key.name: e.value}}',
    );
    return b.toString();
  }
}

String _letter(XcModality? m) => switch (m) {
  null => '',
  XcModality.running => 'L',
  XcModality.cycling => 'R',
  XcModality.ercolinaDoublePoling => 'E',
  XcModality.skiSkating => 'S',
  XcModality.skiClassic => 'K',
  _ => '?',
};

/// A fresh store with goal, availability, HFmax and optional history.
CoachStore simStore({
  required DateTime start,
  int? raceInDays,
  int? weeklyBudget,
  required WeeklyAvailability availability,
}) {
  final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
  final today = CalendarDay.ofLocal(start);
  final nowUs = start.microsecondsSinceEpoch;
  if (raceInDays != null) {
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Zielrennen',
        day: today.addDays(raceInDays),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 9000,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: simAthlete,
      nowUtcUs: nowUs,
    );
  }
  s.goals.saveAvailability(
    availability,
    organizationId: organization,
    athleteId: simAthlete,
    nowUtcUs: nowUs,
  );
  if (weeklyBudget != null) {
    s.setOwnWeeklyMinutes(simAthlete, weeklyBudget);
  }
  s.platform.recordAttribute(
    id: 'hfmax',
    athleteId: simAthlete,
    attribute: AthleteAttribute.maxHeartRateBpm,
    value: 190,
    unit: 'bpm',
    effectiveFromUtcUs: DateTime(2020, 1, 1).microsecondsSinceEpoch,
    recordedAtUtcUs: nowUs,
  );
  return s;
}

NormalizedSession simSession(
  String id,
  DateTime start,
  int minutes,
  XcModality modality, {
  bool intense = false,
}) {
  final seconds = minutes * 60;
  final z5 = intense ? math.min(seconds ~/ 5, 1200) : 0;
  final z4 = intense ? seconds ~/ 6 : 0;
  return NormalizedSession(
    id: id,
    athleteId: simAthlete,
    source: NormalizedSessionSource.manual,
    sourceId: id,
    startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
    durationSeconds: seconds,
    movingTimeSeconds: seconds,
    modality: modality,
    isIndoor: modality == XcModality.cycling || modality.isErcolina,
    title: id,
    internalMetrics: SessionInternalMetrics(
      averageHeartRateBpm: intense ? 158 : 132,
      peakHeartRateBpm: intense ? 182 : 145,
      timeInHrZonesSeconds: {
        'z2': seconds - z4 - z5,
        if (z4 > 0) 'z4': z4,
        if (z5 > 0) 'z5': z5,
      },
    ),
  );
}

/// A Garmin day without activity: the watch saw a rest day.
void markRestDay(CoachStore s, DateTime day, DateTime now) {
  final key =
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  s.platform.setAppState(
    key: 'xc.personal.$simAthlete.day.$key.summary',
    value:
        '{"includesWellnessData":true,"includesActivityData":false,'
        '"moderateIntensityMinutes":0,"vigorousIntensityMinutes":0}',
    nowUtcUs: now.microsecondsSinceEpoch,
  );
}

/// [history] easy minutes per day for the [historyDays] before [start]
/// (null entries = no recording that day).
void seedHistory(
  CoachStore s,
  DateTime start,
  List<int?> perDayOldestFirst, {
  XcModality modality = XcModality.running,
  Set<int> intenseIndices = const {},
}) {
  final n = perDayOldestFirst.length;
  for (var i = 0; i < n; i++) {
    final m = perDayOldestFirst[i];
    final day = DateTime(start.year, start.month, start.day - (n - i), 9);
    // 0 = watch worn, no training; null = no data at all.
    if (m == 0) markRestDay(s, day, start);
    if (m == null || m == 0) continue;
    s.storage.saveNormalizedSession(
      simSession('h$i', day, m, modality, intense: intenseIndices.contains(i)),
      nowUtcUs: start.microsecondsSinceEpoch,
    );
  }
}

/// The night's HRV (Garmin «lastNightAvg») of [day].
void recordHrv(CoachStore s, DateTime day, double ms, DateTime now) {
  final key =
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';
  s.platform.setAppState(
    key: 'xc.personal.$simAthlete.day.$key.hrv',
    value: jsonEncode({
      'hrvSummary': {'lastNightAvg': ms},
    }),
    nowUtcUs: now.microsecondsSinceEpoch,
  );
}

/// Runs the closed loop for [days] days: each morning at 07:30 the coach
/// decides «Heute» (the first day of the stored plan), the athlete does it.
/// [hrv] gives the night's HRV before the decision of day i (null = none).
SimResult runClosedLoop(
  CoachStore s,
  DateTime start,
  int days, {
  double? Function(int i, List<SimDay> done)? hrv,
}) {
  final out = <SimDay>[];
  final quality = <CalendarDay, WeekQuality>{};
  for (var i = 0; i < days; i++) {
    final morning = DateTime(start.year, start.month, start.day + i, 7, 30);
    final night = hrv?.call(i, out);
    if (night != null) recordHrv(s, morning, night, morning);
    s.today.invalidate(simAthlete);
    final d = s.today.week(simAthlete, now: morning, days: 1).first;
    if (morning.weekday == DateTime.monday) {
      for (final q in s.today.planQuality(simAthlete, now: morning)) {
        if (q.monday == d.day) quality[q.monday] = q.quality;
      }
    }
    final p = d.prescription;
    final minutes = d.minutes;
    final intense = d.isIntense;
    if (minutes > 0) {
      s.storage.saveNormalizedSession(
        simSession(
          'sim$i',
          DateTime(morning.year, morning.month, morning.day, 10),
          minutes,
          p?.modality ?? XcModality.skiSkating,
          intense: intense,
        ),
        nowUtcUs: morning.microsecondsSinceEpoch,
      );
    }
    if (minutes == 0) markRestDay(s, morning, morning);
    out.add(
      SimDay(
        d.day,
        minutes,
        intense,
        d.title,
        d.phase,
        d.reason,
        minutes > 0 ? p?.modality : null,
      ),
    );
  }
  return SimResult(out, quality);
}

/// Mo–Fr [weekday] min, Sa/So [weekend] min; snow on weekends.
WeeklyAvailability simAvailability({
  required int weekday,
  required int weekend,
  int? restWeekday,
  bool snowWeekend = true,
}) => WeeklyAvailability([
  for (var wd = 1; wd <= 7; wd++)
    WeekdayAvailability(
      weekday: wd,
      minutes: wd == restWeekday ? 0 : (wd >= 6 ? weekend : weekday),
      restDay: wd == restWeekday,
      modalities: {
        TrainingModality.running,
        TrainingModality.bikeIndoor,
        if (wd >= 6 && snowWeekend) TrainingModality.skiSkating,
      },
    ),
]);
