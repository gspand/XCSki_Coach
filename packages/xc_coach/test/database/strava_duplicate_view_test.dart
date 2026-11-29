import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';

void _insert(
  GiuliaDatabase db, {
  required String id,
  required String source,
  required int startUtcUs,
  required int duration,
  String modality = 'cycling',
}) {
  db.raw.execute(
    '''INSERT INTO normalized_session_record
      (id, athlete_id, source, source_id, started_at_utc_us, duration_seconds,
       moving_time_seconds, modality, technique, provenance, is_indoor, title,
       data_json, created_at_utc_us, analysis_json)
      VALUES (?, 'own-athlete', ?, ?, ?, ?, ?, ?, 'unknown', 'test', 0, 'Ride',
       '{"source":"$source"}', 0, NULL)''',
    [id, source, id, startUtcUs, duration, duration, modality],
  );
}

void main() {
  test('strava duplicate of a garmin ride is hidden from the planning view', () {
    final db = GiuliaDatabase.inMemory();
    addTearDown(db.raw.dispose);
    db.raw.execute('PRAGMA foreign_keys = OFF');
    const start = 1788103200000000; // 2026-08-30 15:13:52 UTC in microseconds
    _insert(
      db,
      id: 'garmin_1',
      source: 'garmin',
      startUtcUs: start,
      duration: 4349,
    );
    _insert(
      db,
      id: 'strava_dup',
      source: 'strava',
      startUtcUs: start + 60000000,
      duration: 4349,
    );
    _insert(
      db,
      id: 'strava_new',
      source: 'strava',
      startUtcUs: start + 7200000000,
      duration: 3000,
    );
    db.raw.execute(
      "INSERT INTO app_state (key, value, updated_at_utc_us) VALUES ('xc.history.strava.own-athlete', '1', 0)",
    );

    final ids = db.raw
        .select("SELECT id FROM xc_normalized_session ORDER BY id")
        .map((r) => r['id'] as String)
        .toList();

    expect(ids, ['garmin_1', 'strava_new']);
  });

  test('overlapping recordings count once even with another modality or in '
      'segments; a short fragment does not hide a real ride', () {
    final db = GiuliaDatabase.inMemory();
    addTearDown(db.raw.dispose);
    db.raw.execute('PRAGMA foreign_keys = OFF');
    const start = 1788103200000000;
    const h = 3600000000;
    // Strava ride covered by a Garmin row with unknown modality.
    _insert(
      db,
      id: 'garmin_unknown',
      source: 'garmin',
      startUtcUs: start,
      duration: 5400,
      modality: 'unknown',
    );
    _insert(
      db,
      id: 'strava_a',
      source: 'strava',
      startUtcUs: start + 600000000,
      duration: 5400,
    );
    // Strava ride recorded by Garmin in two segments.
    _insert(
      db,
      id: 'garmin_seg1',
      source: 'garmin',
      startUtcUs: start + 5 * h,
      duration: 2400,
    );
    _insert(
      db,
      id: 'garmin_seg2',
      source: 'garmin',
      startUtcUs: start + 5 * h + 3000000000,
      duration: 2400,
    );
    _insert(
      db,
      id: 'strava_b',
      source: 'strava',
      startUtcUs: start + 5 * h,
      duration: 5400,
    );
    // Strava ride with only a short Ercolina fragment inside: kept.
    _insert(
      db,
      id: 'ercolina_frag',
      source: 'ercolina',
      startUtcUs: start + 10 * h + 600000000,
      duration: 60,
      modality: 'ercolina_double_poling',
    );
    _insert(
      db,
      id: 'strava_c',
      source: 'strava',
      startUtcUs: start + 10 * h,
      duration: 5400,
    );
    db.raw.execute(
      "INSERT INTO app_state (key, value, updated_at_utc_us) VALUES ('xc.history.strava.own-athlete', '1', 0)",
    );
    final strava = db.raw
        .select(
          "SELECT id FROM xc_normalized_session WHERE source = 'strava' ORDER BY id",
        )
        .map((r) => r['id'] as String)
        .toList();
    expect(strava, ['strava_c']);
  });
}
