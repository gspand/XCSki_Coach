import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/active_recovery_service.dart';
import 'package:xc_coach/app/coach_plan_service.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/coach_decision.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/training/active_recovery.dart';
import 'package:xc_coach/workout_engine/workout_library.dart';
import 'package:xc_ski_coach/coach_store.dart';

void main() {
  late CoachStore store;
  late CoachPlanService service;
  const athlete = 'karina-puercher';
  setUp(() {
    store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    service = CoachPlanService(
      repository: store.plans,
      organizationId: organization,
      userId: owner,
    );
  });
  tearDown(() => store.db.dispose());

  test('Regeneration steht im Plan neben der Einheit, nie an ihrer Stelle', () {
    final today = CalendarDay.ofLocal(DateTime.now());
    final stretch = service.planRecovery(
      athleteId: athlete,
      day: today,
      session: recoverySessionById('recovery-stretch-short')!,
      reason: 'Nach der intensiven Einheit.',
    );
    final training = service.planBlueprint(
      athleteId: athlete,
      day: today,
      sport: 'langlauf',
      blueprint: workoutLibrary.first,
    );

    final stored = store.plans.byId(stretch.id)!;
    expect(stored.sport, 'stretching');
    expect(stored.isActiveRecovery, isTrue);
    expect(stored.recoverySession!.exercises, isNotEmpty);
    expect(
      stored.structure,
      hasLength(stored.recoverySession!.exercises.length),
    );

    store.today.invalidate(athlete);
    expect(store.today.of(athlete).plannedWorkout?.id, training.id);

    final decision = store.plans.decisionsOf(athlete).last;
    expect(decision.type, CoachDecisionType.planned);
    expect(decision.reason, contains('Vorschlag übernommen'));
  });

  test('allein geplante Regeneration wird nicht zur Tageseinheit', () {
    final today = CalendarDay.ofLocal(DateTime.now());
    service.planRecovery(
      athleteId: athlete,
      day: today,
      session: recoverySessionById('recovery-stability-core')!,
    );
    store.today.invalidate(athlete);
    expect(store.today.of(athlete).plannedWorkout, isNull);
  });

  test('Erledigt ohne Aufzeichnung, mit Entscheidung', () {
    final day = CalendarDay.ofLocal(DateTime.now());
    final roll = service.planRecovery(
      athleteId: athlete,
      day: day,
      session: recoverySessionById('recovery-roll-long')!,
    );
    service.markDone(roll);
    expect(store.plans.byId(roll.id)!.status, PlannedWorkoutStatus.completed);
    expect(
      store.plans.decisionsOf(athlete).first.type,
      CoachDecisionType.markedDone,
    );
    expect(
      () => service.markDone(store.plans.byId(roll.id)!),
      throwsStateError,
    );
  });

  test('Wochenvorschläge berücksichtigen bereits geplante Einheiten', () {
    final today = CalendarDay.ofLocal(DateTime.now());
    final before = weekRecoverySuggestions(
      today: today,
      weekWorkouts: const [],
    );
    final first = before.first;
    service.planRecovery(
      athleteId: athlete,
      day: first.day,
      session: first.session,
      reason: first.reason,
    );
    final after = weekRecoverySuggestions(
      today: today,
      weekWorkouts: store.plans
          .planOf(
            athlete,
            from: today.weekStart,
            to: today.weekStart.addDays(6),
          )
          .workouts,
    );
    expect(after.where((s) => s.day == first.day), isEmpty);
    expect(after.length, before.length - 1);
  });
}
