/// Abnahme des vollständigen Regelkreises für mehrere Athleten.
///
/// Onboarding → Daten → Physiologie und Technik → Zustand → Prognosestatus →
/// Limiter → Plan → neue Einheit → aktualisierter Zustand und Plan.
///
/// Teil 1 läuft immer (synthetische Athleten im Speicher).
/// Teil 2 läuft nur mit `XC_REPLAY_DB` auf einer **Kopie** der Datenbank; die
/// Kopie wird beschrieben (Modellstände, Testeingaben), niemals das Original.
///
/// Software-Test: belegt Datenfluss, Trennung und Nachvollziehbarkeit, nicht
/// die Prognosegüte oder Trainingswirkung.
/// Jede Echtdaten-Testdatei braucht ihre eigene frische Kopie: `flutter test`
/// führt Dateien parallel aus, und die Tests schreiben in die Kopie.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/athlete_model_service.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/training_goal_repository.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/athlete_profile/athlete_profile.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/technique/technique_model.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/race_forecast_service.dart';

void _print(String s) {
  // ignore: avoid_print
  print(s);
}

void _report(String title, AthleteModelSnapshot s) {
  final d = s.document;
  _print(
    '\n=== $title (${s.athleteId}, Stand ${s.asOf.toIso8601String()}) ===',
  );
  _print('Profil: ${jsonEncode(d['profile'])}');
  _print('Ziel: ${jsonEncode(d['goal'])}');
  _print('Abdeckung: ${jsonEncode(d['coverage'])}');
  for (final e in s.capacity.entries) {
    final c = (e.value as Map).cast<String, dynamic>();
    _print(
      '  ${c['label']}: ${c['kind']} ${c['value'] ?? '-'} ${c['unit'] ?? ''}'
      '${c['reason'] == null ? '' : ' — ${c['reason']}'}',
    );
  }
  _print('Technik: ${jsonEncode(d['technique'])}');
  for (final l in s.limiters) {
    _print(
      '  Limiter ${l['label']} '
      '[${l['dataGap'] == true ? 'Datenlücke' : l['confidence']}]: ${l['reason']}',
    );
  }
  for (final n in s.diagnostics) {
    _print('  Diagnostik: ${n['label']} (${n['priority']})');
  }
  _print(
    'Bedarfe: ${[for (final n in d['needs'] as List) '${n['label']} (${n['priority']}, ${n['confidence']})'].join('; ')}',
  );
  _print('Bereitschaft: ${jsonEncode(d['readiness'])}');
  _print('Prognose: ${jsonEncode(s.forecast)}');
  final dec = s.decision;
  _print(
    'Empfehlung: ${dec['title'] ?? dec['action']} | ${dec['intensity'] ?? ''} | '
    'Quelle: ${dec['intensitySource'] ?? '-'}',
  );
  _print('  Grund: ${dec['reason']}');
  for (final c in dec['techniqueCues'] as List) {
    _print(
      '  Technik: ${c['skill']} – ${c['focus']} | Übung: ${c['drill']} (${c['basis']})',
    );
  }
  if (s.plan.isNotEmpty) _print('Plan (Vorschlag):');
  for (final p in s.plan) {
    _print(
      '  ${p['day']}: ${p['title']} ${p['minutes']} min'
      '${p['intensity'] == null ? '' : ' · ${p['intensity']}'}'
      '${p['need'] == null ? '' : ' · ${p['need']}'}',
    );
  }
}

NormalizedSession _session(
  String athlete,
  String id,
  DateTime at,
  int minutes, {
  XcModality modality = XcModality.skiSkating,
  double? hr,
}) => NormalizedSession(
  id: id,
  athleteId: athlete,
  source: NormalizedSessionSource.manual,
  sourceId: id,
  startedAtUtcUs: at.microsecondsSinceEpoch,
  durationSeconds: minutes * 60,
  movingTimeSeconds: minutes * 60,
  modality: modality,
  isIndoor: false,
  title: id,
  internalMetrics: SessionInternalMetrics(averageHeartRateBpm: hr),
);

