/// Vorschläge für Dehnen, Blackroll und Stabi in der aktuellen Woche.
///
/// Verbindet Plan, Ziele, Verfügbarkeit und Tagesentscheidung mit dem reinen
/// [ActiveRecoveryPlanner]. Trägt nichts ein; übernommen wird ein Vorschlag
/// erst über [CoachPlanService.planRecovery].
library;

import '../domain/training_plan.dart';
import '../intelligence/planning/planning_models.dart';
import '../intelligence/workout_selection/daily_coaching_decision.dart';
import '../presentation/decision_card.dart';
import '../training/active_recovery_planner.dart';

/// Wie belastend die Tagesentscheidung ist, aus Sicht der Regeneration.
RecoveryDayLoad recoveryLoadOfDecision(
  DailyCoachingDecision decision, {
  ActiveRecoveryPolicy policy = const ActiveRecoveryPolicy(),
}) {
  if (decision.actionType == CoachingActionType.restDay) {
    return RecoveryDayLoad.rest;
  }
  switch (decision.displayIntensity) {
    case QualitativeIntensityLevel.controlledHard:
    case QualitativeIntensityLevel.veryHard:
    case QualitativeIntensityLevel.allOut:
      return RecoveryDayLoad.hard;
    case QualitativeIntensityLevel.easy:
    case QualitativeIntensityLevel.moderate:
    case QualitativeIntensityLevel.recovery:
      return decision.displayMinutes >= policy.longMinutes
          ? RecoveryDayLoad.long
          : RecoveryDayLoad.easy;
  }
}

/// Die Vorschläge für die Woche, in der [today] liegt.
List<RecoverySuggestion> weekRecoverySuggestions({
  required CalendarDay today,
  required List<PlannedWorkout> weekWorkouts,
  WeeklyAvailability? availability,
  List<TrainingGoal> goals = const [],
  DailyCoachingDecision? todayDecision,
  ActiveRecoveryPolicy policy = const ActiveRecoveryPolicy(),
}) {
  final week = recoveryWeekFromPlan(
    weekStart: today.weekStart,
    workouts: weekWorkouts,
    availability: availability,
    raceDays: {
      for (final goal in goals)
        if (goal.kind == GoalKind.race && goal.day != null) goal.day!,
    },
    today: today,
    todayLoad: todayDecision == null
        ? null
        : recoveryLoadOfDecision(todayDecision, policy: policy),
    policy: policy,
  );
  return ActiveRecoveryPlanner(
    policy: policy,
  ).suggest(week: week, today: today);
}
