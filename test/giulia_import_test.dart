import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/ercolina_normalization.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/session_repository.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/giulia_import.dart';

const _device = 'erg-1';
final _start = DateTime.utc(2026, 11, 20, 17).microsecondsSinceEpoch;

CoachStore _store(String path) {
  final store = CoachStore(GiuliaDatabase.open(path))..createProfiles();
  store.platform.registerDevice(
    id: _device,
    organizationId: organization,
    bleIdentifier: 'ble-$_device',
    displayName: 'Ercolina',
    nowUtcUs: _start,
  );
  return store;
}

Map<String, Object?> _strokeJson(int i) => {
  'start_us': i * 2000000,
  'end_us': i * 2000000 + 700000,
  'recovery_us': 1300000,
  'work_j': 150.0,
  'impulse_ns': 80.0,
  'mean_power_w': 210.0,
  'peak_power_w': 480.0,
  'peak_force_n': 310.0,
  'left_work_j': 75.0,
  'right_work_j': 75.0,
  'quality': 'good',
  'technique': 'doublePole',
  'signed_work_available': true,
  'firmware_events': [],
};

void _session(
  CoachStore store,
  String id,
  String athlete, {
  String device = _device,
}) {
  store.db.raw.execute(
    '''INSERT INTO session(id, organization_id, athlete_id, device_id,
         recorded_by_user_id, started_at_utc_us, ended_at_utc_us,
         movement_type, algorithm_version, processing_config_json,
         updated_at_utc_us)
       VALUES (?, ?, ?, ?, ?, ?, ?, 'ercolina_double_poling', 'v1', '{}', ?)''',
    [
      id,
      organization,
      athlete,
      device,
      owner,
      _start,
      _start + 600000000,
      _start,
    ],
  );
}

