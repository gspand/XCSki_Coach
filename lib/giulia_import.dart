/// Brings finished GIULIA trainings into the XC training book.
///
/// Two sources: a GIULIA archive file and telemetry packages uploaded to the
/// GIULIA server (`giulia.raw-session.v2`, gzip). Existing sessions are never
/// changed, so repeating an import is harmless. A training is accepted only
/// when its profile, organization and device already exist here; anything
/// else is reported as rejected instead of being attached to a profile.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xc_coach/app/ercolina_normalization.dart';
import 'package:xc_coach/app/training_profiles.dart';
import 'package:xc_coach/core/models.dart';
import 'package:xc_coach/core/stroke_metrics.dart';
import 'package:xc_coach/database/session_repository.dart';
import 'package:xc_coach/domain/platform.dart' show DeviceKind;
import 'package:xc_coach/metrics/virtual_ski_track.dart';

import 'coach_store.dart';
import 'giulia_fit.dart';

class GiuliaImportReport {
  final imported = <({String athlete, String session})>[];
  int alreadyPresent = 0;
  int normalized = 0;
  final rejected = <String>[];

  String get summary =>
      '${imported.length} Trainings übernommen, $alreadyPresent bereits vorhanden'
      '${rejected.isEmpty ? '' : ', ${rejected.length} abgelehnt'}.';
}

/// Session-owned tables copied together with a session. Plans, goals and
/// decisions of the source archive are deliberately not part of this list.
const giuliaSessionTables = [
  'stroke',
  'heart_rate_sample',
  'session_event',
  'raw_device_frame',
  'raw_sensor_sample',
  'derived_sample',
  'side_stroke_record',
  'interval_record',
  'session_metrics',
];

const _keptDeviceFrameSchemas = [4613, 4866];

void importGiuliaArchive(
  CoachStore store,
  String path,
  GiuliaImportReport report,
) {
  if (!File(path).existsSync()) {
    throw FileSystemException('GIULIA-Archiv nicht gefunden', path);
  }
  final db = store.db.raw;
  db.execute('ATTACH DATABASE ? AS giulia_src', [path]);
  try {
    bool has(String table) => db.select(
      "SELECT 1 FROM giulia_src.sqlite_master WHERE type = 'table' AND name = ?",
      [table],
    ).isNotEmpty;
    if (!has('session')) {
      throw const FormatException('Die Datei ist kein GIULIA-Archiv.');
    }
    List<String> shared(String table) {
      final source = {
        for (final r in db.select('SELECT name FROM pragma_table_info(?, ?)', [
          table,
          'giulia_src',
        ]))
          r['name'] as String,
      };
      return [
        for (final r in db.select('SELECT name FROM pragma_table_info(?)', [
          table,
        ]))
          if (source.contains(r['name'])) r['name'] as String,
      ];
    }

    store.db.transaction(() {
      db.execute(
        'CREATE TEMP TABLE IF NOT EXISTS giulia_import(id TEXT PRIMARY KEY, athlete_id TEXT)',
      );
      db.execute('DELETE FROM giulia_import');
      db.execute(
        '''
        INSERT INTO giulia_import
        SELECT s.id, s.athlete_id FROM giulia_src.session s
         WHERE s.ended_at_utc_us IS NOT NULL
           AND s.recording_state IN ('completed', 'interrupted')
           AND s.id NOT IN (SELECT id FROM main.session)
           AND s.athlete_id IN (SELECT id FROM main.athlete)
           AND s.organization_id IN (SELECT id FROM main.organization)
           AND (s.device_id IS NULL OR s.device_id IN (SELECT id FROM main.device))
           AND (s.recorded_by_user_id IS NULL OR s.recorded_by_user_id IN (SELECT id FROM main.app_user))
           AND (s.team_id IS NULL OR s.team_id IN (SELECT id FROM main.team))
           AND (s.workout_id IS NULL OR s.workout_id IN (SELECT id FROM main.workout))''',
      );
      final foreign = db.select('''
        SELECT s.id FROM giulia_src.session s
         WHERE s.id NOT IN (SELECT id FROM main.session)
           AND s.id NOT IN (SELECT id FROM giulia_import)''');
      for (final row in foreign) {
        report.rejected.add(
          '${row['id']}: Profil, Gerät oder Status passt nicht',
        );
      }
      report.alreadyPresent +=
          db
                  .select(
                    'SELECT COUNT(*) AS n FROM giulia_src.session WHERE id IN (SELECT id FROM main.session)',
                  )
                  .single['n']
              as int;
      final columns = shared('session').join(', ');
      db.execute(
        'INSERT INTO main.session ($columns) SELECT $columns FROM giulia_src.session WHERE id IN (SELECT id FROM giulia_import)',
      );
      for (final table in giuliaSessionTables) {
        if (!has(table)) continue;
        final cols = shared(table).join(', ');
        final step = table == 'interval_record'
            ? ' AND (step_id IS NULL OR step_id IN (SELECT id FROM main.workout_step))'
            : '';
        db.execute(
          'INSERT OR IGNORE INTO main.$table ($cols) SELECT $cols FROM giulia_src.$table '
          'WHERE session_id IN (SELECT id FROM giulia_import)$step',
        );
      }
      for (final row in db.select('SELECT id, athlete_id FROM giulia_import')) {
        report.imported.add((
          athlete: row['athlete_id'] as String,
          session: row['id'] as String,
        ));
      }
    });
  } finally {
    db.execute('DETACH DATABASE giulia_src');
  }
}