void _printSteps(CoachStore store, String athlete, DateTime now) {
  final needs = store.today.of(athlete, now: now).needs.informationNeeds;
  for (final step in store.onboarding.steps(
    athlete,
    now: now,
    informationNeeds: needs,
  )) {
    _print(
      '  Schritt ${step.title}: ${step.done ? 'erledigt' : 'offen'} – ${step.summary}'
      '${step.nextAction == null ? '' : ' → ${step.nextAction}'}',
    );
  }
}

void main() {
  group('Teil 1: gleicher Ablauf, individuelle Ergebnisse (synthetisch)', () {
    late GiuliaDatabase db;
    late CoachStore store;
    final now = DateTime.utc(2026, 11, 28, 7);
    const a = 'ath_skater';
    const b = 'ath_newcomer';

    setUp(() {
      db = GiuliaDatabase.inMemory();
      final us = now.microsecondsSinceEpoch;
      db.raw.execute(
        "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_t', 'Test', 'club', ?, ?)",
        [us, us],
      );
      store = CoachStore(db);
      for (final id in [a, b]) {
        store.onboarding.createAthlete(
          id: id,
          organizationId: 'org_t',
          name: id,
          nowUtcUs: us,
        );
      }
      // Athlet A: Skating-Ziel, Profil, Trainerbewertung, Einheiten mit HF.
      AthleteProfileRepository(db).save(
        const AthleteProfile(
          athleteId: a,
          weeklyHoursMax: 8,
          sports: ['skiSkating', 'running'],
          trainingYears: 5,
          devices: ['hrStrap'],
        ),
        nowUtcUs: us,
      );
      SqliteTrainingGoalRepository(db).saveGoal(
        TrainingGoal(
          name: 'Testrennen Skating',
          kind: GoalKind.race,
          modality: TrainingModality.skiSkating,
          day: CalendarDay(2027, 2, 20),
          distanceKm: 42,
          targetSeconds: 3 * 3600,
        ),
        id: 'goal-a',
        organizationId: 'org_t',
        athleteId: a,
        nowUtcUs: us,
      );
      TechniqueAssessmentRepository(db).add(
        TechniqueAssessment(
          id: 'a-g3',
          athleteId: a,
          skill: TechniqueSkill.skateG3,
          rating: 2,
          source: TechniqueSource.coach,
          assessedAt: DateTime.utc(2026, 11, 20),
        ),
        nowUtcUs: us,
      );
      for (var d = 2; d <= 26; d += 2) {
        store.storage.saveNormalizedSession(
          _session(
            a,
            'a$d',
            now.subtract(Duration(days: d)),
            60,
            modality: XcModality.running,
            hr: 140,
          ),
          nowUtcUs: us,
        );
      }
      // Athlet B: nur angelegt, Klassisch-Ziel, keine Daten.
      SqliteTrainingGoalRepository(db).saveGoal(
        TrainingGoal(
          name: 'Testrennen Klassisch',
          kind: GoalKind.race,
          modality: TrainingModality.skiClassic,
          day: CalendarDay(2027, 3, 1),
          distanceKm: 30,
        ),
        id: 'goal-b',
        organizationId: 'org_t',
        athleteId: b,
        nowUtcUs: us,
      );
    });

    tearDown(() => db.raw.dispose());

    test(
      'Profile, Diagnostik, Limiter und Empfehlungen unterscheiden sich',
      () {
        final sa = store.model.evaluate(a, now: now, planDays: 7);
        final sb = store.model.evaluate(b, now: now, planDays: 7);
        _report('Synthetisch A', sa);
        _report('Synthetisch B', sb);

        expect(sa.document['athleteId'], a);
        expect(sb.document['athleteId'], b);
        final techA = sa.limiters.firstWhere((l) => l['key'] == 'technique');
        expect(techA['dataGap'], isFalse);
        expect(techA['confidence'], 'mittel');
        expect(sb.limiters.where((l) => l['dataGap'] != true), isEmpty);
        final diagB = sb.diagnostics.map((d) => d['id']).toSet();
        expect(
          diagB,
          containsAll(['info_aerobic_reference', 'info_technique']),
        );
        expect(diagB, isNot(contains('info_ercolina_calib')));
        expect(sb.forecast['level'], 'notComputable');
        expect(
          (sb.document['coverage'] as Map)['trainingDays28d'],
          0,
          reason: 'Keine Einheiten von A dürfen bei B auftauchen',
        );
        expect(sa.decision['title'], isNot(sb.decision['title']));

        final steps = store.onboarding.steps(b, now: now);
        expect(steps.firstWhere((s) => s.key.name == 'profile').done, isFalse);
        expect(steps.firstWhere((s) => s.key.name == 'goal').done, isTrue);
      },
    );

    test('Neue Einheit verändert nur den Zustand dieses Athleten', () {
      final a1 = store.model.evaluate(a, now: now, planDays: 0);
      final b1 = store.model.evaluate(b, now: now, planDays: 0);
      store.storage.saveNormalizedSession(
        _session(
          b,
          'b-first',
          now.subtract(const Duration(hours: 2)),
          50,
          modality: XcModality.skiClassic,
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
      store.today.invalidate(b);
      final later = now.add(const Duration(minutes: 5));
      final b2 = store.model.evaluate(b, now: later, planDays: 0);
      store.today.invalidate(a);
      final a2 = store.model.evaluate(a, now: later, planDays: 0);

      final changes = describeModelChanges(b1, b2);
      _print('\nÄnderungen B: ${changes.join(' | ')}');
      expect((b2.document['coverage'] as Map)['trainingDays28d'], 1);
      expect(changes.any((c) => c.contains('trainingDays28d')), isTrue);
      expect(a2.signature, a1.signature, reason: 'A darf sich nicht ändern');
      expect(store.model.history(b).length, 2);
      expect(
        store.model.history(a).length,
        1,
        reason: 'gleicher Stand, keine neue Zeile',
      );
    });
  });

  final replay = Platform.environment['XC_REPLAY_DB'];
  group(
    'Teil 2: echte Daten (Kopie)',
    () {
      late GiuliaDatabase db;
      late CoachStore store;

      setUpAll(() {
        db = GiuliaDatabase.open(replay!);
        store = CoachStore(db);
      });
      tearDownAll(() => db.dispose());

      int planRows() =>
          db.raw
                  .select('SELECT COUNT(*) AS n FROM xc_coach_plan_day')
                  .single['n']
              as int;

      test('Jan: Radeinheit 27.11. durchläuft den ganzen Regelkreis', () {
        const jan = 'own-athlete';
        final plansBefore = planRows();
        final before = DateTime.utc(2026, 11, 27, 6);
        final after = DateTime.utc(2026, 11, 27, 19);

        // Profilangaben aus Jans eigener Aussage (≈ 10 h/Woche).
        AthleteProfileRepository(db).save(
          const AthleteProfile(
            athleteId: jan,
            weeklyHoursMax: 10,
            sports: ['skiSkating', 'ercolina', 'cycling', 'running'],
            devices: ['garmin', 'ercolina', 'lactateScout', 'favero'],
          ),
          nowUtcUs: before.microsecondsSinceEpoch,
        );
        _print('\nOnboarding Jan:');
        for (final s in store.onboarding.dataSources(jan)) {
          _print(
            '  Quelle ${s.label}: ${s.count}'
            '${s.lastAt == null ? '' : ', zuletzt ${s.lastAt!.toIso8601String().substring(0, 10)}'}'
            '${s.note == null ? '' : ' (${s.note})'}',
          );
        }

        store.today.invalidate(jan);
        RaceForecastService.refresh(
          store,
          jan,
          distanceKm: 50,
          targetSeconds: 8100,
          now: before,
        );
        final s1 = store.model.evaluate(jan, now: before);
        _printSteps(store, jan, before);
        _report('Jan vor der Einheit', s1);

        store.today.invalidate(jan);
        RaceForecastService.refresh(
          store,
          jan,
          distanceKm: 50,
          targetSeconds: 8100,
          now: after,
        );
        final s2 = store.model.evaluate(jan, now: after);
        _report('Jan nach der Einheit', s2);
        _print(
          '\nZustandsänderung durch neue Daten (Jan, Radeinheit 27.11.):\n  '
          '${describeModelChanges(s1, s2).join('\n  ')}',
        );

        // TESTEINGABE, nicht Jans Einschätzung: zeigt, wie Technik wirkt.
        TechniqueAssessmentRepository(db).add(
          TechniqueAssessment(
            id: 'replay-test-g2-${DateTime.now().microsecondsSinceEpoch}',
            athleteId: jan,
            skill: TechniqueSkill.skateG2,
            rating: 2,
            source: TechniqueSource.self,
            assessedAt: after,
            note: 'TESTWERT im Replay – keine echte Einschätzung',
          ),
          nowUtcUs: after.microsecondsSinceEpoch,
        );
        store.today.invalidate(jan);
        final s3 = store.model.evaluate(
          jan,
          now: after.add(const Duration(minutes: 1)),
        );
        _report('Jan mit TEST-Technikeingabe (G2 = 2/5, selbst)', s3);
        _print(
          '\nWirkung der Technikeingabe:\n  '
          '${describeModelChanges(s2, s3).join('\n  ')}',
        );

        final cov2 = (s2.document['coverage'] as Map).cast<String, dynamic>();
        expect(cov2['loadCoverageWithEstimates28d'], greaterThan(0.8));
        // Gemessenes ist getrennt ausgewiesen und nie größer als mit Schätzungen.
        expect(
          cov2['loadCoverageMeasured28d'],
          lessThanOrEqualTo(cov2['loadCoverageWithEstimates28d'] as num),
        );
        expect(
          s3.limiters.any(
            (l) => l['key'] == 'technique' && l['dataGap'] != true,
          ),
          isTrue,
        );
        expect(planRows(), plansBefore, reason: 'Planrevisionen unverändert');
      });

      test('Karina: ohne Garmin und ohne Ziel, Ercolina-Einheit 23.11.', () {
        const karina = 'karina-puercher';
        final before = DateTime.utc(2026, 11, 23, 16);
        final after = DateTime.utc(2026, 11, 23, 19);
        _print('\nOnboarding Karina:');
        for (final s in store.onboarding.dataSources(karina)) {
          _print('  Quelle ${s.label}: ${s.count}');
        }
        store.today.invalidate(karina);
        final k1 = store.model.evaluate(karina, now: before);
        _printSteps(store, karina, before);
        _report('Karina vor der Einheit', k1);
        store.today.invalidate(karina);
        final k2 = store.model.evaluate(karina, now: after);
        _report('Karina nach der Einheit', k2);
        _print(
          '\nZustandsänderung durch neue Daten (Karina, Ercolina 23.11.):\n  '
          '${describeModelChanges(k1, k2).join('\n  ')}',
        );

        expect(k2.athleteId, karina);
        expect(k2.forecast['level'], 'notComputable');
        final cov = (k2.document['coverage'] as Map).cast<String, dynamic>();
        expect(cov['deviceRestDays28d'], 0);
        expect(
          store.onboarding
              .dataSources(karina)
              .firstWhere((s) => s.key == 'garmin')
              .count,
          0,
        );
      });

      test('Neuer Athlet in derselben Datenbank: keine Vermischung', () {
        const fresh = 'ath_replay_newcomer';
        final now = DateTime.utc(2026, 11, 28, 8);
        final org =
            db.raw
                    .select(
                      "SELECT organization_id FROM athlete WHERE id = 'own-athlete'",
                    )
                    .single['organization_id']
                as String;
        if (db.raw.select('SELECT 1 FROM athlete WHERE id = ?', [
          fresh,
        ]).isEmpty) {
          store.onboarding.createAthlete(
            id: fresh,
            organizationId: org,
            name: 'Neuer Testathlet',
            nowUtcUs: now.microsecondsSinceEpoch,
          );
        }
        final n1 = store.model.evaluate(fresh, now: now, planDays: 7);
        _report('Neuer Athlet', n1);
        _printSteps(store, fresh, now);
        final cov = (n1.document['coverage'] as Map).cast<String, dynamic>();
        expect(cov['trainingDays28d'], 0);
        expect(cov['deviceRestDays28d'], 0);
        expect(n1.document['goal'], isNull);
        expect(
          n1.capacity.values.every((c) => (c as Map)['kind'] != 'measured'),
          isTrue,
        );
      });
    },
    skip: replay == null || replay.isEmpty
        ? 'XC_REPLAY_DB nicht gesetzt'
        : false,
  );
}
