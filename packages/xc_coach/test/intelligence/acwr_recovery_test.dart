import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/training_need/need_types.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/elite_analysis_state.dart';
import 'package:xc_coach/intelligence/training_need/training_need_engine.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/athlete_capacity_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';

// Software-Test der ACWR-Erholungsregel. Keine Aussage über Trainingswirkung:
// die 1,5-Schwelle ist eine Heuristik.

const _athleteId = 'acwr_test';

// Testwerte für die Lastberechnung (Banister-TRIMP braucht HF und HF-Referenz).
const _physiology = AthletePhysiologyState(
  maxHeartRateBpm: 190,
  restingHeartRateBpm: 50,
);

NormalizedSession _skate(String id, DateTime at, int hours) =>
    NormalizedSession(
      id: id,
      athleteId: _athleteId,
      source: NormalizedSessionSource.garmin,
      sourceId: id,
      startedAtUtcUs: at.microsecondsSinceEpoch,
      durationSeconds: hours * 3600,
      movingTimeSeconds: hours * 3600,
      modality: XcModality.skiSkating,
      isIndoor: false,
      title: 'Skating $id',
      internalMetrics: const SessionInternalMetrics(averageHeartRateBpm: 150),
    );

void main() {
  const builder = XCAthleteStateBuilder();
  const engine = TrainingNeedEngine();
  final asOf = DateTime.utc(2026, 11, 28, 12, 0);

  // Lange ruhige Basis über 28 Tage, dann eine harte Woche.
  List<NormalizedSession> sessionsWithAcuteSpike() => [
    for (var d = 8; d <= 27; d++)
      _skate('base$d', asOf.subtract(Duration(days: d)), 1),
    for (var d = 1; d <= 6; d++)
      _skate('spike$d', asOf.subtract(Duration(days: d)), 3),
  ];

  test('Vorbedingung: ACWR ist bekannt und über 1,5 bei harter Woche', () {
    final state = builder.buildState(
      athleteId: _athleteId,
      asOf: asOf,
      sessions: sessionsWithAcuteSpike(),
      physiology: _physiology,
    );
    final acwr = AthleteCapacityState.from(state)['acuteChronicRatio']!;
    expect(acwr.isKnown, isTrue, reason: acwr.reason);
    expect(acwr.value!, greaterThan(1.5));
  });

  test('ACWR über 1,5 mit weiteren Signalen erzeugt Erholungsbedarf', () {
    final state = builder.buildState(
      athleteId: _athleteId,
      asOf: asOf,
      sessions: sessionsWithAcuteSpike(),
      physiology: _physiology,
      subjectiveReadiness: const SubjectiveReadinessState(
        perceivedRecovery: 2.0,
        muscleSoreness: 7.5,
        sleepQuality: 3.0,
      ),
    );
    final result = engine.evaluate(state: state);
    final recovery = result.immediateOpportunities.where(
      (n) => n.type == TrainingNeedType.recovery,
    );
    expect(recovery, isNotEmpty);
    expect(
      recovery.first.reasons.any((r) => r.contains('Akut/chronisch')),
      isTrue,
      reason: 'ACWR-Begründung muss in den Gründen stehen',
    );
  });

  test('ACWR allein (ohne Subjektivsignal) erzeugt keinen Erholungsbedarf', () {
    final state = builder.buildState(
      athleteId: _athleteId,
      asOf: asOf,
      sessions: sessionsWithAcuteSpike(),
      physiology: _physiology,
      subjectiveReadiness: const SubjectiveReadinessState(
        perceivedRecovery: 9.0,
        muscleSoreness: 2.0,
        sleepQuality: 9.0,
      ),
    );
    final result = engine.evaluate(state: state);
    final recovery = result.immediateOpportunities.where(
      (n) => n.type == TrainingNeedType.recovery,
    );
    expect(recovery, isEmpty);
  });

  test('Ohne ausreichende Abdeckung wird ACWR nicht bewertet', () {
    final state = builder.buildState(
      athleteId: _athleteId,
      asOf: asOf,
      sessions: [_skate('only', asOf.subtract(const Duration(days: 2)), 3)],
    );
    final acwr = AthleteCapacityState.from(state)['acuteChronicRatio']!;
    expect(acwr.value, isNull);
    expect(acwr.kind, CapacityKind.unknown);
  });
}
