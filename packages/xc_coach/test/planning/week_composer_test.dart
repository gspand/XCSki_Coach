import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';

/// Jan's real availability (29.11.2026): Mo 60, Tu 60, We 45, Th fixed
/// rest, Fr 120, Sa/Su 240 with snow; Ercolina, bike, running every day.
List<ComposerDay> janWeek(
  CalendarDay monday, {
  bool snow = true,
  int weeks = 1,
}) => [
  for (var k = 0; k < 7 * weeks; k++)
    () {
      final d = monday.addDays(k);
      final wd = k % 7 + 1;
      final minutes = const [60, 60, 45, 60, 120, 240, 240][wd - 1];
      return ComposerDay(
        day: d,
        availableMinutes: minutes,
        fixedRest: wd == 4,
        sports: {
          SlotSport.ercolina,
          SlotSport.running,
          SlotSport.cycling,
          if (wd >= 6 && snow) SlotSport.snow,
        },
      );
    }(),
];

String show(List<DaySlot> w) => w
    .map((s) => '${s.kind.name[0]}${s.minutes}${s.sport?.name[0] ?? ''}')
    .join(' ');

void main() {
  final monday = CalendarDay(2026, 11, 30);
  const composer = WeekComposer();

  test('a long session forced after the hard day says why', () {
    // Three easy days between hard days (XC-REAKTION-1) and a hard Friday
    // the week before: Tuesday and Saturday are the only hard days left,
    // Sunday carries the long session.
    const strict = WeekComposer(minHardGapDays: 4);
    WeekPrescription p(CalendarDay _, Map<CalendarDay, int> _) =>
        const WeekPrescription(
          minutes: 780,
          hard: [SlotKind.threshold, SlotKind.threshold],
          longMinutes: 210,
        );
    final days = [
      for (final d in janWeek(monday))
        d.day == monday.addDays(4)
            ? ComposerDay(
                day: d.day,
                availableMinutes: d.availableMinutes,
                sports: {...d.sports, SlotSport.snow},
              )
            : d,
    ];
    final past = [PastDay(monday.addDays(-3), 90, intense: true)];
    final week = strict.compose(days: days, prescriptionOf: p, past: past);
    final sat = week.firstWhere((s) => s.day == monday.addDays(5));
    final sun = week.firstWhere((s) => s.day == monday.addDays(6));
    expect(sat.kind.isHard, isTrue, reason: show(week));
    expect(sun.kind, SlotKind.long, reason: show(week));
    expect(sun.reason, contains(WeekComposer.longAfterHardMarker));
    expect(sun.reason, contains('ohne Tempoteil'));
    // A long session with a free day before it says nothing of the kind.
    final easy = composer.compose(days: days, prescriptionOf: p, past: past);
    for (final s in easy.where((s) => s.kind == SlotKind.long)) {
      expect(s.reason, isNot(contains(WeekComposer.longAfterHardMarker)));
    }
  });

  test('XC-DOSIS-PLAN: no session above the dose of its sport', () {
    // Snow every day with 150 min, a skating dose of 90 min: the day unit
    // stops at 90 (DailyDecisionEngine), so the plan does too, and the
    // minutes above it go to other days.
    WeekPrescription p(CalendarDay _, Map<CalendarDay, int> _) =>
        const WeekPrescription(
          minutes: 540,
          hard: [SlotKind.threshold],
          longMinutes: 150,
        );
    List<ComposerDay> days(Map<SlotSport, int> caps) => [
      for (var i = 0; i < 7; i++)
        ComposerDay(
          day: monday.addDays(i),
          availableMinutes: 150,
          sports: const {SlotSport.snow, SlotSport.running},
          doseCaps: caps,
        ),
    ];
    final free = composer.compose(days: days(const {}), prescriptionOf: p);
    expect(
      free.any((s) => s.sport == SlotSport.snow && s.minutes > 90),
      isTrue,
      reason: show(free),
    );
    final capped = composer.compose(
      days: days(const {SlotSport.snow: 90}),
      prescriptionOf: p,
    );
    for (final s in capped) {
      if (s.sport == SlotSport.snow) {
        expect(s.minutes, lessThanOrEqualTo(90), reason: show(capped));
      }
    }
    int total(List<DaySlot> w) => w.fold(0, (a, s) => a + s.totalMinutes);
    // The minutes above the dose move to other days where they fit.
    expect(
      total(capped),
      greaterThanOrEqualTo(total(free) - 90),
      reason: '${show(free)}\n${show(capped)}',
    );
  });

  test('XC-LAUFHART-1: hard running only with running in the legs', () {
    WeekPrescription p(CalendarDay _, Map<CalendarDay, int> _) =>
        const WeekPrescription(
          minutes: 600,
          hard: [SlotKind.threshold, SlotKind.vo2max],
          longMinutes: 180,
        );
    final none = composer.compose(days: janWeek(monday), prescriptionOf: p);
    final hardOnFoot = [
      for (final s in none)
        if (s.kind.isHard && s.sport == SlotSport.running) s,
    ];
    expect(hardOnFoot, isEmpty, reason: show(none));
    // Running on two days with 30 min or more in each of the three weeks
    // before.
    final runs = [
      for (final k in [2, 5, 9, 12, 16, 19])
        PastDay(monday.addDays(-k), 40, runningMinutes: 40),
    ];
    final regular = composer.compose(
      days: janWeek(monday),
      prescriptionOf: p,
      past: runs,
    );
    expect(
      regular.where((s) => s.kind.isHard && s.sport == SlotSport.running),
      isNotEmpty,
      reason: show(regular),
    );
    // One week with a single run is not enough.
    final gap = composer.compose(
      days: janWeek(monday),
      prescriptionOf: p,
      past: [
        for (final r in runs)
          if (r.day != monday.addDays(-12)) r,
      ],
    );
    expect(
      gap.where((s) => s.kind.isHard && s.sport == SlotSport.running),
      isEmpty,
      reason: show(gap),
    );
    // The athlete's switch: never on foot.
    final off = const WeekComposer(
      hardOnFoot: false,
    ).compose(days: janWeek(monday), prescriptionOf: p, past: runs);
    expect(
      off.where((s) => s.kind.isHard && s.sport == SlotSport.running),
      isEmpty,
      reason: show(off),
    );
  });

  test("Jan's week at 375 min: key sessions first, no mini sessions", () {
    final w = composer.compose(
      days: janWeek(monday),
      prescriptionOf: (_, _) => const WeekPrescription(
        minutes: 375,
        hard: [SlotKind.threshold, SlotKind.threshold],
        longMinutes: 150,
      ),
    );
    expect(w.where((s) => s.kind.isHard).length, 2);
    expect(
      w.where((s) => s.kind == SlotKind.long).single.sport,
      SlotSport.snow,
    );
    for (final s in w.where((s) => s.kind == SlotKind.easy)) {
      expect(s.minutes, greaterThanOrEqualTo(45), reason: show(w));
    }
    final total = w.fold(0, (a, s) => a + s.minutes);
    expect(total, inInclusiveRange(330, 400), reason: show(w));
  });

  test("Jan's week at 600 min", () {
    final w = composer.compose(
      days: janWeek(monday, weeks: 2),
      prescriptionOf: (_, _) => const WeekPrescription(
        minutes: 600,
        hard: [SlotKind.threshold, SlotKind.vo2max],
        longMinutes: 180,
      ),
    );
    // XC-WOCHE-11: the minutes the short weekdays cannot carry lengthen the
    // hard day (a longer easy part around the intervals), not a second
    // long day.
    // XC-LAUFHART-1: without running in the four weeks before, the hard
    // session is not on foot. XC-FOLGE-1: not on the Ercolina either the
    // day after an Ercolina day, so the Rolle carries it.
    expect(
      show(w),
      'e60e t60c e45r r0 e120c v120s l180s e60e t60c e45r r0 e120c v120s l195s',
    );
    for (var k = 0; k < 14; k += 7) {
      final week = w.sublist(k, k + 7);
      // Two hard days at least three days apart, the long one on snow.
      final hard = [
        for (var i = 0; i < 7; i++)
          if (week[i].kind.isHard) i,
      ];
      expect(hard, hasLength(2));
      expect(hard[1] - hard[0], greaterThanOrEqualTo(3));
      expect(week.last.kind, SlotKind.long);
      expect(week.last.sport, SlotSport.snow);
      // The fixed rest day stays the only one; the budget holds.
      expect(week.where((s) => s.kind == SlotKind.rest), hasLength(1));
      // 555 min: Mo–Fr are full, Saturday is the hard day, Sunday the long one.
      expect(week.fold(0, (a, s) => a + s.minutes), inInclusiveRange(540, 615));
    }
  });

  test('low volume 200 min, no snow', () {
    final w = composer.compose(
      days: janWeek(monday, snow: false),
      prescriptionOf: (_, _) => const WeekPrescription(
        minutes: 200,
        hard: [SlotKind.threshold, SlotKind.vo2max],
        longMinutes: 90,
      ),
    );
    // XC-WOCHE-9: under 240 min one hard day and no separate long one.
    expect(w.where((s) => s.kind.isHard), hasLength(1));
    expect(w.where((s) => s.kind == SlotKind.long), isEmpty);
    expect(
      w.where((s) => s.kind == SlotKind.easy).every((s) => s.minutes >= 45),
      isTrue,
    );
    expect(w.fold(0, (a, s) => a + s.minutes), inInclusiveRange(185, 215));
  });

  test('beginner 150 min, 60/120 availability', () {
    final w = composer.compose(
      days: [
        for (var k = 0; k < 14; k++)
          ComposerDay(
            day: monday.addDays(k),
            availableMinutes: k % 7 >= 5 ? 120 : 60,
            sports: {
              SlotSport.running,
              SlotSport.cycling,
              if (k % 7 >= 5) SlotSport.snow,
            },
          ),
      ],
      prescriptionOf: (_, _) => const WeekPrescription(
        minutes: 150,
        hard: [SlotKind.threshold, SlotKind.vo2max],
        longMinutes: 90,
      ),
    );
    // No three rest days in a row, every week holds its budget.
    var run = 0, longest = 0;
    for (final s in w) {
      run = s.minutes == 0 ? run + 1 : 0;
      if (run > longest) longest = run;
    }
    expect(longest, lessThanOrEqualTo(2), reason: show(w));
    for (var k = 0; k < 14; k += 7) {
      expect(
        w.sublist(k, k + 7).fold(0, (a, s) => a + s.minutes),
        inInclusiveRange(135, 165),
      );
    }
  });

  test('running grows like a running programme (XC-UMFANG-LAUF)', () {
    const capped = WeekComposer(runningFactor: 1.3);
    final w = capped.compose(
      days: [
        for (var k = 0; k < 7; k++)
          ComposerDay(
            day: monday.addDays(k),
            availableMinutes: 75,
            sports: const {SlotSport.running, SlotSport.cycling},
          ),
      ],
      prescriptionOf: (_, _) => const WeekPrescription(minutes: 400),
    );
    final running = w
        .where((s) => s.sport == SlotSport.running)
        .fold(0, (a, s) => a + s.minutes);
    // No running history: at most the 90-minute floor (+15).
    expect(running, lessThanOrEqualTo(105), reason: show(w));
  });

  test('a streak from the real days ends with a rest day today', () {
    final w = composer.compose(
      days: janWeek(monday),
      past: [for (var k = 1; k <= 10; k++) PastDay(monday.addDays(-k), 40)],
      prescriptionOf: (_, _) => const WeekPrescription(minutes: 375),
    );
    expect(w.first.kind, SlotKind.rest);
    expect(w.first.reason, contains('sechs Trainingstagen'));
  });

  test('a week cut off by the horizon carries only its share', () {
    final w = composer.compose(
      days: janWeek(monday).take(3).toList(),
      prescriptionOf: (_, _) => const WeekPrescription(minutes: 600),
    );
    expect(
      w.fold(0, (a, s) => a + s.minutes),
      lessThanOrEqualTo(600 * 3 ~/ 7 + 15),
    );
  });

  group('XC-HART-3 · Entlastungswoche hält die harte Einheit', () {
    const deload = WeekPrescription(
      minutes: 240,
      hard: [SlotKind.threshold],
      longMinutes: 90,
      label: 'Entlastungswoche',
      deload: true,
    );
    // Monday to Wednesday were easy and used the deload budget.
    final past = [for (var k = 0; k < 3; k++) PastDay(monday.addDays(k), 75)];
    final rest = janWeek(monday).sublist(4);

    test('budget used by easy days: the hard session stays', () {
      final w = composer.compose(
        days: rest,
        past: past,
        prescriptionOf: (_, _) => deload,
      );
      expect(w.where((s) => s.kind.isHard), hasLength(1), reason: show(w));
      expect(w.where((s) => s.kind.isHard).single.minutes, 60);
    });

    test('a build week drops it, as before', () {
      final w = composer.compose(
        days: rest,
        past: past,
        prescriptionOf: (_, _) => const WeekPrescription(
          minutes: 240,
          hard: [SlotKind.threshold],
          longMinutes: 90,
        ),
      );
      expect(w.where((s) => s.kind.isHard), isEmpty, reason: show(w));
    });

    test('the long session yields the only day with time for it', () {
      final days = [
        for (final d in janWeek(monday))
          ComposerDay(
            day: d.day,
            availableMinutes: _weekdayOf(d.day) == 7 ? 120 : 45,
            sports: d.sports,
          ),
      ];
      final w = composer.compose(days: days, prescriptionOf: (_, _) => deload);
      expect(w.where((s) => s.kind.isHard), hasLength(1), reason: show(w));
      expect(w.where((s) => s.kind == SlotKind.long), isEmpty);
    });
  });
  // XC-WOCHE-13: real replay Build 62 – five real training days into the
  // week and a hard Monday: the streak rule made Tuesday rest after the
  // week had already chosen Wednesday as its rest day. Two rest days in a
  // row while the budget had room.
  test('streak into the week: one rest day, not two in a row', () {
    final days = [
      for (var k = 0; k < 7; k++)
        ComposerDay(
          day: monday.addDays(k),
          availableMinutes: k >= 5 ? 240 : 90,
          sports: {SlotSport.running, SlotSport.cycling},
        ),
    ];
    const pre = [60, 0, 60, 60, 60, 60, 60]; // the week before, Mo–Su
    final w = composer.compose(
      days: days,
      past: [
        for (var k = 1; k <= 7; k++) PastDay(monday.addDays(-k), pre[7 - k]),
      ],
      prescriptionOf: (_, _) =>
          const WeekPrescription(minutes: 495, longMinutes: 165),
    );
    expect(w.where((s) => s.minutes == 0), hasLength(1), reason: show(w));
    expect(w[0].kind.isHard, isTrue, reason: show(w));
    expect(w[1].minutes, 0, reason: show(w)); // seventh day: rest
    final total = w.fold(0, (a, s) => a + s.minutes);
    expect(total, inInclusiveRange(465, 525), reason: show(w));
  });
  test('XC-TEMPO-3: no hard day right before the long session', () {
    // Snow on Friday too: Friday and Saturday both carry a 120-min hard
    // snow session; the long session (240) fits only on the weekend.
    final days = [
      for (final d in janWeek(monday))
        _weekdayOf(d.day) == 5
            ? ComposerDay(
                day: d.day,
                availableMinutes: d.availableMinutes,
                sports: {...d.sports, SlotSport.snow},
              )
            : d,
    ];
    for (final hard in [
      [SlotKind.threshold, SlotKind.vo2max],
      [SlotKind.vo2max, SlotKind.threshold],
    ]) {
      final w = composer.compose(
        days: days,
        prescriptionOf: (_, _) =>
            WeekPrescription(minutes: 640, hard: hard, longMinutes: 240),
      );
      final long = w.firstWhere((s) => s.kind == SlotKind.long);
      final before = w.where((s) => s.day == long.day.addDays(-1));
      expect(before.every((s) => !s.kind.isHard), isTrue, reason: show(w));
      expect(w.where((s) => s.kind.isHard).length, 2, reason: show(w));
    }
  });
  test('XC-TEMPO-4: VO2max right before the long session becomes threshold '
      'when the middle zone comes first', () {
    // Slow recovery (four days between hard days) and long days only at
    // the weekend: Tuesday and Saturday are the only pair.
    final start = CalendarDay(2026, 12, 7);
    final days = [
      for (var k = 0; k < 7; k++)
        ComposerDay(
          day: start.addDays(k),
          availableMinutes: const [60, 60, 45, 0, 120, 240, 240][k],
          fixedRest: k == 3,
          sports: k == 3
              ? {SlotSport.running}
              : {
                  SlotSport.ercolina,
                  SlotSport.cycling,
                  SlotSport.running,
                  if (k >= 4) SlotSport.snow,
                },
        ),
    ];
    const slow = WeekComposer(minHardGapDays: 4);
    List<DaySlot> plan(bool midFirst) => slow.compose(
      days: days,
      past: [PastDay(start.addDays(-3), 120, intense: true)],
      prescriptionOf: (_, _) => WeekPrescription(
        minutes: 640,
        hard: const [SlotKind.threshold, SlotKind.vo2max],
        longMinutes: 210,
        midFirst: midFirst,
      ),
    );
    final before = plan(false);
    final sat = start.addDays(5);
    expect(
      before.firstWhere((s) => s.day == sat).kind,
      SlotKind.vo2max,
      reason: show(before),
    );
    final after = plan(true);
    final s = after.firstWhere((s) => s.day == sat);
    expect(s.kind, SlotKind.threshold, reason: show(after));
    expect(s.reason, contains('Schwelle statt VO₂max'));
    // XC-FRISCH-1: the week keeps its VO₂max session – the other hard day
    // takes it (real gate 14.12.2026: two thresholds, 0 % above LT2).
    final hard = [
      for (final x in after)
        if (x.kind.isHard) x,
    ];
    expect(
      hard.where((x) => x.kind == SlotKind.vo2max),
      hasLength(1),
      reason: show(after),
    );
    final vo2 = hard.firstWhere((x) => x.kind == SlotKind.vo2max);
    expect(s.reason, contains('kommen am ${vo2.day.day}.${vo2.day.month}.'));
  });

  test('XC-ERHOLUNG-3: a recovered morning releases the hard day after two '
      'easy days; Friday before Saturday', () {
    // Hard on Tuesday, easy Wednesday and Thursday; today is Friday, the
    // long session is on Sunday. The athlete's planning assumption is three
    // easy days (minHardGapDays 4).
    final monday = CalendarDay(2026, 12, 7);
    final today = monday.addDays(4);
    List<ComposerDay> days(bool recovered) => [
      for (var k = 0; k < 3; k++)
        ComposerDay(
          day: today.addDays(k),
          availableMinutes: const [90, 120, 240][k],
          sports: {SlotSport.ercolina, SlotSport.cycling, SlotSport.running},
          recovered: k == 0 && recovered,
        ),
    ];
    const slow = WeekComposer(minHardGapDays: 4);
    List<DaySlot> plan(bool recovered) => slow.compose(
      days: days(recovered),
      past: [
        PastDay(monday, 60),
        PastDay(monday.addDays(1), 90, intense: true),
        PastDay(monday.addDays(2), 60),
        PastDay(monday.addDays(3), 60),
      ],
      prescriptionOf: (_, _) => const WeekPrescription(
        minutes: 600,
        hard: [SlotKind.threshold, SlotKind.threshold],
        longMinutes: 180,
      ),
    );
    final held = plan(false);
    expect(
      held.firstWhere((s) => s.day == today).kind.isHard,
      isFalse,
      reason: show(held),
    );
    final released = plan(true);
    final fri = released.firstWhere((s) => s.day == today);
    expect(fri.kind.isHard, isTrue, reason: show(released));
    expect(fri.reason, contains('Heute freigegeben: Nach 2 lockeren Tagen'));
    // Saturday stays easy, so the long Sunday comes on fresh legs.
    expect(
      released.firstWhere((s) => s.day == today.addDays(1)).kind.isHard,
      isFalse,
      reason: show(released),
    );
  });
}

int _weekdayOf(CalendarDay d) => DateTime(d.year, d.month, d.day).weekday;
