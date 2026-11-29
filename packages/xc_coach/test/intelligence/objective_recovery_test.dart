import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/training_need/training_need_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/availability_context.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/objective_recovery.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/goal_context.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';

List<double?> _baseline(double value, {double spread = 3, int days = 14}) => [
  for (var i = 0; i < days; i++) value + (i.isEven ? spread : -spread),
];

void main() {
  group('ObjectiveRecoveryContext', () {
    test('a night inside the personal range is normal', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: [..._baseline(60, spread: 6), 58],
        restingHeartRate: [..._baseline(45, spread: 1), 46],
        sleepSeconds: [..._baseline(27000, spread: 900), 26100],
      );
      expect(c.signals, hasLength(3));
      expect(c.status, ObjectiveRecoveryStatus.normal);
      expect(c.explanation, contains('HRV nachts 58 ms (Basis 60 ms)'));
    });

    test('very low HRV with raised resting pulse is severe', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: [..._baseline(60, spread: 6), 40],
        restingHeartRate: [..._baseline(45, spread: 1), 54],
        sleepSeconds: [..._baseline(27000, spread: 900), 26000],
      );
      expect(c.flagged.map((s) => s.label), ['HRV nachts', 'Ruhepuls']);
      expect(c.status, ObjectiveRecoveryStatus.severe);
    });

    test('one mildly low signal alone changes nothing', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: [..._baseline(60, spread: 6), 56],
        restingHeartRate: [..._baseline(45, spread: 1), 50],
        sleepSeconds: [..._baseline(27000, spread: 900), 27000],
      );
      expect(c.flagged.single.label, 'Ruhepuls');
      expect(c.status, ObjectiveRecoveryStatus.normal);
    });

    test('short sleep and raised pulse are strained', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: [..._baseline(60, spread: 6), 60],
        restingHeartRate: [..._baseline(45, spread: 1), 50],
        sleepSeconds: [..._baseline(27000, spread: 900), 20000],
      );
      expect(c.status, ObjectiveRecoveryStatus.strained);
    });

    // 28 baseline nights 60 ± 6 ms, then seven nights slowly below it:
    // no single night is flagged, the seven-day mean is (Plews 2012).
    List<double?> declining(List<double?> lastSeven) => [
      ..._baseline(60, spread: 6, days: 28),
      ...lastSeven,
    ];

    test('a seven-day HRV decline is seen although no night is flagged', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: declining([57, 56, 56, 55, 55, 55, 56]),
        restingHeartRate: [..._baseline(45, spread: 1), 46],
        sleepSeconds: [..._baseline(27000, spread: 900), 27000],
      );
      final trend = c.signals.firstWhere(
        (s) => s.label == 'HRV 7-Tage-Schnitt',
      );
      expect(trend.level, RecoverySignalLevel.low);
      expect(
        c.signals.firstWhere((s) => s.label == 'HRV nachts').level,
        RecoverySignalLevel.normal,
      );
      // One mildly low signal alone changes nothing.
      expect(c.status, ObjectiveRecoveryStatus.normal);
    });

    test('the HRV trend with a raised resting pulse is strained', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: declining([57, 56, 56, 55, 55, 55, 56]),
        restingHeartRate: [..._baseline(45, spread: 1), 50],
        sleepSeconds: [..._baseline(27000, spread: 900), 27000],
      );
      expect(c.status, ObjectiveRecoveryStatus.strained);
    });

    test('a low night inside a falling trend is strained', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: declining([57, 56, 56, 55, 55, 55, 52]),
        restingHeartRate: [..._baseline(45, spread: 1), 46],
        sleepSeconds: [..._baseline(27000, spread: 900), 27000],
      );
      expect(
        c.signals.firstWhere((s) => s.label == 'HRV nachts').level,
        RecoverySignalLevel.low,
      );
      expect(c.status, ObjectiveRecoveryStatus.strained);
    });

    test('one very low night does not count twice through the trend', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: declining([60, 61, 59, 60, 60, 60, 40]),
        restingHeartRate: [..._baseline(45, spread: 1), 46],
        sleepSeconds: [..._baseline(27000, spread: 900), 27000],
      );
      expect(c.status, ObjectiveRecoveryStatus.strained);
    });

    test('the trend needs four of seven nights and 14 baseline nights', () {
      final sparse = ObjectiveRecoveryContext.fromSeries(
        hrvMs: declining([null, null, null, null, 55, 55, 56]),
        restingHeartRate: const [],
        sleepSeconds: const [],
      );
      expect(sparse.signals.map((s) => s.label), ['HRV nachts']);
      final short = ObjectiveRecoveryContext.fromSeries(
        hrvMs: [..._baseline(60, spread: 6, days: 10), 55, 55, 55, 55, 55, 55, 55],
        restingHeartRate: const [],
        sleepSeconds: const [],
      );
      expect(short.signals.map((s) => s.label), ['HRV nachts']);
    });

    test('without seven baseline nights nothing is derived', () {
      final c = ObjectiveRecoveryContext.fromSeries(
        hrvMs: [null, null, 61, 59, 40],
        restingHeartRate: [45, 46, 58],
        sleepSeconds: const [],
      );
      expect(c.signals, isEmpty);
      expect(c.status, ObjectiveRecoveryStatus.unknown);
    });
  });

  group('DailyDecisionEngine with objective recovery', () {
    const builder = XCAthleteStateBuilder();
    const athleteId = 'objective-recovery';
    final asOf = DateTime.utc(2026, 11, 20, 8);
    const goal = GoalContext(
      name: 'Steiralauf',
      modality: XcModality.skiSkating,
      targetDistanceMetres: 50000,
      targetDurationSeconds: 8100,
      priority: 'A',
    );
    final history = [
      for (final modality in [
        XcModality.skiSkating,
        XcModality.ercolinaDoublePoling,
      ])
        for (var i = 0; i < 6; i++)
          NormalizedSession(
            id: 'h-${modality.name}-$i',
            title: 'Grundlage',
            athleteId: athleteId,
            source: NormalizedSessionSource.garmin,
            sourceId: 'h-${modality.name}-$i',
            startedAtUtcUs: asOf
                .subtract(Duration(days: 4 + i * 4))
                .microsecondsSinceEpoch,
            durationSeconds: 5400,
            movingTimeSeconds: 5400,
            modality: modality,
            isIndoor: modality == XcModality.ercolinaDoublePoling,
            internalMetrics: const SessionInternalMetrics(
              timeInHrZonesSeconds: {'z2': 5400},
            ),
          ),
    ];
    final availability = DayAvailability(
      date: asOf,
      availableMinutes: 90,
      environment: TrainingEnvironment.outdoorSnow,
      hasSnow: true,
      hasErcolina: true,
    );

    DailyCoachingDecision decide(ObjectiveRecoveryContext? recovery) {
      final state = builder.buildState(
        athleteId: athleteId,
        asOf: asOf,
        goal: goal,
        sessions: history,
      );
      return const DailyDecisionEngine().decide(
        state: state,
        needResult: const TrainingNeedEngine().evaluate(state: state),
        availability: availability,
        objectiveRecovery: recovery,
      );
    }

    test('severe signals turn the day into recovery and say why', () {
      final decision = decide(
        ObjectiveRecoveryContext.fromSeries(
          hrvMs: [..._baseline(60, spread: 6), 38],
          restingHeartRate: [..._baseline(45, spread: 1), 55],
          sleepSeconds: [..._baseline(27000, spread: 900), 25000],
        ),
      );
      expect(decision.actionType, CoachingActionType.activeRecovery);
      expect(decision.coachingReason, contains('HRV nachts 38 ms'));
      expect(decision.backwardTrace['Regel'], startsWith('XC-ERHOLUNG-2'));
    });

    test('strained signals allow easy training but no intensity', () {
      final decision = decide(
        ObjectiveRecoveryContext.fromSeries(
          hrvMs: [..._baseline(60, spread: 6), 60],
          restingHeartRate: [..._baseline(45, spread: 1), 50],
          sleepSeconds: [..._baseline(27000, spread: 900), 20000],
        ),
      );
      final stimuli = decision.prescribedWorkout?.intendedStimuli ?? const {};
      expect(stimuli, isNot(contains(StimulusType.vo2max)));
      expect(stimuli, isNot(contains(StimulusType.threshold)));
      expect(decision.backwardTrace['Regel XC-ERHOLUNG-2'], contains('Schlaf'));
    });

    test('normal signals keep the decision unchanged', () {
      final without = decide(null);
      final normal = decide(
        ObjectiveRecoveryContext.fromSeries(
          hrvMs: [..._baseline(60, spread: 6), 61],
          restingHeartRate: [..._baseline(45, spread: 1), 45],
          sleepSeconds: [..._baseline(27000, spread: 900), 27500],
        ),
      );
      expect(normal.actionType, without.actionType);
      expect(
        normal.prescribedWorkout?.title,
        without.prescribedWorkout?.title,
      );
      expect(normal.backwardTrace['Erholung objektiv'], contains('Garmin'));
    });
  });
}
