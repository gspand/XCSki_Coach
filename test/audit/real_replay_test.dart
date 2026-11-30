// Replay with a real archive: every morning the coach decides with exactly
// the data known by then (sessions before the day, the nights up to the
// day), and the decision is put next to what the athlete actually did.
//
// Runs only with a local archive, never in CI and never with data in the
// repository:
//
//   XC_REPLAY_DB=/path/to/copy/of/xc-coach.db \
//   XC_REPLAY_OUT=/tmp/replay.md \
//   flutter test test/audit/real_replay_test.dart
//
// Optional: XC_REPLAY_ATHLETE (default own-athlete), XC_REPLAY_WINDOWS
// ("2021-01-04:2022-03-27,2022-09-05:2026-11-22", Mondays to Sundays).
// The report holds only aggregates (weekly sums, counts, means).
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/coach_storage_repository.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/platform_repository.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/week_quality.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _own = 'own-athlete';

class _Day {
  _Day(this.day);
  final CalendarDay day;
  int actualMinutes = 0;
  int actualHardSeconds = 0; // z4 + z5
  int actualZ12 = 0, actualZ3 = 0, actualZ45 = 0;
  final actualSports = <String>{};
  int coachMinutes = 0;
  bool coachIntense = false;
  String coachTitle = '';
  String coachRule = '';
  ObjectiveRecoveryStatus recovery = ObjectiveRecoveryStatus.unknown;
  double? hrv; // night ending this day, ms
  // XC-HART-1: the week's prescription (set on Mondays) and whether the
  // day's slot was hard although the day came out easy, with the reason.
  String weekLabel = '';
  int weekHard = 0;
  bool slotHard = false;
  String easyReason = '';
  // XC-HART-2: this morning's plan for the week – hard sessions it wants,
  // and why fewer when fewer.
  int traceWanted = 0;
  String? traceReason;
  String? entryReason;
  WeekQuality? weekQuality;
  bool oldEntry = false;
  bool get actualIntense => actualHardSeconds >= 600;
  bool get actualTrained => actualMinutes >= 20;
}

void main() {
  final dbPath = Platform.environment['XC_REPLAY_DB'];
  final athlete = Platform.environment['XC_REPLAY_ATHLETE'] ?? _own;
  final windows =
      (Platform.environment['XC_REPLAY_WINDOWS'] ??
              '2021-01-04:2022-03-27,2022-09-05:2026-11-22')
          .split(',')
          .map((w) => w.split(':').map(_parse).toList())
          .toList();

  test(
    'replay of the real archive',
    () {
      final src = GiuliaDatabase.readOnly(dbPath!);
      final repo = SqliteCoachStorageRepository(src);
      final sessions = repo.loadNormalizedSessions(athlete, limit: null)
        ..sort((a, b) => a.startedAtUtcUs.compareTo(b.startedAtUtcUs));
      // Day keys (HRV, sleep, summaries) by day; other personal keys once.
      final dayKeys = <CalendarDay, List<(String, String)>>{};
      final otherKeys = <(String, String)>[];
      final dayKey = RegExp(r'\.day\.(\d{4}-\d{2}-\d{2})\.');
      for (final r in src.raw.select(
        "SELECT key, value FROM app_state WHERE key LIKE ? OR key LIKE ? "
        "OR key = ?",
        [
          'xc.personal.$athlete.%',
          'xc.fitOrigin.$athlete.%',
          'xc.history.strava.$athlete',
        ],
      )) {
        final k = r['key'] as String, v = r['value'] as String;
        final m = dayKey.firstMatch(k);
        if (m == null) {
          otherKeys.add((k, v));
        } else {
          dayKeys.putIfAbsent(_parse(m[1]!), () => []).add((k, v));
        }
      }
      final hrvOf = <CalendarDay, double>{};
      for (final e in dayKeys.entries) {
        for (final (k, v) in e.value) {
          if (!k.endsWith('.hrv')) continue;
          final m = RegExp(r'"lastNightAvg"\s*:\s*([0-9.]+)').firstMatch(v);
          if (m != null) hrvOf[e.key] = double.parse(m[1]!);
        }
      }

      // Individual HFmax for zones from the HR histogram, like the coach.
      final hrMax =
          PlatformRepository(src)
              .attributeAt(
                athleteId: athlete,
                attribute: AthleteAttribute.maxHeartRateBpm,
                asOfUtcUs: DateTime.now().microsecondsSinceEpoch,
              )
              ?.round() ??
          190;
      final out = StringBuffer('# Replay $athlete\n\n');
      out.writeln(
        'Sessions eligible for the coach: ${sessions.length} '
        '(${_day(sessions.first).key} – ${_day(sessions.last).key}); '
        'nights with HRV: ${hrvOf.length}.\n',
      );

      for (final w in windows) {
        final from = w[0], to = w[1];
        final days = _replay(
          athlete: athlete,
          sessions: sessions,
          dayKeys: dayKeys,
          otherKeys: otherKeys,
          hrvOf: hrvOf,
          hrMax: hrMax,
          from: from,
          to: to,
        );
        out.writeln(_report(from, to, days, hrvOf));
      }
      final target = Platform.environment['XC_REPLAY_OUT'];
      if (target != null) File(target).writeAsStringSync(out.toString());
      // ignore: avoid_print
      print(out);
      src.dispose();
    },
    skip: dbPath == null ? 'XC_REPLAY_DB not set' : false,
    timeout: const Timeout(Duration(hours: 2)),
  );
}