/// The GIULIA profile a server telemetry package was recorded under.
String? packagedAthleteId(List<int> gzipBytes) {
  final package = jsonDecode(utf8.decode(gzip.decode(gzipBytes)));
  final stored = package is Map ? package['stored_session'] : null;
  final id = stored is Map ? stored['athlete_id'] : null;
  return id is String && id.isNotEmpty ? id : null;
}

/// Restores one finished training from a server telemetry package.
void importTelemetryPackage(
  CoachStore store,
  List<int> gzipBytes,
  GiuliaImportReport report,
) {
  final package = _object(jsonDecode(utf8.decode(gzip.decode(gzipBytes))));
  if (package['export_format'] != 'giulia.raw-session.v2') {
    throw const FormatException('Unbekanntes Trainingspaket.');
  }
  final stored = _object(package['stored_session']);
  final sessionId = stored['id'] as String;
  final packaged = stored['athlete_id'] as String?;
  // Newer GIULIA installations create generic profile ids. A confirmed
  // assignment maps such an id onto Jan's or Karina's profile.
  final athleteId = packaged == null
      ? null
      : store.platform.appState('xc.giulia.profile.$packaged') ?? packaged;
  final deviceId = stored['device_id'] as String?;
  if (_object(package['session'])['session_id'] != sessionId ||
      stored['ended_at_utc_us'] is! int ||
      !const ['completed', 'interrupted'].contains(stored['recording_state'])) {
    report.rejected.add('$sessionId: kein abgeschlossenes Training');
    return;
  }
  final db = store.db.raw;
  if (db.select('SELECT 1 FROM session WHERE id = ?', [sessionId]).isNotEmpty) {
    report.alreadyPresent++;
    return;
  }
  final organization = athleteId == null
      ? null
      : db.select('SELECT organization_id FROM athlete WHERE id = ?', [
          athleteId,
        ]).firstOrNull?['organization_id'];
  var deviceOrganization = deviceId == null
      ? null
      : db.select('SELECT organization_id FROM device WHERE id = ?', [
          deviceId,
        ]).firstOrNull?['organization_id'];
  // A GIULIA unit seen for the first time (packages from the account carry
  // its identity): it joins the training book of the profile, as in GIULIA's
  // own restore. A unit of another training book is never moved.
  if (organization != null &&
      deviceId != null &&
      deviceOrganization == null &&
      package['device'] is Map) {
    final device = _object(package['device']);
    if (device['id'] != deviceId) {
      report.rejected.add('$sessionId: Gerät im Paket passt nicht');
      return;
    }
    store.platform.registerDevice(
      id: deviceId,
      organizationId: organization as String,
      bleIdentifier: 'restored-$deviceId',
      displayName: (device['model'] as String?) ?? deviceId,
      nowUtcUs: stored['started_at_utc_us'] as int,
      kind:
          DeviceKind.values
              .where((k) => k.name == device['kind'])
              .firstOrNull ??
          DeviceKind.training,
      model: device['model'] as String?,
      hardwareVersion: device['hardware_version'] as String?,
      firmwareVersion: device['firmware_version'] as String?,
      serialNumber: device['serial_number'] as String?,
    );
    deviceOrganization = organization;
  }
  if (organization == null || deviceOrganization != organization) {
    final start = DateTime.fromMicrosecondsSinceEpoch(
      stored['started_at_utc_us'] as int,
    );
    final minutes =
        ((stored['ended_at_utc_us'] as int) -
            (stored['started_at_utc_us'] as int)) ~/
        60000000;
    report.rejected.add(
      '$sessionId: ${organization == null ? 'Profil $packaged ist keinem Profil zugeordnet' : 'Gerät gehört nicht zu diesem Trainingsbuch'}'
      ' · ${start.day}.${start.month}. ${start.hour}:${start.minute.toString().padLeft(2, '0')} · $minutes min',
    );
    return;
  }
  final sessions = SessionRepository(store.db);
  final sessionColumns = _columns(store, 'session');
  store.db.transaction(() {
    final row = <String, Object?>{
      ...stored,
      'athlete_id': athleteId,
      'organization_id': organization,
      'recorded_by_user_id':
          db.select('SELECT id FROM app_user WHERE id = ?', [
            stored['recorded_by_user_id'],
          ]).isEmpty
          ? null
          : stored['recorded_by_user_id'],
      'team_id': null,
      'workout_id': null,
      'notes': null,
    };
    _insert(store, 'session', {
      for (final name in sessionColumns.keys)
        if (row.containsKey(name)) name: row[name],
    });
    final algorithm = stored['algorithm_version'] as String;
    var ordinal = 0;
    for (final value in _rows(package, 'strokes')) {
      sessions.importStroke(
        sessionId,
        _stroke(value),
        ordinal: ordinal++,
        algorithmVersion: algorithm,
        signedWorkAvailable: value['signed_work_available'] == true,
      );
    }
    for (final interval in _rows(package, 'intervals')) {
      _insert(store, 'interval_record', {
        'id': interval['id'],
        'session_id': sessionId,
        'ordinal': interval['ordinal'],
        'started_at_us': interval['started_at_us'],
        'ended_at_us': interval['ended_at_us'],
        'metrics_json': interval['metrics_json'],
      });
    }
    for (final event in _rows(package, 'events')) {
      _insert(store, 'session_event', {
        'id': event['id'],
        'session_id': sessionId,
        'kind': event['kind'],
        'occurred_at_utc_us': event['occurred_at_utc_us'],
        'occurred_at_monotonic_us': event['occurred_at_monotonic_us'],
        'detail': event['detail'],
      });
    }
    final heartColumns = _columns(store, 'heart_rate_sample');
    for (final sample in _rows(package, 'heart_rate_samples')) {
      _insert(store, 'heart_rate_sample', {
        for (final e in sample.entries)
          if (heartColumns.containsKey(e.key)) e.key: e.value,
        'session_id': sessionId,
      }, ignore: true);
    }
    final sideColumns = _columns(store, 'side_stroke_record');
    for (final side in _rows(package, 'side_stroke_records')) {
      _insert(store, 'side_stroke_record', {
        for (final e in side.entries)
          if (sideColumns.containsKey(e.key))
            e.key:
                sideColumns[e.key]!.toUpperCase().startsWith('BLOB') &&
                    e.value != null
                ? _hexBytes(e.value as String)
                : e.value,
        'session_id': sessionId,
      });
    }
    ordinal = 0;
    for (final frame in _rows(package, 'raw_device_frames')) {
      final schema = frame['schema_id'];
      if (!_keptDeviceFrameSchemas.contains(schema)) continue;
      if (frame['device_id'] != deviceId) {
        throw const FormatException('Rohdaten eines anderen Geräts im Paket.');
      }
      _insert(store, 'raw_device_frame', {
        'session_id': sessionId,
        'ordinal': ordinal++,
        'device_id': deviceId,
        'received_at_monotonic_us': frame['received_at_monotonic_us'],
        'payload': _hexBytes(frame['raw_payload_hex'] as String),
        'decoder_version': frame['decoder_version'],
        'source_channel': frame['source_channel'],
        'decode_valid': frame['decode_valid'] == true ? 1 : 0,
        'failure_code': frame['failure_code'],
        'decoded_device_time_us': frame['decoded_device_time_us'],
        'decoded_sequence': frame['decoded_sequence'],
        'stream_epoch': frame['stream_epoch'],
        'schema_id': schema,
        'envelope_flags': frame['envelope_flags'],
      });
    }
  });
  report.imported.add((athlete: athleteId!, session: sessionId));
}

