import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' show Database;
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_ski_coach/archive_backup.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/profile_transfer.dart';
import 'package:xc_ski_coach/provider_import.dart';
import 'package:xc_ski_coach/sync_log.dart';

// XC-PROFIL-1: Ein Profil vom Mac auf ein anderes Gerät ergänzen, ohne dort
// etwas zu ersetzen. Andere Profil-ID auf dem Zielgerät, eigene Einstellungen
// bleiben, gleiche Garmin-Einheit kommt nicht doppelt.

void _session(CoachStore s, String id, DateTime at, String athlete) =>
    s.storage.saveNormalizedSession(
      garminSession({
        'providerActivityId': id,
        'title': 'Lauf $id',
        'activityType': 'running',
        'startedAt': at.toIso8601String(),
        'elapsedTime': 2400,
        'movingTime': 2380,
        'distance': 7.5,
        'averageHr': 138,
      }, athlete),
      nowUtcUs: at.microsecondsSinceEpoch,
    );

/// Legt eine Zeile an; Pflichtspalten ohne Standard bekommen Platzhalter.
void _row(Database db, String table, Map<String, Object?> values) {
  final row = {...values};
  for (final c in db.select('PRAGMA table_info($table)')) {
    final name = c['name'] as String;
    if (row.containsKey(name) || c['notnull'] != 1) continue;
    if (c['dflt_value'] != null) continue;
    final type = (c['type'] as String).toUpperCase();
    row[name] = type.contains('INT') || type.contains('REAL') ? 1 : 'x';
  }
  db.execute('PRAGMA foreign_keys = OFF');
  db.execute(
    'INSERT INTO $table(${row.keys.join(', ')}) '
    'VALUES (${List.filled(row.length, '?').join(', ')})',
    row.values.toList(),
  );
  db.execute('PRAGMA foreign_keys = ON');
}

