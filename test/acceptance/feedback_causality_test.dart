/// Nachweis des Rückkopplungsschritts: Eine neue Einheit verändert den
/// Zustand und den künftigen Plan des eigenen Athleten kausal und dauerhaft;
/// andere Athleten bleiben unverändert.
///
/// Begriffe: Hier wird nichts «gelernt». Neue Messdaten aktualisieren den
/// Zustand, und benannte Planungsregeln rechnen den Plan neu. Ein Lernen der
/// individuellen Trainingswirkung (Dosis-Wirkung) ist nicht implementiert.
///
/// Kausalität: gleicher Zeitpunkt, gleiche Daten, nur die Einheit
/// unterscheidet sich; die Gegenprobe (Einheit entfernen) stellt Plan und
/// Modellstand exakt wieder her.
///
/// Teil 2 läuft nur mit `XC_REPLAY_DB` auf einer **Kopie** der Datenbank.
/// Jede Echtdaten-Testdatei braucht ihre eigene frische Kopie: `flutter test`
/// führt Dateien parallel aus, und die Tests schreiben in die Kopie.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/athlete_model_service.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/athlete_profile/athlete_profile.dart';
import 'package:xc_coach/intelligence/load/stimulus_models.dart';
import 'package:xc_coach/intelligence/training_need/need_types.dart';
import 'package:xc_coach/intelligence/workout_selection/daily_coaching_decision.dart';
import 'package:xc_ski_coach/coach_store.dart';

typedef PlanContent = List<(String, String, int)>;

PlanContent _content(List<CoachDay> week) => [
  for (final d in week) (d.day.key, d.title, d.minutes),
];

int _minutes(List<CoachDay> week, int from, int to) =>
    week.sublist(from, to + 1).fold(0, (a, d) => a + d.minutes);

NormalizedSession _session(
  String athlete,
  String id,
  DateTime start,
  int minutes,
  XcModality modality, {
  double? hr,
  int? peak,
  double? rpe,
  Map<String, int> zones = const {},
}) => NormalizedSession(
  id: id,
  athleteId: athlete,
  source: NormalizedSessionSource.manual,
  sourceId: id,
  startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
  durationSeconds: minutes * 60,
  movingTimeSeconds: minutes * 60,
  modality: modality,
  isIndoor: false,
  title: 'Rückkopplungstest',
  internalMetrics: SessionInternalMetrics(
    averageHeartRateBpm: hr,
    peakHeartRateBpm: peak,
    rpe: rpe,
    timeInHrZonesSeconds: zones,
  ),
);

/// Plan und Modellstand eines Athleten zu einem festen Zeitpunkt.
({PlanContent plan, List<CoachDay> week, AthleteModelSnapshot model}) _observe(
  CoachStore s,
  String athlete,
  DateTime now,
) {
  s.today.invalidate(athlete);
  final week = s.today.week(athlete, now: now, days: 14);
  // Gespeicherter Plan (Revisionen) und Modellstand werden mitgeschrieben.
  s.plan.days(athlete, now: now);
  final model = s.model.evaluate(athlete, now: now);
  return (plan: _content(week), week: week, model: model);
}

void _print(String s) {
  // ignore: avoid_print
  print(s);
}

void _diff(String who, PlanContent a, PlanContent b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      _print('  $who ${a[i].$1}: ${a[i].$2} ${a[i].$3} min → ${b[i].$2} ${b[i].$3} min');
    }
  }
}

