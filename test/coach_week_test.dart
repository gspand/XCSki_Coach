import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/app/threshold_field_test.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/coach_decision.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/planning/week_composer.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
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

  // These tests check other week rules; without history the progression
  // cap would start them at 150 min (audit 29.11.2026: unknown history is
  // not unlimited), so it is switched off here.
  void noRamp(CoachStore s) => s.rules.save(
    _jan,
    s.rules.rulesOf(_jan).withVolume(const VolumeSettings(autoRampUp: false)),
    nowUtcUs: now.microsecondsSinceEpoch,
  );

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

  test('a plan longer than the week plan ends at its horizon', () {
    final s = store(raceInDays: 65);
    final slots = s.today.slotsOf(_jan, now, s.today.of(_jan, now: now).state);
    final plan = s.today.week(_jan, now: now, days: 60);
    expect(plan.length, slots.length);
    expect(plan.length, lessThan(60));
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
    // The taper days together are shorter than the same days of a normal
    // week (which day rests may differ).
    int sum(List<CoachDay> w) =>
        w.skip(1).take(3).fold(0, (a, d) => a + d.minutes);
    expect(sum(week), lessThanOrEqualTo(sum(normal)));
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
      noRamp(s);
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
        // The main session; an easy Ercolina programme directly after it
        // (XC-ERCOLINA-3) is no long session.
        expect(d.mainMinutes, lessThan(90), reason: '${d.day.key} ${d.title}');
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
    s.setOwnWeeklyMinutes(_jan, 150);
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    // XC-PLAN-2: the budget holds per calendar week (Monday to Sunday),
    // 15 min tolerance for the shortest session; a week the horizon cuts
    // off carries its share.
    final byWeek = <CalendarDay, int>{};
    for (final d in week) {
      byWeek[d.day.weekStart] = (byWeek[d.day.weekStart] ?? 0) + d.minutes;
    }
    for (final e in byWeek.entries) {
      expect(e.value, lessThanOrEqualTo(150 + 15), reason: e.key.key);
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

  group('Ausschluss je Wochentag', () {
    void snowEveryDay(CoachStore s) => s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: 120,
            modalities: const {
              TrainingModality.skiSkating,
              TrainingModality.skiClassic,
              TrainingModality.running,
              TrainingModality.bikeIndoor,
            },
          ),
      ]),
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );

    void noSkiWorkdays(CoachStore s) {
      s.rules.save(
        _jan,
        const PersonalRuleSet([
          PersonalTrainingRule(
            id: 'no-ski',
            kind: PersonalRuleKind.exclude,
            sport: RuleSportScope.snowSkiing,
            weekdays: {1, 2, 3, 4, 5},
          ),
        ]),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
    }

    bool outdoorSki(CoachDay d) =>
        d.prescription?.modality.isSnowSkiing ?? false;

    test('Mo–Fr kein Ski draußen: Alternative, am Wochenende Ski', () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      snowEveryDay(s);
      noSkiWorkdays(s);
      noRamp(s);
      final week = s.today.week(_jan, now: now, days: 14);
      for (final d in week) {
        final weekday = DateTime(d.day.year, d.day.month, d.day.day).weekday;
        if (weekday <= 5) {
          expect(outdoorSki(d), isFalse, reason: d.day.key);
        }
      }
      expect(week.any(outdoorSki), isTrue, reason: 'Wochenende bleibt Ski');
      final today0 = s.today.of(_jan, now: now);
      expect(
        today0.availability.allowedModalities.any((m) => m.isSnowSkiing),
        isFalse,
      );
      expect(today0.dayNote, contains('Kein Skilanglauf draußen am Mo–Fr'));
    });

    test('eine Ausnahme für das Datum geht vor', () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      snowEveryDay(s);
      noSkiWorkdays(s);
      final tuesday = today.addDays(5); // Di 1.12.
      s.saveSpan(
        _jan,
        PlanSpan(
          id: 'ski',
          from: tuesday,
          to: tuesday,
          kind: SpanKind.block,
          minutes: 180,
          modalities: const {XcModality.skiSkating},
          note: 'Skitag',
        ),
      );
      final week = s.today.week(_jan, now: now, days: 7);
      final day = week.firstWhere((d) => d.day == tuesday);
      if (day.prescription != null) {
        expect(day.prescription!.modality, XcModality.skiSkating);
      }
    });

    test('schließt die Regel alles aus, wird nie die ausgeschlossene '
        'Sportart geplant', () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var weekday = 1; weekday <= 7; weekday++)
            WeekdayAvailability(
              weekday: weekday,
              minutes: 120,
              modalities: const {TrainingModality.skiSkating},
            ),
        ]),
        organizationId: organization,
        athleteId: _jan,
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      noSkiWorkdays(s);
      final availability = s.today.of(_jan, now: now).availability;
      expect(availability.allowedModalities, isNotEmpty);
      expect(
        availability.allowedModalities.any((m) => m.isSnowSkiing),
        isFalse,
      );
    });
  });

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

  group('XC-WAHL-1: a sport chosen for a rest day is planned', () {
    test('today, when the week rules made it a rest day', () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      noRamp(s);
      snowWeekends(s);
      // Six training days in a row: the coach plans today as rest
      // (XC-WOCHE-1).
      for (var i = 1; i <= 6; i++) {
        final start = DateTime(2026, 11, 26 - i, 9);
        s.storage.saveNormalizedSession(
          NormalizedSession(
            id: 'run$i',
            athleteId: _jan,
            source: NormalizedSessionSource.manual,
            sourceId: 'run$i',
            startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
            durationSeconds: 45 * 60,
            movingTimeSeconds: 45 * 60,
            modality: XcModality.running,
            isIndoor: false,
            title: 'Lauf $i',
          ),
          nowUtcUs: now.microsecondsSinceEpoch,
        );
      }
      s.today.invalidate(_jan);
      final before = s.today.of(_jan, now: now).decision;
      expect(before.prescribedWorkout, isNull);
      expect(before.actionType, CoachingActionType.restDay);
      // Three options: easy double poling on the Ercolina is one now
      // (XC-ERCOLINA-3), and the test wants the bike.
      final options = s.today.alternatives(_jan, today, now: now, count: 3);
      expect(options, isNotEmpty);
      final cycling = options
          .where((o) => o.prescribedWorkout!.modality == XcModality.cycling)
          .firstOrNull;
      expect(cycling, isNotNull);
      s.chooseModality(_jan, today, XcModality.cycling);
      final after = s.today.of(_jan, now: now).decision;
      expect(after.prescribedWorkout?.modality, XcModality.cycling);
      expect(
        s.today.week(_jan, now: now).first.prescription?.modality,
        XcModality.cycling,
      );
      s.chooseModality(_jan, today, null);
      expect(s.today.of(_jan, now: now).decision.prescribedWorkout, isNull);
    });

    test('a rest day of the availability, today and in the outlook', () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      noRamp(s);
      final restWeekday = today.addDays(2);
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var weekday = 1; weekday <= 7; weekday++)
            WeekdayAvailability(
              weekday: weekday,
              minutes: 90,
              restDay:
                  weekday == now.weekday ||
                  weekday == now.add(const Duration(days: 2)).weekday,
              modalities: {
                TrainingModality.bikeIndoor,
                TrainingModality.running,
              },
            ),
        ]),
        organizationId: organization,
        athleteId: _jan,
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
      expect(s.today.of(_jan, now: now).decision.prescribedWorkout, isNull);
      for (final d in [today, restWeekday]) {
        final options = s.today.alternatives(_jan, d, now: now);
        expect(options, isNotEmpty, reason: d.key);
        s.chooseModality(_jan, d, XcModality.cycling);
      }
      expect(
        s.today.of(_jan, now: now).decision.prescribedWorkout?.modality,
        XcModality.cycling,
      );
      final week = s.today.week(_jan, now: now);
      for (final d in [today, restWeekday]) {
        expect(
          week.firstWhere((p) => p.day == d).prescription?.modality,
          XcModality.cycling,
          reason: d.key,
        );
      }
    });
  });

  test('with a wish for classic, snow days are mostly classic', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    noRamp(s);
    snowWeekends(s);
    s.platform.setAppState(
      key: 'xc.pref.$_jan.classic',
      value: '1',
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    // Diagnostiktage laufen in der Zieldisziplin; der Wunsch gilt dem Training.
    final snow = [
      for (final d in week.skip(1))
        if (_weekday(d.day) >= 6 &&
            !(d.prescription?.isAssessmentWorkout ?? false))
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

  group('XC-LIMIT-1: Rolle standardmäßig höchstens 90 min', () {
    CoachStore cyclist({bool outdoor = false}) {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var weekday = 1; weekday <= 7; weekday++)
            WeekdayAvailability(
              weekday: weekday,
              minutes: 240,
              modalities: {
                outdoor
                    ? TrainingModality.bikeOutdoor
                    : TrainingModality.bikeIndoor,
              },
            ),
        ]),
        organizationId: organization,
        athleteId: _jan,
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      return s;
    }

    int? cap(CoachStore s) =>
        s.today.of(_jan, now: now).availability.minuteCaps[XcModality.cycling];

    test('ohne eigene Einstellung gilt die Grenze, Wochenplan hält sie', () {
      final s = cyclist();
      expect(cap(s), 90);
      for (final d in s.today.week(_jan, now: now, days: 14)) {
        if (d.prescription?.modality == XcModality.cycling) {
          expect(d.minutes, lessThanOrEqualTo(90), reason: d.day.key);
        }
      }
    });

    test('draußen Rad fahren ist nicht begrenzt', () {
      expect(cap(cyclist(outdoor: true)), isNull);
    });

    test('eine persönliche Regel ändert die Grenze', () {
      final s = cyclist();
      s.rules.save(
        _jan,
        const PersonalRuleSet([
          PersonalTrainingRule(
            id: 'bike-min',
            kind: PersonalRuleKind.minDuration,
            sport: RuleSportScope.cycling,
            minutes: 120,
          ),
        ]),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
      expect(cap(s), 120);
      s.rules.save(
        _jan,
        const PersonalRuleSet([
          PersonalTrainingRule(
            id: 'bike-max',
            kind: PersonalRuleKind.maxDuration,
            sport: RuleSportScope.cycling,
            minutes: 75,
          ),
        ]),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
      // XC-GATE-3: the rule is the cap of the sport, so the stretch to the
      // day's share cannot lengthen the ride again.
      expect(cap(s), 75, reason: 'die Höchstdauer-Regel ist die Grenze');
      for (final d in s.today.week(_jan, now: now, days: 7)) {
        if (d.prescription?.modality == XcModality.cycling) {
          expect(d.minutes, lessThanOrEqualTo(75), reason: d.day.key);
        }
      }
    });

    test('Regel «Rolle höchstens 60 min» gilt drinnen, nicht draußen', () {
      for (final outdoor in [false, true]) {
        final s = cyclist(outdoor: outdoor);
        s.rules.save(
          _jan,
          const PersonalRuleSet([
            PersonalTrainingRule(
              id: 'rolle-max',
              kind: PersonalRuleKind.maxDuration,
              sport: RuleSportScope.indoorCycling,
              minutes: 60,
            ),
          ]),
          nowUtcUs: now.microsecondsSinceEpoch,
        );
        s.today.invalidate(_jan);
        final rides = [
          for (final d in s.today.week(_jan, now: now, days: 7))
            if (d.prescription?.modality == XcModality.cycling) d,
        ];
        expect(rides, isNotEmpty);
        if (outdoor) {
          // Draußen gilt weder die Regel noch die Standardgrenze.
          expect(cap(s), isNull);
          for (final d in rides) {
            expect(
              d.decision?.backwardTrace['Persönliche Regeln'],
              isNull,
              reason: d.day.key,
            );
          }
        } else {
          for (final d in rides) {
            expect(d.minutes, lessThanOrEqualTo(60), reason: d.day.key);
          }
        }
      }
    });

    test('ein gespeicherter Wert hat Vorrang', () {
      final s = cyclist();
      s.platform.setAppState(
        key: 'xc.limit.$_jan.cyclingMinutes',
        value: '60',
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
      expect(cap(s), 60);
    });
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

  // Echte Einheiten in der Wochenplanung. Die Art einer absolvierten Einheit
  // ist aus den Daten nicht bestimmbar; gezählt wird nur ihre gemessene
  // Intensität (HF/Leistung) in der Abstandsregel für intensive Einheiten.
  void openAvailability(CoachStore s) => s.goals.saveAvailability(
    WeeklyAvailability([
      for (var weekday = 1; weekday <= 7; weekday++)
        WeekdayAvailability(
          weekday: weekday,
          minutes: 60,
          modalities: {
            TrainingModality.ercolina,
            TrainingModality.running,
            TrainingModality.bikeIndoor,
          },
        ),
    ]),
    organizationId: organization,
    athleteId: _jan,
    nowUtcUs: now.microsecondsSinceEpoch,
  );

  NormalizedSession real(
    String id,
    DateTime start,
    int minutes,
    XcModality modality, {
    NormalizedSessionSource source = NormalizedSessionSource.manual,
    double? hr,
    double? rpe,
    String? title,
    Map<String, int> zones = const {},
  }) => NormalizedSession(
    id: id,
    athleteId: _jan,
    source: source,
    sourceId: id,
    startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
    durationSeconds: minutes * 60,
    movingTimeSeconds: minutes * 60,
    modality: modality,
    isIndoor: true,
    title: title ?? id,
    internalMetrics: SessionInternalMetrics(
      averageHeartRateBpm: hr,
      peakHeartRateBpm: hr == null ? null : (hr + 12).round(),
      rpe: rpe,
      timeInHrZonesSeconds: zones,
    ),
  );

  // Hartes Intervalltraining: 20 min in Zone 5 bei HFmax 190.
  const hardZones = {'z3': 600, 'z4': 600, 'z5': 1200};

  CoachStore withHistory() {
    final s = store(raceInDays: 65);
    openAvailability(s);
    s.platform.recordAttribute(
      id: 'hfmax',
      athleteId: _jan,
      attribute: AthleteAttribute.maxHeartRateBpm,
      value: 190,
      unit: 'bpm',
      effectiveFromUtcUs: DateTime(2026, 1, 1).microsecondsSinceEpoch,
      recordedAtUtcUs: now.microsecondsSinceEpoch,
    );
    for (var i = 3; i <= 60; i += 3) {
      for (final m in [XcModality.ercolinaDoublePoling, XcModality.running]) {
        s.storage.saveNormalizedSession(
          real(
            'h$i${m.key}',
            DateTime(2026, 11, 26 - i, m == XcModality.running ? 7 : 18),
            40,
            m,
            hr: 135,
          ),
          nowUtcUs: now.microsecondsSinceEpoch,
        );
      }
    }
    return s;
  }

  bool measuredBlock(CoachDay d) =>
      d.decision?.rejectedAlternatives.any(
        (r) => r.reason.contains('tatsächlich intensiv'),
      ) ??
      false;

  test(
    'easy real training today does not block a targeted session tomorrow',
    () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      // 90 min lockere Ercolina (HF 120) – Intensität gemessen, aber locker.
      s.storage.saveNormalizedSession(
        real(
          'easy',
          DateTime(2026, 11, 26, 6),
          90,
          XcModality.ercolinaDoublePoling,
          hr: 120,
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
      final week = s.today.week(_jan, now: now, days: 7);
      expect(week.first.doneMinutes, 90);
      expect(week.first.isIntense, isFalse);
      expect(measuredBlock(week[1]), isFalse);
      expect(measuredBlock(week[2]), isFalse);
    },
  );

  test('hard real training today blocks intense sessions for two days, '
      'regardless of the sport', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    // Harter Lauf heute; morgen wären Ercolina, Rad oder Lauf möglich.
    s.storage.saveNormalizedSession(
      real(
        'hard',
        DateTime(2026, 11, 26, 6),
        45,
        XcModality.running,
        hr: 172,
        zones: hardZones,
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 7);
    expect(week.first.isIntense, isTrue, reason: 'gemessen intensiv');
    for (final d in week.sublist(1, 3)) {
      expect(d.isIntense, isFalse, reason: d.day.key);
    }
    expect(measuredBlock(week[1]), isTrue);
  });

  test('hard real training yesterday blocks an intense session today', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    s.storage.saveNormalizedSession(
      real(
        'hardYesterday',
        DateTime(2026, 11, 25, 17),
        45,
        XcModality.ercolinaDoublePoling,
        hr: 172,
        zones: hardZones,
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final today = s.today.week(_jan, now: now, days: 1).first;
    expect(today.isIntense, isFalse);
    expect(measuredBlock(today), isTrue);
  });

  test('a hard session recorded twice counts once', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    final start = DateTime(2026, 11, 26, 6);
    s.storage.saveNormalizedSession(
      real(
        'dupGarmin',
        start,
        45,
        XcModality.running,
        source: NormalizedSessionSource.garmin,
        hr: 172,
        zones: hardZones,
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.storage.saveNormalizedSession(
      real(
        'dupManual',
        start.add(const Duration(seconds: 30)),
        45,
        XcModality.running,
        hr: 172,
        zones: hardZones,
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 7);
    expect(week.first.doneMinutes, 45, reason: 'parallele Aufzeichnung einmal');
    expect(week.first.isIntense, isTrue);
    // Ein intensiver Tag, nicht zwei: die Sieben-Tage-Grenze ist nicht erreicht.
    expect(
      week
          .sublist(1)
          .any(
            (d) => d.reason.contains(
              'Zwei intensive Einheiten in den letzten sieben Tagen',
            ),
          ),
      isFalse,
    );
  });

  test('real hard sessions count toward the seven-day limit', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    noRamp(s);
    for (final day in [22, 25]) {
      s.storage.saveNormalizedSession(
        real(
          'hard$day',
          DateTime(2026, 11, day, 7),
          45,
          XcModality.running,
          hr: 172,
          zones: hardZones,
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 3);
    // 22. und 25. sind gemessen intensiv: heute (26.) kein intensiver Reiz.
    expect(week.first.isIntense, isFalse);
    expect(
      week.first.decision!.rejectedAlternatives.any(
        (r) => r.reason.contains('tatsächlich'),
      ),
      isTrue,
    );
  });

  // Herkunft der Intensität: RPE-Intervalle lösen die vorsichtige
  // Abstandsregel aus, erscheinen aber nicht als sensorgemessen.
  String? measuredReason(CoachDay d) => d.decision?.rejectedAlternatives
      .map((r) => r.reason)
      .where((r) => r.contains('tatsächlich intensiv'))
      .firstOrNull;

  test(
    'RPE intervals without a sensor trigger spacing but are not sensor-measured',
    () {
      final s = withHistory();
      addTearDown(s.db.dispose);
      s.storage.saveNormalizedSession(
        real(
          'rpeHard',
          DateTime(2026, 11, 26, 6),
          45,
          XcModality.running,
          rpe: 9,
          title: 'Intervall 5x4',
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
      final week = s.today.week(_jan, now: now, days: 7);
      expect(week.first.isIntense, isTrue);
      expect(week.first.doneIntensitySources, {
        StimulusEvidenceSource.selfReport,
      });
      expect(week.first.reason, contains('nicht sensorgemessen'));
      final reason = measuredReason(week[1]);
      expect(reason, isNotNull, reason: 'vorsichtige Abstandsregel greift');
      expect(reason, contains('Selbstauskunft'));
      expect(reason, contains('nicht sensorgemessen'));
      expect(reason, isNot(contains('sensorgemessen:')));
      expect(week.sublist(1, 3).any((d) => d.isIntense), isFalse);
    },
  );

  test('sensor data are named as sensor-measured', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    s.storage.saveNormalizedSession(
      real(
        'hrHard',
        DateTime(2026, 11, 26, 6),
        45,
        XcModality.running,
        hr: 172,
        zones: hardZones,
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 7);
    expect(week.first.doneIntensitySources, {StimulusEvidenceSource.heartRate});
    final reason = measuredReason(week[1]);
    expect(reason, contains('sensorgemessen: Herzfrequenz'));
    expect(reason, isNot(contains('nicht sensorgemessen')));
  });

  test('no intensity evidence: an «Intervall» title alone is not intense', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    s.storage.saveNormalizedSession(
      real(
        'titleOnly',
        DateTime(2026, 11, 26, 6),
        45,
        XcModality.running,
        title: 'Intervall 5x4',
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 7);
    expect(week.first.doneMinutes, 45);
    expect(week.first.isIntense, isFalse);
    expect(measuredReason(week[1]), isNull);
    expect(measuredReason(week[2]), isNull);
  });

  test('duplicate recordings: one intense day, sensor copy kept', () {
    final s = withHistory();
    addTearDown(s.db.dispose);
    final start = DateTime(2026, 11, 26, 6);
    // Uhr mit HF und manueller Eintrag mit RPE derselben Einheit.
    s.storage.saveNormalizedSession(
      real(
        'dupWatch',
        start,
        45,
        XcModality.running,
        source: NormalizedSessionSource.garmin,
        hr: 172,
        zones: hardZones,
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.storage.saveNormalizedSession(
      real(
        'dupDiary',
        start.add(const Duration(seconds: 40)),
        45,
        XcModality.running,
        rpe: 9,
        title: 'Intervall 5x4',
      ),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 7);
    expect(week.first.doneMinutes, 45);
    // Die Dublettenbereinigung behält die Aufzeichnung der Uhr; der
    // RPE-Eintrag derselben Einheit zählt nicht zusätzlich.
    expect(week.first.doneIntensitySources, {StimulusEvidenceSource.heartRate});
    expect(measuredReason(week[1]), contains('sensorgemessen: Herzfrequenz'));
    expect(
      week
          .sublist(1)
          .any(
            (d) => d.reason.contains(
              'Zwei intensive Einheiten in den letzten sieben Tagen',
            ),
          ),
      isFalse,
      reason: 'ein Tag, nicht zwei',
    );
  });

  test(
    'an unknown ski threshold schedules one field step test on a snow day',
    () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      snowWeekends(s);
      // Enough history that the weekly limits leave the 90 min of a snow day
      // (the reference of XC-UMFANG-2 are the four weeks before the window).
      for (var i = 2; i <= 34; i++) {
        if (i % 7 == 3) continue;
        s.storage.saveNormalizedSession(
          real('base$i', DateTime(2026, 11, 26 - i, 7), 45, XcModality.running),
          nowUtcUs: now.microsecondsSinceEpoch,
        );
      }
      s.today.invalidate(_jan);
      final week = s.today.week(_jan, now: now, days: 14);
      final tests = [
        for (var i = 0; i < week.length; i++)
          if (_stepTest(week[i].prescription)) i,
      ];
      expect(
        tests,
        hasLength(1),
        reason: [
          for (final d in week)
            '${d.day.key} ${d.minutes} ${d.title} :: ${d.reason}',
        ].join('\n'),
      );
      final i = tests.single;
      expect(i, greaterThan(0), reason: 'nicht heute');
      expect(
        _weekday(week[i].day),
        greaterThanOrEqualTo(6),
        reason: 'Schneetag',
      );
      expect(week[i].prescription!.modality, XcModality.skiSkating);
      expect(
        week[i].decision!.actionType,
        CoachingActionType.diagnosticSession,
      );
      expect(week[i].isIntense, isTrue);
      for (var j = i - 2; j <= i + 2; j++) {
        if (j == i || j < 0 || j >= week.length) continue;
        expect(
          week[j].isIntense,
          isFalse,
          reason: 'Abstand zu ${week[j].day.key}',
        );
      }
      // Im Plan steht nicht nur «Feldstufentest», sondern der ganze Ablauf.
      final planned = s.plan.days(_jan, now: now)[i];
      expect(planned.description, isNotNull);
      expect(planned.description!.missing, isEmpty);
      expect(planned.description!.isTest, isTrue);
      expect(planned.description!.test, contains('Gemessen'));
      expect(planned.description!.test, contains('Laktat'));
    },
  );

  // XC-SCHWELLE-1: without a lactate device the threshold test is the
  // 30-minute field test; a current ski field test needs no new test.
  List<CoachDay> stepWeek(CoachStore s) {
    snowWeekends(s);
    for (var i = 2; i <= 34; i++) {
      if (i % 7 == 3) continue;
      s.storage.saveNormalizedSession(
        real('base$i', DateTime(2026, 11, 26 - i, 7), 45, XcModality.running),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.today.invalidate(_jan);
    return s.today.week(_jan, now: now, days: 14);
  }

  test(
    'without a lactate device the field test without lactate is planned',
    () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      s.setLactateDevice(_jan, false);
      final week = stepWeek(s);
      final tests = [
        for (final d in week)
          if (_stepTest(d.prescription)) d,
      ];
      expect(tests, hasLength(1));
      final t = tests.single;
      expect(ThresholdFieldTest.isFieldTest(t.prescription), isTrue);
      expect(t.prescription!.modality, XcModality.skiSkating);
      expect(t.decision!.coachingReason, contains('ohne Laktatmessgerät'));
      final planned = s.plan.days(_jan, now: now)[week.indexOf(t)];
      expect(planned.description!.missing, isEmpty);
      expect(planned.description!.test, contains('letzten 20 min'));
    },
  );

  test('a current ski field test replaces the step test', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    s.saveFieldTest(
      _jan,
      ThresholdFieldResult(
        day: today.addDays(-10),
        sport: 'ski',
        lt2Hr: 170,
        lt1Hr: 153,
        lt1Basis: '90 % von LT2 (Trainingspraxis)',
      ),
    );
    expect(stepWeek(s).where((d) => _stepTest(d.prescription)), isEmpty);
    // Older than twelve weeks it no longer counts.
    s.deleteFieldTest(_jan, s.fieldTests(_jan).single);
    s.saveFieldTest(
      _jan,
      ThresholdFieldResult(
        day: today.addDays(-90),
        sport: 'ski',
        lt2Hr: 170,
        lt1Hr: 153,
        lt1Basis: '',
      ),
    );
    s.today.invalidate(_jan);
    expect(
      s.today
          .week(_jan, now: now, days: 14)
          .where((d) => _stepTest(d.prescription)),
      hasLength(1),
    );
  });

  test('no step test without training history', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    snowWeekends(s);
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    expect(week.where((d) => _stepTest(d.prescription)), isEmpty);
  });

  test('without snow no ski step test is planned', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: 90,
            modalities: {TrainingModality.running, TrainingModality.bikeIndoor},
          ),
      ]),
      organizationId: organization,
      athleteId: _jan,
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    expect(week.where((d) => _stepTest(d.prescription)), isEmpty);
  });

  // XC-UMFANG-2: Steigerungsgrenze aus dem echten Wochenschnitt.
  int sevenDays(List<CoachDay> w, int from) =>
      w.sublist(from, from + 7).fold(0, (a, d) => a + d.minutes);

  test(
    'volume grows at most 1.3 × the four-week average, capped by budget',
    () {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var weekday = 1; weekday <= 7; weekday++)
            WeekdayAvailability(
              weekday: weekday,
              minutes: 120,
              modalities: {
                TrainingModality.running,
                TrainingModality.bikeIndoor,
              },
            ),
        ]),
        organizationId: organization,
        athleteId: _jan,
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.setOwnWeeklyMinutes(_jan, 600);
      // Vier Wochen täglich 25 min = 175 min/Woche, alle Tage bekannt.
      for (var d = 1; d <= 28; d++) {
        s.storage.saveNormalizedSession(
          real(
            'v$d',
            DateTime(2026, 11, 26 - d, 7),
            25,
            XcModality.running,
            hr: 135,
          ),
          nowUtcUs: now.microsecondsSinceEpoch,
        );
      }
      s.today.invalidate(_jan);
      final status = s.today.volumeStatus(_jan, now: now);
      expect(status.historyKnown, isTrue);
      expect(status.chronicWeeklyMinutes, 175);
      expect(status.capMinutes, 228, reason: '1,3 × 175');
      final week = s.today.week(_jan, now: now, days: 14);
      for (var i = 0; i + 7 <= week.length; i++) {
        expect(
          sevenDays(week, i),
          lessThanOrEqualTo(600),
          reason: week[i].day.key,
        );
      }
      // Erste Woche innerhalb der Grenze (heute eingeschlossen, 15 min
      // Toleranz für die kürzeste Einheit); das Wachstum über Wochen prüft
      // der geschlossene Kreislauf (test/audit).
      expect(sevenDays(week, 0), lessThanOrEqualTo(228 + 15));
      // XC-PLAN-2: die Grenze trägt wenige sinnvolle Einheiten statt vieler
      // Mini-Einheiten – kein lockerer Platz unter 45 min (die Dosis der
      // Einheit selbst darf kürzer sein: 25-min-Läufe belegen noch keine
      // 45 min, XC-DOSIS).
      expect(
        sevenDays(week, 0),
        greaterThan(150),
        reason: [
          for (final d in week) "${d.day.key} ${d.slot} ${d.minutes}",
        ].join("\n"),
      );
      expect(
        week
            .where((d) => d.slot?.kind == SlotKind.easy && !d.slot!.locked)
            .every((d) => d.slot!.minutes >= 45),
        isTrue,
        reason: [for (final d in week) '${d.day.key} ${d.minutes}'].join(' '),
      );
      // Heute gilt dieselbe Regel wie für jeden geplanten Tag: nach 28 Tagen
      // am Stück ist heute Ruhetag (vorher nur im Ausblick).
      expect(week.first.title, 'Ruhetag');
      expect(week.first.reason, contains('sechs Trainingstagen'));
    },
  );

  test(
    'without history the cap starts at 150 min: unknown is not unlimited',
    () {
      // Audit 29.11.2026: before, unknown history meant no cap at all – a
      // beginner, old data or weeks without a watch got the full budget at
      // once, more than someone with known low training.
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      final status = s.today.volumeStatus(_jan, now: now);
      expect(status.historyKnown, isFalse);
      expect(status.capMinutes, CanonicalTodayService.progressionFloorMinutes);
    },
  );

  test('a lower own budget wins over the progression cap', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    for (var d = 1; d <= 28; d++) {
      s.storage.saveNormalizedSession(
        real(
          'b$d',
          DateTime(2026, 11, 26 - d, 7),
          60,
          XcModality.running,
          hr: 135,
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.setOwnWeeklyMinutes(_jan, 200);
    // Drei Wochen über dem Budget lösen sonst die Entlastungswoche aus
    // (eigener Test unten); hier geht es nur um Budget gegen Grenze.
    s.rules.save(
      _jan,
      s.rules
          .rulesOf(_jan)
          .withVolume(const VolumeSettings(deloadWeeks: false)),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    final status = s.today.volumeStatus(_jan, now: now);
    expect(status.capMinutes, 200);
  });

  group('persönliche Umfangsschalter', () {
    CoachStore steady({required int dailyMinutes, required int budget}) {
      final s = store(raceInDays: 65);
      addTearDown(s.db.dispose);
      for (var d = 1; d <= 28; d++) {
        s.storage.saveNormalizedSession(
          real(
            'u$d',
            DateTime(2026, 11, 26 - d, 7),
            dailyMinutes,
            XcModality.running,
            hr: 135,
          ),
          nowUtcUs: now.microsecondsSinceEpoch,
        );
      }
      s.setOwnWeeklyMinutes(_jan, budget);
      return s;
    }

    void setVolume(CoachStore s, VolumeSettings v) {
      s.rules.save(
        _jan,
        s.rules.rulesOf(_jan).withVolume(v),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      s.today.invalidate(_jan);
    }

    test('Steigerungsgrenze abgeschaltet: nur das eigene Budget gilt', () {
      final s = steady(dailyMinutes: 25, budget: 600);
      expect(s.today.volumeStatus(_jan, now: now).capMinutes, 228);
      setVolume(s, const VolumeSettings(autoRampUp: false));
      expect(s.today.volumeStatus(_jan, now: now).capMinutes, 600);
    });

    test('nach drei vollen Wochen eine Entlastungswoche mit 65 %', () {
      // Täglich 60 min = 420 min in jeder der drei Wochen vor dieser.
      final s = steady(dailyMinutes: 60, budget: 420);
      expect(s.today.volumeStatus(_jan, now: now).capMinutes, 273);
      final week = s.today.week(_jan, now: now);
      // Bis Sonntag ist Entlastungswoche; die Begründung nennt sie.
      expect(
        week.any((d) => d.reason.contains('Entlastungswoche')),
        isTrue,
        reason: [
          for (final d in week) '${d.day.key} ${d.minutes} ${d.reason}',
        ].join('\n'),
      );
      setVolume(s, const VolumeSettings(deloadWeeks: false));
      expect(s.today.volumeStatus(_jan, now: now).capMinutes, 420);
    });
  });

  test('training recorded today replaces today\'s plan in the outlook', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    noRamp(s);
    s.setOwnWeeklyMinutes(_jan, 300);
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
    // XC-PLAN-2: the budget holds per calendar week (Thursday to Sunday
    // here); the real 180 minutes count, not the planned session of today.
    int restOfWeek(List<CoachDay> w) => w
        .skip(1)
        .where((d) => d.day.weekStart == today.weekStart)
        .fold(0, (a, d) => a + d.minutes);
    expect(180 + restOfWeek(after), lessThanOrEqualTo(300 + 15));
    expect(restOfWeek(after), lessThanOrEqualTo(restOfWeek(planned)));
  });

  // XC-SKI-AUTO: ski on a long day whose weekday names no ski sport, after
  // recent snow days, and the reason says why and how to switch it off.
  test('ski on a day without ski in the week says why', () {
    final s = store(raceInDays: 65);
    addTearDown(s.db.dispose);
    noRamp(s);
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: weekday == 5 ? 150 : (weekday >= 6 ? 180 : 45),
            modalities: {
              TrainingModality.running,
              TrainingModality.bikeIndoor,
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
    for (var i = 2; i <= 34; i++) {
      s.storage.saveNormalizedSession(
        real(
          'b$i',
          DateTime(2026, 11, 26 - i, 7),
          i % 7 == 0 ? 120 : 45,
          i % 7 == 0 ? XcModality.skiSkating : XcModality.running,
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    s.today.invalidate(_jan);
    final week = s.today.week(_jan, now: now, days: 14);
    bool snow(CoachDay d) => const {
      XcModality.skiSkating,
      XcModality.skiClassic,
    }.contains(d.prescription?.modality);
    final friday = [
      for (final d in week)
        if (_weekday(d.day) == 5 && snow(d)) d,
    ];
    expect(
      friday,
      isNotEmpty,
      reason: [for (final d in week) '${d.day.key} ${d.title}'].join('\n'),
    );
    for (final d in friday) {
      expect(d.reason, contains('keinen Ski nennt'));
      expect(d.reason, contains('Regeln aus'));
    }
    for (final d in week) {
      if (_weekday(d.day) >= 6) {
        expect(d.reason, isNot(contains('keinen Ski nennt')));
      }
    }
  });
}

int _weekday(CalendarDay d) => DateTime(d.year, d.month, d.day).weekday;

/// A field step test; the control test (XC-KONTROLLE-1) is a test too, but
/// an easy one with its own rhythm.
bool _stepTest(WorkoutPrescription? p) =>
    (p?.isAssessmentWorkout ?? false) && !ControlTest.isControlTest(p);
