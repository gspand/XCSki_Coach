import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/active_recovery_service.dart';
import 'package:xc_coach/app/coach_plan_service.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/coach_decision.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';
import 'package:xc_coach/training/active_recovery.dart';
import 'package:xc_coach/training/active_recovery_planner.dart';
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

  test('neue Profile bekommen Stabi und Mobilisation, auch am Sonntag', () {
    // Sonntag: von der laufenden Woche ist nur ein Tag übrig. Früher kamen
    // die Vorschläge nur für diese Woche, die nächste blieb leer.
    final sunday = DateTime(2026, 11, 29, 8);
    final today = CalendarDay.ofLocal(sunday);
    for (final a in store.athletes) {
      final plan = store.plan.days(a.id, now: sunday);
      final suggestions = horizonRecoverySuggestions(
        today: today,
        workouts: const [],
        days: plan.length,
        loads: {
          for (final p in plan)
            p.day: recoveryLoadOf(
              rest: p.isRest,
              race: false,
              intense: p.intense,
              minutes: p.minutes,
            ),
        },
      );
      final nextWeek = suggestions.where(
        (s) =>
            !s.day.isBefore(today.addDays(1)) &&
            s.day.isBefore(today.addDays(8)),
      );
      // Ohne Rennen zweimal Maximalkraft; sie zählt als Stabi (3 gesamt).
      expect(
        nextWeek.where((s) => s.kind == RecoveryKind.strength),
        hasLength(2),
        reason: a.id,
      );
      expect(
        nextWeek.where((s) => s.kind == RecoveryKind.stability),
        hasLength(1),
        reason: a.id,
      );
      expect(
        nextWeek.where((s) => s.kind == RecoveryKind.mobility),
        hasLength(2),
        reason: a.id,
      );
      for (final s in suggestions) {
        expect(s.day.isBefore(today), isFalse);
        expect(s.day.isBefore(today.addDays(plan.length)), isTrue);
        expect(s.session.exercises, isNotEmpty);
      }
    }
  });

  test('persönliche Häufigkeit: 1× Stabi und 2× Mobilisation', () {
    final today = CalendarDay(2026, 11, 30);
    for (final (stability, mobility) in [(1, 2), (0, 4), (4, 0)]) {
      final suggestions = horizonRecoverySuggestions(
        today: today,
        workouts: const [],
        days: 7,
        frequency: RecoveryFrequency(
          stabilityPerWeek: stability,
          mobilityPerWeek: mobility,
          strength: false,
        ),
      );
      expect(
        suggestions.where((s) => s.kind == RecoveryKind.stability),
        hasLength(stability),
      );
      expect(
        suggestions.where((s) => s.kind == RecoveryKind.mobility),
        hasLength(mobility),
      );
      // Ohne Kraftraum keine Maximalkraft.
      expect(
        suggestions.where((s) => s.kind == RecoveryKind.strength),
        isEmpty,
      );
    }
    // Nur nächste Woche anders, danach wieder dauerhaft.
    final f = RecoveryFrequency(
      stabilityPerWeek: 1,
      mobilityPerWeek: 2,
      strength: false,
      weekOverride: RecoveryWeekOverride(
        weekStart: today.addDays(7),
        stability: 3,
        mobility: 0,
      ),
    );
    final two = horizonRecoverySuggestions(
      today: today,
      workouts: const [],
      frequency: f,
    );
    int count(int week, RecoveryKind kind) => two
        .where(
          (s) =>
              s.kind == kind &&
              !s.day.isBefore(today.addDays(7 * week)) &&
              s.day.isBefore(today.addDays(7 * week + 7)),
        )
        .length;
    expect(count(0, RecoveryKind.stability), 1);
    expect(count(0, RecoveryKind.mobility), 2);
    expect(count(1, RecoveryKind.stability), 3);
    expect(count(1, RecoveryKind.mobility), 0);
    final decoded = PersonalRuleSet.decode(
      PersonalRuleSet.empty.withRecovery(f).encode(),
    ).recovery;
    expect(decoded.toJson(), f.toJson());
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