/// Imports every `.db` archive and every `data.bin` package below [paths],
/// then makes each new training visible to the training book and the coach.
GiuliaImportReport importGiuliaTrainings(CoachStore store, List<String> paths) {
  final report = GiuliaImportReport();
  final packages = <File>[];
  for (final path in paths) {
    if (FileSystemEntity.isDirectorySync(path)) {
      packages.addAll(
        Directory(path)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('data.bin')),
      );
    } else if (path.endsWith('.bin')) {
      packages.add(File(path));
    } else {
      importGiuliaArchive(store, path, report);
    }
  }
  for (final file in packages..sort((a, b) => a.path.compareTo(b.path))) {
    try {
      importTelemetryPackage(store, file.readAsBytesSync(), report);
    } on FormatException catch (e) {
      report.rejected.add('${file.parent.path.split('/').last}: ${e.message}');
    }
  }
  normalizeImportedTrainings(store, report);
  return report;
}

/// What GIULIA measured, straight from a server package, for the FIT file.
/// Deliberately not read back from the training book: XC may re-calibrate
/// an imported session, Garmin gets the same numbers as GIULIA's Strava.
GiuliaFitInput fitInputOfPackage(
  List<int> gzipBytes, {
  List<HeartRateSample> heartRates = const [],
}) {
  final package = _object(jsonDecode(utf8.decode(gzip.decode(gzipBytes))));
  if (package['export_format'] != 'giulia.raw-session.v2') {
    throw const FormatException('Unbekanntes Trainingspaket.');
  }
  final stored = _object(package['stored_session']);
  int? anchor;
  VirtualTrackSetup? track;
  for (final event in _rows(package, 'events')) {
    if (event['kind'] == 'stroke_clock_anchor' &&
        event['occurred_at_monotonic_us'] is int &&
        event['occurred_at_utc_us'] is int) {
      anchor ??=
          (event['occurred_at_utc_us'] as int) -
          (event['occurred_at_monotonic_us'] as int);
    }
    if (event['kind'] == virtualTrackEventKind) {
      track ??= VirtualTrackSetup.decode(event['detail'] as String?);
    }
  }
  return GiuliaFitInput(
    startedAtUtcUs: stored['started_at_utc_us'] as int,
    endedAtUtcUs: stored['ended_at_utc_us'] as int?,
    pausedUs: stored['paused_us'] as int? ?? 0,
    strokes: [for (final row in _rows(package, 'strokes')) _stroke(row)],
    heartRates: heartRates,
    strokeClockToUtcUs: anchor,
    track: track,
  );
}

