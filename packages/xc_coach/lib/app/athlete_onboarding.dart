/// Persönliches Onboarding: derselbe Ablauf für jeden Athleten.
///
/// Der Dienst liest ausschließlich Daten des angefragten Athleten und
/// bewertet, welche Schritte erledigt sind. Jede Datenquelle ist optional;
/// ohne externe Integration bleibt die manuelle Erfassung verfügbar.
library;

import '../database/giulia_database.dart';
import '../database/platform_repository.dart';
import '../database/training_goal_repository.dart';
import '../domain/training_plan.dart';
import '../intelligence/athlete_profile/athlete_profile.dart';
import '../intelligence/planning/planning_models.dart';
import '../intelligence/technique/technique_model.dart';
import '../intelligence/training_need/assessment_need.dart';

enum OnboardingStepKey { profile, dataSources, goal, technique, diagnostics }

class OnboardingStep {
  const OnboardingStep({
    required this.key,
    required this.title,
    required this.done,
    required this.summary,
    this.nextAction,
  });

  final OnboardingStepKey key;
  final String title;
  final bool done;
  final String summary;
  final String? nextAction;
}

class DataSourceStatus {
  const DataSourceStatus({
    required this.key,
    required this.label,
    required this.count,
    this.lastAt,
    this.note,
  });

  final String key;
  final String label;
  final int count;
  final DateTime? lastAt;
  final String? note;

  bool get hasData => count > 0;
}

class AthleteOnboarding {
  AthleteOnboarding(this.database);
  final GiuliaDatabase database;

  /// Legt einen Athleten in der Organisation an. Nur Stammdaten; alles
  /// Weitere entsteht über Profil, Ziel, Technik und Daten.
  void createAthlete({
    required String id,
    required String organizationId,
    required String name,
    required int nowUtcUs,
    int? birthYear,
    String? sex,
  }) {
    final platform = PlatformRepository(database);
    database.transaction(() {
      platform.createAthlete(
        id: id,
        organizationId: organizationId,
        name: name,
        birthYear: birthYear,
        sex: sex,
        nowUtcUs: nowUtcUs,
      );
      platform.setAppState(
        key: 'xc.profile.$id.enabled',
        value: '1',
        nowUtcUs: nowUtcUs,
      );
    });
  }

  List<DataSourceStatus> dataSources(String athleteId) {
    DataSourceStatus sessions(String source, String label, {String? note}) {
      final row = database.raw
          .select(
            '''SELECT COUNT(*) AS n, MAX(started_at_utc_us) AS last
             FROM normalized_session_record
            WHERE athlete_id = ? AND source = ?''',
            [athleteId, source],
          )
          .single;
      final last = row['last'] as int?;
      return DataSourceStatus(
        key: source,
        label: label,
        count: row['n'] as int,
        lastAt: last == null
            ? null
            : DateTime.fromMicrosecondsSinceEpoch(last, isUtc: true),
        note: note,
      );
    }

    final wellness = database.raw.select(
      'SELECT COUNT(*) AS n, MAX(key) AS last FROM app_state WHERE key GLOB ?',
      ['xc.personal.$athleteId.day.*.summary'],
    ).single;
    final wellnessLast = (wellness['last'] as String?)?.split('.day.').last;
    final power = database.raw
        .select(
          '''SELECT COUNT(*) AS n FROM normalized_session_record
          WHERE athlete_id = ? AND source <> 'ercolina'
            AND json_extract(data_json, '\$.externalMetrics.averagePowerWatt') > 0''',
          [athleteId],
        )
        .single;
    final tests = database.raw
        .select(
          '''SELECT COUNT(*) AS n, MAX(started_at_utc_us) AS last
           FROM performance_test WHERE athlete_id = ?''',
          [athleteId],
        )
        .single;
    final stravaEnabled =
        PlatformRepository(database).appState('xc.history.strava.$athleteId') ==
        '1';
    final strava = sessions('strava', 'Strava');
    return [
      sessions('garmin', 'Garmin-Aktivitäten'),
      DataSourceStatus(
        key: 'garmin_wellness',
        label: 'Garmin-Tageswerte (Schlaf, HRV, Ruhepuls)',
        count: wellness['n'] as int,
        lastAt: wellnessLast == null
            ? null
            : DateTime.tryParse(wellnessLast.split('.').first),
      ),
      DataSourceStatus(
        key: strava.key,
        label: strava.label,
        count: strava.count,
        lastAt: strava.lastAt,
        note: strava.count == 0
            ? null
            : (stravaEnabled
                  ? 'Historie freigegeben (dedupliziert)'
                  : 'Historie nicht freigegeben – fließt nicht in die Belastung ein'),
      ),
      sessions('ercolina', 'Ercolina'),
      DataSourceStatus(
        key: 'power',
        label: 'Leistungsmesser (z. B. Favero) in Aktivitäten',
        count: power['n'] as int,
      ),
      DataSourceStatus(
        key: 'lactate',
        label: 'Leistungsdiagnostik / Laktattests',
        count: tests['n'] as int,
        lastAt: tests['last'] == null
            ? null
            : DateTime.fromMicrosecondsSinceEpoch(
                tests['last'] as int,
                isUtc: true,
              ),
      ),
      sessions(
        'manual',
        'Manuell erfasste Einheiten',
        note: 'Immer verfügbar, auch ohne Geräte',
      ),
    ];
  }

