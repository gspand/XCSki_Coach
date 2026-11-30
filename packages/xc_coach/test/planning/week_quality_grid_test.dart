// XC-WOCHE-12: every week the composer builds follows the construction
// rules of an XC microcycle, across a broad grid of volumes, availability,
// phases, snow and second windows. A rule the availability forces is
// reported to the athlete, not counted as a planner fault.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_coach/intelligence/planning/week_quality.dart';

/// Minutes available Monday to Sunday.
const patterns = <String, List<int>>{
  'gleichmäßig 90': [90, 90, 90, 90, 90, 90, 90],
  'gleichmäßig 150': [150, 150, 150, 150, 150, 150, 150],
  'Wochenende lang': [60, 60, 60, 60, 60, 240, 240],
  'Jan (Mi 45, Do Ruhetag)': [60, 60, 45, 0, 120, 240, 240],
  'zwei freie Tage': [90, 0, 90, 0, 90, 300, 300],
  'nur drei Tage': [0, 120, 0, 120, 0, 240, 0],
  'viel Zeit': [180, 180, 180, 180, 180, 300, 300],
};

enum Phase { build, deload, taper }

/// XC-WOCHE-13: the week before, Monday to Sunday – none known, or a run
/// of five or six real training days into Monday. The real replay
/// (Build 62) found two rest days in a row after five real days and a hard
/// Monday; the grid without history did not.
const histories = <String, List<int>?>{
  'ohne Vorwoche': null,
  'Serie 5': [60, 0, 60, 60, 60, 60, 60],
  'Serie 6': [0, 60, 60, 60, 60, 60, 60],
};