/// Heart rate of one training from GIULIA's separate health package
/// (`giulia.health.v1`, uploaded only with the athlete's consent).
List<HeartRateSample> readHealthPackage(List<int> gzipBytes, String sessionId) {
  final package = _object(jsonDecode(utf8.decode(gzip.decode(gzipBytes))));
  if (package['format'] != 'giulia.health.v1' ||
      package['session_id'] != sessionId) {
    throw const FormatException('Unbekanntes Pulspaket.');
  }
  return [
    for (final row in _rows(package, 'heart_rate_samples'))
      if (row['recorded_at_us'] is int &&
          row['bpm'] is num &&
          (row['bpm'] as num) >= 25 &&
          (row['bpm'] as num) <= 250)
        HeartRateSample(
          recordedAtUs: row['recorded_at_us'] as int,
          bpm: (row['bpm'] as num).round(),
          rrIntervalsMs: [
            for (final rr in row['rr_intervals_ms'] as List? ?? const [])
              (rr as num).toDouble(),
          ],
          contactDetected: row['contact_detected'] as bool?,
        ),
  ];
}

/// Adds heart rate to a session in the training book; existing readings
/// stay. Returns the number of new readings.
int storeHeartRates(
  CoachStore store,
  String sessionId,
  List<HeartRateSample> samples,
) {
  final db = store.db.raw;
  if (db.select('SELECT 1 FROM session WHERE id = ?', [sessionId]).isEmpty) {
    return 0;
  }
  var added = 0;
  store.db.transaction(() {
    for (final s in samples) {
      db.execute(
        '''INSERT OR IGNORE INTO heart_rate_sample(
             session_id, recorded_at_us, bpm, rr_intervals_ms, contact_detected)
           VALUES (?, ?, ?, ?, ?)''',
        [
          sessionId,
          s.recordedAtUs,
          s.bpm,
          s.rrIntervalsMs.isEmpty
              ? null
              : utf8.encode(jsonEncode(s.rrIntervalsMs)),
          switch (s.contactDetected) {
            true => 1,
            false => 0,
            null => null,
          },
        ],
      );
      added += db.updatedRows;
    }
  });
  return added;
}

