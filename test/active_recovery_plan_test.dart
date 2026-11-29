import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/active_recovery_service.dart';
import 'package:xc_coach/app/coach_plan_service.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/coach_decision.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/training/active_recovery.dart';
import 'package:xc_coach/workout_engine/workout_library.dart';
import 'package:xc_coach/ui/plan/plan_view_model.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/plan_days_view.dart';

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
      session: recoverySessionById('recovery-mobility')!,
      reason: 'Nach der intensiven Einheit.',
    );
    final training = service.planBlueprint(
      athleteId: athlete,
      day: today,
      sport: 'langlauf',
      blueprint: workoutLibrary.first,
    );

    final stored = store.plans.byId(stretch.id)!;
    expect(stored.sport, 'mobility');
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
      session: recoverySessionById('recovery-stability-static')!,
    );
    store.today.invalidate(athlete);
    expect(store.today.of(athlete).plannedWorkout, isNull);
  });

  test('Erledigt ohne Aufzeichnung, mit Entscheidung', () {
    final day = CalendarDay.ofLocal(DateTime.now());
    final roll = service.planRecovery(
      athleteId: athlete,
      day: day,
      session: recoverySessionById('recovery-mobility')!,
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

  testWidgets('Plan-Tab zeigt Stabi und Mobilisation als eigene Einheiten', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final today = CalendarDay.ofLocal(DateTime.now());
    final stabi = recoverySessionById('recovery-stability-static')!;
    CalendarDay? plannedOn;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CoachPlanView(
            store: store,
            athlete: athlete,
            name: 'Karina',
            day: today,
            onSchedule: (_) {},
            onCalendar: () {},
            recovery: {
              today: [
                RecoveryUnitView(session: stabi, reason: 'Lockerer Tag.'),
              ],
            },
            onPlanRecovery: (d, _) => plannedOn = d,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Stabi · Stabi statisch'), findsOneWidget);
    await tester.tap(find.text('Einplanen'));
    expect(plannedOn, today);
  });
}
