import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xc_coach/core/models.dart';
import 'package:xc_coach/external_data/garmin_fit/fit_streams.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_ski_coach/account_client.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_history_job.dart';
import 'package:xc_ski_coach/garmin_login.dart';
import 'package:xc_ski_coach/giulia_fit.dart';
import 'package:xc_ski_coach/giulia_garmin_bridge.dart';
import 'package:xc_ski_coach/giulia_import.dart';

const _device = 'erg-1';
final _now = DateTime.utc(2026, 11, 30, 18);
final _start = DateTime.utc(2026, 11, 30, 16).microsecondsSinceEpoch;
final _old = DateTime.utc(2026, 11, 20, 16).microsecondsSinceEpoch;

Map<String, Object?> _stroke(int i) => {
  'start_us': 5000000 + i * 2000000,
  'end_us': 5000000 + i * 2000000 + 700000,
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

List<int> _package(String id, String athlete, int start) => gzip.encode(
  utf8.encode(
    jsonEncode({
      'export_format': 'giulia.raw-session.v2',
      'session': {'session_id': id, 'athlete_id': athlete},
      'stored_session': {
        'id': id,
        'organization_id': organization,
        'athlete_id': athlete,
        'device_id': _device,
        'recorded_by_user_id': owner,
        'started_at_utc_us': start,
        'ended_at_utc_us': start + 120000000,
        'paused_us': 10000000,
        'recording_state': 'completed',
        'algorithm_version': 'v1',
        'processing_config_json': '{}',
        'updated_at_utc_us': start,
        'movement_type': 'ercolina_double_poling',
      },
      'strokes': [for (var i = 0; i < 40; i++) _stroke(i)],
      'events': [
        {
          'id': 'anchor-$id',
          'kind': 'stroke_clock_anchor',
          // Stroke clock 0 = two seconds after the start.
          'occurred_at_utc_us': start + 2000000,
          'occurred_at_monotonic_us': 0,
        },
      ],
      'side_stroke_records': [],
      'raw_device_frames': [],
    }),
  ),
);

List<int> _health(String id, int start) => gzip.encode(
  utf8.encode(
    jsonEncode({
      'format': 'giulia.health.v1',
      'session_id': id,
      'heart_rate_samples': [
        for (var i = 0; i < 120; i++)
          {
            'recorded_at_us': start + i * 1000000,
            'bpm': 140 + i % 5,
            'rr_intervals_ms': [],
            'contact_detected': true,
          },
      ],
    }),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late CoachStore store;
  const vault = FlutterSecureStorage();

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({
      GarminHistoryJob.sessionKey('own-athlete'): GarminSession(
        accessToken: 'garmin-jan',
        refreshToken: 'r',
        clientId: 'c',
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      ).encode(),
    });
    store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    store.platform.registerDevice(
      id: _device,
      organizationId: organization,
      bleIdentifier: 'ble-$_device',
      displayName: 'Ercolina',
      nowUtcUs: _start,
    );
  });
  tearDown(() => store.db.dispose());

  test('FIT carries GIULIA power, stroke rate and heart rate on UTC', () {
    final input = fitInputOfPackage(
      _package('s', 'own-athlete', _start),
      heartRates: [
        for (var i = 0; i < 120; i++)
          HeartRateSample(
            recordedAtUs: _start + i * 1000000,
            bpm: 140 + i % 5,
            rrIntervalsMs: const [],
            contactDetected: true,
          ),
      ],
    );
    expect(input.strokeClockToUtcUs, _start + 2000000);
    expect(input.pausedUs, 10000000);
    final fit = encodeGiuliaFit(input)!;
    final streams = fitActivityStreams(Uint8List.fromList(fit))!;
    // One record per second until the end of the recording.
    expect(streams['time'], hasLength(120));
    // Work is preserved (40 strokes × 150 J), rounded per second.
    final work = streams['watts']!.fold<num>(0, (a, b) => a + b);
    expect(work, closeTo(6000, 40));
    // First stroke at stroke clock 5 s = 7 s after the start.
    expect(streams['watts']!.take(7).every((w) => w == 0), isTrue);
    expect(streams['watts']![7], greaterThan(0));
    expect(giuliaFitStartUtcUs(input), _start);
    expect(streams['heartrate']!.where((v) => v >= 140), hasLength(120));
  });

  test(
    'sends new GIULIA trainings once, with heart rate, and skips old ones',
    () async {
      final uploads = <String>[];
      var listCalls = 0;
      final client = MockClient((r) async {
        if (r.url.host == 'connectapi.garmin.com') {
          expect(r.url.path, '/upload-service/upload');
          expect(
            r.headers['authorization'] ?? r.headers['Authorization'],
            'Bearer garmin-jan',
          );
          final body = latin1.decode(r.bodyBytes);
          expect(body, contains('filename="giulia-ercolina-'));
          expect(body, contains('.fit"'));
          uploads.add(body);
          return http.Response(
            jsonEncode({
              'detailedImportResult': {
                'successes': [
                  {'internalId': 9001},
                ],
                'failures': [],
              },
            }),
            201,
          );
        }
        expect(r.url.host, 'bikepacking.skybasevario.com');
        expect(r.headers['Authorization'], 'Bearer gi_xc.secret');
        final path = r.url.path.replaceFirst('/giulia/api', '');
        if (path == '/account/trainings') {
          listCalls++;
          return http.Response(
            jsonEncode({
              'trainings': [
                {
                  'installation_id': 'gi_ipadipadipadipad',
                  'upload_id': 'up-new-1',
                  'session_id': 'new',
                  'started_at_utc_us': _start,
                  'ended_at_utc_us': _start + 120000000,
                  'health_sha256': 'h',
                },
                {
                  'installation_id': 'gi_ipadipadipadipad',
                  'upload_id': 'up-old-1',
                  'session_id': 'old',
                  'started_at_utc_us': _old,
                  'ended_at_utc_us': _old + 120000000,
                },
              ],
            }),
            200,
          );
        }
        if (path == '/account/trainings/gi_ipadipadipadipad/up-new-1/data') {
          return http.Response.bytes(
            _package('new', 'own-athlete', _start),
            200,
          );
        }
        fail('unexpected ${r.method} ${r.url}');
      });
      final account = MemoryTokenVault();
      final bridge = GiuliaGarminBridge(
        store,
        client,
        account: AccountClient(client, vault: account),
        vault: vault,
        now: () => _now,
      );
      bridge.setEnabled('own-athlete', true);
      // Not signed in to the XC/GIULIA account: nothing happens.
      expect((await bridge.run()).uploaded, 0);
      expect(listCalls, 0);

      account.token = 'gi_xc.secret';
      // Not in the book yet (the account sync brings it): waits.
      expect((await bridge.run()).uploaded, 0);
      expect(uploads, isEmpty);
      importTelemetryPackage(
        store,
        _package('new', 'own-athlete', _start),
        GiuliaImportReport(),
      );
      // GIULIA announced heart rate; until the account sync has it: waits.
      expect((await bridge.run()).uploaded, 0);
      expect(uploads, isEmpty);
      importHealthPackage(store, 'new', _health('new', _start));
      final first = await bridge.run();
      expect(first.uploaded, 1, reason: first.summary);
      expect(uploads, hasLength(1));
      expect(
        store.platform.appState(GiuliaGarminBridge.doneKey('new')),
        '9001',
      );
      // Garmin's copy is recognised and stays out of the book.
      expect(isGiuliaEcho(store, 'own-athlete', _start + 3000000), isTrue);
      expect(isGiuliaEcho(store, 'own-athlete', _start + 60000000), isFalse);
      expect(isGiuliaEcho(store, 'karina-puercher', _start), isFalse);

      final second = await bridge.run();
      expect(second.uploaded, 0);
      expect(uploads, hasLength(1));
    },
  );

  test(
    'Garmin duplicate counts as done; missing Garmin sign-in waits',
    () async {
      var garminCalls = 0;
      final client = MockClient((r) async {
        if (r.url.host == 'connectapi.garmin.com') {
          garminCalls++;
          return http.Response(
            jsonEncode({
              'detailedImportResult': {
                'successes': [],
                'failures': [
                  {
                    'internalId': 77,
                    'messages': [
                      {'code': 202, 'content': 'Duplicate Activity.'},
                    ],
                  },
                ],
              },
            }),
            409,
          );
        }
        final path = r.url.path.replaceFirst('/giulia/api', '');
        if (path == '/account/trainings') {
          return http.Response(
            jsonEncode({
              'trainings': [
                for (final (id, athlete) in [
                  ('jan1', 'own-athlete'),
                  ('kar1', 'karina-puercher'),
                ])
                  {
                    'installation_id': 'gi_ipadipadipadipad',
                    'upload_id': 'up-$id',
                    'session_id': id,
                    'athlete': athlete,
                    'started_at_utc_us': _start,
                    'ended_at_utc_us': _start + 120000000,
                  },
              ],
            }),
            200,
          );
        }
        final m = RegExp(r'/up-(\w+)/data$').firstMatch(path);
        if (m != null) {
          final id = m.group(1)!;
          return http.Response.bytes(
            _package(
              id,
              id == 'jan1' ? 'own-athlete' : 'karina-puercher',
              _start,
            ),
            200,
          );
        }
        return http.Response(jsonEncode({'user': {}}), 200);
      });
      for (final (id, athlete) in [
        ('jan1', 'own-athlete'),
        ('kar1', 'karina-puercher'),
      ]) {
        importTelemetryPackage(
          store,
          _package(id, athlete, _start),
          GiuliaImportReport(),
        );
      }
      final bridge = GiuliaGarminBridge(
        store,
        client,
        account: AccountClient(
          client,
          vault: MemoryTokenVault()..token = 'gi_xc.secret',
        ),
        vault: vault,
        now: () => _now,
      );
      bridge
        ..setEnabled('own-athlete', true)
        ..setEnabled('karina-puercher', true);
      final result = await bridge.run();
      expect(result.alreadyInGarmin, 1);
      expect(garminCalls, 1);
      expect(store.platform.appState(GiuliaGarminBridge.doneKey('jan1')), '77');
      // Karina has no Garmin sign-in here: not marked as sent, tried again.
      expect(
        store.platform.appState(GiuliaGarminBridge.doneKey('kar1')),
        isNull,
      );
      expect(result.notes.single, contains('Garmin-Anmeldung'));
      expect(
        store.db.raw.select("SELECT 1 FROM session WHERE id = 'kar1'"),
        hasLength(1),
      );
    },
  );

  test('switching off and on keeps the original start', () {
    final bridge = GiuliaGarminBridge(
      store,
      MockClient((_) async => http.Response('', 500)),
      vault: vault,
      now: () => _now,
    );
    bridge.setEnabled('own-athlete', true);
    final since = store.platform.appState(
      GiuliaGarminBridge.enabledKey('own-athlete'),
    );
    expect(DateTime.parse(since!), _now.subtract(giuliaBridgeLookback));
    bridge.setEnabled('own-athlete', true);
    expect(
      store.platform.appState(GiuliaGarminBridge.enabledKey('own-athlete')),
      since,
    );
    bridge.setEnabled('own-athlete', false);
    expect(bridge.enabledFor('own-athlete'), isFalse);
  });
}