void normalizeImportedTrainings(CoachStore store, GiuliaImportReport report) {
  final sessions = SessionRepository(store.db);
  final now = DateTime.now().microsecondsSinceEpoch;
  for (final t in report.imported) {
    if (normalizeErcolinaSession(
          sessions: sessions,
          storage: store.storage,
          athleteId: t.athlete,
          sessionId: t.session,
          nowUtcUs: now,
        ) !=
        null) {
      report.normalized++;
    }
  }
  for (final athlete in report.imported.map((t) => t.athlete).toSet()) {
    // XC-ERCOLINA-KALIB-1: a new calibrated session can move the threshold.
    TrainingProfiles(
      platform: store.platform,
      sessions: sessions,
    ).refreshEstimate(athlete, nowUtcUs: now);
    store.today.invalidate(athlete);
  }
}

Map<String, Object?> _object(Object? value) {
  if (value is! Map<String, dynamic>) {
    throw const FormatException('JSON-Objekt erwartet.');
  }
  return value.cast<String, Object?>();
}

Iterable<Map<String, Object?>> _rows(
  Map<String, Object?> package,
  String key,
) sync* {
  final values = package[key];
  if (values == null) return;
  if (values is! List) throw FormatException('$key ist keine Liste.');
  for (final value in values) {
    yield _object(value);
  }
}

Map<String, String> _columns(CoachStore store, String table) => {
  for (final row in store.db.raw.select('PRAGMA table_info($table)'))
    row['name'] as String: row['type'] as String,
};

