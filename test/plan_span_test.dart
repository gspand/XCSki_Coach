import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _jan = 'own-athlete';

void main() {
  // Thursday 26.11.2026; the weekday pattern is Jan's: weekdays without
  // snow, Thursday a fixed rest day.
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);

  CoachStore store() {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: today.addDays(65),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8100,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: weekday >= 6 ? 240 : 60,
            restDay: weekday == 4,
            modalities: {
              TrainingModality.ercolina,
              TrainingModality.bikeIndoor,
              TrainingModality.running,
              if (weekday >= 6) ...{
                TrainingModality.skiSkating,
                TrainingModality.skiClassic,
              },
            },
          ),
      ]),
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    // Four weeks of skiing and riding, so skiing has a dose.
    for (var i = 2; i <= 28; i += 2) {
      final start = DateTime(2026, 11, 26 - i, 10);
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'ski$i',
          athleteId: _jan,
          source: NormalizedSessionSource.manual,
          sourceId: 'ski$i',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 120 * 60,
          movingTimeSeconds: 120 * 60,
          modality: i % 4 == 0 ? XcModality.skiSkating : XcModality.cycling,
          isIndoor: false,
          title: 'Einheit $i',
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    return s;
  }

  PlanSpan span(
    CalendarDay from,
    int days,
    SpanKind kind, {
    int minutes = 180,
    Set<XcModality> modalities = const {
      XcModality.skiSkating,
      XcModality.skiClassic,
    },
    bool full = false,
    String id = 'u',
  }) => PlanSpan(
    id: id,
    from: from,
    to: from.addDays(days - 1),
    kind: kind,
    minutes: minutes,
    modalities: modalities,
    note: 'Urlaub',
    full: full,
  );

  bool hardDay(CoachDay d) => d.slot?.kind.isHard ?? false;

  test('XC-URLAUB-1: a holiday makes weekdays ski days, also a rest day', () {
    final s = store();
    addTearDown(s.db.dispose);
    final tuesday = today.addDays(5); // Di 1.12.
    final thursday = today.addDays(7); // Do 3.12. – fixed rest day
    var week = s.today.week(_jan, now: now, days: 8);
    final before = week.firstWhere((d) => d.day == tuesday);
    expect(before.prescription?.modality.isSkiing ?? false, isFalse);
    expect(week.firstWhere((d) => d.day == thursday).title, 'Ruhetag');

    s.saveSpan(_jan, span(tuesday, 3, SpanKind.block));
    expect(s.upcomingSpans(_jan, today), hasLength(1));
    expect(s.spanOn(_jan, thursday)?.id, 'u');
    week = s.today.week(_jan, now: now, days: 8);
    final holiday = [
      for (final d in week)
        if (!d.day.isBefore(tuesday) && !thursday.isBefore(d.day)) d,
    ];
    final ski = holiday.where(
      (d) => d.prescription?.modality.isSkiing ?? false,
    );
    expect(
      ski,
      isNotEmpty,
      reason: [for (final d in holiday) d.title].join(' | '),
    );
    for (final d in ski) {
      expect(d.prescription!.totalDurationMinutes, greaterThanOrEqualTo(90));
    }
    // No other sport on these days.
    for (final d in holiday.where((d) => d.prescription != null)) {
      expect(d.prescription!.modality.isSkiing, isTrue, reason: d.title);
    }
    // The fixed rest day no longer forces a rest.
    expect(
      holiday.firstWhere((d) => d.day == thursday).note ?? '',
      isNot(contains('als Ruhetag festgelegt')),
    );

    s.removeSpan(_jan, 'u');
    expect(s.upcomingSpans(_jan, today), isEmpty);
    week = s.today.week(_jan, now: now, days: 8);
    expect(week.firstWhere((d) => d.day == thursday).title, 'Ruhetag');
  });

  test('XC-URLAUB-1: a training block over a week boundary is one block', () {
    final s = store();
    addTearDown(s.db.dispose);
    // Sa 5.12. – Fr 11.12.: across the Sunday.
    final from = today.addDays(9);
    s.saveSpan(_jan, span(from, 7, SpanKind.block, full: true));
    final week = s.today.week(_jan, now: now, days: 16);
    final block = [
      for (final d in week)
        if (!d.day.isBefore(from) && !from.addDays(6).isBefore(d.day)) d,
    ];
    expect(block, hasLength(7));
    final log = [
      for (final d in block)
        '${d.day.key} ${d.slot?.kind.name} ${d.slot?.minutes} ${d.title}',
    ].join('\n');
    // Every day knows its place in the block.
    for (final d in block) {
      expect(d.slot?.reason ?? '', contains('Tag '), reason: log);
    }
    // Day 4 is the recovery day: short and easy.
    final recovery = block[3];
    expect(recovery.slot!.kind.isHard, isFalse, reason: log);
    expect(recovery.slot!.minutes, lessThan(180), reason: log);
    expect(recovery.slot!.reason, contains('Erholungstag'), reason: log);
    // Hard: one or two, never on arrival day, at least two easy days apart.
    final hard = [
      for (var k = 0; k < block.length; k++)
        if (hardDay(block[k])) k,
    ];
    expect(hard.length, inInclusiveRange(1, 2), reason: log);
    expect(hard, isNot(contains(0)), reason: log);
    for (var k = 1; k < hard.length; k++) {
      expect(hard[k] - hard[k - 1], greaterThanOrEqualTo(3), reason: log);
    }
    // Load days use the time (no cap: «Ohne Begrenzung»).
    final easyLoad = [
      for (var k = 0; k < block.length; k++)
        if (k != 3 && !hardDay(block[k])) block[k],
    ];
    for (final d in easyLoad) {
      expect(d.slot!.minutes, 180, reason: log);
    }
    // Two easy days after the block.
    final after = [
      for (final d in week)
        if (from.addDays(6).isBefore(d.day) && !from.addDays(8).isBefore(d.day))
          d,
    ];
    for (final d in after) {
      expect(hardDay(d), isFalse, reason: '${d.day.key} ${d.title}');
    }
  });

  test('XC-URLAUB-1: the block is capped at 1.5 × the usual day unless '
      'the athlete wants the full time', () {
    final s = store();
    addTearDown(s.db.dispose);
    final from = today.addDays(4); // Mo 30.11.
    s.saveSpan(_jan, span(from, 6, SpanKind.block, minutes: 240));
    int total() => [
      for (final d in s.today.week(_jan, now: now, days: 11))
        if (!d.day.isBefore(from) && !from.addDays(5).isBefore(d.day))
          d.slot?.minutes ?? 0,
    ].fold(0, (a, b) => a + b);
    final capped = total();
    expect(capped, lessThan(6 * 240));
    expect(
      s.today
          .week(_jan, now: now, days: 11)
          .firstWhere((d) => d.day == from.addDays(1))
          .slot!
          .reason,
      anyOf(contains('Gekürzt'), contains('harte Einheit')),
    );
    s.saveSpan(_jan, span(from, 6, SpanKind.block, minutes: 240, full: true));
    expect(total(), greaterThan(capped));
  });

  test('XC-URLAUB-1: a pause is rest and its volume does not move to the '
      'days before', () {
    final s = store();
    addTearDown(s.db.dispose);
    final monday = today.addDays(4); // Mo 30.11.
    int minutesOf(CalendarDay d) => switch (s.today
        .week(_jan, now: now, days: 14)
        .firstWhere((x) => x.day == d)) {
      final x => x.slot?.minutes ?? 0,
    };
    final budget = s.today.weekVolume(_jan, monday, now: now).prescribedMinutes;
    s.saveSpan(_jan, span(monday.addDays(2), 5, SpanKind.pause, minutes: 0));
    final week = s.today.week(_jan, now: now, days: 14);
    for (var k = 2; k < 7; k++) {
      final d = week.firstWhere((x) => x.day == monday.addDays(k));
      expect(d.title, 'Ruhetag', reason: d.day.key);
      expect(d.note ?? '', contains('kein Training'));
    }
    // Monday and Tuesday carry their share of the week, not the week.
    expect(
      minutesOf(monday) + minutesOf(monday.addDays(1)),
      lessThanOrEqualTo((budget * 2 / 7).round() + 15),
    );
  });

  test('XC-URLAUB-1: «Form halten» keeps short sessions and the intensity', () {
    final s = store();
    addTearDown(s.db.dispose);
    final from = today.addDays(4); // Mo 30.11.
    s.saveSpan(
      _jan,
      span(
        from,
        7,
        SpanKind.maintain,
        minutes: 60,
        modalities: const {XcModality.running, XcModality.cycling},
      ),
    );
    final block = [
      for (final d in s.today.week(_jan, now: now, days: 11))
        if (!d.day.isBefore(from) && !from.addDays(6).isBefore(d.day)) d,
    ];
    final log = [
      for (final d in block)
        '${d.day.key} ${d.slot?.kind.name} ${d.slot?.minutes} ${d.title} '
            '${d.prescription?.totalDurationMinutes}',
    ].join('\n');
    for (final d in block) {
      expect(d.slot!.minutes, lessThanOrEqualTo(60), reason: log);
      if (d.prescription case final p?) {
        expect(p.totalDurationMinutes, lessThanOrEqualTo(60), reason: log);
      }
    }
    // The intensity stays: a hard session that the day really carries.
    final hard = block.where(hardDay).toList();
    expect(hard, isNotEmpty, reason: log);
    expect(
      hard.where((d) => !(d.prescription?.title ?? '').contains('Grundlage')),
      isNotEmpty,
      reason: log,
    );
  });

  test('XC-URLAUB-1: a new period cuts the days out of an older one', () {
    final s = store();
    addTearDown(s.db.dispose);
    final from = today.addDays(4);
    s.saveSpan(_jan, span(from, 10, SpanKind.block, id: 'a'));
    s.saveSpan(
      _jan,
      span(from.addDays(3), 2, SpanKind.pause, minutes: 0, id: 'b'),
    );
    final list = s.upcomingSpans(_jan, today);
    expect(
      [for (final x in list) '${x.from.key}/${x.days}/${x.kind.name}'],
      [
        '${from.key}/3/block',
        '${from.addDays(3).key}/2/pause',
        '${from.addDays(5).key}/5/block',
      ],
    );
    // Stored as one entry per period, read back the same.
    expect(PlanSpan.decodeAll(PlanSpan.encodeAll(list)).map((x) => x.days), [
      3,
      2,
      5,
    ]);
  });
}