void main() {
  final monday = CalendarDay(2026, 11, 30);
  const volumes = [180, 300, 420, 540, 720, 900, 1200];
  var weeks = 0;
  final faults = <String>[];
  final byRule = <String, int>{};
  final scores = <int>[];

  for (final entry in patterns.entries) {
    for (final volume in volumes) {
      for (final phase in Phase.values) {
        for (final snow in [true, false]) {
          for (final fill in [false, true]) {
            for (final second in [0, 30]) {
              for (final history in histories.entries) {
                final past = [
                  if (history.value case final h?)
                    for (var k = 0; k < 7; k++)
                      PastDay(monday.addDays(k - 7), h[k]),
                ];
                final days = [
                  for (var k = 0; k < 14; k++)
                    ComposerDay(
                      day: monday.addDays(k),
                      availableMinutes: entry.value[k % 7],
                      fixedRest: entry.value[k % 7] == 0,
                      secondMinutes: entry.value[k % 7] > 0 && k % 7 < 5
                          ? second
                          : 0,
                      sports: entry.value[k % 7] == 0
                          ? const {}
                          : {
                              SlotSport.ercolina,
                              SlotSport.running,
                              SlotSport.cycling,
                              if (snow && entry.value[k % 7] >= 90)
                                SlotSport.snow,
                              if (!snow) SlotSport.rollerSki,
                            },
                    ),
                ];
                final p = switch (phase) {
                  Phase.build => WeekPrescription(
                    minutes: volume,
                    longMinutes: (volume * .28).round().clamp(90, 240),
                    label: 'Aufbauwoche',
                  ),
                  Phase.deload => WeekPrescription(
                    minutes: (volume * .65).round(),
                    hard: const [SlotKind.threshold],
                    longMinutes: (volume * .65 * .28).round().clamp(90, 180),
                    label: 'Entlastungswoche',
                  ),
                  Phase.taper => WeekPrescription(
                    minutes: (volume * .55).round(),
                    hard: const [SlotKind.threshold, SlotKind.vo2max],
                    label: 'Taper',
                    taper: true,
                  ),
                };
                final composer = WeekComposer(fillWeek: fill);
                final slots = composer.compose(
                  days: days,
                  past: past,
                  prescriptionOf: (_, _) => p,
                );
                for (var w = 0; w < 2; w++) {
                  weeks++;
                  final week = slots.sublist(w * 7, w * 7 + 7);
                  final q = WeekQuality.of(
                    slots: week,
                    days: days.sublist(w * 7, w * 7 + 7),
                    before: {
                      for (final x in past) x.day: x.minutes,
                      if (w == 1)
                        for (final s in slots.sublist(0, 7))
                          s.day: s.totalMinutes,
                    },
                    intenseBefore: {
                      if (w == 1)
                        for (final s in slots.sublist(0, 7))
                          if (s.kind.isHard) s.day,
                    },
                    budget: p.minutes,
                    taper: p.taper,
                    fill: fill,
                  );
                  scores.add(q.score);
                  // XC-HART-1: never more hard days than the week asks for –
                  // two in build weeks, one in deload and taper, one under
                  // the low-volume line.
                  final hard = week.where((s) => s.kind.isHard).length;
                  final allowed = p.minutes < composer.lowVolumeMinutes
                      ? 1
                      : p.hard.length;
                  if (hard > allowed) {
                    byRule['harte-tage-obergrenze'] =
                        (byRule['harte-tage-obergrenze'] ?? 0) + 1;
                    faults.add(
                      '${entry.key} · $volume min · ${phase.name} · Woche '
                      '${w + 1}: harte-tage-obergrenze $hard > $allowed\n    '
                      '${week.join(' | ')}',
                    );
                  }
                  for (final v in q.plannerFaults) {
                    byRule[v.rule] = (byRule[v.rule] ?? 0) + 1;
                    faults.add(
                      '${entry.key} · $volume min · ${phase.name} · '
                      '${snow ? 'Schnee' : 'ohne Schnee'} · '
                      '${fill ? 'eigener Umfang' : 'Coach'} · '
                      '${second == 0 ? '' : 'Doppeltage · '}${history.key} · '
                      'Woche ${w + 1}: '
                      '$v\n    ${week.join(' | ')}',
                    );
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  test('every week of the grid follows the construction rules', () {
    final mean = scores.reduce((a, b) => a + b) / scores.length;
    // ignore: avoid_print
    print(
      'XC-WOCHE-12 grid: $weeks weeks, mean quality '
      '${mean.toStringAsFixed(1)}, planner faults ${faults.length} $byRule',
    );
    expect(weeks, greaterThanOrEqualTo(7000));
    final shown = <String, int>{};
    final sample = [
      for (final f in faults)
        if ((shown[f.split(': ')[1]] = (shown[f.split(': ')[1]] ?? 0) + 1) <= 4)
          f,
    ];
    expect(faults, isEmpty, reason: sample.join('\n'));
  });

  // Jan, 29.11.2026: 12 h, Steigerungsgrenze off, Mo/Di 60, Mi 45, Do
  // fixed rest, Fr 120, Sa/So 240. Before: Sa and So 4 h each, Mi and Do
  // rest – two thirds of the week in two days, silently.
  test("Jan's 12 h: one long day, the rest spread, the shape explained", () {
    final days = [
      for (var k = 0; k < 7; k++)
        ComposerDay(
          day: monday.addDays(k),
          availableMinutes: const [60, 60, 45, 0, 120, 240, 240][k],
          fixedRest: k == 3,
          sports: {
            SlotSport.ercolina,
            SlotSport.running,
            SlotSport.cycling,
            if (k >= 5) SlotSport.snow,
          },
        ),
    ];
    const p = WeekPrescription(minutes: 720, longMinutes: 240);
    final week = const WeekComposer(
      fillWeek: true,
    ).compose(days: days, prescriptionOf: (_, _) => p);
    final q = WeekQuality.of(slots: week, days: days, budget: 720, fill: true);
    // ignore: avoid_print
    print('Jan 12 h: ${week.join(' | ')} ${q.score} ${q.violations}');
    expect(q.plannerFaults, isEmpty, reason: '${q.violations}');
    // His availability carries 12 h only with two very long weekend days:
    // the plan says so and names the levers.
    expect(q.lever, contains('Doppeltag'));
    expect(q.lever, contains('von 720 min'));
    expect(week.where((s) => s.totalMinutes == 0), hasLength(1));
    // With a 45-min second window Mo–Fr the weekend gets lighter.
    final doubles = [
      for (final d in days)
        ComposerDay(
          day: d.day,
          availableMinutes: d.availableMinutes,
          fixedRest: d.fixedRest,
          sports: d.sports,
          secondMinutes: d.day.daysUntil(monday.addDays(5)) > 0 && !d.fixedRest
              ? 45
              : 0,
        ),
    ];
    final split = const WeekComposer(
      fillWeek: true,
    ).compose(days: doubles, prescriptionOf: (_, _) => p);
    // ignore: avoid_print
    print('Jan 12 h + Doppeltage: ${split.join(' | ')}');
    expect(split[5].minutes, lessThan(week[5].minutes));
    expect(
      split.fold(0, (a, s) => a + s.totalMinutes),
      inInclusiveRange(690, 735),
    );
  });
}
