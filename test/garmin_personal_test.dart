import 'dart:convert';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:fit_sdk/fit_sdk.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_login.dart';
import 'package:xc_ski_coach/garmin_personal.dart';

void main() {
  const date = CalendarDay(2026, 11, 26),
      jan = 'own-athlete',
      karina = 'karina-puercher';
  late CoachStore store;
  late List<String> paths;
  late Map<String, dynamic> activity;
  var failHrv = false, denyCycle = false;
  setUp(() {
    store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    paths = [];
    failHrv = false;
    denyCycle = false;
    activity = {
      'ownerId': 41,
      'activityId': 12,
      'activityName': 'Loipenrunde',
      'activityType': {'typeKey': 'skate_skiing'},
      'startTimeGMT': '2026-11-26 06:00:00',
      'duration': 3600,
      'distance': 12500.5,
      'averageHR': 134,
      'hasPolyline': true,
    };
  });
  tearDown(() => store.db.dispose());
  GarminPersonal connection(String athlete) {
    return GarminPersonal(
      GarminArchive(store, athlete),
      MockClient((r) async {
        final p = r.url.path;
        paths.add(p);
        expect(r.url.host, 'connectapi.garmin.com');
        expect(r.method, 'GET');
        expect(r.headers['Authorization'], 'Bearer eyJ.test.sig');
        dynamic body;
        if (p == '/userprofile-service/socialProfile') {
          body = {'displayName': 'Testkonto'};
        } else if (p == '/usersummary-service/usersummary/daily/Testkonto') {
          body = {
            'calendarDate': r.url.queryParameters['calendarDate'],
            'userProfileId': 41,
            'bodyBatteryMostRecentValue': 82,
          };
        } else if (p == '/download-service/files/activity/12') {
          return http.Response.bytes(intervalFit(), 200);
        } else if (p.endsWith('/activities')) {
          body = [activity];
        } else if (p == '/wellness-service/wellness/dailySleepData/Testkonto') {
          body = {
            'dailySleepDTO': {
              'calendarDate': date.key,
              'sleepTimeSeconds': 26400,
            },
            'sleepMovement': [],
          };
        } else if (p.contains('/hrv/')) {
          if (failHrv) return http.Response('', 429);
          body = {
            'hrvSummary': {'calendarDate': date.key, 'lastNightAvg': 52},
          };
        } else if (p.contains('/menstrualcycle/')) {
          if (denyCycle) return http.Response('', 403);
          body = {'dayInCycle': 7};
        } else {
          return http.Response('', 404);
        }
        return http.Response(jsonEncode(body), 200);
      }),
    )..session = GarminSession(
      accessToken: 'eyJ.test.sig',
      refreshToken: 'r',
      clientId: 'GARMIN_CONNECT_MOBILE_ANDROID_DI',
      expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    );
  }

  test(
    'signed-in account, units, UTC, repeated import, opt-in and local removal',
    () async {
      final g = connection(karina);
      expect((await g.identifySession(date)).account, '41');
      await expectLater(
        g.sync(start: date, end: date, extended: false),
        throwsA(isA<GarminFailure>()),
      );
      g.bind();
      final result = await g.sync(start: date, end: date, extended: true);
      expect(result.activities, 1);
      expect(paths.where((p) => p.contains('menstrualcycle')), isEmpty);
      expect(g.archive.dates(), [date.key]);
      expect(
        g.archive.read(date.key, 'summary')['bodyBatteryMostRecentValue'],
        82,
      );
      final a = store.storage.loadNormalizedSessions(karina).single;
      expect(a.modality, XcModality.skiSkating);
      expect(a.distanceMetres, 12500.5);
      expect(
        DateTime.fromMicrosecondsSinceEpoch(a.startedAtUtcUs, isUtc: true).hour,
        6,
      );
      expect(a.averagePowerWatt, isNull);
      expect(a.dataQuality.hasGps, isTrue);
      g.archive.setCycle(true);
      await g.sync(start: date, end: date, extended: false);
      expect(g.archive.read(date.key, 'cycle')['dayInCycle'], 7);
      expect(store.storage.loadNormalizedSessions(karina), hasLength(1));
      expect(GarminArchive(store, jan).dates(), isEmpty);
      g.archive.setCycle(false);
      g.archive.setCycle(true);
      expect(g.archive.read(date.key, 'cycle'), isNull);
      expect(g.archive.read(date.key, 'cycleLog'), isNull);
      expect(g.archive.read(date.key, 'sleep')['sleepTimeSeconds'], 26400);
      expect(
        store.db.raw.select(
          "SELECT 1 FROM app_state WHERE value LIKE '%eyJ.test.sig%'",
        ),
        isEmpty,
      );
    },
  );
  test(
    'same Garmin account cannot be assigned to two athletes; wrong owner rolls back',
    () async {
      final g = connection(karina);
      await g.identifySession(date);
      g.bind();
      final other = connection(jan);
      await other.identifySession(date);
      expect(other.bind, throwsStateError);
      activity['ownerId'] = 42;
      await expectLater(
        g.sync(start: date, end: date, extended: false),
        throwsA(isA<GarminFailure>()),
      );
      expect(store.storage.loadNormalizedSessions(karina), isEmpty);
      expect(g.archive.dates(), isEmpty);
    },
  );
  test(
    'partial failure is retryable; permission errors do not suppress other sources',
    () async {
      final g = connection(karina);
      await g.identifySession(date);
      g.bind();
      g.archive.setCycle(true);
      failHrv = true;
      await expectLater(
        g.sync(start: date, end: date, extended: false),
        throwsA(isA<GarminFailure>()),
      );
      expect(g.archive.setting('lastSync'), isNull);
      expect(g.archive.read(date.key, 'sleep'), isNotNull);
      expect(
        DateTime.parse(
          g.archive.setting('retryAfter')!,
        ).isAfter(DateTime.now()),
        true,
      );
      g.archive.set('retryAfter', DateTime.utc(2020).toIso8601String());
      denyCycle = true;
      failHrv = false;
      final r = await g.sync(start: date, end: date, extended: false);
      expect(r.unavailable, containsAll(['cycle', 'cycleLog']));
      expect(g.archive.setting('lastSync'), isNotNull);
      expect(g.archive.series(date.key), contains('hrv'));
    },
  );
  test('a resumed long pull skips loaded and already checked days', () async {
    final g = connection(karina);
    await g.identifySession(date);
    g.bind();
    await g.sync(start: date, end: date, extended: false);
    final before = paths.length;
    g.archive.set('healthChecked.${date.addDays(-1).key}', '1');
    final again = await g.sync(
      start: date.addDays(-1),
      end: date,
      extended: false,
      fullActivityHistory: false,
      skipLoadedDays: true,
    );
    expect(again.skippedDays, 2);
    expect(
      paths
          .skip(before)
          .where((p) => !p.endsWith('/activities') && !p.endsWith('/token')),
      isEmpty,
    );
  });
  test('HR curves of summary-only activities are loaded once (XC-HF-3)', () async {
    final g = connection(karina);
    await g.identifySession(date);
    g.bind();
    activity['maxHR'] = 186;
    await g.sync(start: date, end: date, extended: false);
    expect(await g.loadCurves(), 1);
    final s = store.storage.loadNormalizedSessions(karina).single;
    final zones = heartRateZonesFromStreamFeatures(
      s.rawMetadata[normalizedStreamFeaturesKey],
      maxHeartRateBpm: 196,
    );
    expect((zones['z5'] ?? 0) ~/ 60, 9);
    paths.clear();
    expect(await g.loadCurves(), 0);
    expect(paths, isEmpty, reason: 'nothing fetched twice');
  });
}

/// 10 min at 130 bpm and 10 min at 185 bpm, one record per second.
Uint8List intervalFit() {
  final e = Encode()..open();
  void write(Mesg m) {
    e.writeMesgDefinition(MesgDefinition.fromMesg(m));
    e.writeMesg(m);
  }

  int at(int s) =>
      DateTime.utc(2026, 11, 26, 6).millisecondsSinceEpoch ~/ 1000 +
      s -
      631065600;
  write(
    FileIdMesg()
      ..setFieldValue(FileIdMesg.fieldType, 4)
      ..setFieldValue(FileIdMesg.fieldManufacturer, Manufacturer.garmin)
      ..setFieldValue(FileIdMesg.fieldProduct, 1)
      ..setFieldValue(FileIdMesg.fieldTimeCreated, at(0)),
  );
  for (var s = 0; s < 1200; s++) {
    write(
      RecordMesg()
        ..setFieldValue(RecordMesg.fieldTimestamp, at(s))
        ..setFieldValue(RecordMesg.fieldHeartRate, s < 600 ? 130 : 185),
    );
  }
  return e.close();
}
