import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_login.dart';
import 'package:xc_ski_coach/garmin_personal.dart';

String jwt(String clientId) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'client_id': clientId}))).replaceAll('=', '')}.s';

void main() {
  test('ticket from the sign-in page event and from a redirect', () {
    final event = jsonEncode({
      'eventType': 'USER_AUTHENTICATED',
      'data': {
        'serviceTicket': 'ST-123-abc',
        'serviceUrl': 'https://mobile.integration.garmin.com/gcm/ios',
      },
    });
    expect(GarminLogin.ticketFromEvent(event)?.ticket, 'ST-123-abc');
    expect(
      GarminLogin.ticketFromEvent(jsonEncode({'eventType': 'PAGE_LOAD'})),
      isNull,
    );
    expect(GarminLogin.ticketFromEvent('kein json'), isNull);
    final r = GarminLogin.ticketFromUrl(
      'https://mobile.integration.garmin.com/gcm/ios?ticket=ST-9-x',
    );
    expect(r?.ticket, 'ST-9-x');
    expect(r?.service, 'https://mobile.integration.garmin.com/gcm/ios');
    expect(
      GarminLogin.ticketFromUrl('https://evil.example/cb?ticket=ST-9-x'),
      isNull,
    );
    expect(
      GarminLogin.ticketFromUrl('https://sso.garmin.com/mobile/sso'),
      isNull,
    );
  });

  test('rate limit and bot check tell when to try again', () {
    expect(GarminLogin.explain(429, ''), contains('etwa einer Stunde'));
    expect(
      GarminLogin.explain(200, 'CAPTCHA_REQUIRED'),
      contains('Ich bin kein Roboter'),
    );
  });

  test('Garmin answers to a sign-in attempt are explained', () {
    final refused = GarminLogin.loginResult(
      jsonEncode({
        'eventType': 'XC_LOGIN_RESULT',
        'status': 401,
        'type': 'INVALID_USERNAME_PASSWORD',
      }),
    )!;
    expect(refused.ticket, isNull);
    expect(
      GarminLogin.explain(refused.status, refused.type),
      contains('E-Mail oder Passwort stimmt nicht'),
    );
    final ok = GarminLogin.loginResult(
      jsonEncode({
        'eventType': 'XC_LOGIN_RESULT',
        'status': 200,
        'type': 'SUCCESSFUL',
        'ticket': 'ST-7-z',
      }),
    )!;
    expect(ok.ticket, 'ST-7-z');
    expect(GarminLogin.explain(200, 'SUCCESSFUL'), isNull);
    expect(
      GarminLogin.explain(200, 'MFA_REQUIRED'),
      contains('Bestätigungscode'),
    );
    expect(GarminLogin.explain(429, ''), contains('Zu viele'));
    expect(GarminLogin.loginResult('{"eventType":"PAGE_LOAD"}'), isNull);
  });

  test(
    'ticket exchange tries the client ids and keeps the one in the token',
    () async {
      final tried = <String>[];
      final client = MockClient((r) async {
        expect(r.url.toString(), GarminLogin.tokenUrl);
        final body = Uri.splitQueryString(r.body);
        tried.add(body['client_id']!);
        expect(body['service_ticket'], 'ST-1-a');
        expect(body['service_url'], GarminLogin.serviceUrl);
        expect(r.headers['Authorization'], startsWith('Basic '));
        if (tried.length == 1) return http.Response('{}', 400);
        return http.Response(
          jsonEncode({
            'access_token': jwt('GARMIN_CONNECT_MOBILE_ANDROID_DI_2024Q4'),
            'refresh_token': 'r1',
            'expires_in': 3600,
          }),
          200,
        );
      });
      final s = await GarminLogin.exchangeTicket(client, 'ST-1-a');
      expect(tried, hasLength(2));
      expect(s.clientId, 'GARMIN_CONNECT_MOBILE_ANDROID_DI_2024Q4');
      expect(s.refreshToken, 'r1');
      final again = GarminSession.decode(s.encode())!;
      expect(again.accessToken, s.accessToken);
      expect(again.expiresAt, s.expiresAt);
      await expectLater(
        GarminLogin.exchangeTicket(client, 'kein-ticket'),
        throwsA(isA<GarminFailure>()),
      );
    },
  );

  group('signed-in sync', () {
    const day = CalendarDay(2026, 11, 20), athlete = 'own-athlete';
    late CoachStore store;
    late List<Uri> calls;
    late int refreshes;
    var expired = false, fullPage = false;
    var typeKey = 'road_biking';
    String? brokenHrvDay;
    setUp(() {
      store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
      calls = [];
      refreshes = 0;
      expired = false;
      fullPage = false;
      typeKey = 'road_biking';
      brokenHrvDay = null;
    });
    tearDown(() => store.db.dispose());

    GarminPersonal connection() {
      final g = GarminPersonal(
        GarminArchive(store, athlete),
        MockClient((r) async {
          if (r.url.toString() == GarminLogin.tokenUrl) {
            refreshes++;
            expect(Uri.splitQueryString(r.body)['refresh_token'], 'r0');
            expired = false;
            return http.Response(
              jsonEncode({
                'access_token': jwt('GARMIN_CONNECT_MOBILE_ANDROID_DI'),
                'refresh_token': 'r2',
                'expires_in': 3600,
              }),
              200,
            );
          }
          calls.add(r.url);
          expect(r.url.host, 'connectapi.garmin.com');
          expect(r.headers['Authorization'], startsWith('Bearer h.'));
          expect(r.headers['User-Agent'], startsWith('GCM-'));
          if (expired) return http.Response('', 401);
          final p = r.url.path;
          dynamic body;
          if (p == '/userprofile-service/socialProfile') {
            body = {'displayName': 'jan-x', 'fullName': 'Jan Gspandl'};
          } else if (p == '/usersummary-service/usersummary/daily/jan-x') {
            body = {
              'calendarDate': r.url.queryParameters['calendarDate'],
              'userProfileId': 77,
              'restingHeartRate': 41,
              'averageStressLevel': 22,
            };
          } else if (fullPage &&
              p == '/activitylist-service/activities/search/activities') {
            final start = int.parse(r.url.queryParameters['start'] ?? '0');
            if (start >= 99) return http.Response('{"message":"bad"}', 400);
            body = [
              for (var i = 0; i < 99; i++)
                {
                  'ownerId': 77,
                  'activityId': 1000 + i,
                  'activityName': 'Einheit $i',
                  'activityType': {'typeKey': 'running'},
                  'startTimeGMT':
                      '2026-10-${(i % 28 + 1).toString().padLeft(2, '0')} 10:00:00',
                  'duration': i == 5 ? null : 1800,
                  if (i == 6) 'movingDuration': 1800.4,
                },
            ];
          } else if (p ==
              '/activitylist-service/activities/search/activities') {
            body = [
              {
                'ownerId': 77,
                'activityId': 5,
                'activityName': 'Graz Rennradfahren',
                'activityType': {'typeKey': typeKey},
                'startTimeGMT': '2026-11-20 10:00:00',
                'duration': 5400,
                'averageHR': 140,
              },
            ];
          } else if (p == '/wellness-service/wellness/dailySleepData/jan-x') {
            body = {
              'dailySleepDTO': {
                'calendarDate': r.url.queryParameters['date'],
                'sleepTimeSeconds': 28800,
              },
            };
          } else if (brokenHrvDay != null &&
              p == '/hrv-service/hrv/$brokenHrvDay') {
            return http.Response('', 500);
          } else if (p.startsWith('/hrv-service/hrv/')) {
            body = {
              'hrvSummary': {
                'calendarDate': p.split('/').last,
                'lastNightAvg': 79,
              },
            };
          } else if (p.startsWith('/metrics-service/metrics/maxmet/daily/')) {
            return http.Response('', 400);
          } else {
            return http.Response('', 404);
          }
          return http.Response(jsonEncode(body), 200);
        }),
      );
      g.session = GarminSession(
        accessToken: jwt('GARMIN_CONNECT_MOBILE_ANDROID_DI'),
        refreshToken: 'r0',
        clientId: 'GARMIN_CONNECT_MOBILE_ANDROID_DI',
        expiresAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
      );
      return g;
    }

    test('loads activities and daily health values via connectapi', () async {
      final g = connection();
      GarminSession? stored;
      g.onSession = (s) async => stored = s;
      final who = await g.identifySession(day);
      expect(who.account, '77');
      expect(who.name, 'Jan Gspandl');
      g.bind();
      expired = true;
      final result = await g.sync(start: day, end: day, extended: false);
      expect(refreshes, 1);
      expect(stored?.refreshToken, 'r2');
      expect(result.activities, 1);
      final a = g.archive;
      expect(a.read(day.key, 'summary')['restingHeartRate'], 41);
      expect(a.read(day.key, 'sleep')['sleepTimeSeconds'], 28800);
      expect(a.read(day.key, 'hrv')['hrvSummary']['lastNightAvg'], 79);
      expect(a.read(day.key, 'vo2'), isNull);
      expect(store.storage.loadNormalizedSessions(athlete), hasLength(1));
      expect(
        calls.map((u) => u.path),
        isNot(contains('/usersummary-service/v2/dailysummaries')),
      );
      expect(
        store.db.raw.select(
          "SELECT 1 FROM app_state WHERE value LIKE '%r2%' OR value LIKE 'h.%'",
        ),
        isEmpty,
      );
    });

    test('a unit already in the book is not overwritten', () async {
      final g = connection();
      await g.identifySession(day);
      g.bind();
      await g.sync(start: day, end: day, extended: false);
      store.db.raw.execute(
        "UPDATE normalized_session_record SET title = 'Aus FIT-Datei' WHERE athlete_id = ?",
        [athlete],
      );
      await g.sync(start: day, end: day, extended: false);
      expect(store.storage.loadNormalizedSessions(athlete), hasLength(1));
      expect(
        store.db.raw.select(
          'SELECT title FROM normalized_session_record WHERE athlete_id = ?',
          [athlete],
        ).single['title'],
        'Aus FIT-Datei',
      );
    });

    test(
      'a sport changed in Garmin Connect is taken over, the rest stays',
      () async {
        typeKey = 'other';
        final g = connection();
        await g.identifySession(day);
        g.bind();
        await g.sync(start: day, end: day, extended: false);
        final before = store.storage.loadNormalizedSessions(athlete).single;
        expect(before.modality.key, isIn(['other', 'unknown']));
        store.db.raw.execute(
          r"UPDATE normalized_session_record SET data_json = json_set(data_json, '$.rawMetadata.streams', json('[1,2,3]')) WHERE athlete_id = ?",
          [athlete],
        );
        typeKey = 'cross_country_skiing';
        final r = await g.sync(start: day, end: day, extended: false);
        expect(r.changedSports, 1);
        expect(r.activities, 0);
        final after = store.storage.loadNormalizedSessions(athlete).single;
        expect(after.modality.key, startsWith('ski'));
        final row = store.db.raw.select(
          r"SELECT modality, json_extract(data_json, '$.rawMetadata.streams') AS streams, json_extract(data_json, '$.rawMetadata.originalSportType') AS sport FROM normalized_session_record WHERE athlete_id = ?",
          [athlete],
        ).single;
        expect(row['modality'], after.modality.key);
        expect(row['streams'], '[1,2,3]');
        expect(row['sport'], 'cross_country_skiing');
        // Unchanged sport: nothing to take over.
        expect(
          (await g.sync(start: day, end: day, extended: false)).changedSports,
          0,
        );
      },
    );

    test(
      'a full last page and one failing day do not stop the history',
      () async {
        fullPage = true;
        brokenHrvDay = day.addDays(-1).key;
        final g = connection();
        await g.identifySession(day);
        g.bind();
        final r = await g.sync(
          start: day.addDays(-3),
          end: day,
          extended: false,
          checkpointActivities: true,
        );
        expect(r.activities, 98);
        expect(r.failed, {'activity': 1, 'hrv': 1});
        expect(g.archive.read(day.addDays(-1).key, 'hrv'), isNull);
        expect(g.archive.read(day.addDays(-1).key, 'sleep'), isNotNull);
        expect(g.archive.read(day.addDays(-3).key, 'hrv'), isNotNull);
        expect(g.archive.setting('activityPage'), '');
      },
    );

    test('a loaded day is skipped when the run continues', () async {
      final g = connection();
      await g.identifySession(day);
      g.bind();
      await g.sync(start: day.addDays(-3), end: day, extended: false);
      calls.clear();
      final again = await g.sync(
        start: day.addDays(-3),
        end: day,
        extended: false,
        skipLoadedDays: true,
      );
      expect(again.skippedDays, 4);
      expect(calls.where((u) => u.path.contains('/hrv/')), isEmpty);
    });
  });
}
