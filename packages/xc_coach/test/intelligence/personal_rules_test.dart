/// Persönliche Trainingsregeln: Ohne Regel gilt der Plan, mit Regel genau
/// das, was die Regel sagt — und nie mehr, als Schutz und Zeitfenster
/// erlauben.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/personal_training_rule_repository.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/training_need/need_types.dart';
import 'package:xc_coach/intelligence/training_need/safety_constraint.dart';
import 'package:xc_coach/intelligence/training_need/training_need_engine.dart';
import 'package:xc_coach/intelligence/training_need/training_need_result.dart';
import 'package:xc_coach/intelligence/workout_selection/availability_context.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_decision_engine.dart';
import 'package:xc_coach/intelligence/workout_selection/personal_rule_adjuster.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_family.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_prescription.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/diagnostics_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';

WorkoutFamily family(String id) =>
    WorkoutFamily.standardFamilies.singleWhere((f) => f.id == id);

WorkoutPrescription prescription(String familyId, int available) =>
    family(familyId).buildPrescription(
      availableMinutes: available,
      diagnostics: const DiagnosticsState(),
    );

const monday = CalendarDay(2026, 11, 30);

const skiOutdoorMin90 = PersonalTrainingRule(
  id: 'ski-min',
  kind: PersonalRuleKind.minDuration,
  sport: RuleSportScope.snowSkiing,
  minutes: 90,
);

const rampTwoWeeks = PersonalTrainingRule(
  id: 'ramp',
  kind: PersonalRuleKind.rampUp,
  rampStart: monday,
  rampWeeks: 2,
  rampStartPercent: 70,
);

