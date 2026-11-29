/// 80/20 und Tagesform: aus hart wird locker, nie ein erzwungener Ruhetag.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';
import 'package:xc_coach/intelligence/training_need/need_types.dart';
import 'package:xc_coach/intelligence/training_need/training_need.dart';
import 'package:xc_coach/intelligence/training_need/training_need_result.dart';
import 'package:xc_coach/intelligence/workout_selection/availability_context.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/intensity_guard.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';

DailyReadinessSignals night(
  int daysAgo, {
  double? hrv,
  double? pulse,
  double? sleepHours,
}) => DailyReadinessSignals(
  day: DateTime(2026, 11, 30).subtract(Duration(days: daysAgo)),
  hrvMs: hrv,
  restingHeartRateBpm: pulse,
  sleepSeconds: sleepHours == null ? null : sleepHours * 3600,
);

/// 28 normale Nächte: HRV um 60 ms, Ruhepuls um 48, 7,5 h Schlaf.
List<DailyReadinessSignals> baseline() => [
  for (var i = 28; i >= 1; i--)
    night(
      i,
      hrv: 60 + (i % 5 - 2) * 2.0,
      pulse: 48 + (i % 3 - 1),
      sleepHours: 7.5,
    ),
];

void main() {
  group('80/20', () {
    Map<String, int> hard() => {'z2': 2400, 'z4': 1200};
    Map<String, int> easy() => {'z1': 600, 'z2': 3600};

    test('harte Einheiten werden ab 15 min ab Zone 3 gezählt', () {
      final b = IntensityBalance.of(
        sessionsZoneSeconds: [hard(), easy(), easy(), {}],
        trainingDaysPerWeek: 6,
      );
      expect(b.hardSessions, 1);
      expect(b.easySessions, 2);
      expect(b.unknownSessions, 1);
      expect(b.maxHardSessions, 2);
      expect(b.hardBudgetUsed, isFalse);
    });

    test('Kontingent je nach Trainingstagen: 1 bis 3', () {
      int cap(int days) => IntensityBalance.of(
        sessionsZoneSeconds: const [],
        trainingDaysPerWeek: days,
      ).maxHardSessions;
      expect(cap(3), 1);
      expect(cap(5), 1);
      expect(cap(6), 2);
      expect(cap(14), 3);
    });
  });

  group('Tagesform', () {
    test('ohne Werte: normal, nichts geraten', () {
      final r = PhysiologicalReadiness.assess(today: null, history: baseline());
      expect(r.level, ReadinessSignalLevel.normal);
    });

    test('normale Nacht: normal', () {
      final r = PhysiologicalReadiness.assess(
        today: night(0, hrv: 61, pulse: 48, sleepHours: 7.4),
        history: baseline(),
      );
      expect(r.level, ReadinessSignalLevel.normal);
      expect(r.avoidHardTraining, isFalse);
    });

    test('HRV deutlich unter dem Normalbereich: locker', () {
      final history = [
        ...baseline().take(22),
        for (var i = 6; i >= 1; i--) night(i, hrv: 42, pulse: 48),
      ];
      final r = PhysiologicalReadiness.assess(
        today: night(0, hrv: 40, pulse: 48, sleepHours: 7.5),
        history: history,
      );
      expect(r.avoidHardTraining, isTrue);
      expect(r.findings.join(), contains('HRV'));
    });

    test('Ruhepuls +8 bpm: locker; +5 bpm allein nur Hinweis', () {
      expect(
        PhysiologicalReadiness.assess(
          today: night(0, pulse: 56),
          history: baseline(),
        ).avoidHardTraining,
        isTrue,
      );
      final mild = PhysiologicalReadiness.assess(
        today: night(0, pulse: 53),
        history: baseline(),
      );
      expect(mild.level, ReadinessSignalLevel.caution);
    });

    test('kurzer Schlaf und leicht erhöhter Puls zusammen: locker', () {
      final r = PhysiologicalReadiness.assess(
        today: night(0, pulse: 53, sleepHours: 5.5),
        history: baseline(),
      );
      expect(r.avoidHardTraining, isTrue);
    });

    test('unter 5 h Schlaf: locker', () {
      expect(
        PhysiologicalReadiness.assess(
          today: night(0, sleepHours: 4.5),
          history: const [],
        ).avoidHardTraining,
        isTrue,
      );
    });

    test('zu wenig Verlauf: kein HRV-Urteil', () {
      final r = PhysiologicalReadiness.assess(
        today: night(0, hrv: 20),
        history: baseline().take(3).toList(),
      );
      expect(r.level, ReadinessSignalLevel.normal);
    });
  });

  group('Engine', () {
    const builder = XCAthleteStateBuilder();
    const engine = DailyDecisionEngine();
    final asOf = DateTime.utc(2026, 11, 30, 9);
    final state = builder.buildState(
      athleteId: 'a',
      asOf: asOf,
      sessions: [
        for (var i = 0; i < 8; i++)
          NormalizedSession(
            id: 'h$i',
            title: 'Skating',
            athleteId: 'a',
            source: NormalizedSessionSource.garmin,
            sourceId: 'h$i',
            startedAtUtcUs: asOf
                .subtract(Duration(days: 4 + i * 3))
                .microsecondsSinceEpoch,
            durationSeconds: 5400,
            movingTimeSeconds: 5400,
            modality: XcModality.skiSkating,
            isIndoor: false,
            internalMetrics: const SessionInternalMetrics(
              timeInHrZonesSeconds: {'z2': 5400},
            ),
          ),
      ],
    );
    // Ein klarer Schwellenbedarf, damit ohne Bremse hart gewählt würde.
    final needs = TrainingNeedResult(
      athleteId: 'a',
      asOf: asOf,
      developmentNeeds: const [
        TrainingNeed(
          id: 'thr',
          type: TrainingNeedType.threshold,
          category: NeedCategory.development,
          priority: NeedPriority.critical,
          reasons: ['Schwelle entwickeln'],
          confidence: NeedConfidence.high,
        ),
      ],
    );
    final snow = DayAvailability(
      date: asOf,
      availableMinutes: 90,
      environment: TrainingEnvironment.outdoorSnow,
      hasSnow: true,
      allowedModalities: const {XcModality.skiSkating, XcModality.skiClassic},
    );
    bool isHard(DailyCoachingDecision d) =>
        d.prescribedWorkout != null &&
        RuleIntensityScope.intense.matches(d.prescribedWorkout!.family);

    test('ohne Bremse wird hart gewählt (Ausgangslage)', () {
      final d = engine.decide(
        state: state,
        needResult: needs,
        availability: snow,
      );
      expect(isHard(d), isTrue, reason: d.prescribedWorkout?.title);
      expect(
        d.prescribedWorkout!.intendedStimuli,
        contains(StimulusType.threshold),
      );
    });

    test('Kontingent harter Einheiten erschöpft: locker', () {
      final d = engine.decide(
        state: state,
        needResult: needs,
        availability: snow,
        intensityBalance: const IntensityBalance(
          hardSessions: 2,
          easySessions: 3,
          unknownSessions: 0,
          maxHardSessions: 2,
        ),
      );
      expect(d.actionType, CoachingActionType.prescribedWorkout);
      expect(isHard(d), isFalse);
      expect(d.coachingReason, contains('80/20'));
    });

    test('schlechte Tagesform: locker statt hart, kein Ruhetag', () {
      final d = engine.decide(
        state: state,
        needResult: needs,
        availability: snow,
        physiologicalReadiness: const PhysiologicalReadiness(
          level: ReadinessSignalLevel.low,
          findings: ['Ruhepuls 8 bpm über deinem Mittel.'],
        ),
      );
      expect(d.actionType, CoachingActionType.prescribedWorkout);
      expect(isHard(d), isFalse);
      expect(d.coachingReason, contains('Tagesform'));
    });
  });
}
