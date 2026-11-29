import 'dart:convert';

import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'race_forecast_model.dart';

/// Speichert die tägliche Rennzeitprognose. Pro Athlet und Tag gibt es genau
/// eine Zeile; ein erneuter Lauf desselben Tages ersetzt sie.
class RaceForecastRepository {
  RaceForecastRepository(this.database);

  final GiuliaDatabase database;

  /// Letzter gespeicherter Stand vor [day], also der Vorgänger für die
  /// heutige Berechnung.
  RaceForecastSnapshot? latestBefore(String athleteId, CalendarDay day) {
    final rows = database.raw.select(
      '''SELECT * FROM race_forecast_snapshot
         WHERE athlete_id = ? AND forecast_day < ?
         ORDER BY forecast_day DESC LIMIT 1''',
      [athleteId, day.key],
    );
    return rows.isEmpty ? null : _fromRow(rows.first);
  }

  List<RaceForecastSnapshot> history(String athleteId) {
    final rows = database.raw.select(
      'SELECT * FROM race_forecast_snapshot WHERE athlete_id = ? '
      'ORDER BY forecast_day',
      [athleteId],
    );
    return [for (final r in rows) _fromRow(r)];
  }

  void save({
    required String athleteId,
    required RaceForecastSnapshot snapshot,
    required int nowUtcUs,
  }) {
    database.raw.execute(
      '''INSERT OR REPLACE INTO race_forecast_snapshot (
           athlete_id, forecast_day, model_version, distance_km,
           central_seconds, low_seconds, high_seconds, status, basis_key,
           basis_day, basis_age_days, form_factor, fatigue_tsb, inputs_json,
           reasoning, created_at_utc_us)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        athleteId,
        snapshot.day.key,
        ForecastRules.modelVersion,
        snapshot.distanceKm,
        snapshot.centralSeconds,
        snapshot.lowSeconds,
        snapshot.highSeconds,
        _statusToDb(snapshot.status),
        snapshot.basis.key,
        snapshot.basis.day.key,
        snapshot.basisAgeDays,
        snapshot.formFactor,
        snapshot.fatigueTsb,
        snapshot.inputsJson,
        snapshot.reasoning,
        nowUtcUs,
      ],
    );
  }

  // Die Werte entsprechen der CHECK-Constraint in schema.dart (snake_case).
  static String _statusToDb(ForecastStatus s) => switch (s) {
    ForecastStatus.newBasis => 'new_basis',
    ForecastStatus.carriedForward => 'carried_forward',
    ForecastStatus.stale => 'stale',
  };

  static ForecastStatus _statusFromDb(String v) => switch (v) {
    'new_basis' => ForecastStatus.newBasis,
    'carried_forward' => ForecastStatus.carriedForward,
    'stale' => ForecastStatus.stale,
    _ => throw StateError('Unbekannter Prognosestatus: $v'),
  };

  RaceForecastSnapshot _fromRow(Map<String, Object?> row) {
    final j = jsonDecode(row['inputs_json']! as String) as Map<String, dynamic>;
    final basisDay = CalendarDay.parse(j['basis_day'] as String);
    return RaceForecastSnapshot(
      day: CalendarDay.parse(row['forecast_day']! as String),
      distanceKm: (row['distance_km']! as num).toDouble(),
      centralSeconds: (row['central_seconds']! as num).toInt(),
      lowSeconds: (row['low_seconds']! as num).toInt(),
      highSeconds: (row['high_seconds']! as num).toInt(),
      status: _statusFromDb(row['status']! as String),
      basis: ForecastBasis(
        key: j['basis_key'] as String,
        day: basisDay,
        distanceKm: (j['basis_km'] as num).toDouble(),
        seconds: (j['basis_seconds'] as num).toInt(),
      ),
      basisAgeDays: (row['basis_age_days']! as num).toInt(),
      formFactor: (row['form_factor']! as num).toDouble(),
      alternativeSeconds: [
        for (final s in j['alternative_seconds'] as List) (s as num).toInt(),
      ],
      signature: j['signature'] as String,
      reasoning: row['reasoning']! as String,
      fatigueTsb: (row['fatigue_tsb'] as num?)?.toDouble(),
    );
  }
}