void main() {
  group('Regelauswertung', () {
    final skate60 = prescription('fam_skate_base', 60);

    test('ohne Regeln bleibt die Vorgabe', () {
      final result = PersonalRuleSet.empty.evaluate(skate60, monday);
      expect(result.targetMinutes, skate60.totalDurationMinutes);
      expect(result.applied, isEmpty);
    });

    test('Skilanglauf draußen: mindestens 1,5 h', () {
      final result = const PersonalRuleSet([
        skiOutdoorMin90,
      ]).evaluate(skate60, monday);
      expect(skate60.totalDurationMinutes, 60);
      expect(result.targetMinutes, 90);
      expect(result.applied.single.summary, contains('mindestens 1,5 h'));
    });

    test('Regel für eine andere Sportart greift nicht', () {
      final ercolina = prescription('fam_ercolina_dp_endurance', 60);
      final result = const PersonalRuleSet([
        skiOutdoorMin90,
      ]).evaluate(ercolina, monday);
      expect(result.applied, isEmpty);
      expect(result.targetMinutes, ercolina.totalDurationMinutes);
    });

    test('längere Vorgabe bleibt bei einer Mindestregel unverändert', () {
      final long = prescription('fam_skate_long', 150);
      final result = const PersonalRuleSet([
        skiOutdoorMin90,
      ]).evaluate(long, monday);
      expect(result.targetMinutes, long.totalDurationMinutes);
      expect(result.changesDuration, isFalse);
    });

    test('pausierte Regel gilt nicht', () {
      final result = PersonalRuleSet([
        skiOutdoorMin90.copyWith(enabled: false),
      ]).evaluate(skate60, monday);
      expect(result.targetMinutes, 60);
      expect(const PersonalRuleSet().isEmpty, isTrue);
    });

    test('Wochentage und Intensität schränken die Regel ein', () {
      final saturdayOnly = skiOutdoorMin90.copyWith(weekdays: {6});
      expect(
        PersonalRuleSet([saturdayOnly]).evaluate(skate60, monday).targetMinutes,
        60,
      );
      expect(
        PersonalRuleSet([
          saturdayOnly,
        ]).evaluate(skate60, monday.addDays(5)).targetMinutes,
        90,
      );
      final intenseOnly = skiOutdoorMin90.copyWith(
        intensity: RuleIntensityScope.intense,
      );
      expect(
        PersonalRuleSet([intenseOnly]).evaluate(skate60, monday).applied,
        isEmpty,
      );
    });

    test(
      'mehrere Grenzen: größtes Minimum, kleinstes Maximum, Max gewinnt',
      () {
        final rules = PersonalRuleSet([
          skiOutdoorMin90,
          skiOutdoorMin90.copyWith().copyWith(minutes: 75),
          const PersonalTrainingRule(
            id: 'max',
            kind: PersonalRuleKind.maxDuration,
            minutes: 80,
          ),
        ]);
        final result = rules.evaluate(skate60, monday);
        expect(result.minMinutes, 90);
        expect(result.maxMinutes, 80);
        expect(result.targetMinutes, 80);
        expect(result.conflict, isNotNull);
      },
    );

    test('Einstiegsphase: 70 %, 85 %, dann wieder 100 %', () {
      expect(rampTwoWeeks.rampFactorOn(monday.addDays(-1)), 1.0);
      expect(rampTwoWeeks.rampFactorOn(monday), closeTo(0.70, 1e-9));
      expect(rampTwoWeeks.rampFactorOn(monday.addDays(6)), closeTo(0.70, 1e-9));
      expect(rampTwoWeeks.rampFactorOn(monday.addDays(7)), closeTo(0.85, 1e-9));
      expect(rampTwoWeeks.rampFactorOn(monday.addDays(14)), 1.0);
    });

    test('Einstiegsphase kürzt auch die Mindestdauer', () {
      const rules = PersonalRuleSet([skiOutdoorMin90, rampTwoWeeks]);
      expect(rules.evaluate(skate60, monday).targetMinutes, 65); // 63 → 65
      expect(rules.evaluate(skate60, monday.addDays(7)).targetMinutes, 75);
      expect(rules.evaluate(skate60, monday.addDays(14)).targetMinutes, 90);
    });
  });

  group('Speicherformat', () {
    test('Regeln überstehen Speichern und Laden', () {
      const rules = PersonalRuleSet([
        PersonalTrainingRule(
          id: 'a',
          kind: PersonalRuleKind.minDuration,
          sport: RuleSportScope.snowSkiing,
          intensity: RuleIntensityScope.easy,
          weekdays: {6, 7},
          minutes: 90,
          note: 'damit sich die Anfahrt lohnt',
        ),
        rampTwoWeeks,
      ]);
      final restored = PersonalRuleSet.decode(rules.encode());
      expect(restored.encode(), rules.encode());
      expect(restored.rules.first.weekdays, {6, 7});
      expect(restored.rules.last.rampStart, monday);
    });

    test('Beschädigtes oder unbekanntes wird übergangen, nie geraten', () {
      expect(PersonalRuleSet.decode('kein json').rules, isEmpty);
      expect(PersonalRuleSet.decode(null).rules, isEmpty);
      final mixed = PersonalRuleSet.decode(
        '{"schemaVersion":2,"rules":[{"id":"x","kind":"zukunft"},'
        '{"id":"y","kind":"minDuration","minutes":90},'
        '{"id":"z","kind":"minDuration","minutes":1}]}',
      );
      expect(mixed.rules.map((r) => r.id), ['y']);
    });

    test('Repository speichert je Athlet getrennt', () {
      final db = GiuliaDatabase.inMemory();
      addTearDown(db.dispose);
      final repo = PersonalTrainingRuleRepository(db);
      expect(repo.rulesOf('jan').rules, isEmpty);
      repo.save('jan', const PersonalRuleSet([skiOutdoorMin90]), nowUtcUs: 1);
      expect(repo.rulesOf('jan').rules.single.id, 'ski-min');
      expect(repo.rulesOf('karina').rules, isEmpty);
      repo.save(
        'jan',
        repo.rulesOf('jan').upsert(skiOutdoorMin90.copyWith(minutes: 120)),
        nowUtcUs: 2,
      );
      expect(repo.rulesOf('jan').rules.single.minutes, 120);
      repo.save('jan', repo.rulesOf('jan').remove('ski-min'), nowUtcUs: 3);
      expect(repo.rulesOf('jan').rules, isEmpty);
    });
  });

  group('Anpassung der Einheit', () {
    const adjuster = PersonalRuleAdjuster();
    const diagnostics = DiagnosticsState();

    test('Grundlage 60 → 90 min im Hauptteil, Ein- und Auslaufen bleiben', () {
      final base = prescription('fam_skate_base', 60);
      final out = adjuster.apply(
        rules: const PersonalRuleSet([skiOutdoorMin90]),
        prescription: base,
        day: monday,
        availableMinutes: 120,
        diagnostics: diagnostics,
        family: family('fam_skate_base'),
      );
      expect(out.prescription.totalDurationMinutes, 90);
      expect(out.prescription.warmupMinutes, base.warmupMinutes);
      expect(out.prescription.cooldownMinutes, base.cooldownMinutes);
      expect(out.prescription.workMinutes, base.workMinutes + 30);
      expect(out.prescription.title, isNot(contains('60 min')));
      expect(out.reason, contains('90 statt 60 min'));
    });

    test('Zeitfenster geht vor: 60 min verfügbar bleibt 60 min', () {
      final out = adjuster.apply(
        rules: const PersonalRuleSet([skiOutdoorMin90]),
        prescription: prescription('fam_skate_base', 60),
        day: monday,
        availableMinutes: 60,
        diagnostics: diagnostics,
        family: family('fam_skate_base'),
      );
      expect(out.prescription.totalDurationMinutes, 60);
      expect(out.limitations.join(), contains('nur 60 min'));
      expect(out.reason, isNull);
    });

    test('bei Schutzeinschränkung keine Verlängerung', () {
      final out = adjuster.apply(
        rules: const PersonalRuleSet([skiOutdoorMin90]),
        prescription: prescription('fam_skate_base', 60),
        day: monday,
        availableMinutes: 120,
        diagnostics: diagnostics,
        allowIncrease: false,
      );
      expect(out.prescription.totalDurationMinutes, 60);
      expect(out.limitations.join(), contains('ausgesetzt'));
    });

    test('Intervalle werden verlängert, ohne die Intervalle anzufassen', () {
      final intervals = prescription('fam_skate_thresh', 60);
      final out = adjuster.apply(
        rules: const PersonalRuleSet([skiOutdoorMin90]),
        prescription: intervals,
        day: monday,
        availableMinutes: 90,
        diagnostics: diagnostics,
      );
      expect(out.prescription.totalDurationMinutes, 90);
      expect(out.prescription.workMinutes, intervals.workMinutes);
      expect(
        out.prescription.structureDescription,
        startsWith(intervals.structureDescription),
      );
    });

    test('Einstiegsphase kürzt eine lange Einheit', () {
      final long = prescription('fam_skate_long', 120);
      expect(long.totalDurationMinutes, 120);
      final out = adjuster.apply(
        rules: const PersonalRuleSet([rampTwoWeeks]),
        prescription: long,
        day: monday,
        availableMinutes: 180,
        diagnostics: diagnostics,
        family: family('fam_skate_long'),
      );
      expect(out.prescription.totalDurationMinutes, 85); // 84 → 85
    });

    test('Geräteprogramm wird nur in Bibliotheksstufen gekürzt', () {
      final ercolina = prescription('fam_ercolina_dp_endurance', 90);
      final out = adjuster.apply(
        rules: const PersonalRuleSet([
          PersonalTrainingRule(
            id: 'erc-max',
            kind: PersonalRuleKind.maxDuration,
            sport: RuleSportScope.ercolina,
            minutes: 40,
          ),
        ]),
        prescription: ercolina,
        day: monday,
        availableMinutes: 90,
        diagnostics: diagnostics,
        family: family('fam_ercolina_dp_endurance'),
      );
      final variants = family('fam_ercolina_dp_endurance').allowedVariants;
      expect(
        variants.map((v) => v.totalDurationMinutes),
        contains(out.prescription.totalDurationMinutes),
        reason: 'Keine erfundene Dauer für ein Geräteprogramm.',
      );
      expect(
        out.prescription.totalDurationMinutes,
        lessThanOrEqualTo(ercolina.totalDurationMinutes),
      );
    });
  });

  group('Tagesentscheidung', () {
    const builder = XCAthleteStateBuilder();
    const needEngine = TrainingNeedEngine();
    const engine = DailyDecisionEngine();
    final asOf = DateTime.utc(2026, 11, 30, 9);

    List<NormalizedSession> history() => [
      for (var i = 0; i < 8; i++)
        NormalizedSession(
          id: 'h$i',
          title: 'Skating',
          athleteId: 'a',
          source: NormalizedSessionSource.garmin,
          sourceId: 'h$i',
          startedAtUtcUs: asOf
              .subtract(Duration(days: 3 + i * 3))
              .microsecondsSinceEpoch,
          durationSeconds: 6000,
          movingTimeSeconds: 6000,
          modality: XcModality.skiSkating,
          isIndoor: false,
          internalMetrics: const SessionInternalMetrics(
            timeInHrZonesSeconds: {'z2': 6000},
          ),
        ),
    ];

    final snowOnly = DayAvailability(
      date: asOf,
      availableMinutes: 120,
      environment: TrainingEnvironment.outdoorSnow,
      hasSnow: true,
      allowedModalities: const {XcModality.skiSkating, XcModality.skiClassic},
    );

    test('ohne Regeln ist die Entscheidung identisch', () {
      final state = builder.buildState(
        athleteId: 'a',
        asOf: asOf,
        sessions: history(),
      );
      final needs = needEngine.evaluate(state: state);
      final plain = engine.decide(
        state: state,
        needResult: needs,
        availability: snowOnly,
      );
      final empty = engine.decide(
        state: state,
        needResult: needs,
        availability: snowOnly,
        personalRules: PersonalRuleSet.empty,
      );
      expect(empty.toJson(), plain.toJson());
    });

    test('Mindestdauer hebt die verschriebene Einheit und begründet es', () {
      final state = builder.buildState(
        athleteId: 'a',
        asOf: asOf,
        sessions: history(),
      );
      final needs = needEngine.evaluate(state: state);
      final plain = engine.decide(
        state: state,
        needResult: needs,
        availability: snowOnly,
      );
      expect(plain.actionType, CoachingActionType.prescribedWorkout);
      expect(plain.prescribedWorkout!.modality.isSnowSkiing, isTrue);
      const min = PersonalTrainingRule(
        id: 'min',
        kind: PersonalRuleKind.minDuration,
        sport: RuleSportScope.snowSkiing,
        minutes: 110,
      );
      final ruled = engine.decide(
        state: state,
        needResult: needs,
        availability: snowOnly,
        personalRules: const PersonalRuleSet([min]),
      );
      final base = plain.prescribedWorkout!.totalDurationMinutes;
      final expected = base < 110 ? 110 : base;
      expect(ruled.prescribedWorkout!.totalDurationMinutes, expected);
      expect(
        ruled.prescribedWorkout!.modality,
        plain.prescribedWorkout!.modality,
      );
      expect(ruled.backwardTrace['Persönliche Regeln'], isNotNull);
      if (base < 110) {
        expect(ruled.coachingReason, contains('Persönliche Regel'));
      }
    });

    test('Krankheit schlägt jede Regel: Ruhetag bleibt Ruhetag', () {
      final state = builder.buildState(
        athleteId: 'a',
        asOf: asOf,
        sessions: history(),
        subjectiveReadiness: SubjectiveReadinessState(
          recordedAt: asOf,
          illnessSymptoms: const ['Fieber'],
        ),
      );
      final decision = engine.decide(
        state: state,
        needResult: needEngine.evaluate(state: state),
        availability: snowOnly,
        personalRules: const PersonalRuleSet([skiOutdoorMin90]),
      );
      expect(decision.actionType, CoachingActionType.restDay);
      expect(decision.prescribedWorkout, isNull);
    });

    test('moderate Schutzeinschränkung: Mindestdauer ausgesetzt', () {
      final state = builder.buildState(
        athleteId: 'a',
        asOf: asOf,
        sessions: history(),
      );
      final base = needEngine.evaluate(state: state);
      final needs = TrainingNeedResult(
        athleteId: 'a',
        asOf: asOf,
        developmentNeeds: base.developmentNeeds,
        maintenanceNeeds: base.maintenanceNeeds,
        immediateOpportunities: base.immediateOpportunities,
        safetyConstraints: [
          SafetyConstraint(
            id: 'knee',
            severity: SafetyConstraintSeverity.moderate,
            reason: 'Leichte Knieschmerzen',
            evidence: 'Check-in',
            affectedTrainingTypes: const [TrainingNeedType.vo2max],
            recordedAt: asOf,
          ),
        ],
      );
      final plain = engine.decide(
        state: state,
        needResult: needs,
        availability: snowOnly,
      );
      final ruled = engine.decide(
        state: state,
        needResult: needs,
        availability: snowOnly,
        personalRules: const PersonalRuleSet([
          PersonalTrainingRule(
            id: 'min',
            kind: PersonalRuleKind.minDuration,
            minutes: 115,
          ),
        ]),
      );
      if (plain.prescribedWorkout != null) {
        expect(
          ruled.prescribedWorkout!.totalDurationMinutes,
          plain.prescribedWorkout!.totalDurationMinutes,
        );
      }
    });

    WeeklyVolumePlan budget(int today) => WeeklyVolumePlan(
      weekStart: monday,
      targetMinutes: 420,
      factor: 0.7,
      adjustment: VolumeAdjustment.rampUp,
      weekBudgetMinutes: 294,
      doneMinutes: 0,
      todayTargetMinutes: today,
      reason: 'Einstieg: Test.',
    );

    test('fester Ruhetag: Ruhetag mit eigener Begründung', () {
      final state = builder.buildState(
        athleteId: 'a',
        asOf: asOf,
        sessions: history(),
      );
      final decision = engine.decide(
        state: state,
        needResult: needEngine.evaluate(state: state),
        availability: DayAvailability(
          date: asOf,
          availableMinutes: 0,
          allowedModalities: const {},
          isFixedRestDay: true,
        ),
      );
      expect(decision.actionType, CoachingActionType.restDay);
      expect(decision.coachingReason, contains('fester Ruhetag'));
    });

    test('Wochenbudget erreicht: Ruhetag', () {
      final state = builder.buildState(
        athleteId: 'a',
        asOf: asOf,
        sessions: history(),
      );
      final decision = engine.decide(
        state: state,
        needResult: needEngine.evaluate(state: state),
        availability: snowOnly,
        volumePlan: budget(10),
      );
      expect(decision.actionType, CoachingActionType.restDay);
      expect(decision.coachingReason, contains('Umfang'));
    });

    test('Tagesanteil begrenzt die Einheit und wird begründet', () {
      final state = builder.buildState(
        athleteId: 'a',
        asOf: asOf,
        sessions: history(),
      );
      final needs = needEngine.evaluate(state: state);
      final plain = engine.decide(
        state: state,
        needResult: needs,
        availability: snowOnly,
      );
      final capped = engine.decide(
        state: state,
        needResult: needs,
        availability: snowOnly,
        volumePlan: budget(60),
      );
      expect(capped.prescribedWorkout, isNotNull);
      expect(
        capped.prescribedWorkout!.totalDurationMinutes,
        lessThanOrEqualTo(plain.prescribedWorkout!.totalDurationMinutes),
      );
      expect(
        capped.prescribedWorkout!.totalDurationMinutes,
        lessThanOrEqualTo(60),
      );
      expect(capped.coachingReason, contains('Einstieg'));
      expect(capped.backwardTrace['Wochenbudget'], isNotNull);
    });
  });
}
