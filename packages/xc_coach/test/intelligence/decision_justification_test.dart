import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/training_need/training_need_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/availability_context.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';

// Software-Test: Ohne Ziel keine versteckte Skating-Annahme und kein harter
// Reiz ohne belegten Bedarf.

void main() {
  const athlete = 'no_goal';
  final asOf = DateTime.utc(2026, 11, 28, 8);

  NormalizedSession ercolina(int daysAgo) => NormalizedSession(
    id: 'e$daysAgo',
    athleteId: athlete,
    source: NormalizedSessionSource.ercolina,
    sourceId: 'e$daysAgo',
    startedAtUtcUs: asOf
        .subtract(Duration(days: daysAgo))
        .microsecondsSinceEpoch,
    durationSeconds: 1800,
    movingTimeSeconds: 1800,
    modality: XcModality.ercolinaDoublePoling,
    isIndoor: true,
    title: 'Ercolina',
  );

  test('ohne Ziel: keine Skating-Diagnostik, kein harter Reiz', () {
    final state = const XCAthleteStateBuilder().buildState(
      athleteId: athlete,
      asOf: asOf,
      sessions: [for (var d = 2; d <= 20; d += 3) ercolina(d)],
    );
    final needs = const TrainingNeedEngine().evaluate(state: state);
    expect(
      needs.informationNeeds.map((n) => n.id),
      isNot(contains('info_skating_lt2')),
    );
    final decision = const DailyDecisionEngine().decide(
      state: state,
      needResult: needs,
      availability: DayAvailability(
        date: asOf,
        availableMinutes: 60,
        allowedModalities: const {
          XcModality.ercolinaDoublePoling,
          XcModality.skiSkating,
          XcModality.running,
        },
        hasSnow: true,
      ),
    );
    final p = decision.prescribedWorkout;
    expect(p, isNotNull);
    expect(
      p!.intendedStimuli.any(
        (s) => s == StimulusType.vo2max || s == StimulusType.threshold,
      ),
      isFalse,
      reason: p.title,
    );
    expect(
      decision.rejectedAlternatives.any(
        (r) => r.reason.contains('Kein belegter Bedarf'),
      ),
      isTrue,
    );
  });

  test('echtes Ercolina-Training am Vortag sperrt nur gezielte Ercolina-Arten', () {
    final state = const XCAthleteStateBuilder().buildState(
      athleteId: athlete,
      asOf: asOf,
      sessions: [for (var d = 2; d <= 40; d += 2) ercolina(d)],
    );
    final needs = const TrainingNeedEngine().evaluate(state: state);
    final decision = const DailyDecisionEngine().decide(
      state: state,
      needResult: needs,
      availability: DayAvailability(
        date: asOf,
        availableMinutes: 60,
        allowedModalities: const {
          XcModality.ercolinaDoublePoling,
          XcModality.running,
        },
      ),
      realTrainingDayBefore: const {XcModality.ercolinaDoublePoling: 90},
    );
    final blocked = decision.rejectedAlternatives
        .where((r) => r.reason.contains('tatsächlich trainiert'))
        .toList();
    expect(blocked, isNotEmpty);
    expect(
      blocked.every((r) => r.modality == XcModality.ercolinaDoublePoling),
      isTrue,
    );
    final p = decision.prescribedWorkout;
    if (p != null && p.modality == XcModality.ercolinaDoublePoling) {
      expect(DailyDecisionEngine.kindOf(p), isNull, reason: p.title);
    }
  });
}