void _insert(
  CoachStore store,
  String table,
  Map<String, Object?> values, {
  bool ignore = false,
}) {
  final names = values.keys.toList();
  store.db.raw.execute(
    'INSERT ${ignore ? 'OR IGNORE ' : ''}INTO $table (${names.join(', ')}) '
    'VALUES (${List.filled(names.length, '?').join(', ')})',
    [
      for (final name in names)
        values[name] is Map || values[name] is List
            ? jsonEncode(values[name])
            : values[name] is bool
            ? (values[name] == true ? 1 : 0)
            : values[name],
    ],
  );
}

Uint8List _hexBytes(String hex) {
  if (hex.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(hex)) {
    throw const FormatException('Ungültige Rohdaten.');
  }
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

double _number(Object? value) => (value as num).toDouble();
double? _optional(Object? value) => value == null ? null : _number(value);

Stroke _stroke(Map<String, Object?> row) => Stroke(
  startUs: row['start_us'] as int,
  endUs: row['end_us'] as int,
  recoveryUs: row['recovery_us'] as int,
  workJoule: _number(row['work_j']),
  impulseNewtonSecond: _number(row['impulse_ns']),
  meanPowerWatt: _number(row['mean_power_w']),
  peakPowerWatt: _number(row['peak_power_w']),
  peakForceNewton: _number(row['peak_force_n']),
  leftWorkJoule: _number(row['left_work_j']),
  rightWorkJoule: _number(row['right_work_j']),
  quality: SignalQuality.values.byName(row['quality'] as String),
  technique: StrokeTechnique.values.byName(row['technique'] as String),
  sides: row['left'] == null || row['right'] == null
      ? null
      : StrokeSides(
          left: _side(_object(row['left']), StrokeSide.left),
          right: _side(_object(row['right']), StrokeSide.right),
        ),
  firmwareEvents: [
    for (final value in (row['firmware_events'] as List? ?? const []))
      FirmwareStrokeEvent(
        side: SensorSide.values.byName(_object(value)['side'] as String),
        counter: _object(value)['counter'] as int,
        eventTimeUs: _object(value)['event_time_us'] as int,
        source: _object(value)['source'] as String,
        missedBefore: _object(value)['missed_before'] as int? ?? 0,
      ),
  ],
);

StrokeMetrics _side(Map<String, Object?> row, StrokeSide side) => StrokeMetrics(
  side: side,
  startUs: row['start_us'] as int,
  endUs: row['end_us'] as int,
  workJoule: _number(row['work_j']),
  averagePowerWatt: _number(row['average_power_w']),
  peakPowerWatt: _number(row['peak_power_w']),
  peakPowerPhase: _number(row['peak_power_phase']),
  peakSpeedMetresPerSecond: _optional(row['peak_speed_m_s']),
  peakSpeedPhase: _optional(row['peak_speed_phase']),
  strokeLengthMetres: _optional(row['stroke_length_m']),
  averageForceNewton: _optional(row['average_force_n']),
  peakForceNewton: _optional(row['peak_force_n']),
  peakForcePosition: _optional(row['peak_force_position']),
  powerPhaseCurve: [
    for (final v in row['power_phase_curve'] as List? ?? const [])
      PowerPhaseSample(
        phase: _number(_object(v)['phase']),
        powerWatt: _number(_object(v)['power_w']),
      ),
  ],
  speedPhaseCurve: [
    for (final v in row['speed_phase_curve'] as List? ?? const [])
      SpeedPhaseSample(
        phase: _number(_object(v)['phase']),
        metresPerSecond: _number(_object(v)['speed_m_s']),
      ),
  ],
  forceDistanceCurve: [
    for (final v in row['force_distance_curve'] as List? ?? const [])
      ForceDistanceSample(
        distanceMetres: _number(_object(v)['distance_m']),
        forceNewton: _number(_object(v)['force_n']),
      ),
  ],
);
