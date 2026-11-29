// Audit 29.11.2026: the coach in the closed loop. Every morning the athlete
// does exactly what «Heute» prescribes, the session lands in the training
// log, and the next morning the coach decides again – the loop the athlete
// actually lives in. The outlook is a forecast; only «Heute» is trained.
//
// XC_AUDIT_REPORT=1 flutter test test/audit prints the weeks.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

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
      (w[12] + w[13]) / 2,
      greaterThanOrEqualTo(1.4 * w[0]),
      reason: '$w',
    );
    // The long session on snow grows towards race duration (before: 90 min
    // for the whole season).
    final longest = r.days.take(14 * 7).map((d) => d.minutes).reduce(math.max);
    expect(longest, greaterThanOrEqualTo(150));
    // Hard sessions: about two a week in the specific phase (before: one).
    final hard = r.days
        .skip(8 * 7)
        .take(6 * 7)
        .where((d) => d.intense)
        .length;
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
    expect(taper / 9, lessThanOrEqualTo(.6 * before / 28));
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
    // Before: 315 min every week, 84 days without a rest day.
    expect(w.first, lessThanOrEqualTo(150 + 15));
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
}
