import 'package:clock/clock.dart';
import 'dart:convert';
import 'dart:io';

import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:xc_coach/external_data/garmin_fit/fit_streams.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'garmin_login.dart';
import 'provider_import.dart';
import 'giulia_garmin_bridge.dart';

typedef GarminJson = Map<String, dynamic>;

class GarminFailure implements Exception {
  const GarminFailure(this.message, [this.status]);
  final String message;
  final int? status;
  @override
  String toString() => message;
}

class GarminArchive {
  GarminArchive(this.store, this.athlete);
  final CoachStore store;
  final String athlete;
  String get prefix => 'xc.personal.$athlete.';
  String? setting(String name) => store.platform.appState('$prefix$name');
  void set(String name, String value) => store.platform.setAppState(
    key: '$prefix$name',
    value: value,
    nowUtcUs: clock.now().microsecondsSinceEpoch,
  );

  /// Cycle data is only offered for profiles that are not recorded as male.
  bool get cycleApplies {
    final sex = store.db.raw
        .select('SELECT sex FROM athlete WHERE id = ?', [athlete])
        .firstOrNull?['sex']
        ?.toString()
        .trim()
        .toLowerCase();
    return !const {'m', 'male', 'mann', 'männlich'}.contains(sex);
  }

  bool get cycleEnabled => setting('cycleEnabled') == '1' && cycleApplies;
  void setCycle(bool enabled) {
    store.db.transaction(() {
      set('cycleEnabled', enabled ? '1' : '0');
      if (!enabled) {
        store.db.raw.execute('DELETE FROM app_state WHERE key GLOB ?', [
          '${prefix}day.*.cycle*',
        ]);
        store.db.raw.execute('DELETE FROM app_state WHERE key GLOB ?', [
          '${prefix}undated.cyclePush.*',
        ]);
      }
    });
  }

  void save(String day, String series, dynamic value) =>
      set('day.$day.$series', jsonEncode(value));
  dynamic read(String day, String series) {
    if (series.startsWith('cycle') && !cycleEnabled) return null;
    final raw = setting('day.$day.$series');
    return raw == null ? null : jsonDecode(raw);
  }

  List<String> undatedKeys() {
    final start = '${prefix}undated.';
    return store.db.raw
        .select('SELECT key FROM app_state WHERE key GLOB ? ORDER BY key', [
          '$start*',
        ])
        .map((r) => (r['key'] as String).substring(start.length))
        .where((key) => cycleEnabled || !key.startsWith('cycle'))
        .toList();
  }

  List<String> dates() => store.db.raw
      .select(
        'SELECT DISTINCT substr(key, ?, 10) AS day FROM app_state WHERE key GLOB ? ORDER BY day DESC',
        [prefix.length + 5, '${prefix}day.*'],
      )
      .map((r) => r['day'] as String)
      .toList();
  List<String> series(String day) {
    final start = '${prefix}day.$day.';
    return store.db.raw
        .select('SELECT key FROM app_state WHERE key GLOB ? ORDER BY key', [
          '$start*',
        ])
        .map((row) => (row['key'] as String).substring(start.length))
        .where((key) => cycleEnabled || !key.startsWith('cycle'))
        .toList();
  }
}

const garminSeries = <String, String>{
  'connectMetrics': 'Garmin-Tageswerte',
  'cycleConnectMetrics': 'Garmin-Zykluswerte',
  'summary': 'Tagesübersicht',
  'dailyV2': 'Gesundheitsübersicht',
  'sleep': 'Schlaf',
  'hrv': 'Herzfrequenzvariabilität',
  'battery': 'Body Battery',
  'heart': 'Herzfrequenz',
  'oxygen': 'Sauerstoffsättigung',
  'cycle': 'Zyklusübersicht',
  'cycleLog': 'Zyklusprotokoll',
  'zones': 'Herzfrequenzzonen',
  'fitnessAge': 'Fitnessalter',
  'vo2': 'VO₂max',
  'nutrition': 'Ernährungsprotokoll',
  'hydration': 'Flüssigkeitsaufnahme',
  'weight': 'Gewicht',
  'weightGoal': 'Gewichtsziel',
  'steps': 'Schritte',
  'stress': 'Stress',
  'movement': 'Alltagsaktivität',
};

