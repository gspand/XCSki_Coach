import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/coach_decision.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _jan = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);

  CoachStore store({required int raceInDays}) {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    s.goals.saveGoal(
      TrainingGoal(
        name: 'Steiralauf',
        day: today.addDays(raceInDays),
        modality: TrainingModality.skiSkating,
        distanceKm: 50,
        targetSeconds: 8100,
      ),
      id: 'goal',
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    return s;
  }

  test('the coach always plans seven days with a polarized structure', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    final week = s.today.week(_jan, now: now);
    expect(week, hasLength(7));
    expect(
      [for (final d in week) d.day],
      [for (var i = 0; i < 7; i++) today.addDays(i)],
    );
    expect(week.every((d) => d.phase == CoachPhase.base), isTrue);
    expect(week.every((d) => d.title.isNotEmpty), isTrue);
    expect(week.where((d) => d.isIntense).length, lessThanOrEqualTo(2));
    // At least two easy days between intense sessions (Walther et al. 2025).
    for (var i = 1; i < week.length; i++) {
      for (var j = 1; j <= 2 && i - j >= 0; j++) {
        expect(week[i].isIntense && week[i - j].isIntense, isFalse);
      }
    }
    String? kind(CoachDay d) => d.prescription == null
        ? null
        : DailyDecisionEngine.kindOf(d.prescription!);
    final kinds = [for (final d in week) kind(d)];
    for (var i = 1; i < kinds.length; i++) {
      if (kinds[i] != null) expect(kinds[i], isNot(kinds[i - 1]));
    }
    for (final k in kinds.nonNulls.toSet()) {
      expect(kinds.where((x) => x == k).length, lessThanOrEqualTo(2));
    }
    expect(identical(s.today.week(_jan, now: now), week), isTrue);
    s.today.invalidate(_jan);
    expect(identical(s.today.week(_jan, now: now), week), isFalse);
  });

  test('race week tapers, activates the day before and races to the target '
      'time', () {
    final s = store(raceInDays: 5);
    addTearDown(s.db.dispose);
    final week = s.today.week(_jan, now: now);
    expect(week.take(4).every((d) => d.phase == CoachPhase.taper), isTrue);
    expect(week[4].title, 'Aktivierung vor dem Wettkampf');
    expect(week[5].phase, CoachPhase.race);
    expect(week[5].title, 'Wettkampf: Steiralauf');
    expect(week[5].minutes, 135);
    expect(week[5].reason, contains('Zielzeit 2:15 h'));
    expect(week[6].phase, CoachPhase.recovery);
    expect(week[6].isIntense, isFalse);
    final relaxed = store(raceInDays: 65);
    addTearDown(relaxed.db.dispose);
    final normal = relaxed.today.week(_jan, now: now);
    for (var i = 1; i < 4; i++) {
      expect(week[i].minutes, lessThanOrEqualTo(normal[i].minutes));
    }
  });

  test('a workout entered by the athlete stays fixed in the week', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    final day = today.addDays(2);
    final workout = PlannedWorkout(
      id: 'own',
      organizationId: organization,
      athleteId: _jan,
      day: day,
      sport: 'ercolina',
      goal: 'Ercolina Technik',
      durationSeconds: 2700,
      createdByUserId: owner,
      createdAtUtcUs: now.microsecondsSinceEpoch,
      updatedAtUtcUs: now.microsecondsSinceEpoch,
    );
    s.plans.plan(
      workout,
      decision: CoachDecision(
        id: 'd',
        organizationId: organization,
        athleteId: _jan,
        decidedAtUtcUs: now.microsecondsSinceEpoch,
        type: CoachDecisionType.planned,
        author: CoachDecisionAuthor.user,
        decidedByUserId: owner,
        plannedWorkoutIds: const ['own'],
        change: {'added': workout.toJson()},
        reason: 'Test',
      ),
    );
    final week = s.today.week(_jan, now: now);
    expect(week[2].fixed?.id, 'own');
    expect(week[2].title, 'Ercolina Technik');
    expect(week[2].minutes, 45);
  });

  test(
    'snow weekends: skating, a named bike alternative or rest – never a long session before',
    () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var weekday = 1; weekday <= 7; weekday++)
            WeekdayAvailability(
              weekday: weekday,
              minutes: weekday >= 6 ? 240 : (weekday == 5 ? 120 : 60),
              modalities: {
                TrainingModality.ercolina,
                TrainingModality.bikeIndoor,
                if (weekday >= 6) TrainingModality.skiSkating,
              },
            ),
        ]),
        organizationId: organization,
        athleteId: _jan,
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
      final week = s.today.week(_jan, now: now);
      final firstSnow = week.indexWhere((d) => _weekday(d.day) >= 6);
      expect(firstSnow, 2);
      for (final d in week.take(firstSnow)) {
        expect(d.minutes, lessThan(90), reason: '${d.day.key} ${d.title}');
      }
      final weekend = [
        for (final d in week.where((d) => _weekday(d.day) >= 6))
          (
            d,
            d.prescription == null
                ? 'rest'
                : d.prescription!.modality == XcModality.skiSkating
                ? 'skating'
                : d.prescription!.modality == XcModality.cycling
                ? 'bike-alternative'
                : 'other',
          ),
      ];
      expect(weekend.map((e) => e.$2), everyElement(isNot('other')));
      expect(weekend.map((e) => e.$2), contains('skating'));
      // A long ride on a snow weekend is a bike alternative, not a long skate.
      for (final (d, kind) in weekend) {
        if (kind == 'bike-alternative') {
          expect(d.prescription!.modality.isSkiing, isFalse);
        }
      }
    },
  );

  test('the weekly budget caps every seven-day window of the plan', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    s.platform.setAppState(
      key: 'xc.budget.$_jan.weeklyMinutes',
      value: '150',
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    // Day 0 is today's decision (made before the week is known); every
    // window that starts with a planned day respects the budget.
    for (var i = 1; i + 7 <= week.length; i++) {
      final sum = week.skip(i).take(7).fold(0, (a, d) => a + d.minutes);
      expect(sum, lessThanOrEqualTo(150), reason: 'window $i');
    }
    expect(week.where((d) => d.reason.contains('Wochenbudget')), isNotEmpty);
  });

  void snowWeekends(CoachStore s) => s.goals.saveAvailability(
    WeeklyAvailability([
      for (var weekday = 1; weekday <= 7; weekday++)
        WeekdayAvailability(
          weekday: weekday,
          minutes: weekday >= 6 ? 180 : 60,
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

  test('two alternatives without skiing, and a chosen sport plans the day', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    snowWeekends(s);
    final saturday = today.addDays(2);
    final options = s.today.alternatives(_jan, saturday, minutes: 60, now: now);
    expect(options, hasLength(2));
    final sports = [for (final o in options) o.prescribedWorkout!.modality];
    expect(sports.toSet(), hasLength(2));
    for (final m in sports) {
      expect(m.isSkiing && !m.isErcolina, isFalse, reason: m.label);
      expect(m.isRollerSkiing, isFalse);
    }
    s.chooseModality(_jan, saturday, sports.first);
    final week = s.today.week(_jan, now: now);
    expect(
      week.firstWhere((d) => d.day == saturday).prescription?.modality,
      sports.first,
    );
    s.chooseModality(_jan, saturday, null);
    expect(s.chosenModality(_jan, saturday), isNull);
  });

  test('with a wish for classic, snow days are mostly classic', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    snowWeekends(s);
    s.platform.setAppState(
      key: 'xc.pref.$_jan.classic',
      value: '1',
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    final snow = [
      for (final d in week.skip(1))
        if (_weekday(d.day) >= 6)
          if (d.prescription?.modality case final m?
              when m == XcModality.skiClassic || m == XcModality.skiSkating)
            m,
    ];
    expect(snow, isNotEmpty);
    expect(snow.first, XcModality.skiClassic);
    expect(
      snow.where((m) => m == XcModality.skiClassic).length,
      greaterThanOrEqualTo(snow.length / 2),
    );
  });

  test('rest days of the availability and the indoor bike limit hold', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: weekday >= 6 ? 240 : (weekday == 3 ? 45 : 90),
            restDay: weekday == 4,
            modalities: {
              TrainingModality.bikeIndoor,
              if (weekday >= 6) TrainingModality.running,
            },
          ),
      ]),
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    // A cyclist used to long rides: without a limit the plan holds a 90 min
    // ride; the limit (60 here, 90 for Jan) must cap it.
    for (var i = 2; i <= 60; i += 3) {
      final start = DateTime(2026, 11, 26 - i, 9);
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'ride$i',
          athleteId: _jan,
          source: NormalizedSessionSource.manual,
          sourceId: 'ride$i',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 150 * 60,
          movingTimeSeconds: 150 * 60,
          modality: XcModality.cycling,
          isIndoor: false,
          title: 'Ausfahrt $i',
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.platform.setAppState(
      key: 'xc.limit.$_jan.cyclingMinutes',
      value: '60',
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    for (final d in week.skip(1)) {
      if (_weekday(d.day) == 4) {
        expect(d.minutes, 0, reason: d.day.key);
        expect(d.reason, contains('Ruhetag'));
      }
      if (d.prescription?.modality == XcModality.cycling) {
        expect(d.minutes, lessThanOrEqualTo(60), reason: d.day.key);
      }
      if (_weekday(d.day) == 3) {
        expect(d.minutes, lessThanOrEqualTo(45), reason: d.day.key);
      }
    }
  });

  test('a snow day reserves the long session only when skiing long is '
      'already dosable', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: weekday >= 5 ? 180 : 60,
            modalities: {
              TrainingModality.bikeIndoor,
              TrainingModality.bikeOutdoor,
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
    // Long rides are demonstrated, skiing is not (start of the snow season).
    for (var i = 3; i <= 60; i += 4) {
      final start = DateTime(2026, 11, 26 - i, 9);
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'ride$i',
          athleteId: _jan,
          source: NormalizedSessionSource.manual,
          sourceId: 'ride$i',
          startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
          durationSeconds: 120 * 60,
          movingTimeSeconds: 120 * 60,
          modality: XcModality.cycling,
          isIndoor: false,
          title: 'Ausfahrt $i',
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    expect(
      week.where((d) => d.reason.contains('auf Schnee')),
      isEmpty,
      reason: 'Skiing long is not yet dosable, so nothing is reserved',
    );
    expect(
      week.where((d) => d.minutes >= 90),
      isNotEmpty,
      reason: 'The long-endurance need must be served somewhere',
    );
  });

  // XC-WOCHE-2 mit echten Einheiten: Nach 90 min echter Ercolina heute folgt
  // morgen keine gezielte Ercolina-Einheit; lockere Grundlage bliebe erlaubt.
  void ercolinaOnly(CoachStore s) => s.goals.saveAvailability(
    WeeklyAvailability([
      for (var weekday = 1; weekday <= 7; weekday++)
        WeekdayAvailability(
          weekday: weekday,
          minutes: 60,
          modalities: {TrainingModality.ercolina},
        ),
    ]),
    organizationId: organization,
    athleteId: _jan,
    nowUtcUs: now.microsecondsSinceEpoch,
  );

  NormalizedSession ercolinaSession(String id, DateTime start, int minutes) =>
      NormalizedSession(
        id: id,
        athleteId: _jan,
        source: NormalizedSessionSource.manual,
        sourceId: id,
        startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
        durationSeconds: minutes * 60,
        movingTimeSeconds: minutes * 60,
        modality: XcModality.ercolinaDoublePoling,
        isIndoor: true,
        title: 'Ercolina $id',
      );

  test('real Ercolina today blocks a targeted Ercolina session tomorrow', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    ercolinaOnly(s);
    for (var i = 3; i <= 60; i += 3) {
      s.storage.saveNormalizedSession(
        ercolinaSession('hist$i', DateTime(2026, 11, 26 - i, 18), 40),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.storage.saveNormalizedSession(
      ercolinaSession('today', DateTime(2026, 11, 26, 6), 90),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 7);
    expect(week.first.doneMinutes, 90);
    expect(
      week[1].decision!.rejectedAlternatives.any(
        (r) => r.reason.contains('tatsächlich trainiert'),
      ),
      isTrue,
      reason: 'die Regel muss auf das echte Training von heute reagieren',
    );
    final tomorrow = week[1].prescription;
    if (tomorrow != null &&
        tomorrow.modality == XcModality.ercolinaDoublePoling) {
      expect(
        DailyDecisionEngine.kindOf(tomorrow),
        isNull,
        reason: 'morgen nur lockere Ercolina, keine gezielte Art: ${tomorrow.title}',
      );
    }
  });

  test('real Ercolina yesterday blocks a targeted Ercolina session today', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    ercolinaOnly(s);
    for (var i = 3; i <= 60; i += 3) {
      s.storage.saveNormalizedSession(
        ercolinaSession('hist$i', DateTime(2026, 11, 26 - i, 18), 40),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.storage.saveNormalizedSession(
      ercolinaSession('yesterday', DateTime(2026, 11, 25, 17), 90),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final decision = s.today.of(_jan, now: now).decision;
    expect(
      decision.rejectedAlternatives.any(
        (r) => r.reason.contains('tatsächlich trainiert'),
      ),
      isTrue,
    );
    final p = decision.prescribedWorkout;
    if (p != null && p.modality == XcModality.ercolinaDoublePoling) {
      expect(DailyDecisionEngine.kindOf(p), isNull, reason: p.title);
    }
  });

  test('training recorded today replaces today\'s plan in the outlook', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    s.platform.setAppState(
      key: 'xc.budget.$_jan.weeklyMinutes',
      value: '300',
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    final evening = DateTime(2026, 11, 26, 7, 30);
    s.today.invalidate(_jan);
    final planned = s.today.week(_jan, now: now, days: 7);
    // Three hours on the bike before 8:00, instead of today's plan.
    s.storage.saveNormalizedSession(
      NormalizedSession(
        id: 'ride',
        athleteId: _jan,
        source: NormalizedSessionSource.manual,
        sourceId: 'ride',
        startedAtUtcUs: evening
            .subtract(const Duration(hours: 3))
            .toUtc()
            .microsecondsSinceEpoch,
        durationSeconds: 3 * 3600,
        movingTimeSeconds: 3 * 3600,
        modality: XcModality.cycling,
        isIndoor: false,
        title: 'Lange Ausfahrt',
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final after = s.today.week(_jan, now: now, days: 7);
    final plannedAhead = planned.skip(1).fold(0, (a, d) => a + d.minutes);
    final ahead = after.skip(1).fold(0, (a, d) => a + d.minutes);
    // The real 180 minutes count, not the planned session of today.
    expect(180 + ahead, lessThanOrEqualTo(300));
    expect(ahead, lessThan(plannedAhead));
  });
}

int _weekday(CalendarDay d) => DateTime(d.year, d.month, d.day).weekday;
