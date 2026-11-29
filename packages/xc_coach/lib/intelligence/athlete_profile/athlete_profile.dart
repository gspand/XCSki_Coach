import 'dart:convert';

import '../../database/giulia_database.dart';

/// Persönliches Athletenprofil. Jedes Feld ist optional: ein fehlender Wert
/// bleibt `null` bzw. leer und wird nie geschätzt.
class AthleteProfile {
  const AthleteProfile({
    required this.athleteId,
    this.trainingYears,
    this.sports = const [],
    this.weeklyHoursMax,
    this.devices = const [],
    this.limitations,
    this.preferences,
  });

  final String athleteId;
  final double? trainingYears;
  final List<String> sports;
  final double? weeklyHoursMax;
  final List<String> devices;
  final String? limitations;
  final String? preferences;

  /// Angaben, die für eine individuelle Planung fehlen. Reihenfolge =
  /// Priorität. Der Wochenumfang fehlt nie: ohne eigenen Wert entscheidet
  /// der Coach (XC-UMFANG-4).
  List<String> get missingFields => [
    if (sports.isEmpty) 'sports',
    if (trainingYears == null) 'trainingYears',
    if (devices.isEmpty) 'devices',
  ];

  bool get isComplete => missingFields.isEmpty;

  /// [missingFields] in Worten.
  static String fieldLabel(String field) => switch (field) {
    'sports' => 'Sportarten',
    'trainingYears' => 'Trainingsjahre',
    'devices' => 'Geräte',
    _ => field,
  };
}

/// Liest und schreibt das Profil je Athlet. Athleten ohne Eintrag erhalten
/// ein leeres Profil, nie ein Standardprofil einer anderen Person.
class AthleteProfileRepository {
  AthleteProfileRepository(this.db);

  final GiuliaDatabase db;

  AthleteProfile load(String athleteId) {
    final rows = db.raw.select(
      'SELECT * FROM athlete_profile WHERE athlete_id = ?',
      [athleteId],
    );
    if (rows.isEmpty) return AthleteProfile(athleteId: athleteId);
    final r = rows.single;
    return AthleteProfile(
      athleteId: athleteId,
      trainingYears: (r['training_years'] as num?)?.toDouble(),
      sports: _list(r['sports_json'] as String),
      weeklyHoursMax: (r['weekly_hours_max'] as num?)?.toDouble(),
      devices: _list(r['devices_json'] as String),
      limitations: r['limitations'] as String?,
      preferences: r['preferences'] as String?,
    );
  }

  void save(AthleteProfile p, {required int nowUtcUs}) {
    db.raw.execute(
      '''
      INSERT INTO athlete_profile (
        athlete_id, training_years, sports_json, weekly_hours_max,
        devices_json, limitations, preferences, updated_at_utc_us
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(athlete_id) DO UPDATE SET
        training_years = excluded.training_years,
        sports_json = excluded.sports_json,
        weekly_hours_max = excluded.weekly_hours_max,
        devices_json = excluded.devices_json,
        limitations = excluded.limitations,
        preferences = excluded.preferences,
        updated_at_utc_us = excluded.updated_at_utc_us
      ''',
      [
        p.athleteId,
        p.trainingYears,
        jsonEncode(p.sports),
        p.weeklyHoursMax,
        jsonEncode(p.devices),
        p.limitations,
        p.preferences,
        nowUtcUs,
      ],
    );
  }

  static List<String> _list(String json) =>
      (jsonDecode(json) as List).cast<String>();
}