List<_Day> _replay({
  required String athlete,
  required List<NormalizedSession> sessions,
  required Map<CalendarDay, List<(String, String)>> dayKeys,
  required List<(String, String)> otherKeys,
  required Map<CalendarDay, double> hrvOf,
  required int hrMax,
  required CalendarDay from,
  required CalendarDay to,
}) {
  final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
  final startUs = DateTime(
    from.year,
    from.month,
    from.day,
  ).microsecondsSinceEpoch;
  for (final (k, v) in otherKeys) {
    s.platform.setAppState(key: k, value: v, nowUtcUs: startUs);
  }
  // Availability like today's: weekdays 90 min, weekend 4 h; run, bike,
  // and on winter weekends skiing. No race goal: the coach plans base
  // training, which is what the comparison is about (load, intensity, rest).
  s.goals.saveAvailability(
    WeeklyAvailability([
      for (var wd = 1; wd <= 7; wd++)
        WeekdayAvailability(
          weekday: wd,
          minutes: wd >= 6 ? 240 : 90,
          modalities: {
            TrainingModality.running,
            TrainingModality.bikeIndoor,
            TrainingModality.bikeOutdoor,
          },
        ),
    ]),
    organizationId: organization,
    athleteId: athlete,
    nowUtcUs: startUs,
  );
  s.setOwnWeeklyMinutes(athlete, 600);

  final byDay = <CalendarDay, _Day>{};
  // Eligible minutes per day, for the entry criteria (XC-EINSTIEG-2).
  final done = <CalendarDay, int>{};
  for (final x in sessions) {
    done[_day(x)] = (done[_day(x)] ?? 0) + x.movingTimeSeconds ~/ 60;
  }
  var next = 0;
  final keyDays = dayKeys.keys.toList()..sort((a, b) => a.compareTo(b));
  var nextKey = 0;
  for (var d = from; !to.isBefore(d); d = d.addDays(1)) {
    final morning = DateTime(d.year, d.month, d.day, 7, 30);
    final dayStartUs = DateTime(d.year, d.month, d.day).microsecondsSinceEpoch;
    while (next < sessions.length &&
        sessions[next].startedAtUtcUs < dayStartUs) {
      try {
        s.storage.saveNormalizedSession(
          sessions[next],
          nowUtcUs: sessions[next].startedAtUtcUs,
        );
      } on UnsupportedError {
        // Not eligible for the coach (e.g. Strava): the coach never sees it.
      }
      next++;
    }
    while (nextKey < keyDays.length && !d.isBefore(keyDays[nextKey])) {
      for (final (k, v) in dayKeys[keyDays[nextKey]]!) {
        s.platform.setAppState(key: k, value: v, nowUtcUs: dayStartUs);
      }
      nextKey++;
    }
    s.today.invalidate(athlete);
    final c = s.today.week(athlete, now: morning, days: 1).first;
    final r = byDay[d] = _Day(d)
      ..coachMinutes = c.minutes
      ..coachIntense = c.isIntense
      ..coachTitle = c.title
      ..coachRule = _rule(c.reason)
      ..recovery =
          c.objectiveRecovery?.status ?? ObjectiveRecoveryStatus.unknown
      ..hrv = hrvOf[d]
      ..slotHard = c.slot?.kind.isHard ?? false;
    if (r.slotHard && !c.isIntense) {
      r.easyReason =
          c.objectiveRecovery?.status == ObjectiveRecoveryStatus.strained ||
              c.objectiveRecovery?.status == ObjectiveRecoveryStatus.severe
          ? 'Erholungswerte'
          : c.reason.length > 60
          ? c.reason.substring(0, 60)
          : c.reason;
    }
    final t = s.today.hardTrace(athlete, now: morning);
    if (t != null) {
      r
        ..traceWanted = t.wanted
        ..traceReason = t.missing > 0 ? t.reason : null;
    }
    if (DateTime(d.year, d.month, d.day).weekday == 1) {
      int trainedIn(int days) => [
        for (var k = 1; k <= days; k++)
          if ((done[d.addDays(-k)] ?? 0) >= 20) k,
      ].length;
      r
        ..entryReason = CanonicalTodayService.entryReason(d, done)?.label
        ..oldEntry =
            trainedIn(14) > 0 && trainedIn(28) < 6 && trainedIn(91) < 12;
      for (final q in s.today.planQuality(athlete, now: morning)) {
        if (q.monday == d) r.weekQuality = q.quality;
      }
      final v = s.today.weekVolume(athlete, d, now: morning);
      r
        ..weekLabel = v.label
        ..weekHard = v.hardSessions;
    }
    r.actualMinutes = 0;
  }
  // What was actually done, from the same eligible sessions.
  for (final x in sessions) {
    final d = _day(x);
    final r = byDay[d];
    if (r == null) continue;
    r.actualMinutes += x.movingTimeSeconds ~/ 60;
    r.actualSports.add(x.modality.key);
    // Provider zones, else from the HR histogram of the stream: most of
    // the archive (Garmin history, Strava) has no provider zones, and
    // counting only those found no real hard day in five years.
    final provider = x.internalMetrics.timeInHrZonesSeconds;
    final z = provider.isNotEmpty
        ? provider
        : heartRateZonesFromStreamFeatures(
            x.rawMetadata[normalizedStreamFeaturesKey],
            maxHeartRateBpm: hrMax,
          );
    r.actualHardSeconds += (z['z4'] ?? 0) + (z['z5'] ?? 0);
    r.actualZ12 += (z['z1'] ?? 0) + (z['z2'] ?? 0);
    r.actualZ3 += z['z3'] ?? 0;
    r.actualZ45 += (z['z4'] ?? 0) + (z['z5'] ?? 0);
  }
  s.db.dispose();
  return [for (var d = from; !to.isBefore(d); d = d.addDays(1)) byDay[d]!];
}