void main() {
  test('Profil-Datei ergänzt nur, was fehlt, unter der Ziel-ID', () async {
    // Kleine Stücke: jedes in eigener Transaktion, Ergebnis gleich.
    mergeChunkRows = 3;
    addTearDown(() => mergeChunkRows = 2000);
    final dir = Directory.systemTemp.createTempSync('profile-transfer');
    addTearDown(() => dir.deleteSync(recursive: true));
    final mac = CoachStore(GiuliaDatabase.open('${dir.path}/mac.db'))
      ..createProfiles();
    final phone = CoachStore(GiuliaDatabase.open('${dir.path}/phone.db'))
      ..createProfiles(profiles: {'phone-karina': 'Karina'});
    addTearDown(mac.db.dispose);
    addTearDown(phone.db.dispose);
    final t = DateTime.utc(2026, 11, 20, 17);
    _session(mac, 'g1', t, 'karina-puercher');
    _session(mac, 'g2', t.add(const Duration(days: 1)), 'karina-puercher');
    _session(mac, 'jan', t, 'own-athlete');
    _session(phone, 'g2', t.add(const Duration(days: 1)), 'phone-karina');
    _session(phone, 'run30', DateTime.utc(2026, 11, 30, 7), 'phone-karina');
    mac.platform.setAppState(
      key: 'xc.pref.karina-puercher.classic',
      value: 'mac',
      nowUtcUs: 1,
    );
    phone.platform.setAppState(
      key: 'xc.pref.phone-karina.classic',
      value: 'phone',
      nowUtcUs: 1,
    );
    final log = SyncLog(phone.db.raw)..install();

    mac.db.raw.execute(
      'CREATE TABLE IF NOT EXISTS xc_coach_plan_day (athlete_id TEXT NOT NULL, '
      'day TEXT NOT NULL, revision INTEGER NOT NULL, title TEXT, '
      'PRIMARY KEY (athlete_id, day, revision))',
    );
    mac.db.raw.execute(
      "INSERT INTO xc_coach_plan_day VALUES ('karina-puercher', '2026-12-02', 9, 'Mac-Plan')",
    );
    mac.platform.setAppState(key: 'xc.sync.email', value: 'a@b.c', nowUtcUs: 1);
    mac.platform.setAppState(key: 'world.company', value: 'mac', nowUtcUs: 1);
    final file = '${dir.path}/k.$profileFileExtension';
    writeProfileFile(mac.db.raw, 'karina-puercher', file);
    final text = utf8.decode(gzip.decode(File(file).readAsBytesSync()));
    expect(text, isNot(contains('"app_state"')));
    expect(text, isNot(contains('"xc_coach_plan_day"')));
    expect(text, isNot(contains('"raw_sensor_sample"')));
    expect(text, isNot(contains('"derived_sample"')));
    expect(text, isNot(contains('a@b.c')));
    final header = await readProfileHeader(file);
    expect(header.profile, 'karina-puercher');
    expect(header.name, 'Karina');

    final merge = await mergeProfileFile(phone.db.raw, file, 'phone-karina');
    expect(merge.source, 'karina-puercher');
    expect(merge.added['normalized_session_record'], 1);

    expect(summarizeProfile(phone.db, 'phone-karina').sessions, 3);
    expect(
      phone.db.raw.select(
        "SELECT 1 FROM athlete WHERE id IN ('karina-puercher', 'own-athlete')",
      ),
      isEmpty,
    );
    expect(
      phone.db.raw.select(
        "SELECT 1 FROM normalized_session_record WHERE athlete_id <> 'phone-karina'",
      ),
      isEmpty,
    );
    expect(phone.platform.appState('xc.pref.phone-karina.classic'), 'phone');
    expect(phone.platform.appState('xc.pref.karina-puercher.classic'), isNull);
    // Fürs Konto aufgezeichnet, alles unter der Ziel-ID.
    final owners = {
      for (final r in phone.db.raw.select(
        "SELECT DISTINCT owner FROM xc_sync_change WHERE tbl = 'normalized_session_record'",
      ))
        r['owner'],
    };
    expect(owners, {'phone-karina'});
    expect(log.installed, isTrue);

    // Zweimal ergänzen ändert nichts mehr.
    final again = await mergeProfileFile(phone.db.raw, file, 'phone-karina');
    expect(again.total, 0);
  });

  test('derselbe Stufentest auf beiden Geräten kommt nicht doppelt', () async {
    final dir = Directory.systemTemp.createTempSync('profile-transfer-test');
    addTearDown(() => dir.deleteSync(recursive: true));
    final mac = CoachStore(GiuliaDatabase.open('${dir.path}/mac.db'))
      ..createProfiles();
    final phone = CoachStore(GiuliaDatabase.open('${dir.path}/phone.db'))
      ..createProfiles(profiles: {'phone-karina': 'Karina'});
    addTearDown(mac.db.dispose);
    addTearDown(phone.db.dispose);
    final day = DateTime.utc(2026, 11, 12, 16).microsecondsSinceEpoch;
    void test(Database db, String id, String athlete, int at) {
      _row(db, 'performance_test', {
        'id': id,
        'organization_id': 'local-organization',
        'athlete_id': athlete,
        'protocol': 'step',
        'started_at_utc_us': at,
      });
      _row(db, 'test_stage', {'id': '$id-s1', 'test_id': id});
    }

    test(mac.db.raw, 'mac-same', 'karina-puercher', day);
    test(mac.db.raw, 'mac-other', 'karina-puercher', day - 30 * 86400000000);
    test(phone.db.raw, 'phone-same', 'phone-karina', day + 3600000000);
    final file = '${dir.path}/k.$profileFileExtension';
    writeProfileFile(mac.db.raw, 'karina-puercher', file);
    await mergeProfileFile(phone.db.raw, file, 'phone-karina');
    final ids = [
      for (final r in phone.db.raw.select(
        'SELECT id FROM performance_test ORDER BY id',
      ))
        r['id'],
    ];
    expect(ids, ['mac-other', 'phone-same']);
    final stages = [
      for (final r in phone.db.raw.select(
        'SELECT test_id FROM test_stage ORDER BY test_id',
      ))
        r['test_id'],
    ];
    expect(stages, ['mac-other', 'phone-same']);
  });

  test('Rohdaten in einer älteren Ergänzung werden übergangen', () async {
    final dir = Directory.systemTemp.createTempSync('profile-transfer-bulk');
    addTearDown(() => dir.deleteSync(recursive: true));
    final phone = CoachStore(GiuliaDatabase.open('${dir.path}/phone.db'))
      ..createProfiles(profiles: {'phone-karina': 'Karina'});
    addTearDown(phone.db.dispose);
    mergeChunkRows = 2;
    addTearDown(() => mergeChunkRows = 2000);
    final lines = [
      '{"v":1,"kind":"$profileFileKind","profile":"karina-puercher"}',
      for (var i = 0; i < 10; i++)
        '{"t":"raw_sensor_sample","k":[],"r":{"kaputt": true}}',
      '{"t":"derived_sample","k":[],"r":{}}',
    ];
    final merge = await SyncLog(
      phone.db.raw,
    ).mergeProfile('phone-karina', () => Stream.fromIterable(lines));
    expect(merge.total, 0);
    expect(
      phone.db.raw
          .select('SELECT COUNT(*) AS n FROM raw_sensor_sample')
          .single['n'],
      0,
    );
  });

  test('fremde Datei wird abgelehnt, nichts geändert', () async {
    final dir = Directory.systemTemp.createTempSync('profile-transfer-bad');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/x.$profileFileExtension')
      ..writeAsBytesSync(gzip.encode('{"kind":"other"}\n'.codeUnits));
    expect(readProfileHeader(file.path), throwsFormatException);
  });
}
