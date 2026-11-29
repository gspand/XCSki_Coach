import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/athlete_state_service.dart';
import 'package:xc_coach/database/coach_storage_repository.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/training_goal_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart'
    hide DayAvailability;
import 'package:xc_coach/intelligence/training_need/training_need_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/availability_context.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';

/// Isolierter Replay-Test: Test-Athlet, In-Memory-Datenbank, keine Schreibzugriffe
/// auf die produktive Datenbank. Prüft, ob eine Trainingsrückmeldung (Check-in)
/// über den echten Pfad Zustand → Bedarf → Entscheidung die nächste Empfehlung ändert.
DailyCoachingDecision _decideWithCheckIn({required double? perceivedRecovery}) {
  final nowUtc = DateTime.utc(2026, 11, 28, 8);
  final nowUs = nowUtc.microsecondsSinceEpoch;

  final db = GiuliaDatabase.inMemory();
  db.raw.execute(
    "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_r', 'Replay', 'club', ?, ?)",
    [nowUs, nowUs],
  );
  db.raw.execute(
    "INSERT INTO athlete(id, organization_id, name, created_at_utc_us, updated_at_utc_us) VALUES ('ath_r', 'org_r', 'Replay Athlete', ?, ?)",
    [nowUs, nowUs],
  );
  final storage = SqliteCoachStorageRepository(db);
  final goalRepo = SqliteTrainingGoalRepository(db);
  final stateService = AthleteStateService(
    database: db,
    storage: storage,
    goalRepository: goalRepo,
  );

  goalRepo.saveGoal(
    TrainingGoal(
      id: 'goal_replay',
      name: 'Steiralauf 50 km Skating',
      day: CalendarDay.ofLocal(nowUtc.add(const Duration(days: 63))),
      distanceKm: 50.0,
      modality: TrainingModality.skiSkating,
      priority: GoalPriority.a,
    ),
    id: 'goal_replay',
    organizationId: 'org_r',
    athleteId: 'ath_r',
    nowUtcUs: nowUs,
  );

  storage.saveCheckIn(
    athleteId: 'ath_r',
    readiness: SubjectiveReadinessState(
      sleepQuality: 7.0,
      muscleSoreness: 3.0,
      perceivedRecovery: perceivedRecovery,
    ),
    recordedAtUtcUs: nowUs,
  );

  final state = stateService.buildCurrentState(
    athleteId: 'ath_r',
    asOf: nowUtc,
  );
  expect(state.subjectiveReadiness.perceivedRecovery, perceivedRecovery);

  final needs = const TrainingNeedEngine().evaluate(state: state);
  final decision = const DailyDecisionEngine().decide(
    state: state,
    needResult: needs,
    availability: DayAvailability(
      date: nowUtc,
      availableMinutes: 90,
      environment: TrainingEnvironment.outdoorSnow,
      hasSnow: true,
      hasErcolina: true,
    ),
  );
  db.dispose();
  return decision;
}

void main() {
  test(
    'Replay: gute Rückmeldung und niedrige Erholung führen zu unterschiedlichen Entscheidungen',
    () {
      final good = _decideWithCheckIn(perceivedRecovery: 8.0);
      final poor = _decideWithCheckIn(perceivedRecovery: 2.0);

      expect(good.actionType, CoachingActionType.prescribedWorkout);
      expect(good.prescribedWorkout?.family, WorkoutFamilyType.easyBase);
      expect(poor.actionType, CoachingActionType.activeRecovery);
      expect(poor.prescribedWorkout?.family, WorkoutFamilyType.activeRecovery);
      expect(poor.coachingReason, contains('verminderte Erholung'));
    },
  );
}
