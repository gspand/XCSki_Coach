import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/coach_decision.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_plan.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _jan = 'own-athlete';
const _karina = 'karina-puercher';

void main() {
  final now = DateTime(2026, 11, 27, 8);
  final today = CalendarDay.ofLocal(now);
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('coach-plan'));
  tearDown(() => dir.deleteSync(recursive: true));

  CoachStore open({bool create = true}) {
    final s = CoachStore(GiuliaDatabase.open('${dir.path}/plan.db'));
    if (create) s.createProfiles();
    return s;
  }

  void goal(CoachStore s) => s.goals.saveGoal(
    TrainingGoal(
      name: 'Steiralauf',
      day: today.addDays(64),
      modality: TrainingModality.skiSkating,
      distanceKm: 50,
      targetSeconds: 8100,
    ),
    id: 'goal',
    organizationId: organization,
    athleteId: _jan,
    nowUtcUs: now.microsecondsSinceEpoch,
  );

  test('the coach stores a 14-day plan that survives a restart', () {
    final s = open();
    goal(s);
    final plan = s.plan.days(_jan, now: now);
    expect(plan, hasLength(14));
    expect(
      [for (final d in plan) d.day],
      [for (var i = 0; i < 14; i++) today.addDays(i)],
    );
    expect(plan.where((d) => d.isUnplanned), isEmpty);
    expect(plan.where((d) => d.isRest), isNotEmpty);
    for (final d in plan.where((d) => d.isRest)) {
      expect(d.minutes, 0);
      expect(d.title, 'Ruhetag');
    }
    for (final d in plan.where((d) => d.kind == PlanDayKind.training)) {
      expect(d.minutes, greaterThan(0));
      expect(d.intensity, isNotNull);
    }
    final titles = {for (final d in plan) d.title};
    // Without any history the coach plans no hard stimulus (no basis), so
    // easy days and rest days alternate; still not 14 copies of today.
    expect(titles.length, greaterThanOrEqualTo(2), reason: 'no 14 copies of today');
    expect(plan.where((d) => d.isRest), isNotEmpty);
    expect(
      s.today.week(_jan, now: now, days: 14).where((d) => d.isIntense),
      isEmpty,
      reason: 'no hard session without data',
    );
    final decision = s.today.of(_jan, now: now).decision;
    expect(
      plan.first.minutes,
      decision.prescribedWorkout?.totalDurationMinutes ?? 0,
    );
    s.db.dispose();

    final reopened = open(create: false);
    addTearDown(reopened.db.dispose);
    final again = reopened.plan.days(_jan, now: now);
    expect(
      [for (final d in again) (d.title, d.minutes, d.revision)],
      [for (final d in plan) (d.title, d.minutes, d.revision)],
    );
    expect(reopened.plan.days(_karina, now: now).first.computedFor, today);
    expect(
      reopened.plan.days(_karina, now: now).map((d) => d.title),
      isNot(contains('Steiralauf')),
    );
  });

  test('a change creates a traceable revision', () {
    final s = open();
    addTearDown(s.db.dispose);
    goal(s);
    final before = s.plan.days(_jan, now: now);
    final day = today.addDays(3);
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
    s.today.invalidate(_jan);
    final after = s.plan.days(_jan, now: now);
    expect(after[3].title, 'Ercolina Technik');
    expect(after[3].fixed, isTrue);
    expect(after[3].revision, before[3].revision + 1);
    expect(after[3].changeNote, contains('Vorher: ${before[3].title}'));
    expect(s.plan.history(_jan, day), hasLength(2));
  });
}