class GarminSyncResult {
  int activities = 0;
  int records = 0;
  int skippedDays = 0;

  /// Units already in the book whose sport was changed in Garmin Connect.
  int changedSports = 0;
  final unavailable = <String>{};

  /// Signed-in runs: days on which a data type could not be read, per type.
  final failed = <String, int>{};
}

class GarminPersonal {
  GarminPersonal(this.archive, this.client);
  final GarminArchive archive;
  final http.Client client;
  String? _account;

  /// Garmin sign-in (see [GarminLogin]); data comes from
  /// connectapi.garmin.com like in Garmin's own app.
  GarminSession? session;

  /// Called after the tokens were renewed, to store them again.
  Future<void> Function(GarminSession)? onSession;
  String? _displayName;

  /// Pause before each signed-in request (long history runs).
  Duration pace = Duration.zero;

  Future<void> _renew() async {
    session = await GarminLogin.refresh(client, session!);
    await onSession?.call(session!);
  }

  Future<http.Response> _get(
    String path, {
    Map<String, String>? query,
    String accept = 'application/json',
    bool retried = false,
  }) async {
    if (session == null) {
      throw const GarminFailure('Bitte zuerst mit Garmin verbinden.', 401);
    }
    if (session!.expiresSoon) await _renew();
    if (pace > Duration.zero) await Future<void>.delayed(pace);
    final req =
        http.Request('GET', Uri.https('connectapi.garmin.com', path, query))
          ..followRedirects = false
          ..headers.addAll(
            GarminLogin.nativeHeaders({
              'Authorization': 'Bearer ${session!.accessToken}',
              'Accept': accept,
            }),
          );
    final res = await client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 60));
    if (res.statusCode == 401 && !retried) {
      await _renew();
      return _get(path, query: query, accept: accept, retried: true);
    }
    return res;
  }

  Future<dynamic> _request(String path, {Map<String, String>? query}) async {
    final res = await _get(path, query: query);
    // Garmin answers 400 for days or series an account never recorded.
    if (res.statusCode == 400) return null;
    switch (res.statusCode) {
      case 200:
      case 201:
        if (res.bodyBytes.isEmpty) return null;
        return jsonDecode(utf8.decode(res.bodyBytes).trim());
      case 204:
        return null;
    }
    _fail(res);
  }

  /// The original activity file (a ZIP with the FIT file) of [activityId];
  /// null when Garmin has none (manual entries, deleted activities).
  Future<Uint8List?> activityFile(String activityId) async {
    final res = await _get(
      '/download-service/files/activity/$activityId',
      accept: '*/*',
    );
    switch (res.statusCode) {
      case 200:
        return res.bodyBytes.isEmpty ? null : res.bodyBytes;
      case 204:
      case 400:
      case 404:
      case 410:
        return null;
    }
    _fail(res);
  }

  Never _fail(http.Response res) {
    switch (res.statusCode) {
      case 401:
        throw const GarminFailure(
          'Die Garmin-Anmeldung ist abgelaufen. Bitte erneut mit Garmin verbinden.',
          401,
        );
      case 403:
        throw const GarminFailure(
          'Garmin hat diese Daten nicht freigegeben.',
          403,
        );
      case 404:
        throw const GarminFailure(
          'Bei Garmin sind hier keine Daten verfügbar.',
          404,
        );
      case 429:
        final retry = res.headers['retry-after'];
        final seconds = int.tryParse(retry ?? '');
        final now = clock.now().toUtc();
        var retryAt = now.add(
          Duration(seconds: seconds != null && seconds > 0 ? seconds : 900),
        );
        if (retry != null && seconds == null) {
          try {
            final date = HttpDate.parse(retry);
            if (date.isAfter(now)) retryAt = date;
          } on FormatException {
            /* Use the local retry interval. */
          } on HttpException {
            /* Invalid Retry-After header. */
          }
        }
        archive.set('retryAfter', retryAt.toIso8601String());
        throw const GarminFailure(
          'Garmins Abruflimit ist erreicht. Bitte später erneut synchronisieren.',
          429,
        );
      default:
        throw GarminFailure(
          'Garmin konnte den Abruf nicht abschließen (HTTP ${res.statusCode}).',
          res.statusCode,
        );
    }
  }

  /// XC-HF-3: the HR curve of activities that only have Garmin's summary
  /// (the list sync stores mean and peak HR, no samples). The original FIT
  /// file is fetched once per activity, newest first; its HR and power go
  /// into `rawMetadata.streams` like Strava streams, so the analysis sees
  /// time in zones. Activities without a file or without HR are marked
  /// `fitChecked` and not fetched again. Returns the activities with a curve.
  Future<int> loadCurves({
    bool Function()? cancelled,
    void Function(String)? progress,
  }) async {
    final db = archive.store.db.raw;
    final ids = [
      for (final r in db.select(
        r"""SELECT id, source_id FROM normalized_session_record
             WHERE athlete_id = ? AND source = 'garmin'
               AND json_type(data_json, '$.rawMetadata.streams') IS NULL
               AND json_type(data_json, '$.rawMetadata.fitChecked') IS NULL
               AND COALESCE(json_array_length(data_json, '$.rawMetadata.garmin.samples'), 0) = 0
               AND json_extract(data_json, '$.internalMetrics.averageHeartRateBpm') IS NOT NULL
             ORDER BY started_at_utc_us DESC""",
        [archive.athlete],
      ))
        (r['id'] as String, r['source_id'] as String),
    ];
    var loaded = 0;
    for (final (i, (id, activity)) in ids.indexed) {
      if (cancelled?.call() == true) break;
      if (i % 10 == 0) {
        progress?.call(
          'Pulskurven werden nachgeladen: ${i + 1} von ${ids.length} …',
        );
      }
      final bytes = await activityFile(activity);
      final streams = bytes == null ? null : fitActivityStreams(bytes);
      final row = db.select(
        'SELECT data_json FROM normalized_session_record WHERE id = ?',
        [id],
      );
      if (row.isEmpty) continue;
      final data = jsonDecode(row.first['data_json'] as String) as GarminJson;
      final raw = <String, dynamic>{
        ...?(data['rawMetadata'] as Map?)?.cast<String, dynamic>(),
      };
      if (streams == null) {
        raw['fitChecked'] = true;
      } else {
        raw['streams'] = streams;
        loaded++;
      }
      data['rawMetadata'] = raw;
      archive.store.storage.saveNormalizedSession(
        NormalizedSession.fromJson(data),
        nowUtcUs: clock.now().microsecondsSinceEpoch,
      );
      if (i % 50 == 49) archive.store.today.invalidate(archive.athlete);
    }
    archive.store.today.invalidate(archive.athlete);
    return loaded;
  }

  /// Identity of the signed-in account ([session] must be set).
  Future<({String account, String name})> identifySession(
    CalendarDay day,
  ) async {
    if (session == null) {
      throw const GarminFailure('Bitte zuerst mit Garmin anmelden.');
    }
    _account = null;
    final social = await _request('/userprofile-service/socialProfile');
    final display = social is Map ? social['displayName'] : null;
    if (display is! String || display.isEmpty) {
      throw const GarminFailure('Garmin hat kein Benutzerprofil geliefert.');
    }
    _displayName = display;
    final summary = await _identityData(
      '/usersummary-service/usersummary/daily/$display',
      {'calendarDate': day.key},
    );
    final id = summary is Map
        ? summary['userProfileId'] ?? summary['userProfilePK']
        : null;
    if (id is int && id > 0) {
      _account = id.toString();
      final name = social['fullName'] ?? social['userName'] ?? display;
      return (account: _account!, name: '$name');
    }
    return _resolveIdentity(day);
  }

  Future<({String account, String name})> _resolveIdentity(
    CalendarDay day,
  ) async {
    final settings = await _identityData(
      '/userprofile-service/userprofile/settings',
      null,
    );
    final name = settings is Map
        ? settings['displayName'] as String? ?? _displayName ?? ''
        : _displayName ?? '';
    final summary = await _identityData(
      '/usersummary-service/v2/dailysummaries',
      {'startDate': day.addDays(-6).key, 'endDate': day.key},
    );
    final rows = summary is Map ? summary['data'] : null;
    var id = rows is List && rows.isNotEmpty
        ? rows.last['userProfilePk']
        : null;
    if (id == null) {
      final list = await _request(
        '/activitylist-service/activities/search/activities',
        query: {'limit': '1'},
      );
      if (list is List && list.isNotEmpty) id = list.first['ownerId'];
    }
    if (id is! int || id <= 0) {
      throw const GarminFailure(
        'Garmin hat keine eindeutige Profil-ID geliefert. Bitte zuerst die Uhr mit Garmin Connect synchronisieren.',
      );
    }
    _account = id.toString();
    return (account: _account!, name: name.isEmpty ? 'Garmin-Konto $id' : name);
  }

  Future<dynamic> _optional(String path, Map<String, String>? query) async {
    try {
      return await _request(path, query: query);
    } on GarminFailure catch (e) {
      if (e.status == 404) return null;
      rethrow;
    }
  }

  Future<dynamic> _identityData(String path, Map<String, String>? query) async {
    try {
      return await _optional(path, query);
    } on GarminFailure catch (e) {
      if (e.status == 403) return null;
      rethrow;
    }
  }

  /// Takes over the sport of [session] when Garmin Connect reports another
  /// one than stored, e.g. "Sonstiges" changed to cross-country skiing on
  /// the athlete's old watch. Streams, laps and loads stay. Technique the
  /// athlete assigned in the app is applied again afterwards
  /// (SkiTechniqueBook.apply runs after every sync).
  bool _takeSport(String? stored, NormalizedSession session) {
    final sport = session.rawMetadata['originalSportType'];
    if (sport is! String ||
        sport.isEmpty ||
        stored?.toLowerCase() == sport.toLowerCase()) {
      return false;
    }
    final m = session.modality.key,
        t = session.technique.key,
        p = session.classificationProvenance.key;
    archive.store.db.raw.execute(
      r'''UPDATE normalized_session_record
             SET modality = ?, technique = ?, provenance = ?, title = ?,
                 data_json = json_set(data_json, '$.modality', ?, '$.technique', ?,
                   '$.classificationProvenance', ?, '$.title', ?, '$.rawMetadata.originalSportType', ?),
                 analysis_json = CASE WHEN analysis_json IS NULL THEN NULL
                   ELSE json_set(analysis_json, '$.modality', ?, '$.technique', ?,
                     '$.classificationProvenance', ?, '$.title', ?) END
           WHERE id = ?''',
      [
        m,
        t,
        p,
        session.title,
        m,
        t,
        p,
        session.title,
        sport,
        m,
        t,
        p,
        session.title,
        session.id,
      ],
    );
    return true;
  }

  void bind() {
    final account = _account;
    if (account == null) {
      throw const GarminFailure('Bitte zuerst Garmin verbinden.');
    }
    ProviderImport(
      archive.store,
      archive.athlete,
      client,
    ).bind('garminPersonal', account);
  }

  Future<GarminSyncResult> sync({
    required CalendarDay start,
    required CalendarDay end,
    required bool extended,
    bool fullActivityHistory = true,

    /// First day of the activity list when not [fullActivityHistory];
    /// defaults to [start]. The list is cheap (99 per request), so it can
    /// reach further back than the daily health values.
    CalendarDay? activitiesFrom,
    bool checkpointActivities = false,
    bool skipLoadedDays = false,
    void Function(String)? progress,
    bool Function()? cancelled,
  }) async {
    final retryAt = DateTime.tryParse(archive.setting('retryAfter') ?? '');
    if (retryAt != null && clock.now().isBefore(retryAt)) {
      throw const GarminFailure('Garmins Abruflimit ist noch aktiv.', 429);
    }
    final account = _account;
    if (account == null ||
        archive.store.platform.appState(
              'xc.account.garminPersonal.${archive.athlete}',
            ) !=
            account) {
      throw const GarminFailure(
        'Dieses Garmin-Konto wurde für das Profil noch nicht bestätigt.',
      );
    }
    if (end.isBefore(start)) throw ArgumentError('Ungültiger Zeitraum.');
    final result = GarminSyncResult();
    progress?.call('Aktivitäten werden abgerufen …');
    void checkCancellation() {
      if (cancelled?.call() == true) {
        throw const GarminFailure(
          'Abruf beendet. Bereits importierte Daten sind gespeichert.',
          499,
        );
      }
    }

    final ids = <String>{};
    var offset = 0;
    var activityEnd = end.key;
    if (checkpointActivities &&
        (archive.setting('activityPage') ?? '').isNotEmpty) {
      final saved = jsonDecode(archive.setting('activityPage')!) as Map;
      offset = saved['offset'] as int;
      activityEnd = saved['end'] as String;
      // Recheck the page boundary after a restart. Older uploads or edits
      // may have shifted Garmin's offset since the last committed page.
      final prior = await _request(
        '/activitylist-service/activities/search/activities',
        query: {'start': '${offset - 1}', 'limit': '1', 'endDate': activityEnd},
      );
      if (prior is! List ||
          prior.length != 1 ||
          prior.first['activityId'].toString() != saved['last']) {
        offset = 0;
        activityEnd = end.key;
      }
    }
    while (true) {
      checkCancellation();
      final page = await _request(
        '/activitylist-service/activities/search/activities',
        query: {
          'start': '$offset',
          'limit': '99',
          if (!fullActivityHistory) 'startDate': (activitiesFrom ?? start).key,
          'endDate': activityEnd,
        },
      );
      // Past the last activity Garmin answers with nothing or an error body.
      final items = page is List ? page : const [];
      checkCancellation();
      if (items.isEmpty) break;
      var added = 0;
      archive.store.db.transaction(() {
        for (final payload in items.cast<GarminJson>()) {
          if (payload['ownerId']?.toString() != account) {
            throw const GarminFailure(
              'Eine Aktivität gehört zu einem anderen Garmin-Konto.',
            );
          }
          final id = payload['activityId']?.toString();
          if (id == null || !ids.add(id)) {
            throw const GarminFailure(
              'Die Garmin-Aktivitätsliste hat sich geändert. Bitte erneut abrufen.',
            );
          }
          final NormalizedSession session;
          try {
            session = garminPersonalActivity(payload, archive.athlete);
          } on FormatException {
            // E.g. a manual entry without duration; one such activity must
            // not end a history of thousands.
            result.failed['activity'] = (result.failed['activity'] ?? 0) + 1;
            continue;
          }
          // A unit already in the book (e.g. the FIT file from the push with
          // HR and power streams) is richer than this list summary; only a
          // sport changed in Garmin Connect is taken over.
          final known = archive.store.db.raw.select(
            r"SELECT provenance, json_extract(data_json, '$.rawMetadata.originalSportType') AS sport FROM normalized_session_record WHERE id = ?",
            [session.id],
          );
          if (known.isNotEmpty) {
            // What the athlete decided in the app stays.
            if (known.single['provenance'] != 'manual' &&
                _takeSport(known.single['sport'] as String?, session)) {
              result.changedSports++;
            }
            continue;
          }
          // A GIULIA training this app uploaded is already in the book.
          if (isGiuliaEcho(
            archive.store,
            archive.athlete,
            session.startedAtUtcUs,
          )) {
            continue;
          }
          archive.store.storage.saveNormalizedSession(
            session,
            nowUtcUs: clock.now().microsecondsSinceEpoch,
          );
          added++;
        }
        if (checkpointActivities) {
          archive.set(
            'activityPage',
            jsonEncode({
              'offset': offset + items.length,
              'end': activityEnd,
              'last': items.last['activityId'].toString(),
            }),
          );
        }
      });
      archive.store.today.invalidate(archive.athlete);
      result.activities += added;
      offset += items.length;
      if (items.length < 99) break;
    }
    if (checkpointActivities) {
      archive.store.db.transaction(() {
        archive.set('activityPage', '');
        archive.set('activityCheckedThrough', activityEnd);
      });
    }
    final total = start.daysUntil(end) + 1;
    final failStreak = <String, int>{};
    void skip(String series) {
      result.failed[series] = (result.failed[series] ?? 0) + 1;
      final streak = failStreak[series] = (failStreak[series] ?? 0) + 1;
      // Five failed days in a row: this type is not readable for the account.
      if (streak >= 5) result.unavailable.add(series);
    }

    for (var day = end; !day.isBefore(start); day = day.addDays(-1)) {
      final d = day.key;
      if (skipLoadedDays &&
          (archive.setting('healthChecked.$d') == '1' ||
              archive.read(d, 'summary') != null)) {
        result.skippedDays++;
        continue;
      }
      progress?.call(
        'Gesundheitsdaten · $d · Tag ${day.daysUntil(end) + 1} von $total',
      );
      final date = {'date': d};
      final range = {'startDate': d, 'endDate': d};
      // Garmin's app paths carry the display name; the daily summary
      // already holds resting HR, stress, Body Battery and steps.
      final dn = _displayName!;
      final requests = <String, (String, Map<String, String>?)>{
        'summary': (
          '/usersummary-service/usersummary/daily/$dn',
          {'calendarDate': d},
        ),
        'sleep': (
          '/wellness-service/wellness/dailySleepData/$dn',
          {'date': d, 'nonSleepBufferMinutes': '60'},
        ),
        'vo2': ('/metrics-service/metrics/maxmet/daily/$d/$d', null),
        'hrv': ('/hrv-service/hrv/$d', null),
        if (extended)
          'battery': (
            '/wellness-service/wellness/bodyBattery/reports/daily',
            range,
          ),
        if (archive.cycleEnabled) ...{
          'cycle': ('/periodichealth-service/menstrualcycle/summary/$d', null),
          'cycleLog': (
            '/periodichealth-service/menstrualcycle/dayview/$d',
            {'todayDate': CalendarDay.ofLocal(clock.now()).key},
          ),
        },
        if (extended) ...{
          'heart': ('/wellness-service/wellness/dailyHeartRate/$dn', date),
          'oxygen': (
            '/wellness-service/wellness/daily/spo2acclimation/$d',
            null,
          ),
          if (day == end)
            'zones': ('/biometric-service/heartRateZones/v2', null),
          'fitnessAge': ('/fitnessage-service/fitnessage/v2/$d', null),
          'nutrition': ('/nutrition-service/food/logs/$d', null),
          'hydration': (
            '/usersummary-service/stats/hydration/daily/$d/$d',
            null,
          ),
          'weight': ('/weight-service/weight/all/$d/$d', null),
          'weightGoal': (
            '/goal-service/goal/user/effective/weightgoal/$d/$d',
            null,
          ),
          'steps': ('/usersummary-service/stats/steps/daily/$d/$d', null),
          'stress': ('/usersummary-service/stats/stress/daily/$d/$d', null),
          'movement': (
            '/wellnessactivity-service/activity/summary/range/$d/$d',
            null,
          ),
        },
      };
      for (final e in requests.entries) {
        checkCancellation();
        if (result.unavailable.contains(e.key)) continue;
        try {
          var value = await _optional(e.value.$1, e.value.$2);
          checkCancellation();
          if (e.key == 'sleep' &&
              value is Map &&
              value['dailySleepDTO'] is Map) {
            // Some devices deliver an envelope with additional sleep time series.
            final sleep = value['dailySleepDTO'] as Map;
            value = {...value, ...sleep};
          }
          if (value == null ||
              (value is List && value.isEmpty) ||
              (value is Map && value.isEmpty)) {
            continue;
          }
          if (value is Map) {
            final owner =
                value['userProfileId'] ??
                value['userProfilePK'] ??
                value['userProfilePk'];
            if (owner != null && owner.toString() != account) {
              throw const GarminFailure(
                'Gesundheitsdaten gehören zu einem anderen Garmin-Konto.',
                409,
              );
            }
            final reported =
                value['calendarDate'] ??
                (e.key == 'hrv' && value['hrvSummary'] is Map
                    ? value['hrvSummary']['calendarDate']
                    : null);
            if (reported != null && !'$reported'.startsWith(d)) {
              throw const GarminFailure(
                'Garmin hat einen abweichenden Messtag gemeldet.',
              );
            }
          }
          if (e.key.startsWith('cycle') && !archive.cycleEnabled) continue;
          archive.save(d, e.key, value);
          result.records++;
          failStreak.remove(e.key);
        } on GarminFailure catch (error) {
          if (error.status == 403) {
            result.unavailable.add(e.key);
            continue;
          }
          if (const {401, 409, 429, 499}.contains(error.status)) {
            rethrow;
          }
          skip(e.key);
        } on Object {
          // A long history run must not end on one odd day of one type.
          skip(e.key);
        }
      }
      // Garmin may still complete today's and yesterday's summaries.
      if (day.daysUntil(CalendarDay.ofLocal(clock.now())) > 2) {
        archive.set('healthChecked.$d', '1');
      }
    }
    archive.set('lastSync', clock.now().toUtc().toIso8601String());
    archive.store.today.invalidate(archive.athlete);
    return result;
  }
}
