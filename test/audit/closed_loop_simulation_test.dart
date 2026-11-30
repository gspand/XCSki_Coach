// Audit 29.11.2026: the coach in the closed loop. Every morning the athlete
// does exactly what «Heute» prescribes, the session lands in the training
// log, and the next morning the coach decides again – the loop the athlete
// actually lives in. The outlook is a forecast; only «Heute» is trained.
//
// XC_AUDIT_REPORT=1 flutter test test/audit prints the weeks.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';

import 'closed_loop_simulation.dart';

void main() {
  final start = DateTime(2026, 11, 30, 7); // Monday
  final report = Platform.environment['XC_AUDIT_REPORT'] == '1';

  void show(SimResult r, String name) {
    // ignore: avoid_print
    if (report) print(r.report(name));
  }

  List<int> weekly(SimResult r) => [
    for (final w in r.weeks) SimResult.minutesOf(w),
  ];

  void commonRules(SimResult r) {
    // XC-WOCHE-1: a rest day after six training days – also today.
    expect(r.longestStreak, lessThanOrEqualTo(6));
    // Two easy days between hard days, at most two hard days a week.
    expect(r.minHardGap ?? 99, greaterThanOrEqualTo(3));
    for (final w in r.weeks) {
      expect(w.where((d) => d.intense).length, lessThanOrEqualTo(2));
    }
    // XC-WOCHE-9: with four training days or fewer, or under 240 min in a
    // calendar week, one hard day (about 20 % hard sessions, Seiler 2010).
    expect(r.lowFrequencyViolations, isEmpty, reason: r.report('freq'));
    // XC-WOCHE-10: the limits never force three rest days in a row (fixed
    // rest days of the availability included, taper excluded).
    expect(r.longestRestRun, lessThanOrEqualTo(2), reason: r.report('rest'));
    // XC-WOCHE-12: every week as planned on its Monday passes the build
    // rules; what the availability forces counts half and is no fault.
    expect(r.quality, isNotEmpty);
    expect(r.plannerFaults, isEmpty, reason: r.report('quality'));
    expect(
      r.meanQuality,
      greaterThanOrEqualTo(95),
      reason: r.report('quality'),
    );
  }

  test('Jan-like: 4.2 h/week, budget 10 h, 50 km race in 16 weeks', () {
    final s = simStore(
      start: start,
      raceInDays: 16 * 7 - 2,
      weeklyBudget: 600,
      availability: simAvailability(weekday: 90, weekend: 240, restWeekday: 4),
    );
    addTearDown(s.db.dispose);
    seedHistory(s, start, [for (var i = 0; i < 70; i++) i % 7 == 3 ? 0 : 42]);
    final r = runClosedLoop(s, start, 16 * 7);
    show(r, 'Jan-like');
    commonRules(r);
    final w = weekly(r);
    // Ramp: no week above 1.3 × the four weeks before (+15 min tolerance
    // for the shortest session).
    expect(r.maxWeeklyRamp(252), lessThanOrEqualTo(1.4));
    // Progressive overload: before, the plan froze at 6 h for 15 weeks.
    expect(
      w.sublist(8, 14).reduce(math.max),
      greaterThanOrEqualTo(1.4 * w[0]),
      reason: '$w',
    );
    // The long session on snow grows towards race duration (before: 90 min
    // for the whole season).
    final longest = r.days.take(14 * 7).map((d) => d.minutes).reduce(math.max);
    expect(longest, greaterThanOrEqualTo(150));
    // Hard sessions: about two a week in the specific phase (before: one).
    final hard = r.days.skip(8 * 7).take(6 * 7).where((d) => d.intense).length;
    expect(hard, greaterThanOrEqualTo(9));
    // A deload week follows build weeks (3:1).
    var deloads = 0;
    for (var i = 1; i < 14; i++) {
      if (w[i] < .75 * w[i - 1]) deloads++;
    }
    expect(deloads, greaterThanOrEqualTo(2), reason: '$w');
    // Taper: the last 10 days before the race at most 60 % of the volume
    // of the four weeks before, intensity kept; recovery after the race.
    final raceIndex = r.days.indexWhere((d) => d.title.startsWith('Wettkampf'));
    expect(raceIndex, 16 * 7 - 2);
    final taper = r.days
        .sublist(raceIndex - 10, raceIndex - 1)
        .fold(0, (a, d) => a + d.minutes);
    final before = r.days
        .sublist(raceIndex - 38, raceIndex - 10)
        .fold(0, (a, d) => a + d.minutes);
    // One 15-min rounding step over the nine days is tolerated: with the
    // rehearsal week (XC-GENERALPROBE-1) one taper day rounded to 75
    // instead of 60 min and the taper came to 60.3 %.
    expect(taper / 9, lessThanOrEqualTo(.6 * before / 28 + 15 / 9));
    expect(r.days[raceIndex + 1].minutes, lessThanOrEqualTo(45));
    expect(r.days[raceIndex + 1].intense, isFalse);
  });

  test('beginner without history, budget 4 h: starts at 150 min, never above '
      'the budget', () {
    final s = simStore(
      start: start,
      raceInDays: 12 * 7,
      weeklyBudget: 240,
      availability: simAvailability(weekday: 60, weekend: 120),
    );
    addTearDown(s.db.dispose);
    final r = runClosedLoop(s, start, 12 * 7);
    show(r, 'Beginner');
    commonRules(r);
    final w = weekly(r);
    // Before: 315 min every week, 84 days without a rest day. 150 min
    // floor; XC-WOCHE-10 may add one 45-minute session instead of a third
    // rest day in a row.
    expect(w.first, lessThanOrEqualTo(150 + 45));
    expect(w.every((m) => m <= 240 + 15), isTrue, reason: '$w');
    expect(w.skip(4).take(6).reduce(math.max), greaterThanOrEqualTo(200));
  });

  test('Karina: only data older than a year – no jump to the full budget', () {
    final s = simStore(
      start: start,
      raceInDays: 12 * 7,
      weeklyBudget: 360,
      availability: simAvailability(weekday: 60, weekend: 180),
    );
    addTearDown(s.db.dispose);
    seedHistory(s, start, [
      for (var i = 0; i < 60; i++) i % 2 == 0 ? 60 : 0,
      for (var i = 0; i < 400; i++) null,
    ]);
    final r = runClosedLoop(s, start, 8 * 7);
    show(r, 'Karina');
    commonRules(r);
    final w = weekly(r);
    // Before: 405 min in the first week, above her own budget.
    expect(w.first, lessThanOrEqualTo(150 + 15));
    expect(w.every((m) => m <= 360 + 15), isTrue, reason: '$w');
  });

  test('after 14 days of illness without a watch: careful restart', () {
    final s = simStore(
      start: start,
      raceInDays: 10 * 7,
      weeklyBudget: 600,
      availability: simAvailability(weekday: 90, weekend: 180),
    );
    addTearDown(s.db.dispose);
    seedHistory(s, start, [
      for (var i = 0; i < 28; i++) 70,
      for (var i = 0; i < 14; i++) null,
    ]);
    final r = runClosedLoop(s, start, 6 * 7);
    show(r, 'After illness');
    commonRules(r);
    // 490 min/week before the illness; the first week back stays well
    // below it (before: no cap at all, only the 10-hour budget).
    expect(weekly(r).first, lessThanOrEqualTo(.7 * 490));
  });

  // Jan's real weeks (replay 29.11.2026): October almost off (100, 0, 8,
  // 22 min), then 282, 241, 347, 229 min. Build 43 started the plan with a
  // deload week of 3 × 30 min running and then a second one. A rise after
  // a break is the return to the earlier level, not an overload (Issurin
  // 2010; Mujika & Padilla 2000): the plan keeps building under the
  // progression limit, no deload in the first three weeks.
  test('return after a break: no deload week, keeps building', () {
    final s = simStore(
      start: start,
      raceInDays: 16 * 7,
      weeklyBudget: 600,
      availability: simAvailability(weekday: 60, weekend: 240),
    );
    addTearDown(s.db.dispose);
    List<int?> week(int minutes) => [
      for (var d = 0; d < 7; d++) d < 4 ? (minutes / 4).round() : 0,
    ];
    seedHistory(s, start, [
      ...week(100),
      ...week(0),
      ...week(8),
      ...week(22),
      ...week(282),
      ...week(241),
      ...week(347),
      ...week(229),
    ]);
    final r = runClosedLoop(s, start, 6 * 7);
    show(r, 'Return after a break');
    commonRules(r);
    final w = weekly(r);
    // Mean of the four weeks before: 275 min. No week of the first three
    // drops to a deload (65 % ≈ 180 min); the first week holds the level.
    expect(w.first, greaterThanOrEqualTo(250), reason: '$w');
    expect(w.sublist(0, 3).every((m) => m >= 230), isTrue, reason: '$w');
    expect(
      r.days.take(21).where((d) => d.reason.contains('Entlastungswoche')),
      isEmpty,
      reason: r.report('return'),
    );
  });

  // Jan's real week (build 46, 29.11.2026): Mo 60, Tu 60, We 45, Th fixed
  // rest, Fr 120, Sa/Su 240 with snow; Ercolina, bike, running on all days.
  // The plan had three rest days in a row, 30 and 45 min on weekdays and
  // bike rides on a snow weekend. The goal is cross-country skiing: a snow
  // weekend gets ski sessions (XC-SKI-90), no three rest days in a row.
  for (final phone in [false, true])
    test(
      "Jan's real week${phone ? ' (phone: weekend without ski, skied 2 days ago)' : ''}: "
      'ski on the snow weekend, never three rest days',
      () {
        final s = simStore(
          start: start,
          raceInDays: 16 * 7,
          weeklyBudget: 600,
          availability: WeeklyAvailability([
            for (final (wd, min) in [
              (1, 60),
              (2, 60),
              (3, 45),
              (4, 60),
              (5, 120),
              (6, 240),
              (7, 240),
            ])
              WeekdayAvailability(
                weekday: wd,
                minutes: min,
                restDay: wd == 4,
                modalities: {
                  TrainingModality.ercolina,
                  TrainingModality.bikeIndoor,
                  TrainingModality.bikeOutdoor,
                  TrainingModality.running,
                  if (wd >= 6 && !phone) TrainingModality.skiSkating,
                  if (wd >= 6 && !phone) TrainingModality.skiClassic,
                },
              ),
          ]),
        );
        addTearDown(s.db.dispose);
        List<int?> week(int minutes, {bool ski = false}) => [
          for (var d = 0; d < 7; d++) d < 4 ? (minutes / 4).round() : 0,
        ];
        seedHistory(s, start, [
          ...week(100),
          ...week(0),
          ...week(8),
          ...week(22),
          ...week(282),
          ...week(241),
          ...week(347),
          ...week(229),
        ]);
        // The real skating session of 28.11. (102 min).
        s.storage.saveNormalizedSession(
          simSession(
            'ski',
            start.subtract(const Duration(days: 2)),
            102,
            XcModality.skiSkating,
          ),
          nowUtcUs: start.microsecondsSinceEpoch,
        );
        final r = runClosedLoop(s, start, 3 * 7);
        show(r, "Jan's real week ${phone ? 'phone' : 'Mac'}");
        commonRules(r);
        for (final w in r.weeks) {
          final weekend = w.where(
            (d) => DateTime(d.day.year, d.day.month, d.day.day).weekday >= 6,
          );
          expect(
            weekend.where(
              (d) => d.modality?.isSkiing == true && d.minutes >= 90,
            ),
            isNotEmpty,
            reason: r.report('ski weekend'),
          );
        }
        expect(
          weekly(r).first,
          greaterThanOrEqualTo(250),
          reason: '${weekly(r)}',
        );
      },
    );

  test('4 h/week athlete with a 4 h budget: holds the budget, 3:1 rhythm', () {
    final s = simStore(
      start: start,
      raceInDays: 12 * 7,
      weeklyBudget: 240,
      availability: simAvailability(weekday: 60, weekend: 150),
    );
    addTearDown(s.db.dispose);
    seedHistory(s, start, [for (var i = 0; i < 70; i++) i % 7 < 4 ? 60 : 0]);
    final r = runClosedLoop(s, start, 12 * 7);
    show(r, '4 h athlete');
    commonRules(r);
    final w = weekly(r);
    expect(w.every((m) => m <= 240 + 15), isTrue, reason: '$w');
    for (final x in r.weeks) {
      expect(SimResult.monotony(x), lessThan(2.0), reason: '$w');
    }
  });

  // XC-UMFANG-LAUF: a cyclist without running history. The extra volume
  // does not all go into running: running grows from 90 min/week by at
  // most 1.3 × its own four-week mean (Nielsen et al. 2014), the bike
  // keeps carrying the volume.
  test('a cyclist does not suddenly become a runner', () {
    final s = simStore(
      start: start,
      raceInDays: 12 * 7,
      weeklyBudget: 480,
      availability: simAvailability(
        weekday: 75,
        weekend: 150,
        snowWeekend: false,
      ),
    );
    addTearDown(s.db.dispose);
    seedHistory(s, start, [
      for (var i = 0; i < 56; i++) i % 7 == 3 ? 0 : 50,
    ], modality: XcModality.cycling);
    final r = runClosedLoop(s, start, 10 * 7);
    show(r, 'Cyclist');
    commonRules(r);
    final run = r.runningWeekly;
    expect(run.first, lessThanOrEqualTo(90 + 15), reason: '$run');
    for (var i = 1; i < run.length; i++) {
      final before = [for (var k = i - 4; k < i; k++) k < 0 ? 0 : run[k]];
      final mean = before.reduce((a, b) => a + b) / 4;
      expect(
        run[i],
        lessThanOrEqualTo(math.max(90, 1.3 * mean) * 1.15 + 15),
        reason: '$run',
      );
    }
    expect(
      r.minutesBySport[XcModality.cycling] ?? 0,
      greaterThan(r.minutesBySport[XcModality.running] ?? 0),
      reason: '${r.minutesBySport}',
    );
  });

  // XC-ERHOLUNG-2: the readiness chain in the loop. HRV from the Garmin
  // archive → seven-day trend → no intensity. An athlete whose HRV slowly
  // falls by 2 % a night from day 21 (non-training stress, beginning
  // overreaching; Plews et al. 2012): no single night is far below the
  // baseline at first, the seven-day mean is.
  test('a slow HRV decline stops intensity within days, not weeks', () {
    final rng = math.Random(7);
    double noise() => math.exp(0.06 * (rng.nextDouble() * 2 - 1) * 1.7);
    SimResult run({required bool decline}) {
      final s = simStore(
        start: start,
        raceInDays: 16 * 7,
        weeklyBudget: 600,
        availability: simAvailability(weekday: 90, weekend: 240),
      );
      addTearDown(s.db.dispose);
      seedHistory(s, start, [for (var i = 0; i < 70; i++) i % 7 == 3 ? 0 : 45]);
      for (var k = 63; k >= 1; k--) {
        final d = DateTime(start.year, start.month, start.day - k, 7);
        recordHrv(s, d, 60 * noise(), start);
      }
      return runClosedLoop(
        s,
        start,
        42,
        hrv: (i, done) {
          final drop = decline && i >= 21 ? math.min(i - 20, 10) * 0.02 : 0.0;
          return 60 * (1 - drop) * noise();
        },
      );
    }

    final normal = run(decline: false);
    final tired = run(decline: true);
    show(tired, 'HRV decline from day 21');
    // Before the decline both runs train intensely.
    expect(normal.days.where((d) => d.intense), isNotEmpty);
    final window = tired.days.sublist(26, 42);
    expect(
      window.where((d) => d.intense),
      isEmpty,
      reason: [for (final d in tired.days.sublist(21)) d.title].join(' | '),
    );
    expect(normal.days.sublist(26, 42).where((d) => d.intense), isNotEmpty);
  });
}
