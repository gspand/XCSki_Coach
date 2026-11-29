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
    test('Dehnen und Blackroll kurz und ausführlich, Stabi zweifach', () {
      for (final kind in [RecoveryKind.stretching, RecoveryKind.foamRolling]) {
        final sessions = recoverySessionsOf(kind);
        expect(sessions.where((s) => s.short), isNotEmpty, reason: '$kind');
        expect(sessions.where((s) => !s.short), isNotEmpty, reason: '$kind');
      }
      expect(recoverySessionsOf(RecoveryKind.stability), hasLength(2));
    });

    test('IDs sind eindeutig, Übungen vollständig und Dauern plausibel', () {
      final ids = activeRecoveryCatalogue.map((s) => s.id).toList();
      expect(ids.toSet(), hasLength(ids.length));
      for (final session in activeRecoveryCatalogue) {
        expect(session.exercises.length, greaterThanOrEqualTo(5));
        expect(session.minutes, inInclusiveRange(8, 35), reason: session.id);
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
      expect(RecoveryKind.ofSport('Foam_Rolling'), RecoveryKind.foamRolling);
      expect(isActiveRecoverySport('langlauf'), isFalse);
      expect(isActiveRecoverySport('ercolina'), isFalse);
      expect(workout(0, sport: 'stretching').isActiveRecovery, isTrue);
    });
  });

  group('Wochenplaner', () {
    const planner = ActiveRecoveryPlanner();

    test('verteilt eine typische Woche nach den Regeln', () {
      final s = planner.suggest(week: typicalWeek, today: monday);
      final kinds = byKind(s);
      expect(kinds[RecoveryKind.stability], hasLength(2));
      expect(kinds[RecoveryKind.foamRolling], hasLength(2));
      expect(kinds[RecoveryKind.stretching], hasLength(3));
      // Höchstens eine Einheit pro Tag.
      expect(s.map((x) => x.day).toSet(), hasLength(s.length));
      // Blackroll am Tag nach den harten Tagen.
      expect(kinds[RecoveryKind.foamRolling], containsAll([1, 4]));
      // Dehnen nach den harten und langen Einheiten.
      expect(kinds[RecoveryKind.stretching], containsAll([0, 3, 5]));
      for (final x in s) {
        expect(x.reason, isNotEmpty);
      }
      // Kurz neben Training, ausführlich am Ruhetag.
      final stretchMon = s.firstWhere(
        (x) => x.day == monday && x.kind == RecoveryKind.stretching,
      );
      expect(stretchMon.session.short, isTrue);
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
      expect((days[1] - days[0]).abs(), greaterThanOrEqualTo(2));
      // Abwechselnd Rumpf und langlaufspezifisch.
      final sessions = s
          .where((x) => x.kind == RecoveryKind.stability)
          .map((x) => x.session.id)
          .toSet();
      expect(sessions, {'recovery-stability-core', 'recovery-stability-xc'});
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
      // Am Tag nach dem Wettkampf wird gerollt.
      expect(byKind(s)[RecoveryKind.foamRolling], contains(6));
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
      expect(stability, hasLength(1));
      expect((stability.single - 1).abs(), greaterThanOrEqualTo(2));
      // Dienstag ist mit einer Einheit voll.
      expect(s.where((x) => x.day == monday.addDays(1)), isEmpty);
      // Die zweite Stabi-Einheit der Woche ist die langlaufspezifische.
      expect(
        s.firstWhere((x) => x.kind == RecoveryKind.stability).session.id,
        'recovery-stability-xc',
      );
    });

    test('persönliche Regeln überschreiben die Vorgaben', () {
      final planner = ActiveRecoveryPlanner(
        policy: const ActiveRecoveryPolicy().copyWith(
          stabilityPerWeek: 3,
          foamRollingPerWeek: 0,
          stretchingPerWeek: 0,
        ),
      );
      final s = planner.suggest(week: typicalWeek, today: monday);
      expect(s.every((x) => x.kind == RecoveryKind.stability), isTrue);
      final days = byKind(s)[RecoveryKind.stability]!;
      expect(days, hasLength(3));
      for (var i = 1; i < days.length; i++) {
        expect(days[i] - days[i - 1], greaterThanOrEqualTo(2));
      }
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
            blueprintId: 'recovery-stability-core',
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
            sport: 'stretching',
            intensity: 'recovery',
            blueprintId: 'recovery-stretch-short',
          ),
          workout(2, intensity: 'threshold'),
        ],
        recoverySuggestions: [
          RecoverySuggestion(
            day: monday.addDays(2),
            session: recoverySessionById('recovery-roll-short')!,
            reason: 'Test',
          ),
        ],
      );
      final wednesday = vm.days[2];
      expect(wednesday.title, 'Ziel langlauf');
      expect(wednesday.plannedWorkoutId, 'w2-langlauf');
      expect(wednesday.recovery, hasLength(2));
      expect(wednesday.recovery.first.isSuggestion, isFalse);
      expect(wednesday.recovery.first.kind, RecoveryKind.stretching);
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
            session: recoverySessionById('recovery-stability-core')!,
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
        ValueKey('recovery-${monday.key}-recovery-stability-core'),
      );
      expect(row, findsOneWidget);
      expect(find.text('Stabi · Stabi Rumpf'), findsOneWidget);
      await tester.tap(
        find.descendant(of: row, matching: find.text('Einplanen')),
      );
      expect(plannedDay, monday);
      expect(plannedUnit!.session.id, 'recovery-stability-core');

      await tester.tap(find.text('Stabi · Stabi Rumpf'));
      await tester.pumpAndSettle();
      expect(find.byType(RecoverySessionScreen), findsOneWidget);
      expect(find.text('Unterarmstütz'), findsOneWidget);
      expect(find.text('3 × 40 s'), findsOneWidget);
    });
  });
}