  List<OnboardingStep> steps(
    String athleteId, {
    DateTime? now,
    List<AssessmentNeed> informationNeeds = const [],
  }) {
    final moment = now ?? DateTime.now();
    final profile = AthleteProfileRepository(database).load(athleteId);
    final sources = dataSources(athleteId);
    final withData = sources.where((s) => s.hasData).toList();
    final goals = SqliteTrainingGoalRepository(database).goalsOf(athleteId);
    final goal = TrainingGoal.primary(goals, CalendarDay.ofLocal(moment));
    final discipline = switch (goal?.modality) {
      TrainingModality.skiSkating => TechniqueDiscipline.skating,
      TrainingModality.skiClassic => TechniqueDiscipline.classic,
      _ => null,
    };
    final technique = TechniqueProfile.from(
      TechniqueAssessmentRepository(database).of(athleteId),
      asOf: moment.toUtc(),
    );
    final relevant = discipline == null
        ? const <TechniqueSkillState>[]
        : technique.relevantStates(discipline);
    final assessed = relevant.where((s) => s.isKnown).length;

    return [
      OnboardingStep(
        key: OnboardingStepKey.profile,
        title: 'Athletenprofil',
        done: profile.isComplete,
        summary: profile.isComplete
            ? 'Vollständig'
            : 'Offen: ${profile.missingFields.join(', ')}',
        nextAction: profile.isComplete
            ? null
            : 'Wochenstunden, Sportarten, Erfahrung und Geräte eintragen',
      ),
      OnboardingStep(
        key: OnboardingStepKey.dataSources,
        title: 'Datenquellen',
        done: withData.isNotEmpty,
        summary: withData.isEmpty
            ? 'Noch keine Trainingsdaten – manuelle Erfassung möglich'
            : withData.map((s) => '${s.label} (${s.count})').join(', '),
        nextAction: withData.isEmpty
            ? 'Garmin oder Strava verbinden oder erste Einheit manuell erfassen'
            : null,
      ),
      OnboardingStep(
        key: OnboardingStepKey.goal,
        title: 'Ziel',
        done: goal != null,
        summary: goal == null
            ? 'Kein Ziel hinterlegt'
            : '${goal.name}${goal.distanceKm == null ? '' : ', ${goal.distanceKm!.toStringAsFixed(0)} km'}',
        nextAction: goal == null
            ? 'Wettkampf oder Leistungsziel mit Datum anlegen'
            : null,
      ),
      OnboardingStep(
        key: OnboardingStepKey.technique,
        title: 'Technikprofil',
        done: discipline != null && assessed == relevant.length,
        summary: discipline == null
            ? 'Erst nach einem Ski-Ziel bewertbar'
            : '$assessed von ${relevant.length} relevanten Fertigkeiten bewertet',
        nextAction: discipline == null || assessed == relevant.length
            ? null
            : 'Selbsteinschätzung ausfüllen; Trainer- oder Videobewertung ergänzt sie',
      ),
      OnboardingStep(
        key: OnboardingStepKey.diagnostics,
        title: 'Leistungsdiagnostik',
        done: informationNeeds.isEmpty,
        summary: informationNeeds.isEmpty
            ? 'Keine offenen Diagnostikfragen'
            : informationNeeds.map((n) => n.type.label).toSet().join(', '),
        nextAction: informationNeeds.isEmpty
            ? null
            : informationNeeds.first.reasons.last,
      ),
    ];
  }
}
