import 'dart:convert';

import '../../database/giulia_database.dart';
import 'athlete_capacity_state.dart';

/// Liest Garmin-VO₂max-Schätzwerke aus dem Gerätearchiv (`app_state`).
///
/// Dieselbe Quelle wie die Formfaktor-Berechnung in `RaceEstimate`. Es werden
/// nur Werte ausgegeben, die nicht nach [asOf] liegen. Der Laufwert
/// (`generic`) ist die Basis, weil Skating dem Laufen am nächsten liegt.
List<DeviceVo2Observation> readDeviceVo2Observations(
  GiuliaDatabase db, {
  required String athleteId,
  required DateTime asOf,
}) {
  final prefix = 'xc.personal.$athleteId.day.';
  final rows = db.raw.select(
    "SELECT key, value FROM app_state WHERE key GLOB ?",
    ['$prefix*.vo2'],
  );
  final observations = <DeviceVo2Observation>[];
  for (final row in rows) {
    final key = row['key'] as String;
    final day = key.substring(prefix.length, key.length - '.vo2'.length);
    final date = DateTime.tryParse('${day}T00:00:00Z');
    if (date == null || date.isAfter(asOf)) continue;
    final decoded = jsonDecode(row['value'] as String);
    if (decoded is! List || decoded.isEmpty || decoded.first is! Map) continue;
    final generic = (decoded.first as Map)['generic'];
    final x = generic is Map
        ? generic['vo2MaxPreciseValue'] ?? generic['vo2MaxValue']
        : null;
    if (x is num && x > 0) {
      observations.add(
        DeviceVo2Observation(date: date, value: x.toDouble(), source: 'garmin'),
      );
    }
  }
  return observations;
}
