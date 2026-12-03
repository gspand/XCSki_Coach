import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_ski_coach/account_client.dart';
import 'package:xc_ski_coach/account_trainings.dart';
import 'package:xc_ski_coach/coach_store.dart';

// XC-KONTO-2: GIULIA-Trainings (Ercolina) kommen über das Konto ins
// Trainingsbuch, ohne Datei und ohne Garmin.

final _start = DateTime.utc(2026, 11, 28, 17).microsecondsSinceEpoch;

List<int> _package(
  String id,
  String athlete, {
  String device = 'erg-new',
  int frames = 0,
}) => gzip.encode(
  utf8.encode(
    jsonEncode({
      'export_format': 'giulia.raw-session.v2',
      'telemetry_format': 'giulia.telemetry.v1',
      'session': {'session_id': id, 'athlete_id': athlete},
      'stored_session': {
        'id': id,
        'organization_id': 'giulia-org',
        'athlete_id': athlete,
        'device_id': device,
        'recorded_by_user_id': 'giulia-user',
        'started_at_utc_us': _start,
        'ended_at_utc_us': _start + 1800000000,
        'recording_state': 'completed',
        'algorithm_version': 'v1',
        'processing_config_json': '{}',
        'updated_at_utc_us': _start,
        'movement_type': 'ercolina_double_poling',
      },
      'heart_rate_samples': [],
      'intervals': [],
      'derived_samples': [],
      'raw_sensor_frames': [],
      'raw_samples': [],
      'strokes': [
        for (var i = 0; i < 20; i++)
          {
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
          },
      ],
      'events': [],
      'side_stroke_records': [],
      'raw_device_frames': [
        for (var i = 0; i < frames; i++)
          {
            'schema_id': 4613,
            'device_id': device,
            'received_at_monotonic_us': i * 100000,
            'raw_payload_hex': '0a0b0c',
            'decoder_version': 1,
            'source_channel': 'ble',
            'decode_valid': true,
            'failure_code': null,
            'decoded_device_time_us': i * 100000,
            'decoded_sequence': i,
            'stream_epoch': 0,
            'envelope_flags': 0,
          },
      ],
      'device': {
        'id': device,
        'model': 'GIULIA Ercolina',
        'hardware_version': 'B',
        'firmware_version': '0.23.46',
        'serial_number': 'X1',
        'kind': 'training',
      },
    }),
  ),
);

/// Der GIULIA-Server, soweit ihn der Abruf braucht.
List<int> _health(String id, {int n = 60}) => gzip.encode(
  utf8.encode(
    jsonEncode({
      'format': 'giulia.health.v1',
      'session_id': id,
      'heart_rate_samples': [
        for (var i = 0; i < n; i++)
          {
            'recorded_at_us': _start + i * 1000000,
            'bpm': 140 + i % 5,
            'rr_intervals_ms': [430.0],
            'contact_detected': true,
          },
        {
          'recorded_at_us': _start + n * 1000000,
          'bpm': 141,
          'rr_intervals_ms': [],
          'contact_detected': false,
        },
        {'recorded_at_us': _start + (n + 1) * 1000000, 'bpm': 400},
      ],
    }),
  ),
);

class _Server {
  final packages = <String, List<int>>{};
  final health = <String, List<int>>{};
  final downloads = <String>[];
  http.Client get client => MockClient((req) async {
    expect(req.headers['authorization'], 'Bearer gi_x.secret');
    final p = req.url.path.replaceFirst('/giulia/api', '');
    if (p == '/account/trainings') {
      return http.Response(
        jsonEncode({
          'trainings': [
            for (final e in packages.entries)
              {
                'installation_id': 'gi_ipad',
                'upload_id': 's_${e.key}',
                'session_id': e.key,
                'started_at_utc_us': _start,
                'ended_at_utc_us': _start,
                'strokes': 20,
                'bytes': e.value.length,
                'sha256': crypto.sha256.convert(e.value).toString(),
                'health_sha256': health[e.key] == null
                    ? null
                    : crypto.sha256.convert(health[e.key]!).toString(),
              },
          ],
        }),
        200,
      );
    }
    final m = RegExp(r'^/account/trainings/gi_ipad/s_(.+)/data$').firstMatch(p);
    if (m != null && packages[m[1]] != null) {
      downloads.add(m[1]!);
      return http.Response.bytes(packages[m[1]]!, 200);
    }
    final h = RegExp(
      r'^/account/trainings/gi_ipad/s_(.+)/health$',
    ).firstMatch(p);
    if (h != null && health[h[1]] != null) {
      downloads.add('health:${h[1]}');
      return http.Response.bytes(health[h[1]]!, 200);
    }
    return http.Response('{"error":"not_found"}', 404);
  });
}

