import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/training/active_recovery.dart';
import 'package:xc_coach/training/active_recovery_planner.dart';
import 'package:xc_coach/ui/plan/plan_screen.dart';
import 'package:xc_coach/ui/plan/plan_view_model.dart';
import 'package:xc_coach/ui/recovery/recovery_session_screen.dart';

// Montag, 30. November 2026.
const monday = CalendarDay(2026, 11, 30);

RecoveryDayInput day(
  int offset,
  RecoveryDayLoad load, {
  Set<RecoveryKind> planned = const {},
}) =>
    RecoveryDayInput(day: monday.addDays(offset), load: load, planned: planned);

PlannedWorkout workout(
  int offset, {
  String sport = 'langlauf',
  int minutes = 60,
  String? intensity = 'base',
  String? blueprintId,
  PlannedWorkoutStatus status = PlannedWorkoutStatus.planned,
  List<PlannedStep> structure = const [],
}) => PlannedWorkout(
  id: 'w$offset-$sport',
  organizationId: 'org',
  athleteId: 'a',
  day: monday.addDays(offset),
  sport: sport,
  goal: 'Ziel $sport',
  durationSeconds: minutes * 60,
  intensity: intensity,
  blueprintId: blueprintId,
  structure: structure,
  status: status,
  createdAtUtcUs: offset,
  updatedAtUtcUs: offset,
);

/// Mo hart, Di locker, Mi locker, Do hart, Fr Ruhetag, Sa lang, So locker.
final typicalWeek = [
  day(0, RecoveryDayLoad.hard),
  day(1, RecoveryDayLoad.easy),
  day(2, RecoveryDayLoad.easy),
  day(3, RecoveryDayLoad.hard),
  day(4, RecoveryDayLoad.rest),
  day(5, RecoveryDayLoad.long),
  day(6, RecoveryDayLoad.easy),
];

Map<RecoveryKind, List<int>> byKind(List<RecoverySuggestion> suggestions) => {
  for (final kind in RecoveryKind.values)
    kind: [
      for (final s in suggestions)
        if (s.kind == kind) monday.daysUntil(s.day),
    ],
};

