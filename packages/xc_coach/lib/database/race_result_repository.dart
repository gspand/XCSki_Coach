/// Eigene Renn- und Zeitlaufergebnisse eines Athleten in SQLite.
library;

import '../domain/training_plan.dart';
import '../intelligence/planning/planning_models.dart';
import '../intelligence/training_need/personal_performance_calibration.dart';
import 'giulia_database.dart';

class SqliteRaceResultRepository {
  const SqliteRaceResultRepository(this.database);

  final GiuliaDatabase database;

  /// Aktive Ergebnisse, das neueste zuerst.
  List<RaceResult> resultsOf(String athleteId) => database.raw
      .select(
        '''SELECT * FROM race_result
            WHERE athlete_id = ? AND archived_at_utc_us IS NULL
            ORDER BY result_date DESC''',
        [athleteId],
      )
      .map(_result)
      .whereType<RaceResult>()
      .toList(growable: false);

  void save(
    RaceResult result, {
    required String organizationId,
    required String athleteId,
    required int nowUtcUs,
  }) => database.raw.execute(
    '''INSERT INTO race_result(
         id, organization_id, athlete_id, name, kind, modality, result_date,
         distance_km, result_seconds, weekly_hours_override,
         created_at_utc_us, updated_at_utc_us)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT(id) DO UPDATE SET
         name = excluded.name, kind = excluded.kind,
         modality = excluded.modality, result_date = excluded.result_date,
         distance_km = excluded.distance_km,
         result_seconds = excluded.result_seconds,
         weekly_hours_override = excluded.weekly_hours_override,
         updated_at_utc_us = excluded.updated_at_utc_us,
         sync_state = 'pending'
       WHERE race_result.athlete_id = excluded.athlete_id''',
    [
      result.id,
      organizationId,
      athleteId,
      result.name,
      result.kind.name,
      result.modality.name,
      result.day.key,
      result.distanceKm,
      result.seconds,
      result.weeklyHoursOverride,
      nowUtcUs,
      nowUtcUs,
    ],
  );

  void archive(String id, {required int nowUtcUs}) => database.raw.execute(
    '''UPDATE race_result
          SET archived_at_utc_us = ?, updated_at_utc_us = ?,
              sync_state = 'pending'
        WHERE id = ?''',
    [nowUtcUs, nowUtcUs, id],
  );

  static RaceResult? _result(Map<String, Object?> row) {
    final modality = TrainingModality.values
        .where((item) => item.name == row['modality'])
        .firstOrNull;
    if (modality == null) return null;
    return RaceResult(
      id: row['id'] as String,
      name: row['name'] as String,
      kind:
          RaceResultKind.values
              .where((item) => item.name == row['kind'])
              .firstOrNull ??
          RaceResultKind.race,
      day: CalendarDay.parse(row['result_date'] as String),
      modality: modality,
      distanceKm: (row['distance_km'] as num).toDouble(),
      seconds: row['result_seconds'] as int,
      weeklyHoursOverride: (row['weekly_hours_override'] as num?)?.toDouble(),
    );
  }
}