void main() {
  late Directory dir;
  late CoachStore store;
  late _Server server;
  late AccountClient client;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('account-trainings');
    store = CoachStore(GiuliaDatabase.open('${dir.path}/xc.db'))
      ..createProfiles();
    server = _Server();
    client = AccountClient(
      server.client,
      base: 'https://example.invalid/giulia/api',
      vault: MemoryTokenVault()..token = 'gi_x.secret',
    );
  });
  tearDown(() {
    store.db.dispose();
    dir.deleteSync(recursive: true);
  });

  int sessions(String athlete) =>
      store.db.raw.select(
            'SELECT COUNT(*) n FROM session WHERE athlete_id = ?',
            [athlete],
          ).single['n']
          as int;

  test('neue Ercolina-Einheit kommt ins eigene Profil, Gerät wird angelegt, '
      'nur einmal geladen', () async {
    server.packages['e1'] = _package('e1', 'own-athlete');
    final r = await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(r.imported, [(athlete: 'own-athlete', session: 'e1')]);
    expect(r.rejected, isEmpty);
    expect(sessions('own-athlete'), 1);
    expect(
      store.db.raw
          .select("SELECT model FROM device WHERE id = 'erg-new'")
          .single['model'],
      'GIULIA Ercolina',
    );
    expect(
      store.db.raw
          .select("SELECT COUNT(*) n FROM stroke WHERE session_id = 'e1'")
          .single['n'],
      20,
    );
    final again = await importAccountTrainings(
      store,
      client,
      owner: 'own-athlete',
    );
    expect(again.imported, isEmpty);
    expect(server.downloads, ['e1']);
  });

  test('auch ein einziges unbekanntes GIULIA-Profil wird nicht geraten: '
      'am Konto können Trainings anderer Personen liegen', () async {
    server.packages['g1'] = _package('g1', 'giulia-generic-1');
    server.packages['g2'] = _package('g2', 'giulia-generic-1');
    final r = await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(r.imported, isEmpty);
    expect(sessions('own-athlete'), 0);
    expect(unknownGiuliaProfiles(store).single.trainings, 2);
  });

  test('«Das bin ich» gilt auf jedem Gerät für dessen eigenes Profil, '
      'die alte gerätegebundene Zuordnung fällt weg', () async {
    server.packages['g1'] = _package('g1', 'giulia-generic-1');
    // Vom anderen Gerät abgeglichen: dort hieß das Profil anders.
    store.platform.setAppState(
      key: 'xc.giulia.profile.giulia-generic-1',
      value: 'athlete-other-device',
      nowUtcUs: 1,
    );
    // Hier geraten (bis Build 109): aufs eigene Profil.
    store.platform.setAppState(
      key: 'xc.giulia.profile.karina-ipad',
      value: 'own-athlete',
      nowUtcUs: 1,
    );
    server.packages['k1'] = _package('k1', 'karina-ipad');
    await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(sessions('athlete-other-device'), 0);
    expect(sessions('own-athlete'), 0);
    expect(store.platform.appState('xc.giulia.profile.karina-ipad'), null);
    expect(store.platform.appState('xc.giulia.profile.giulia-generic-1'), null);
    expect(unknownGiuliaProfiles(store).map((u) => u.id).toSet(), {
      'giulia-generic-1',
      'karina-ipad',
    });
    // Die Bestätigung kommt vom anderen Gerät über den Abgleich an.
    store.platform.setAppState(
      key: 'xc.giulia.mine.giulia-generic-1',
      value: '1',
      nowUtcUs: 2,
    );
    final r = await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(r.imported, [(athlete: 'own-athlete', session: 'g1')]);
    expect(unknownGiuliaProfiles(store).single.id, 'karina-ipad');
  });

  test('Trainings eines anderen Profils am Konto bleiben draußen', () async {
    server.packages['kp'] = _package('kp', 'karina-puercher');
    server.packages['jp'] = _package('jp', 'own-athlete');
    final r = await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(r.imported, [(athlete: 'own-athlete', session: 'jp')]);
    expect(r.otherProfile, 1);
    expect(sessions('karina-puercher'), 0);
  });

  test(
    'unbekanntes GIULIA-Profil: erst nach «Das bin ich» übernommen',
    () async {
      server.packages['own'] = _package('own', 'own-athlete');
      server.packages['n1'] = _package('n1', 'athlete-neu');
      server.packages['n2'] = _package('n2', 'athlete-neu');
      await importAccountTrainings(store, client, owner: 'own-athlete');
      expect(sessions('own-athlete'), 1);
      final open = unknownGiuliaProfiles(store);
      expect(open.single.id, 'athlete-neu');
      expect(open.single.trainings, 2);
      assignGiuliaProfile(store, 'athlete-neu');
      expect(unknownGiuliaProfiles(store), isEmpty);
      final r = await importAccountTrainings(
        store,
        client,
        owner: 'own-athlete',
      );
      expect(r.imported.map((t) => t.session).toSet(), {'n1', 'n2'});
      expect(sessions('own-athlete'), 3);
    },
  );

  test('ein zweites Profil am selben Konto wird nicht geraten', () async {
    server.packages['own'] = _package('own', 'own-athlete');
    server.packages['k1'] = _package('k1', 'giulia-generic-2');
    final r = await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(r.imported, [(athlete: 'own-athlete', session: 'own')]);
    expect(r.rejected.single, contains('giulia-generic-2'));
    expect(store.platform.appState('xc.giulia.profile.giulia-generic-2'), null);
    // Abgelehnt wird nicht bei jedem Abgleich neu geladen.
    await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(server.downloads.where((d) => d == 'k1'), hasLength(1));
  });

  test('Herzfrequenz kommt mit, auch nachträglich, und nur einmal', () async {
    server.packages['e1'] = _package('e1', 'own-athlete');
    server.packages['e2'] = _package('e2', 'own-athlete');
    server.health['e1'] = _health('e1');
    final r = await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(r.heartRates, 60); // ohne Hautkontakt und 400/min nicht
    int hr(String id) =>
        store.db.raw.select(
              'SELECT COUNT(*) n FROM heart_rate_sample WHERE session_id = ?',
              [id],
            ).single['n']
            as int;
    expect(hr('e1'), 60);
    expect(hr('e2'), 0);

    // GIULIA lädt die Herzfrequenz von e2 später hoch.
    server.health['e2'] = _health('e2', n: 30);
    final later = await importAccountTrainings(
      store,
      client,
      owner: 'own-athlete',
    );
    expect(later.imported, isEmpty);
    expect(later.heartRates, 30);
    expect(hr('e2'), 30);
    await importAccountTrainings(store, client, owner: 'own-athlete');
    expect(server.downloads.where((d) => d.startsWith('health:')), [
      'health:e1',
      'health:e2',
    ]);
  });

  test(
    'rohe Gerätedaten kommen vom Konto, wenn die Einheit ohne sie da ist',
    () async {
      server.packages['e1'] = _package('e1', 'own-athlete', frames: 3);
      int frames() =>
          store.db.raw
                  .select(
                    "SELECT COUNT(*) n FROM raw_device_frame WHERE session_id = 'e1'",
                  )
                  .single['n']
              as int;
      await importAccountTrainings(store, client, owner: 'own-athlete');
      expect(frames(), 3);
      // Wie nach dem Konto-Abgleich: Einheit da, Rohdaten nicht.
      store.db.raw.execute('DELETE FROM raw_device_frame');
      store.platform.setAppState(
        key: 'xc.sync.trainings.skip',
        value: '{}',
        nowUtcUs: _start,
      );
      final r = await importAccountTrainings(
        store,
        client,
        owner: 'own-athlete',
      );
      expect(r.imported, isEmpty);
      expect(r.deviceFrames, 1);
      expect(frames(), 3);
      await importAccountTrainings(store, client, owner: 'own-athlete');
      expect(server.downloads, ['e1', 'e1']);
    },
  );

  test('Apple-Anmeldung: Installation, Browser, Rückweg nach xcski://', () async {
    final calls = <String>[];
    final vault = MemoryTokenVault();
    final c = AccountClient(
      MockClient((req) async {
        final p = req.url.path.replaceFirst('/giulia/api', '');
        calls.add('${req.method} $p');
        if (p == '/install') {
          return http.Response(
            '{"installation_id":"gi_a","token":"gi_a.s"}',
            201,
          );
        }
        expect(req.headers['authorization'], 'Bearer gi_a.s');
        if (p == '/account/oauth/start') {
          expect(jsonDecode(req.body), {'provider': 'apple', 'app': 'xc'});
          return http.Response(
            '{"provider":"apple","state":"st1","authorization_url":"https://appleid.apple.com/auth"}',
            201,
          );
        }
        if (p == '/account/oauth/complete') {
          expect(jsonDecode(req.body), {'state': 'st1', 'code': 'c1'});
          return http.Response(
            '{"user":{"id":"gu_1","email":"jan@example.com"},"created":false,"linked":true}',
            200,
          );
        }
        return http.Response('{"error":"not_found"}', 404);
      }),
      base: 'https://example.invalid/giulia/api',
      vault: vault,
    );
    final account = await c.signInWith('apple', (url) async {
      expect(url.host, 'appleid.apple.com');
      return Uri.parse('xcski://account/callback?state=st1&code=c1');
    });
    expect(account.id, 'gu_1');
    expect(vault.token, 'gi_a.s');
    expect(calls, [
      'POST /install',
      'POST /account/oauth/start',
      'POST /account/oauth/complete',
    ]);

    // Abgebrochen: kein halber Anmeldestand bleibt zurück.
    await expectLater(
      c.signInWith(
        'apple',
        (_) async => Uri.parse('xcski://account/callback?error=cancelled'),
      ),
      throwsA(isA<AccountFailure>()),
    );
    expect(vault.token, isNull);
  });
}