List<int> _package(String id, String athlete, {String device = _device}) =>
    gzip.encode(
      utf8.encode(
        jsonEncode({
          'export_format': 'giulia.raw-session.v2',
          'session': {'session_id': id, 'athlete_id': athlete},
          'stored_session': {
            'id': id,
            'organization_id': organization,
            'athlete_id': athlete,
            'device_id': device,
            'recorded_by_user_id': owner,
            'started_at_utc_us': _start,
            'ended_at_utc_us': _start + 900000000,
            'recording_state': 'completed',
            'algorithm_version': 'v1',
            'processing_config_json': '{}',
            'updated_at_utc_us': _start,
            'movement_type': 'ercolina_double_poling',
          },
          'strokes': [for (var i = 0; i < 30; i++) _strokeJson(i)],
          'events': [],
          'side_stroke_records': [],
          'raw_device_frames': [],
          'heart_rate_samples': [
            {'recorded_at_us': _start + 1000000, 'bpm': 142},
            for (var i = 2; i <= 60; i++)
              {'recorded_at_us': _start + i * 1000000, 'bpm': 140 + i % 5},
          ],
        }),
      ),
    );

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('giulia-import'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('copies missing archive sessions with their rows exactly once', () {
    final source = _store('${dir.path}/giulia.db');
    _session(source, 'shared', 'own-athlete');
    _session(source, 'new', 'karina-puercher');
    source.db.raw.execute(
      "INSERT INTO session_event(id, session_id, kind, occurred_at_utc_us) VALUES ('e1', 'new', 'start', ?)",
      [_start],
    );
    source.db.dispose();
    final target = _store('${dir.path}/xc.db');
    addTearDown(target.db.dispose);
    _session(target, 'shared', 'own-athlete');

    final first = importGiuliaTrainings(target, ['${dir.path}/giulia.db']);
    expect(first.imported, [(athlete: 'karina-puercher', session: 'new')]);
    expect(first.alreadyPresent, 1);
    expect(
      target.db.raw
          .select("SELECT athlete_id FROM session WHERE id = 'new'")
          .single['athlete_id'],
      'karina-puercher',
    );
    expect(
      target.db.raw.select("SELECT 1 FROM session_event WHERE id = 'e1'"),
      hasLength(1),
    );
    final again = importGiuliaTrainings(target, ['${dir.path}/giulia.db']);
    expect(again.imported, isEmpty);
    expect(again.alreadyPresent, 2);
  });

  test('restores a server package into the training book and the coach', () {
    final target = _store('${dir.path}/xc.db');
    addTearDown(target.db.dispose);
    File('${dir.path}/p/s_pkg/data.bin')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_package('pkg', 'own-athlete'));

    final report = importGiuliaTrainings(target, ['${dir.path}/p']);
    expect(report.imported, [(athlete: 'own-athlete', session: 'pkg')]);
    expect(report.normalized, 1);
    final db = target.db.raw;
    expect(
      db
          .select("SELECT COUNT(*) AS n FROM stroke WHERE session_id = 'pkg'")
          .single['n'],
      30,
    );
    expect(
      db
          .select(
            "SELECT signed_work_available AS s FROM stroke WHERE session_id = 'pkg' LIMIT 1",
          )
          .single['s'],
      1,
    );
    expect(
      db
          .select(
            "SELECT bpm FROM heart_rate_sample WHERE session_id = 'pkg' ORDER BY recorded_at_us LIMIT 1",
          )
          .single['bpm'],
      142,
    );
    final book = target.storage
        .loadNormalizedSessions('own-athlete')
        .where((s) => s.sourceId == 'pkg');
    expect(book, hasLength(1));
    expect(book.single.dataQuality.hasHeartRate, isTrue);
    expect(book.single.internalMetrics.averageHeartRateBpm, closeTo(142, 1));
    expect(book.single.internalMetrics.peakHeartRateBpm, 144);
    expect(
      book.single.rawMetadata['streamFeatures']['heartRateSecondsByBpm'],
      isNotEmpty,
    );

    // Sessions stored before 0.12.0 lack the heart rate; the backfill adds it.
    db.execute(
      r'''UPDATE normalized_session_record
            SET analysis_json = json_set(analysis_json, '$.dataQuality.hasHeartRate', json('false'),
                                         '$.internalMetrics', json('{}'))
          WHERE source_id = 'pkg' ''',
    );
    expect(
      target.storage
          .loadNormalizedSessions('own-athlete')
          .single
          .dataQuality
          .hasHeartRate,
      isFalse,
    );
    final backfill = backfillErcolinaSessions(
      sessions: SessionRepository(target.db),
      storage: target.storage,
      athleteId: 'own-athlete',
      nowUtcUs: _start,
    );
    expect(backfill.normalized, 1);
    expect(
      target.storage
          .loadNormalizedSessions('own-athlete')
          .single
          .internalMetrics
          .averageHeartRateBpm,
      closeTo(142, 1),
    );
    expect(
      backfillErcolinaSessions(
        sessions: SessionRepository(target.db),
        storage: target.storage,
        athleteId: 'own-athlete',
        nowUtcUs: _start,
      ).alreadyPresent,
      1,
    );
    expect(importGiuliaTrainings(target, ['${dir.path}/p']).alreadyPresent, 1);

    // XC-ERCOLINA-KALIB-2: the power calibration comes from the firmware.
    double? calibration() => target.storage
        .loadNormalizedSessions('own-athlete')
        .single
        .dataQuality
        .calibrationConfidence;
    expect(calibration(), lessThan(.85));
    db.execute(
      "UPDATE session SET sensor_snapshot_json = '{\"firmware_version\":\"0.23.41\"}' WHERE id = 'pkg'",
    );
    backfillErcolinaSessions(
      sessions: SessionRepository(target.db),
      storage: target.storage,
      athleteId: 'own-athlete',
      nowUtcUs: _start,
      force: true,
    );
    expect(calibration(), 1.0);
  });

  test('unknown profiles and foreign devices are rejected until assigned', () {
    final target = _store('${dir.path}/xc.db');
    addTearDown(target.db.dispose);
    File('${dir.path}/p/s_a/data.bin')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_package('a', 'athlete-123'));
    File('${dir.path}/p/s_b/data.bin')
      ..createSync(recursive: true)
      ..writeAsBytesSync(_package('b', 'own-athlete', device: 'foreign'));

    final report = importGiuliaTrainings(target, ['${dir.path}/p']);
    expect(report.imported, isEmpty);
    expect(report.rejected, hasLength(2));
    expect(report.rejected.first, contains('athlete-123'));

    target.platform.setAppState(
      key: 'xc.giulia.profile.athlete-123',
      value: 'karina-puercher',
      nowUtcUs: _start,
    );
    final assigned = importGiuliaTrainings(target, ['${dir.path}/p']);
    expect(assigned.imported, [(athlete: 'karina-puercher', session: 'a')]);
    expect(
      target.db.raw
          .select("SELECT athlete_id FROM session WHERE id = 'a'")
          .single['athlete_id'],
      'karina-puercher',
    );
  });
}
