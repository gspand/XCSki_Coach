import 'dart:io';
import 'package:xc_coach/app/athlete_state_service.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/coach_storage_repository.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/standalone_archive.dart';
import 'package:xc_coach/database/platform_repository.dart';
import 'package:xc_coach/database/race_result_repository.dart';
import 'package:xc_coach/database/training_goal_repository.dart';
import 'package:xc_coach/database/training_plan_repository.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/normalized_session_adapters.dart';
import 'package:xc_coach/external_data/activity_import.dart';
import 'package:xc_coach/external_data/activity_import_repository.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';

const organization = 'local-organization';
const owner = 'local-user';
const privateProfiles = {'own-athlete': 'Jan', 'karina-puercher': 'Karina'};

class CoachStore {
  CoachStore(this.db);
  final GiuliaDatabase db;
  late final platform = PlatformRepository(db);
  late final storage = SqliteCoachStorageRepository(db);
  late final goals = SqliteTrainingGoalRepository(db);
  late final plans = SqliteTrainingPlanRepository(db);
  late final raceResults = SqliteRaceResultRepository(db);
  late final state = AthleteStateService(
    database: db,
    storage: storage,
    goalRepository: goals,
  );
  late final today = CanonicalTodayService(
    stateService: state,
    goalRepository: goals,
    planRepository: plans,
    storage: storage,
  );

  List<AthleteSummary> get athletes => platform
      .visibleAthleteSummaries(userId: owner, organizationId: organization)
      .where(
        (a) =>
            privateProfiles.containsKey(a.id) ||
            platform.appState('xc.profile.${a.id}.enabled') == '1',
      )
      .toList();

  void createProfiles({Map<String, String> profiles = privateProfiles}) {
    final now = DateTime.now().microsecondsSinceEpoch;
    db.transaction(() {
      final exists = db.raw.select('SELECT 1 FROM organization WHERE id = ?', [
        organization,
      ]).isNotEmpty;
      if (exists) {
        _createAthletes(profiles, now);
        return;
      }
      platform.createOrganization(
        id: organization,
        name: 'XC Ski Coach',
        kind: OrganizationKind.private,
        nowUtcUs: now,
      );
      platform.createUser(
        id: owner,
        displayName: 'Privater Coach',
        nowUtcUs: now,
      );
      platform.grantMembership(
        id: 'xc-owner',
        organizationId: organization,
        userId: owner,
        role: PlatformRole.admin,
        nowUtcUs: now,
      );
      _createAthletes(profiles, now);
    });
  }

  void _createAthletes(Map<String, String> profiles, int now) {
    for (final a in profiles.entries) {
      platform.createAthlete(
        id: a.key,
        organizationId: organization,
        name: a.value,
        nowUtcUs: now,
      );
      if (!privateProfiles.containsKey(a.key))
        platform.setAppState(
          key: 'xc.profile.${a.key}.enabled',
          value: '1',
          nowUtcUs: now,
        );
    }
  }

  /// Ein neuer Nutzer ohne Profil durchläuft die Einrichtung. Bestehende
  /// Archive (Jan, Karina oder früher eingerichtete Profile) nie.
  bool get needsOnboarding => athletes.isEmpty;

  /// Legt das Profil aus der Einrichtung an, samt Ziel, Wochenzeiten
  /// (Ruhetage als [WeekdayAvailability.restDay]) und optional dem letzten
  /// eigenen Ergebnis für die Form-Prognose. Gibt die Profil-Id zurück.
  String completeOnboarding(OnboardingData data, {int? nowUtcUs}) {
    final now = nowUtcUs ?? DateTime.now().microsecondsSinceEpoch;
    final id = 'athlete-$now';
    db.transaction(() {
      createProfiles(profiles: {id: data.name.trim()});
      final goal = data.goal;
      if (goal != null) {
        goals.saveGoal(
          TrainingGoal(
            id: 'goal-$now',
            name: goal.name,
            kind: goal.kind,
            priority: GoalPriority.a,
            day: goal.day,
            modality: goal.modality,
            distanceKm: goal.distanceKm,
            targetSeconds: goal.targetSeconds,
            referenceWeeklyMinutes: goal.targetSeconds == null
                ? null
                : data.availability.trainableMinutesPerWeek,
          ),
          id: 'goal-$now',
          organizationId: organization,
          athleteId: id,
          nowUtcUs: now,
        );
      }
      goals.saveAvailability(
        data.availability,
        organizationId: organization,
        athleteId: id,
        nowUtcUs: now,
      );
      for (final result in data.results) {
        raceResults.save(
          result,
          organizationId: organization,
          athleteId: id,
          nowUtcUs: now,
        );
      }
      platform.setAppState(key: 'xc.active', value: id, nowUtcUs: now);
    });
    return id;
  }