void main() {
  group('Katalog', () {
    test('Stabi statisch, dynamisch und Ganzkörper, eine Mobilisation', () {
      expect(recoverySessionsOf(RecoveryKind.stability).map((s) => s.id), [
        'recovery-stability-static',
        'recovery-stability-dynamic',
        'recovery-stability-full',
      ]);
      expect(recoverySessionsOf(RecoveryKind.mobility).map((s) => s.id), [
        'recovery-mobility',
      ]);
    });

    test('Maximalkraft: schwere Grundübungen wie in den Langlaufstudien', () {
      final s = recoverySessionById('recovery-strength')!;
      expect(s.kind, RecoveryKind.strength);
      expect(s.evidenceClaimIds, containsAll(['C-XC09', 'C-XC10', 'C-XC14']));
      final heavy = [
        for (final e in s.exercises)
          if (e.reps != null && e.reps! <= 6 && e.restSeconds >= 120) e.id,
      ];
      expect(
        heavy,
        containsAll([
          'str-half-squat',
          'str-lat-pulldown',
          'str-double-pole-cable',
          'str-triceps-press',
        ]),
      );
      // Einstieg und Steigerung stehen in der Anleitung.
      expect(s.guidance, contains('10 saubere Wiederholungen'));
      expect(s.guidance, contains('2,5–5 kg'));
      expect(s.evidence, contains('Trainingspraxis'));
    });

    test('Stabi entspricht der Dosis der Langlaufstudie (etwa 15 min)', () {
      for (final s in recoverySessionsOf(RecoveryKind.stability)) {
        expect(s.minutes, inInclusiveRange(13, 17), reason: s.id);
      }
    });

    test('jede Einheit nennt Belege aus dem Forschungsregister', () {
      final claims =
          (jsonDecode(
                    File('../../docs/evidence/claims.json').readAsStringSync(),
                  )
                  as Map<String, Object?>)['claims']
              as List;
      final ids = {for (final c in claims) (c as Map)['id']};
      for (final s in activeRecoveryCatalogue) {
        expect(s.evidence, isNotEmpty);
        expect(s.evidenceClaimIds, isNotEmpty);
        expect(ids, containsAll(s.evidenceClaimIds), reason: s.id);
      }
      // Ehrlich: Mobilisation verspricht keine schnellere Erholung.
      final mobility = recoverySessionById('recovery-mobility')!;
      expect(mobility.purpose, contains('Keine'));
      expect(mobility.evidenceClaimIds, contains('C-RG07'));
    });

    test('jede Einheit enthält eine Übung für den unteren Rücken', () {
      for (final session in activeRecoveryCatalogue) {
        expect(
          session.exercises.where((e) => e.focus.contains('Unterer Rücken')),
          isNotEmpty,
          reason: session.id,
        );
      }
      // Den unteren Rücken nicht direkt rollen.
      final mobility = activeRecoveryCatalogue.firstWhere(
        (s) => s.kind == RecoveryKind.mobility,
      );
      expect(
        mobility.exercises.where(
          (e) => e.id.startsWith('roll-') && e.focus.contains('Unterer Rücken'),
        ),
        isEmpty,
      );
    });

    test('IDs sind eindeutig, Übungen vollständig und Dauern plausibel', () {
      final ids = activeRecoveryCatalogue.map((s) => s.id).toList();
      expect(ids.toSet(), hasLength(ids.length));
      for (final session in activeRecoveryCatalogue) {
        expect(session.exercises.length, greaterThanOrEqualTo(5));
        expect(
          session.minutes,
          session.kind == RecoveryKind.strength
              ? inInclusiveRange(40, 60)
              : inInclusiveRange(8, 35),
          reason: session.id,
        );
        final exerciseIds = session.exercises.map((e) => e.id).toList();
        expect(exerciseIds.toSet(), hasLength(exerciseIds.length));
        for (final e in session.exercises) {
          expect(e.name, isNotEmpty);
          expect(e.focus, isNotEmpty);
          expect(e.instructions.length, greaterThan(40), reason: e.id);
        }
        expect(session.plannedSteps, hasLength(session.exercises.length));
        expect(
          session.plannedSteps.fold<int>(0, (sum, s) => sum + s.seconds),
          session.durationSeconds,
        );
        expect(recoverySessionById(session.id), same(session));
      }
    });

    test('Dosierung und Zeitschätzung', () {
      const hold = RecoveryExercise(
        id: 'x',
        name: 'x',
        focus: 'x',
        instructions: 'x',
        sets: 2,
        holdSeconds: 30,
        perSide: true,
        restSeconds: 15,
      );
      expect(hold.dose, '2 × 30 s je Seite');
      // 2 Sätze × 30 s × 2 Seiten + 1 Pause + Umbau.
      expect(hold.estimatedSeconds, 120 + 15 + 20);
      const reps = RecoveryExercise(
        id: 'y',
        name: 'y',
        focus: 'y',
        instructions: 'y',
        sets: 3,
        reps: 12,
        restSeconds: 30,
      );
      expect(reps.dose, '3 × 12 Wdh.');
      expect(reps.estimatedSeconds, 3 * 12 * 3 + 2 * 30 + 20);
    });

    test('Sportart erkennt Regeneration und nur sie', () {
      expect(RecoveryKind.ofSport('stability'), RecoveryKind.stability);
      expect(RecoveryKind.ofSport(' Mobility'), RecoveryKind.mobility);
      expect(RecoveryKind.ofSport('stretching'), isNull);
      expect(isActiveRecoverySport('langlauf'), isFalse);
      expect(isActiveRecoverySport('ercolina'), isFalse);
      expect(workout(0, sport: 'mobility').isActiveRecovery, isTrue);
    });
  });

  group('Wochenplaner', () {
    const planner = ActiveRecoveryPlanner();

    test('verteilt eine typische Woche nach den Regeln', () {
      final s = planner.suggest(week: typicalWeek, today: monday);
      final kinds = byKind(s);
      expect(kinds[RecoveryKind.stability], hasLength(3));
      expect(kinds[RecoveryKind.mobility], hasLength(2));
      // Höchstens eine Einheit pro Tag.
      expect(s.map((x) => x.day).toSet(), hasLength(s.length));
      // Mobilisation am Tag nach der harten Einheit, nie an harten Tagen.
      expect(kinds[RecoveryKind.mobility], contains(1));
      for (final d in kinds[RecoveryKind.mobility]!) {
        expect(typicalWeek[d].load, isNot(RecoveryDayLoad.hard));
      }
      for (final x in s) {
        expect(x.reason, isNotEmpty);
      }
    });

    test('Stabi nie an harten Tagen und mit einem Tag Abstand', () {
      final s = planner.suggest(week: typicalWeek, today: monday);
      final days = byKind(s)[RecoveryKind.stability]!;
      for (final d in days) {
        expect(
          typicalWeek[d].load,
          anyOf(RecoveryDayLoad.easy, RecoveryDayLoad.rest),
        );
      }
      for (var i = 1; i < days.length; i++) {
        expect(days[i] - days[i - 1], greaterThanOrEqualTo(2));
      }
      // Die drei Stabi-Einheiten der Reihe nach.
      final sessions = s
          .where((x) => x.kind == RecoveryKind.stability)
          .map((x) => x.session.id)
          .toSet();
      expect(sessions, {
        'recovery-stability-static',
        'recovery-stability-dynamic',
        'recovery-stability-full',
      });
    });

    test('kein Stabi am Wettkampftag oder davor, nichts am Wettkampftag', () {
      final week = [
        day(0, RecoveryDayLoad.easy),
        day(1, RecoveryDayLoad.hard),
        day(2, RecoveryDayLoad.easy),
        day(3, RecoveryDayLoad.easy),
        day(4, RecoveryDayLoad.easy),
        day(5, RecoveryDayLoad.race),
        day(6, RecoveryDayLoad.rest),
      ];
      final s = planner.suggest(week: week, today: monday);
      expect(s.where((x) => x.day == monday.addDays(5)), isEmpty);
      final stability = byKind(s)[RecoveryKind.stability]!;
      expect(stability, isNot(contains(4)));
      expect(stability, isNot(contains(5)));
      // Am Tag nach dem Wettkampf wird mobilisiert.
      expect(byKind(s)[RecoveryKind.mobility], contains(6));
    });

    test('schlägt für vergangene Tage nichts vor', () {
      final s = planner.suggest(week: typicalWeek, today: monday.addDays(3));
      expect(s.every((x) => !x.day.isBefore(monday.addDays(3))), isTrue);
    });

    test('bereits geplante Einheiten zählen aufs Soll und belegen den Tag', () {
      final week = [...typicalWeek];
      week[1] = day(1, RecoveryDayLoad.easy, planned: {RecoveryKind.stability});
      final s = planner.suggest(week: week, today: monday);
      final stability = byKind(s)[RecoveryKind.stability]!;
      expect(stability, hasLength(2));
      for (final d in stability) {
        expect((d - 1).abs(), greaterThanOrEqualTo(2));
      }
      // Dienstag ist mit einer Einheit voll.
      expect(s.where((x) => x.day == monday.addDays(1)), isEmpty);
      // Die zweite Stabi-Einheit der Woche ist die langlaufspezifische.
      expect(
        s.firstWhere((x) => x.kind == RecoveryKind.stability).session.id,
        'recovery-stability-dynamic',
      );
    });

    test('persönliche Regeln überschreiben die Vorgaben', () {
      final planner = ActiveRecoveryPlanner(
        policy: const ActiveRecoveryPolicy().copyWith(
          stabilityPerWeek: 2,
          mobilityPerWeek: 0,
        ),
      );
      final s = planner.suggest(week: typicalWeek, today: monday);
      expect(s.every((x) => x.kind == RecoveryKind.stability), isTrue);
      final days = byKind(s)[RecoveryKind.stability]!;
      expect(days, hasLength(2));
    });

    test('Maximalkraft: ruhige Tage, drei Tage Abstand, zählt als Stabi', () {
      final planner = ActiveRecoveryPlanner(
        policy: const ActiveRecoveryPolicy().copyWith(strengthPerWeek: 2),
      );
      final s = planner.suggest(week: typicalWeek, today: monday);
      final kinds = byKind(s);
      final strength = kinds[RecoveryKind.strength]!;
      expect(strength, hasLength(2));
      for (final d in strength) {
        expect(
          typicalWeek[d].load,
          anyOf(RecoveryDayLoad.easy, RecoveryDayLoad.rest),
        );
      }
      expect(strength[1] - strength[0], greaterThanOrEqualTo(3));
      // Drei Rumpfeinheiten: zwei Kraft, eine Stabi.
      expect(kinds[RecoveryKind.stability], hasLength(1));
      expect(kinds[RecoveryKind.mobility], hasLength(2));
      expect(s.map((x) => x.day).toSet(), hasLength(s.length));
    });

    test('Maximalkraft nach Phase: 2 / 1 / 0', () {
      // Rennen an einem Montag; gezählt wird ab Wochenbeginn.
      final race = monday.addDays(70);
      int weeksBefore(int weeks) => strengthPerWeekBefore(
        weekStart: race.addDays(-7 * weeks),
        raceDays: [race],
      );
      expect(strengthPerWeekBefore(weekStart: monday), 2);
      expect(weeksBefore(7), 2);
      expect(weeksBefore(6), 1);
      expect(weeksBefore(2), 1);
      expect(weeksBefore(1), 0);
      expect(weeksBefore(0), 0);
      // Nach dem Rennen zählt es nicht mehr.
      expect(
        strengthPerWeekBefore(weekStart: race.addDays(7), raceDays: [race]),
        2,
      );
    });

    test('ohne passenden Tag lieber weniger als falsch', () {
      final week = [for (var i = 0; i < 7; i++) day(i, RecoveryDayLoad.hard)];
      final s = planner.suggest(week: week, today: monday);
      expect(byKind(s)[RecoveryKind.stability], isEmpty);
    });
  });

  group('Woche aus dem Plan', () {
    test('ordnet Tage nach Plan, Verfügbarkeit und Wettkampf ein', () {
      final availability = WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: weekday == 5 ? 0 : 90,
            modalities: const {TrainingModality.skiSkating},
          ),
      ]);
      final week = recoveryWeekFromPlan(
        weekStart: monday,
        workouts: [
          workout(0, intensity: 'threshold'),
          workout(1, minutes: 150),
          workout(
            2,
            intensity: 'base',
            structure: const [
              PlannedStep(kind: 'work', seconds: 60, intensity: 'vo2'),
            ],
          ),
          workout(3, status: PlannedWorkoutStatus.skipped, intensity: 'vo2'),
          workout(
            3,
            sport: 'stability',
            intensity: 'recovery',
            blueprintId: 'recovery-stability-static',
          ),
        ],
        availability: availability,
        raceDays: {monday.addDays(6)},
        today: monday.addDays(5),
        todayLoad: RecoveryDayLoad.hard,
      );
      expect(week.map((d) => d.load).toList(), [
        RecoveryDayLoad.hard,
        RecoveryDayLoad.long,
        RecoveryDayLoad.hard,
        RecoveryDayLoad.easy, // ausgelassen zählt nicht, Rest noch offen
        RecoveryDayLoad.rest,
        RecoveryDayLoad.hard, // Tagesentscheidung
        RecoveryDayLoad.race,
      ]);
      expect(week[3].planned, {RecoveryKind.stability});
      expect(week[3].trainingMinutes, 0);
    });
  });

  group('Planansicht', () {
    test('Regeneration verdrängt nie die Einheit des Tages', () {
      final vm = PlanViewModel.build(
        today: monday,
        primaryGoal: null,
        availability: null,
        weekWorkouts: [
          workout(
            2,
            sport: 'mobility',
            intensity: 'recovery',
            blueprintId: 'recovery-mobility',
          ),
          workout(2, intensity: 'threshold'),
        ],
        recoverySuggestions: [
          RecoverySuggestion(
            day: monday.addDays(2),
            session: recoverySessionById('recovery-stability-dynamic')!,
            reason: 'Test',
          ),
        ],
      );
      final wednesday = vm.days[2];
      expect(wednesday.title, 'Ziel langlauf');
      expect(wednesday.plannedWorkoutId, 'w2-langlauf');
      expect(wednesday.recovery, hasLength(2));
      expect(wednesday.recovery.first.isSuggestion, isFalse);
      expect(wednesday.recovery.first.kind, RecoveryKind.mobility);
      expect(wednesday.recovery.last.isSuggestion, isTrue);
      // Wochenumfang zählt nur das Training.
      expect(vm.weekFocus.plannedSessionsCount, 1);
    });

    testWidgets('zeigt Vorschlag, übernimmt ihn und öffnet die Übungen', (
      tester,
    ) async {
      CalendarDay? plannedDay;
      RecoveryUnitView? plannedUnit;
      final vm = PlanViewModel.build(
        today: monday,
        primaryGoal: null,
        availability: null,
        weekWorkouts: const [],
        recoverySuggestions: [
          RecoverySuggestion(
            day: monday,
            session: recoverySessionById('recovery-stability-static')!,
            reason: 'Lockerer Tag.',
          ),
        ],
      );
      tester.view.physicalSize = const Size(420, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: PlanScreen(
            viewModel: vm,
            onPlanRecovery: (d, u) {
              plannedDay = d;
              plannedUnit = u;
            },
          ),
        ),
      );
      final row = find.byKey(
        ValueKey('recovery-${monday.key}-recovery-stability-static'),
      );
      expect(row, findsOneWidget);
      expect(find.text('Stabi · Stabi statisch'), findsOneWidget);
      await tester.tap(
        find.descendant(of: row, matching: find.text('Einplanen')),
      );
      expect(plannedDay, monday);
      expect(plannedUnit!.session.id, 'recovery-stability-static');

      await tester.tap(find.text('Stabi · Stabi statisch'));
      await tester.pumpAndSettle();
      expect(find.byType(RecoverySessionScreen), findsOneWidget);
      expect(find.text('Unterarmstütz'), findsOneWidget);
      expect(find.text('3 × 30 s'), findsOneWidget);
      expect(find.text('WAS DIE FORSCHUNG SAGT'), findsOneWidget);
    });
  });
}
