import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/technique/technique_model.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/athlete_capacity_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/goal_context.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/double_poling_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';

void main() {
  const builder = XCAthleteStateBuilder();
  const athleteId = 'own-athlete';
  final asOf = DateTime.utc(2026, 8, 20, 12);

  test('ohne Daten bleiben Kapazitätsgrößen unbekannt, nicht erfunden', () {
    final state = builder.buildState(athleteId: athleteId, asOf: asOf);
    final capacity = AthleteCapacityState.from(state);

    expect(capacity['vo2max']!.kind, CapacityKind.unknown);
    expect(capacity['vo2max']!.value, isNull);
    expect(capacity['lt2']!.kind, CapacityKind.unknown);
    expect(capacity['acuteChronicRatio']!.kind, CapacityKind.unknown);
  });

  test('Geräte-VO₂max wird als Schätzung gekennzeichnet, nie als Messung', () {
    final state = builder.buildState(athleteId: athleteId, asOf: asOf);
    final capacity = AthleteCapacityState.from(
      state,
      deviceVo2: [
        DeviceVo2Observation(
          date: DateTime.utc(2026, 8, 10),
          value: 56.0,
          source: 'garmin',
        ),
        DeviceVo2Observation(
          date: DateTime.utc(2026, 7, 1),
          value: 55.2,
          source: 'garmin',
        ),
      ],
    );

    final vo2 = capacity['vo2max']!;
    expect(vo2.kind, CapacityKind.estimated);
    expect(vo2.value, 56.0, reason: 'neuester Wert wird verwendet');
    expect(vo2.measuredAt, DateTime.utc(2026, 8, 10));
    expect(vo2.freshness, isNotNull);
    expect(vo2.reason, contains('kein Labortest'));
  });

  test(
    'Belastungsverhältnis wird bei geringer Datenabdeckung nicht bewertet',
    () {
      final state = builder.buildState(athleteId: athleteId, asOf: asOf);
      expect(
        AthleteCapacityState.minCoverageForLoad,
        greaterThan(0.5),
        reason: 'Schwelle muss eine echte Mindestabdeckung sein',
      );
      final capacity = AthleteCapacityState.from(state);
      final ratio = capacity['acuteChronicRatio']!;
      expect(ratio.value, isNull);
      expect(ratio.kind, CapacityKind.unknown);
    },
  );

  // Generisches Testziel, keine persönlichen Werte.
  const skatingGoal = GoalContext(
    name: 'Testrennen Skating',
    modality: XcModality.skiSkating,
    targetDurationSeconds: 3 * 3600,
  );

  test('Skitechnische Schwelle ist ohne Ski-Messung immer unbekannt', () {
    final state = builder.buildState(
      athleteId: athleteId,
      asOf: asOf,
      goal: skatingGoal,
    );
    final capacity = AthleteCapacityState.from(state);
    expect(capacity['skiThreshold']!.kind, CapacityKind.unknown);
    final limiters = capacity.limiters();
    final gap = limiters.where((l) => l.key == 'skiThreshold');
    expect(gap, isNotEmpty);
    expect(gap.first.isDataGap, isTrue);
  });

  test(
    'Ercolina-Ermüdung ohne Kalibrierung ist Schätzung, kein Limiter mit hoher Sicherheit',
    () {
      final state = XCAthleteState(
        athleteId: athleteId,
        asOf: asOf,
        doublePoling: const DoublePolingState(
          workPhaseAveragePowerWatt: 180,
          powerDegradationPercent: 12,
          calibrationConfidence: 0.4,
        ),
      );
      final capacity = AthleteCapacityState.from(state);
      final fatigue = capacity['ercolinaFatigue']!;
      expect(fatigue.kind, CapacityKind.estimated);
      expect(fatigue.value, 12);

      final limiter = capacity
          .limiters()
          .where((l) => l.key == 'upperBodyEndurance')
          .toList();
      expect(limiter, hasLength(1));
      expect(limiter.first.confidence, LimiterConfidence.low);
    },
  );

  test('Kalibrierte Ercolina-Ermüdung wird als abgeleitet geführt', () {
    final state = XCAthleteState(
      athleteId: athleteId,
      asOf: asOf,
      doublePoling: const DoublePolingState(
        powerDegradationPercent: 12,
        calibrationConfidence: 0.9,
      ),
    );
    final fatigue = AthleteCapacityState.from(state)['ercolinaFatigue']!;
    expect(fatigue.kind, CapacityKind.derived);
  });

  test('Aufzeichnungsfehler ohne Bewegungszeit trägt keine Trainingslast', () {
    NormalizedSession session({required int duration, required int moving}) =>
        NormalizedSession(
          id: 'garmin_test_$duration',
          athleteId: athleteId,
          source: NormalizedSessionSource.garmin,
          sourceId: 'test_$duration',
          startedAtUtcUs: asOf.microsecondsSinceEpoch,
          durationSeconds: duration,
          movingTimeSeconds: moving,
          modality: XcModality.ercolinaDoublePoling,
          technique: XcTechnique.unknown,
          isIndoor: true,
          title: 'Test',
        );

    expect(
      session(duration: 1009245, moving: 0).plausibleDurationForCoach,
      isFalse,
    );
    expect(
      session(duration: 3600, moving: 0).plausibleDurationForCoach,
      isTrue,
    );
    expect(
      session(duration: 343041, moving: 23675).plausibleDurationForCoach,
      isTrue,
      reason: 'legitime Mehrtagestour mit Bewegungszeit bleibt erhalten',
    );
  });

  group('Technik und Langzeitausdauer', () {
    TechniqueAssessment rate(
      TechniqueSkill skill,
      int rating,
      TechniqueSource source,
    ) => TechniqueAssessment(
      id: '${skill.key}-${source.key}',
      athleteId: athleteId,
      skill: skill,
      rating: rating,
      source: source,
      assessedAt: DateTime.utc(2026, 8, 1),
    );

    test('ohne Bewertung ist Technik eine Datenlücke, kein Befund', () {
      final state = builder.buildState(
        athleteId: athleteId,
        asOf: asOf,
        goal: skatingGoal,
      );
      final capacity = AthleteCapacityState.from(state);
      expect(capacity['technique']!.kind, CapacityKind.unknown);
      final t = capacity.limiters().where((l) => l.key == 'technique');
      expect(t.single.isDataGap, isTrue);
    });

    test('Selbsteinschätzung ergibt Limiter mit niedriger Sicherheit', () {
      final state = builder.buildState(
        athleteId: athleteId,
        asOf: asOf,
        goal: skatingGoal,
        techniqueAssessments: [
          rate(TechniqueSkill.skateG3, 2, TechniqueSource.self),
          rate(TechniqueSkill.downhill, 4, TechniqueSource.self),
        ],
      );
      final capacity = AthleteCapacityState.from(state);
      final t = capacity.limiters().singleWhere((l) => l.key == 'technique');
      expect(t.isDataGap, isFalse);
      expect(t.confidence, LimiterConfidence.low);
      expect(t.label, contains('G3'));
      expect(capacity['technique']!.kind, CapacityKind.estimated);
    });

    test('Trainerbewertung verdrängt Selbsteinschätzung', () {
      final state = builder.buildState(
        athleteId: athleteId,
        asOf: asOf,
        goal: skatingGoal,
        techniqueAssessments: [
          rate(TechniqueSkill.skateG3, 2, TechniqueSource.self),
          rate(TechniqueSkill.skateG3, 4, TechniqueSource.coach),
        ],
      );
      final capacity = AthleteCapacityState.from(state);
      expect(
        capacity.limiters().where((l) => l.key == 'technique' && !l.isDataGap),
        isEmpty,
      );
      expect(capacity['technique']!.value, 4);
    });

    test('Klassisch-Schwäche limitiert kein Skating-Ziel', () {
      final state = builder.buildState(
        athleteId: athleteId,
        asOf: asOf,
        goal: skatingGoal,
        techniqueAssessments: [
          rate(TechniqueSkill.classicDiagonal, 1, TechniqueSource.coach),
          rate(TechniqueSkill.skateG3, 4, TechniqueSource.coach),
        ],
      );
      final capacity = AthleteCapacityState.from(state);
      expect(
        capacity.limiters().where((l) => l.key == 'technique' && !l.isDataGap),
        isEmpty,
      );
    });

    test('kurze längste Einheit ergibt Langzeitausdauer-Lücke', () {
      final state = builder.buildState(
        athleteId: athleteId,
        asOf: asOf,
        goal: skatingGoal,
        sessions: [
          NormalizedSession(
            id: 'run',
            athleteId: athleteId,
            source: NormalizedSessionSource.garmin,
            sourceId: 'run',
            startedAtUtcUs: DateTime.utc(2026, 8, 10).microsecondsSinceEpoch,
            durationSeconds: 3600,
            movingTimeSeconds: 3600,
            modality: XcModality.running,
            isIndoor: false,
            title: 'Lauf',
          ),
        ],
      );
      final capacity = AthleteCapacityState.from(state);
      expect(capacity['longEndurance']!.value, 60);
      final l = capacity.limiters().singleWhere(
        (l) => l.key == 'longEndurance',
      );
      expect(l.reason, contains('33 %'));
    });
  });
}