  void importFit(String athlete, ExternalActivityImport fit) {
    final now = DateTime.now().microsecondsSinceEpoch;
    db.transaction(() {
      final result = ActivityImportRepository(db).write(
        fit,
        organizationId: organization,
        athleteId: athlete,
        actorUserId: owner,
        importedAtUtcUs: now,
      );
      if (result.athleteId != athlete) {
        throw StateError('Diese FIT-Datei gehört bereits zum anderen Profil.');
      }
      storage.saveNormalizedSession(
        ExternalActivityAdapter.toNormalized(fit, athleteId: athlete),
        nowUtcUs: now,
      );
    });
    today.invalidate(athlete);
  }
}

/// Creates a consistent private snapshot including committed WAL transactions.
/// Publish the finished file only after validation. The caller holds the
/// first-run lock and has not created a live coach database yet.
///
/// [withPrivateProfiles] decides whether a fresh archive starts with the
/// built-in profiles. A new user starts without, and the app's onboarding
/// creates their profile.
void initializeArchive(
  String destination,
  String? source, {
  bool withPrivateProfiles = true,
}) {
  final target = File(destination);
  final lock = File('$destination.lock').openSync(mode: FileMode.append);
  try {
    lock.lockSync(FileLock.exclusive);
    if (target.existsSync()) {
      throw StateError('An diesem Ort existiert bereits ein Trainingsarchiv.');
    }
    final staging = target.parent.createTempSync('xc-archive-');
    try {
      final path = '${staging.path}/coach.db';
      if (source != null) {
        copyGiuliaTrainingArchive(
          source,
          path,
          allowedAthletes: privateProfiles.keys.toSet(),
        );
      }
      final db = GiuliaDatabase.open(path);
      try {
        final store = CoachStore(db);
        if (source == null) {
          store.createProfiles(
            profiles: withPrivateProfiles ? privateProfiles : const {},
          );
        } else {
          if (store.athletes.length != privateProfiles.length) {
            throw const FormatException(
              'Im Archiv fehlen die privaten Profile von Jan oder Karina.',
            );
          }
          if (db.raw.select('PRAGMA quick_check').single.values.single !=
              'ok') {
            throw const FormatException('Archivprüfung fehlgeschlagen.');
          }
        }
        final checkpoint = db.raw
            .select('PRAGMA wal_checkpoint(TRUNCATE)')
            .single;
        if (checkpoint['busy'] != 0 ||
            checkpoint['log'] != checkpoint['checkpointed']) {
          throw StateError(
            'Das Trainingsarchiv konnte nicht vollständig gesichert werden.',
          );
        }
        // Publish a portable single-file checkpoint. The next ordinary app
        // connection re-enables WAL after the file is in its final location.
        final mode = db.raw
            .select('PRAGMA journal_mode=DELETE')
            .single
            .values
            .single;
        if (mode != 'delete') {
          throw StateError(
            'Das Trainingsarchiv konnte nicht als Einzeldatei gesichert werden.',
          );
        }
      } finally {
        db.dispose();
      }
      File(path).renameSync(destination);
    } finally {
      staging.deleteSync(recursive: true);
    }
  } finally {
    lock.closeSync();
  }
}

/// Was die Einrichtung erfasst.
class OnboardingData {
  const OnboardingData({
    required this.name,
    required this.availability,
    this.goal,
    this.results = const [],
  });

  final String name;
  final WeeklyAvailability availability;
  final OnboardingGoal? goal;
  final List<RaceResult> results;
}

class OnboardingGoal {
  const OnboardingGoal({
    required this.name,
    required this.modality,
    this.kind = GoalKind.race,
    this.day,
    this.distanceKm,
    this.targetSeconds,
  });

  final String name;
  final TrainingModality modality;
  final GoalKind kind;
  final CalendarDay? day;
  final double? distanceKm;
  final int? targetSeconds;
}