void main() {
  group('Teil 1: synthetisch, Datei-Datenbank', () {
    late Directory dir;
    final now = DateTime(2026, 11, 28, 20);
    const a = 'ath_a';
    const b = 'ath_b';

    setUp(() => dir = Directory.systemTemp.createTempSync('feedback'));
    tearDown(() => dir.deleteSync(recursive: true));

    CoachStore open() {
      final db = GiuliaDatabase.open('${dir.path}/f.db');
      return CoachStore(db);
    }

    test('Wochenbudget: neue Einheit kürzt nur den eigenen Plan, dauerhaft '
        'und umkehrbar', () {
      var s = open();
      final us = now.microsecondsSinceEpoch;
      s.db.raw.execute(
        "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_f', 'Test', 'club', ?, ?)",
        [us, us],
      );
      for (final id in [a, b]) {
        s.onboarding.createAthlete(
          id: id,
          organizationId: 'org_f',
          name: id,
          nowUtcUs: us,
        );
        AthleteProfileRepository(s.db).save(
          AthleteProfile(
            athleteId: id,
            weeklyHoursMax: 3,
            sports: const ['running'],
          ),
          nowUtcUs: us,
        );
      }
      final a0 = _observe(s, a, now);
      final b0 = _observe(s, b, now);

      s.storage.saveNormalizedSession(
        _session(a, 'a-run', now.subtract(const Duration(hours: 3)), 90,
            XcModality.running),
        nowUtcUs: us,
      );
      final a1 = _observe(s, a, now);
      final b1 = _observe(s, b, now);

      // Eigener Plan: heute als trainiert; der Rest der Kalenderwoche
      // (Sonntag) bekommt nur, was vom Wochenbudget bleibt (XC-PLAN-2:
      // Budget je Kalenderwoche, ohne Historie 150 min).
      expect(a1.week.first.doneMinutes, 90);
      expect(90 + _minutes(a1.week, 1, 1), lessThanOrEqualTo(150 + 15));
      expect(
        a1.week.sublist(1, 7).any((d) => d.reason.contains('Wochenbudget')),
        isTrue,
      );
      // Anderer Athlet: identisch.
      expect(b1.plan, b0.plan);
      expect(b1.model.signature, b0.model.signature);

      // Dauerhaft: nach Neustart gilt der neue Stand, alte Revisionen bleiben.
      s.db.dispose();
      s = open();
      final a2 = _observe(s, a, now);
      expect(a2.plan, a1.plan);
      expect(a2.model.signature, a1.model.signature);
      expect(
        s.model.history(a).map((h) => h.signature),
        containsAll([a0.model.signature, a1.model.signature]),
      );
      final changed = [
        for (var i = 0; i < 14; i++)
          if (a0.plan[i] != a1.plan[i]) a0.week[i].day,
      ];
      expect(changed, isNotEmpty);
      for (final day in changed) {
        final versions = s.plan.history(a, day);
        expect(versions.length, greaterThanOrEqualTo(2), reason: day.key);
        expect(versions.last.title, a0.plan[a0.week.indexWhere((d) => d.day == day)].$2);
      }

      // Gegenprobe: Einheit entfernt → Plan und Modellstand wie vorher.
      s.db.raw.execute("DELETE FROM normalized_session_record WHERE id = 'a-run'");
      final a3 = _observe(s, a, now);
      expect(a3.plan, a0.plan);
      expect(a3.model.signature, a0.model.signature);
      s.db.dispose();
    });
  });

  final replay = Platform.environment['XC_REPLAY_DB'];
  group(
    'Teil 2: echte Daten (frische Kopie)',
    () {
      test('Jan, Karina und Neuling: kausal, dauerhaft, getrennt', () {
        final now = DateTime(2026, 11, 28, 20);
        const jan = 'own-athlete';
        const karina = 'karina-puercher';
        const fresh = 'ath_feedback_newcomer';
        var s = CoachStore(GiuliaDatabase.open(replay!));
        final us = now.microsecondsSinceEpoch;
        final org =
            s.db.raw
                    .select("SELECT organization_id FROM athlete WHERE id = ?", [jan])
                    .single['organization_id']
                as String;
        expect(
          s.platform.appState('xc.history.strava.$jan'),
          anyOf(isNull, '0'),
          reason: 'Strava bleibt aus',
        );
        // Einrichtung als TESTEINGABE auf der Kopie (keine echten Angaben).
        s.onboarding.createAthlete(
          id: fresh,
          organizationId: org,
          name: 'Neuer Testathlet',
          nowUtcUs: us,
        );
        AthleteProfileRepository(s.db).save(
          const AthleteProfile(
            athleteId: karina,
            weeklyHoursMax: 3,
            sports: ['ercolina', 'running'],
          ),
          nowUtcUs: us,
        );
        AthleteProfileRepository(s.db).save(
          const AthleteProfile(athleteId: fresh, weeklyHoursMax: 3, sports: ['running']),
          nowUtcUs: us,
        );
        final planRowsBefore =
            s.db.raw.select('SELECT COUNT(*) AS n FROM xc_coach_plan_day').single['n'] as int;

        final athletes = [jan, karina, fresh];
        final base = {for (final a in athletes) a: _observe(s, a, now)};
        final revisionsBase =
            s.db.raw.select('SELECT COUNT(*) AS n FROM xc_coach_plan_day').single['n'] as int;
        expect(revisionsBase, greaterThanOrEqualTo(planRowsBefore));

        // Letzter Stand je Athlet; andere dürfen sich nicht mitverändern.
        final current = {...base};
        void othersUnchanged(String changed) {
          for (final o in athletes.where((x) => x != changed)) {
            final now2 = _observe(s, o, now);
            expect(now2.plan, current[o]!.plan, reason: '$o-Plan nach Einheit von $changed');
            expect(now2.model.signature, current[o]!.model.signature,
                reason: '$o-Zustand nach Einheit von $changed');
          }
        }

        // --- Jan: harter Reiz (HF 172 von HFmax 196, 20 min Zone 5).
        final janBefore = base[jan]!;
        expect(
          s.today.of(jan, now: now).needs.developmentNeeds.map((n) => n.type),
          contains(TrainingNeedType.vo2max),
          reason: 'Vorbedingung: VO2max-Bedarf (letzter harter Reiz alt)',
        );
        // Harter geplanter Tag: VO2max-Bedarf oder der Ski-Stufentest
        // (maximaler Reiz, XC-DIAG). Mit der Steigerungsgrenze (XC-UMFANG-2)
        // kann der Stufentest der einzige harte Tag dieser fünf sein.
        bool plannedHard(CoachDay d) =>
            d.decision?.primaryNeed?.type == TrainingNeedType.vo2max ||
            d.decision?.actionType == CoachingActionType.diagnosticSession;
        final hardBefore = janBefore.week.sublist(1, 6).where(plannedHard);
        expect(
          hardBefore,
          isNotEmpty,
          reason: 'Vorbedingung: harter Tag in den nächsten 5 Tagen geplant',
        );
        final hardStart = now.subtract(const Duration(minutes: 105));
        s.storage.saveNormalizedSession(
          _session(jan, 'feedback-jan-hard', hardStart, 45, XcModality.cycling,
              hr: 172, peak: 184, rpe: 9,
              zones: const {'z3': 900, 'z4': 600, 'z5': 1200}),
          nowUtcUs: us,
        );
        final janAfter = _observe(s, jan, now);
        final janState = s.today.of(jan, now: now).state;
        expect(
          janState.stimulusHistory.entries[StimulusType.vo2max]?.lastObservedAt
              ?.toUtc(),
          hardStart.toUtc(),
          reason: 'Zustand: Einheit als VO2max-Reiz erkannt',
        );
        expect(
          s.today.of(jan, now: now).needs.developmentNeeds.map((n) => n.type),
          isNot(contains(TrainingNeedType.vo2max)),
          reason: 'Regel XC-NEED-HIT: harter Reiz frühestens nach 6 Tagen',
        );
        expect(
          janAfter.week.sublist(1, 6).where(
            (d) =>
                d.decision?.primaryNeed?.type == TrainingNeedType.vo2max ||
                d.decision?.primaryNeed?.type == TrainingNeedType.threshold,
          ),
          isEmpty,
          reason: 'Plan: kein harter VO2max/Schwellen-Tag in den nächsten 5 Tagen',
        );
        final nextHard = janAfter.week.indexWhere(
          (d) =>
              d.decision?.primaryNeed?.type == TrainingNeedType.vo2max ||
              d.decision?.primaryNeed?.type == TrainingNeedType.threshold,
        );
        expect(nextHard == -1 || nextHard >= 6, isTrue,
            reason: 'Nächster harter Tag frühestens 6 Tage nach dem Reiz');
        // Gemessen intensiver Tag: die nächsten zwei Tage ohne Intensität.
        expect(janAfter.week.first.isIntense, isTrue);
        expect(
          janAfter.week.first.doneIntensitySources,
          contains(StimulusEvidenceSource.heartRate),
          reason: 'Zone-5-Zeit: sensorgemessen',
        );
        expect(janAfter.week.sublist(1, 3).any((d) => d.isIntense), isFalse);
        expect(
          janAfter.week.sublist(1, 3).where(plannedHard),
          isEmpty,
          reason: 'Kausal: der vorher geplante harte Tag rückt aus den Folgetagen',
        );
        expect(janAfter.week.first.doneMinutes,
            janBefore.week.first.minutes + 45);
        current[jan] = janAfter;
        othersUnchanged(jan);

        // --- Karina: 90 min Ercolina, Wochenbudget 180 min (Testprofil).
        final kBefore = base[karina]!;
        // Budgetbegrenzte Ruhetage nennen das Budget (XC-UMFANG-2); bei 3 h
        // kann es schon ohne die neue Einheit greifen.
        // Kausal ist: Die echten 90 min kürzen die Folgetage (siehe unten).
        bool budgetNamed(List<CoachDay> w) =>
            w.sublist(1, 7).any((d) => d.reason.contains('Wochenbudget'));
        s.storage.saveNormalizedSession(
          _session(karina, 'feedback-karina', now.subtract(const Duration(hours: 3)),
              90, XcModality.ercolinaDoublePoling, hr: 120),
          nowUtcUs: us,
        );
        final kAfter = _observe(s, karina, now);
        expect(kAfter.week.first.doneMinutes, 90);
        expect(
          budgetNamed(kAfter.week),
          isTrue,
          reason: 'Regel Wochenbudget: echte 90 min zählen im 7-Tage-Fenster',
        );
        expect(
          _minutes(kAfter.week, 1, 6),
          lessThan(_minutes(kBefore.week, 1, 6)),
          reason: 'Künftige Tage enthalten weniger Training',
        );
        expect(
          kAfter.week.every((d) =>
              d.prescription == null ||
              d.prescription!.modality == XcModality.ercolinaDoublePoling ||
              d.prescription!.modality == XcModality.running),
          isTrue,
          reason: 'Ohne Verfügbarkeit gelten die Sportarten aus dem Profil',
        );
        // Lockere echte Einheit (ohne HFmax nicht als intensiv klassifiziert):
        // keine Abstandssperre; die Einheitsart wird nicht erraten.
        expect(kAfter.week.first.isIntense, isFalse);
        for (final d in kAfter.week.sublist(1, 3)) {
          expect(
            d.decision?.rejectedAlternatives.any(
                  (r) => r.reason.contains('tatsächlich intensiv'),
                ) ??
                false,
            isFalse,
            reason: d.day.key,
          );
        }
        current[karina] = kAfter;
        othersUnchanged(karina);

        // --- Neuling: 90 min Lauf, ohne HFmax → Last nicht messbar.
        final nBefore = base[fresh]!;
        s.storage.saveNormalizedSession(
          _session(fresh, 'feedback-new', now.subtract(const Duration(hours: 3)),
              90, XcModality.running, hr: 140),
          nowUtcUs: us,
        );
        final nAfter = _observe(s, fresh, now);
        final nState = s.today.of(fresh, now: now).state;
        expect(nState.dataCoverage.observedTrainingDays28d, 1);
        expect(nState.trainingLoad.measuredLoadDays28d, 0,
            reason: 'Ohne HFmax-Referenz ist die Last nicht gemessen');
        expect(nState.trainingLoad.unmeasuredTrainingDays28d, 1);
        expect(_minutes(nAfter.week, 1, 6), lessThan(_minutes(nBefore.week, 1, 6)),
            reason: 'Regel Wochenbudget');
        current[fresh] = nAfter;
        othersUnchanged(fresh);

        _print('Planänderungen (nur Belege, die Prüfung leisten die Assertions):');
        _diff('Jan', janBefore.plan, janAfter.plan);
        _diff('Karina', kBefore.plan, kAfter.plan);
        _diff('Neuling', nBefore.plan, nAfter.plan);

        // --- Dauerhaft: Neustart, neuer Stand bleibt; alte Revisionen bleiben.
        s.db.dispose();
        s = CoachStore(GiuliaDatabase.open(replay));
        final after = {jan: janAfter, karina: kAfter, fresh: nAfter};
        for (final a in athletes) {
          final reopened = _observe(s, a, now);
          expect(reopened.plan, after[a]!.plan, reason: '$a nach Neustart');
          expect(reopened.model.signature, after[a]!.model.signature);
          final changed = [
            for (var i = 0; i < 14; i++)
              if (base[a]!.plan[i] != after[a]!.plan[i]) base[a]!.week[i].day,
          ];
          expect(changed, isNotEmpty, reason: a);
          for (final day in changed) {
            final versions = s.plan.history(a, day);
            expect(versions.length, greaterThanOrEqualTo(2), reason: '$a ${day.key}');
            expect(versions.first.changeNote, isNotNull);
          }
        }
        expect(
          s.db.raw.select('SELECT COUNT(*) AS n FROM xc_coach_plan_day').single['n'] as int,
          greaterThan(revisionsBase),
          reason: 'Neue Revisionen werden angehängt, alte bleiben',
        );

        // --- Gegenprobe: Einheiten entfernt → exakt der Ausgangsstand.
        s.db.raw.execute(
          "DELETE FROM normalized_session_record WHERE id IN "
          "('feedback-jan-hard', 'feedback-karina', 'feedback-new')",
        );
        for (final a in athletes) {
          final back = _observe(s, a, now);
          expect(back.plan, base[a]!.plan, reason: 'Gegenprobe $a');
          expect(back.model.signature, base[a]!.model.signature,
              reason: 'Gegenprobe $a');
        }
        s.db.dispose();
      });
    },
    skip: replay == null || replay.isEmpty ? 'XC_REPLAY_DB nicht gesetzt' : false,
  );
}