String _rule(String reason) {
  final m = RegExp(r'XC-[A-Z]+-?[0-9A-Z]*').firstMatch(reason);
  if (m != null) return m[0]!;
  if (reason.startsWith('Wochenplanung')) return 'Wochenplanung';
  if (reason.startsWith('Tapering')) return 'Taper';
  return '';
}

String _report(
  CalendarDay from,
  CalendarDay to,
  List<_Day> days,
  Map<CalendarDay, double> hrvOf,
) {
  final b = StringBuffer('## ${from.key} – ${to.key}\n\n');
  final weeks = [
    for (var i = 0; i + 7 <= days.length; i += 7) days.sublist(i, i + 7),
  ];
  int sum(List<_Day> w, int Function(_Day) f) => w.fold(0, (a, d) => a + f(d));

  b.writeln(
    '| KW ab | echt min | echt hart | echt Tage | Coach min | Coach hart | Coach Tage | Rampe echt |',
  );
  b.writeln('|---|---|---|---|---|---|---|---|');
  final actual = [for (final w in weeks) sum(w, (d) => d.actualMinutes)];
  final coach = [for (final w in weeks) sum(w, (d) => d.coachMinutes)];
  for (var i = 0; i < weeks.length; i++) {
    final w = weeks[i];
    final prev = [
      for (var k = i - 4; k < i; k++)
        if (k >= 0) actual[k],
    ];
    final ramp = prev.length == 4 && prev.reduce((a, c) => a + c) > 0
        ? (actual[i] / (prev.reduce((a, c) => a + c) / 4)).toStringAsFixed(2)
        : '–';
    b.writeln(
      '| ${w.first.day.key} | ${actual[i]} | '
      '${w.where((d) => d.actualIntense).length} | '
      '${w.where((d) => d.actualTrained).length} | ${coach[i]} | '
      '${w.where((d) => d.coachIntense).length} | '
      '${w.where((d) => d.coachMinutes >= 20).length} | $ramp |',
    );
  }

  double mean(Iterable<num> xs) =>
      xs.isEmpty ? double.nan : xs.fold<num>(0, (a, c) => a + c) / xs.length;
  final n = weeks.length;
  b.writeln('\n### Zusammenfassung\n');
  b.writeln('- Wochen: $n');
  b.writeln(
    '- Wochenumfang echt Ø ${mean(actual).round()} min '
    '(min ${actual.reduce(math.min)}, max ${actual.reduce(math.max)}), '
    'Coach Ø ${mean(coach).round()} min',
  );
  // XC-HART-1: distribution of proposed hard days per week, by the
  // week's prescription; and why hard slots came out easy.
  final byLabel = <String, List<(int, int)>>{};
  for (final w in weeks) {
    if (w.first.weekLabel.isEmpty) continue;
    byLabel.putIfAbsent(w.first.weekLabel, () => []).add((
      w.where((d) => d.coachIntense).length,
      w.first.weekHard,
    ));
  }
  for (final e in byLabel.entries) {
    final ws = e.value;
    String share(bool Function(int) f) =>
        '${(100 * ws.where((x) => f(x.$1)).length / ws.length).round()} %';
    b.writeln(
      '- ${e.key} (${ws.length} Wochen, Vorgabe Ø '
      '${mean([for (final x in ws) x.$2]).toStringAsFixed(2)} hart): '
      'Coach 0 hart ${share((h) => h == 0)}, 1 ${share((h) => h == 1)}, '
      '2 ${share((h) => h == 2)}, 3+ ${share((h) => h >= 3)}',
    );
  }
  // XC-EINSTIEG-2: which criterion makes the entry weeks, and how many
  // the old rule (XC-EINSTIEG-1: under 6 training days in 28 and under 12
  // in 91) would have added.
  final entry = <String, int>{};
  var oldRule = 0;
  for (final w in weeks) {
    if (w.first.weekLabel == 'Einstiegswoche') {
      final k = w.first.entryReason ?? 'anderer Grund';
      entry[k] = (entry[k] ?? 0) + 1;
    }
    if (w.first.oldEntry) oldRule++;
  }
  b.writeln(
    '- Einstiegswochen nach Grund: '
    '${entry.entries.map((e) => '${e.key} ${e.value}').join(', ')}; '
    'die alte 28/91-Tage-Regel traf ohne Pause $oldRule Wochen',
  );
  // XC-WOCHE-12: the quality check of each week as planned on its Monday.
  final qs = [
    for (final w in weeks)
      if (w.first.weekQuality case final q?) q,
  ];
  if (qs.isNotEmpty) {
    final faults = <String, int>{};
    final own = <String, int>{};
    for (final q in qs) {
      for (final v in q.violations) {
        final m = v.byAvailability ? own : faults;
        m[v.rule] = (m[v.rule] ?? 0) + 1;
      }
    }
    String list(Map<String, int> m) => m.isEmpty
        ? 'keine'
        : (m.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
              .map((e) => '${e.key} ${e.value}')
              .join(', ');
    b.writeln(
      '- Qualitätszahl der Wochenpläne (Montag): Ø '
      '${mean([for (final q in qs) q.score]).toStringAsFixed(1)}, min '
      '${qs.map((q) => q.score).reduce(math.min)}, ${qs.length} Wochen; '
      'Planerfehler: ${list(faults)}; durch Verfügbarkeit: ${list(own)}',
    );
    // The weeks with a planner fault, to find the constellation.
    var shown = 0;
    for (final w in weeks) {
      final q = w.first.weekQuality;
      if (q == null || q.plannerFaults.isEmpty || shown++ >= 8) continue;
      final before = [
        for (final d in days)
          if (d.day.isBefore(w.first.day) &&
              !d.day.isBefore(w.first.day.addDays(-7)))
            d.actualMinutes,
      ];
      b.writeln(
        '  - ${w.first.day.key} ${w.first.weekLabel}: '
        '${q.plannerFaults.map((v) => v.text).join(' ')} '
        'Vorwoche echt ${before.join('/')}',
      );
    }
  }
  // Where the prescribed hard sessions of each week went: proposed, or
  // lost – by recovery values, by a changed prescription, or by the
  // composer's reason on the mornings that planned fewer. The sum adds up
  // to the prescription.
  final loss = <String, Map<String, int>>{};
  for (final w in weeks) {
    final label = w.first.weekLabel;
    if (label.isEmpty) continue;
    final m = loss.putIfAbsent(label, () => {});
    void add(String k, int n) {
      if (n > 0) m[k] = (m[k] ?? 0) + n;
    }

    final p = w.first.weekHard;
    final proposed = w.where((d) => d.coachIntense).length;
    add('vorgesehen', p);
    add('vorgeschlagen', math.min(p, proposed));
    add('über der Vorgabe', proposed - p);
    var left = p - proposed;
    final recovery = w
        .where((d) => d.slotHard && !d.coachIntense)
        .where((d) => d.easyReason == 'Erholungswerte')
        .length;
    final byRecovery = math.max(0, math.min(left, recovery));
    add('Erholungswerte', byRecovery);
    left -= byRecovery;
    if (left <= 0) continue;
    final wantedLater = w.map((d) => d.traceWanted).reduce(math.min);
    final changed = math.max(0, math.min(left, p - wantedLater));
    add('Vorgabe in der Woche gesenkt', changed);
    left -= changed;
    if (left <= 0) continue;
    final reasons = <String, int>{};
    for (final d in w) {
      if (d.traceReason case final x?) reasons[x] = (reasons[x] ?? 0) + 1;
    }
    final top = reasons.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    add(
      top.isEmpty
          ? 'Planer legte sie auf einen späteren Tag, der nicht kam'
          : 'Planer: ${top.first.key}',
      left,
    );
  }
  for (final e in loss.entries) {
    b.writeln(
      '- Verbleib harter Einheiten, ${e.key}: '
      '${e.value.entries.map((x) => '${x.key} ${x.value}').join(', ')}',
    );
  }
  final turned = <String, int>{};
  for (final d in days.where((d) => d.slotHard && !d.coachIntense)) {
    turned[d.easyReason] = (turned[d.easyReason] ?? 0) + 1;
  }
  final top = turned.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  b.writeln(
    '- Harte Plätze, die locker wurden: '
    '${turned.values.fold(0, (a, c) => a + c)} von '
    '${days.where((d) => d.slotHard).length}; '
    '${top.take(4).map((e) => '«${e.key}» ${e.value}').join('; ')}',
  );
  b.writeln(
    '- Harte Tage/Woche echt Ø ${mean([for (final w in weeks) w.where((d) => d.actualIntense).length]).toStringAsFixed(2)}, '
    'Coach Ø ${mean([for (final w in weeks) w.where((d) => d.coachIntense).length]).toStringAsFixed(2)}',
  );
  final z12 = sum(days, (d) => d.actualZ12),
      z3 = sum(days, (d) => d.actualZ3),
      z45 = sum(days, (d) => d.actualZ45);
  final zt = z12 + z3 + z45;
  if (zt > 0) {
    b.writeln(
      '- Zeit in Pulszonen echt: Z1–2 ${(100 * z12 / zt).round()} %, '
      'Z3 ${(100 * z3 / zt).round()} %, Z4–5 ${(100 * z45 / zt).round()} %',
    );
  }
  // Rule checks on what was actually done.
  var rampOver = 0, rampUnder = 0;
  for (var i = 4; i < n; i++) {
    final c =
        (actual[i - 4] + actual[i - 3] + actual[i - 2] + actual[i - 1]) / 4;
    if (c > 0 && actual[i] > 1.3 * c + 15) rampOver++;
    if (c > 0 && actual[i] < 0.8 * c) rampUnder++;
  }
  var streakMax = 0, run = 0, threeHard = 0, closeHard = 0;
  for (var i = 0; i < days.length; i++) {
    run = days[i].actualTrained ? run + 1 : 0;
    streakMax = math.max(streakMax, run);
    if (days[i].actualIntense) {
      final w = [
        for (var k = math.max(0, i - 6); k < i; k++)
          if (days[k].actualIntense) k,
      ];
      if (w.length >= 2) threeHard++;
      if (w.any((k) => i - k <= 2)) closeHard++;
    }
  }
  b.writeln(
    '- Echte Wochen über 1,3 × Vierwochenschnitt: $rampOver von ${n - 4}; Wochen unter 0,8 × (Entlastung oder Pause): $rampUnder',
  );
  b.writeln(
    '- Echte längste Serie Trainingstage: $streakMax; harte Tage mit ≥ 2 weiteren in 7 Tagen: $threeHard; harte Tage mit < 2 lockeren Tagen Abstand: $closeHard',
  );

  // Agreement day by day.
  var both = 0, coachOnly = 0, actualOnly = 0;
  for (final d in days) {
    if (d.coachIntense && d.actualIntense) both++;
    if (d.coachIntense && !d.actualIntense) coachOnly++;
    if (!d.coachIntense && d.actualIntense) actualOnly++;
  }
  b.writeln(
    '- Harte Tage: beide $both, nur Coach $coachOnly, nur echt $actualOnly',
  );
  final rules = <String, int>{};
  for (final d in days) {
    if (d.coachRule.isNotEmpty)
      rules[d.coachRule] = (rules[d.coachRule] ?? 0) + 1;
  }
  b.writeln(
    '- Regeln in den Coach-Begründungen: ${rules.entries.map((e) => '${e.key} ${e.value}').join(', ')}',
  );

  // XC-ERHOLUNG-2: does the coach's flag see something? Next-morning HRV
  // (ln, z against the 28 nights before) after hard days, split by the
  // morning status of the hard day.
  final status = <ObjectiveRecoveryStatus, int>{};
  for (final d in days) {
    status[d.recovery] = (status[d.recovery] ?? 0) + 1;
  }
  b.writeln(
    '- Erholungsstatus morgens: ${status.entries.map((e) => '${e.key.name} ${e.value}').join(', ')}',
  );
  double? zOf(CalendarDay d) {
    final v = hrvOf[d];
    if (v == null) return null;
    final base = [
      for (var k = 1; k <= 28; k++)
        if (hrvOf[d.addDays(-k)] case final x?) math.log(x),
    ];
    if (base.length < 14) return null;
    final m = base.reduce((a, c) => a + c) / base.length;
    final sd = math.sqrt(
      base.map((x) => (x - m) * (x - m)).reduce((a, c) => a + c) /
          (base.length - 1),
    );
    return sd <= 0 ? null : (math.log(v) - m) / sd;
  }

  String line(String label, Iterable<_Day> group) {
    final z1 = [for (final d in group) ?zOf(d.day.addDays(1))];
    final z2 = [for (final d in group) ?zOf(d.day.addDays(2))];
    return '- $label: n=${group.length}, HRV-z am Folgemorgen Ø ${mean(z1).toStringAsFixed(2)} (n=${z1.length}), nach 2 Tagen Ø ${mean(z2).toStringAsFixed(2)}';
  }

  final hard = days.where((d) => d.actualIntense);
  b.writeln(
    line(
      'Echte harte Tage, Morgenstatus normal',
      hard.where((d) => d.recovery == ObjectiveRecoveryStatus.normal),
    ),
  );
  b.writeln(
    line(
      'Echte harte Tage, Morgenstatus belastet/deutlich',
      hard.where(
        (d) =>
            d.recovery == ObjectiveRecoveryStatus.strained ||
            d.recovery == ObjectiveRecoveryStatus.severe,
      ),
    ),
  );
  b.writeln(
    line(
      'Echte lockere/freie Tage, Morgenstatus belastet/deutlich',
      days.where(
        (d) =>
            !d.actualIntense &&
            (d.recovery == ObjectiveRecoveryStatus.strained ||
                d.recovery == ObjectiveRecoveryStatus.severe),
      ),
    ),
  );
  b.writeln(
    line(
      'Echte lockere/freie Tage, Morgenstatus normal',
      days.where(
        (d) => !d.actualIntense && d.recovery == ObjectiveRecoveryStatus.normal,
      ),
    ),
  );
  return b.toString();
}

CalendarDay _parse(String s) {
  final p = s.split('-').map(int.parse).toList();
  return CalendarDay(p[0], p[1], p[2]);
}

CalendarDay _day(NormalizedSession s) => CalendarDay.ofLocal(s.startedAtLocal);
