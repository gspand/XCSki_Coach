/// GIULIA trainings to Garmin Connect, through XC Ski Coach (Jan, 30.11.2026).
///
/// Garmin's partner API does not let apps upload finished activities, so
/// GIULIA cannot do it itself. XC already holds each athlete's own Garmin
/// sign-in (as in Garmin's app, see [GarminLogin]); with it, finished
/// GIULIA trainings go up like a file import on connect.garmin.com.
///
/// Flow, per finished training on the GIULIA account:
///  1. download the server package (and the heart-rate package),
///  2. take it into the XC training book ([importTelemetryPackage]); this
///     also says whose training it is (profile mapping),
///  3. build the FIT file from the package exactly as GIULIA measured it,
///  4. upload it with that athlete's Garmin sign-in.
///
/// Private tool for Jan's and Karina's own accounts, never part of GIULIA.
/// Only trainings from shortly before switching it on are sent, never the
/// whole history. Each training goes up once; Garmin's duplicate answer
/// counts as done. The copy Garmin then reports back is not imported again
/// ([isGiuliaEcho]).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:xc_coach/core/models.dart';

import 'coach_store.dart';
import 'garmin_history_job.dart';
import 'garmin_login.dart';
import 'garmin_personal.dart';
import 'giulia_fit.dart';
import 'giulia_garmin.dart';
import 'giulia_import.dart';

/// How far back switching on reaches: today's and yesterday's trainings.
const giuliaBridgeLookback = Duration(hours: 48);

/// Garmin's copy of an uploaded training: same start (±10 s).
bool isGiuliaEcho(CoachStore store, String athlete, int startedAtUtcUs) {
  final second = startedAtUtcUs ~/ 1000000;
  return store.db.raw.select(
    "SELECT 1 FROM app_state WHERE key GLOB ? AND CAST(substr(key, ?) AS INTEGER) BETWEEN ? AND ? LIMIT 1",
    [
      '${GiuliaGarminBridge.echoPrefix(athlete)}*',
      GiuliaGarminBridge.echoPrefix(athlete).length + 1,
      second - 10,
      second + 10,
    ],
  ).isNotEmpty;
}

class GiuliaBridgeResult {
  int uploaded = 0;
  int alreadyInGarmin = 0;
  int imported = 0;
  final notes = <String>[];

  String get summary {
    final parts = [
      if (uploaded > 0)
        '$uploaded ${uploaded == 1 ? 'Training' : 'Trainings'} zu Garmin Connect hochgeladen',
      if (alreadyInGarmin > 0) '$alreadyInGarmin war schon bei Garmin',
      ...notes,
    ];
    return parts.isEmpty ? 'Nichts Neues.' : '${parts.join('. ')}.';
  }
}

class GiuliaGarminBridge {
  GiuliaGarminBridge(
    this.store,
    this.client, {
    this.vault = GiuliaGarmin.deviceVault,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now;

  final CoachStore store;
  final http.Client client;
  final FlutterSecureStorage vault;
  final DateTime Function() now;

  static const base = GiuliaGarmin.base;
  static const installationKey = 'xc.giulia.account.installation';
  static const _emailKey = 'xc.giulia.account.email';
  static String enabledKey(String athlete) => 'xc.giulia.bridge.$athlete.since';
  static String doneKey(String sessionId) => 'xc.giulia.bridge.done.$sessionId';
  static String echoPrefix(String athlete) => 'xc.giulia.bridge.echo.$athlete.';
  static const statusKey = 'xc.giulia.bridge.status';

  /// Latest outcome, also for the settings screen.
  static final status = ValueNotifier<String>('');

  String? get accountEmail => store.platform.appState(_emailKey);
  String get lastStatus => store.platform.appState(statusKey) ?? '';

  bool enabledFor(String athlete) =>
      store.platform.appState(enabledKey(athlete)) != null;

  void _set(String key, String value) => store.platform.setAppState(
    key: key,
    value: value,
    nowUtcUs: now().microsecondsSinceEpoch,
  );

  /// Switching on sends trainings from [giuliaBridgeLookback] before now.
  void setEnabled(String athlete, bool enabled) {
    if (enabled) {
      if (!enabledFor(athlete)) {
        _set(
          enabledKey(athlete),
          now().toUtc().subtract(giuliaBridgeLookback).toIso8601String(),
        );
      }
    } else {
      store.platform.clearAppState(enabledKey(athlete));
    }
  }

  // GIULIA account ---------------------------------------------------------

  Future<http.Response> _giulia(
    String method,
    String path, {
    String? token,
    Map<String, Object?>? body,
  }) async {
    final req = http.Request(method, Uri.parse('$base$path'))
      ..followRedirects = false;
    if (token != null) req.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    return client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 60));
  }

  Future<GarminJson> _json(
    String method,
    String path, {
    String? token,
    Map<String, Object?>? body,
  }) async {
    final res = await _giulia(method, path, token: token, body: body);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw GarminFailure(switch (res.statusCode) {
        401 => 'GIULIA: E-Mail oder Passwort stimmt nicht.',
        429 => 'GIULIA bremst gerade Anmeldungen. Bitte später erneut.',
        _ => 'GIULIA hat nicht geantwortet (HTTP ${res.statusCode}).',
      }, res.statusCode);
    }
    return jsonDecode(utf8.decode(res.bodyBytes)) as GarminJson;
  }

  /// Signs this app in to the GIULIA account (own installation, the GIULIA
  /// app on the iPad stays signed in).
  Future<void> signIn(String email, String password) async {
    var token = await vault.read(key: installationKey);
    if (token == null || token.isEmpty) {
      final issued = await _json('POST', '/install');
      token = issued['token'] as String?;
      if (token == null || token.isEmpty) {
        throw const GarminFailure(
          'GIULIA hat keinen Geräteschlüssel ausgegeben.',
        );
      }
      await vault.write(key: installationKey, value: token);
    }
    await _json(
      'POST',
      '/account/login',
      token: token,
      body: {'email': email.trim(), 'password': password},
    );
    _set(_emailKey, email.trim());
  }

  Future<void> signOut() async {
    final token = await vault.read(key: installationKey);
    if (token != null) {
      try {
        await _giulia('POST', '/account/logout', token: token);
      } catch (_) {
        /* Signed out locally either way. */
      }
    }
    store.platform.clearAppState(_emailKey);
  }

  // Run ----------------------------------------------------------------------

  static final _running = Expando<Future<GiuliaBridgeResult>>();

  /// Sends what is new. Runs once at a time per training book.
  Future<GiuliaBridgeResult> run() =>
      _running[store] ??= _run().whenComplete(() => _running[store] = null);

  Future<GiuliaBridgeResult> _run() async {
    final result = GiuliaBridgeResult();
    final athletes = [
      for (final row in store.db.raw.select(
        "SELECT substr(key, 18, length(key) - 23) AS athlete FROM app_state WHERE key GLOB 'xc.giulia.bridge.*.since'",
      ))
        row['athlete'] as String,
    ];
    if (athletes.isEmpty || accountEmail == null) return result;
    final token = await vault.read(key: installationKey);
    if (token == null) return result;
    final imported = GiuliaImportReport();
    try {
      final list = await _json('GET', '/account/trainings', token: token);
      final rows = (list['trainings'] as List).cast<GarminJson>()
        ..sort(
          (a, b) => ((a['started_at_utc_us'] as int?) ?? 0).compareTo(
            (b['started_at_utc_us'] as int?) ?? 0,
          ),
        );
      final since = {
        for (final a in athletes)
          a: DateTime.parse(
            store.platform.appState(enabledKey(a))!,
          ).microsecondsSinceEpoch,
      };
      final earliest = since.values.reduce((a, b) => a < b ? a : b);
      final sessions = <String, GarminSession?>{};
      for (final row in rows) {
        final sessionId = row['session_id'] as String?;
        final started = row['started_at_utc_us'] as int?;
        if (sessionId == null ||
            started == null ||
            row['ended_at_utc_us'] == null ||
            started < earliest ||
            store.platform.appState(doneKey(sessionId)) != null) {
          continue;
        }
        final path =
            '/account/trainings/${row['installation_id']}/${row['upload_id']}';
        final data = await _bytes('$path/data', token);
        final before = imported.rejected.length;
        try {
          importTelemetryPackage(store, data, imported);
        } on FormatException catch (e) {
          result.notes.add('Training $sessionId unlesbar: ${e.message}');
          continue;
        }
        if (imported.rejected.length > before) {
          // Not assigned to a profile here yet: tried again next time.
          result.notes.add(imported.rejected.last);
          continue;
        }
        final athlete =
            store.db.raw.select('SELECT athlete_id FROM session WHERE id = ?', [
                  sessionId,
                ]).firstOrNull?['athlete_id']
                as String?;
        if (athlete == null || !since.containsKey(athlete)) continue;
        if (started < since[athlete]!) continue;
        var heart = const <HeartRateSample>[];
        if (row['health_sha256'] != null) {
          try {
            heart = readHealthPackage(
              await _bytes('$path/health', token),
              sessionId,
            );
            storeHeartRates(store, sessionId, heart);
          } on FormatException {
            /* Upload without heart rate rather than not at all. */
          }
        }
        final input = fitInputOfPackage(data, heartRates: heart);
        final fit = encodeGiuliaFit(input);
        if (fit == null) {
          _set(doneKey(sessionId), 'empty');
          continue;
        }
        final garmin = sessions.containsKey(athlete)
            ? sessions[athlete]
            : sessions[athlete] = GarminSession.decode(
                await vault.read(key: GarminHistoryJob.sessionKey(athlete)),
              );
        if (garmin == null) {
          result.notes.add(
            'Für dieses Profil fehlt die Garmin-Anmeldung (Garmin Connect → Bisherige Trainings laden)',
          );
          continue;
        }
        final upload = GiuliaGarminUpload(client, garmin)
          ..onSession = (s) {
            sessions[athlete] = s;
            return vault.write(
              key: GarminHistoryJob.sessionKey(athlete),
              value: s.encode(),
            );
          };
        final outcome = await upload.send(fit, _fileName(input));
        // Garmin's copy comes back through the history and push; it is the
        // same training and stays out of the book.
        _set(
          '${echoPrefix(athlete)}${giuliaFitStartUtcUs(input) ~/ 1000000}',
          sessionId,
        );
        _set(doneKey(sessionId), outcome.activityId ?? outcome.kind);
        if (outcome.kind == 'duplicate') {
          result.alreadyInGarmin++;
        } else {
          result.uploaded++;
        }
      }
    } on GarminFailure catch (e) {
      result.notes.add(e.message);
    } on TimeoutException {
      result.notes.add(
        'Keine Verbindung. Wird beim nächsten Öffnen wiederholt',
      );
    } on http.ClientException {
      result.notes.add(
        'Keine Verbindung. Wird beim nächsten Öffnen wiederholt',
      );
    } finally {
      result.imported = imported.imported.length;
      if (imported.imported.isNotEmpty) {
        normalizeImportedTrainings(store, imported);
      }
    }
    final text = result.summary;
    final stamp = now().toLocal();
    final line =
        '${stamp.day}.${stamp.month}. ${stamp.hour}:${stamp.minute.toString().padLeft(2, '0')} · $text';
    _set(statusKey, line);
    status.value = line;
    return result;
  }

  Future<List<int>> _bytes(String path, String token) async {
    final res = await _giulia('GET', path, token: token);
    if (res.statusCode != 200) {
      throw GarminFailure(
        'GIULIA-Training nicht abrufbar (HTTP ${res.statusCode}).',
        res.statusCode,
      );
    }
    return res.bodyBytes;
  }

  static String _fileName(GiuliaFitInput input) {
    final t = DateTime.fromMicrosecondsSinceEpoch(
      giuliaFitStartUtcUs(input),
      isUtc: true,
    ).toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'giulia-ercolina-${t.year}-${two(t.month)}-${two(t.day)}-'
        '${two(t.hour)}${two(t.minute)}.fit';
  }
}

/// One FIT upload with a Garmin sign-in, like "Daten importieren" on
/// connect.garmin.com (upload service of Garmin's own app).
class GiuliaGarminUpload {
  GiuliaGarminUpload(this.client, this.session);
  final http.Client client;
  GarminSession session;
  Future<void> Function(GarminSession)? onSession;

  static final url = Uri.https(
    'connectapi.garmin.com',
    '/upload-service/upload',
  );

  Future<({String kind, String? activityId})> send(
    Uint8List fit,
    String fileName, {
    bool retried = false,
  }) async {
    if (session.expiresSoon) await _renew();
    final req = http.MultipartRequest('POST', url)
      ..followRedirects = false
      ..headers.addAll(
        GarminLogin.nativeHeaders({
          'Authorization': 'Bearer ${session.accessToken}',
          'Accept': 'application/json',
        }),
      )
      ..files.add(
        http.MultipartFile.fromBytes('file', fit, filename: fileName),
      );
    final res = await client
        .send(req)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 90));
    if (res.statusCode == 401 && !retried) {
      await _renew();
      return send(fit, fileName, retried: true);
    }
    GarminJson? body;
    try {
      final decoded = jsonDecode(utf8.decode(res.bodyBytes));
      if (decoded is GarminJson) body = decoded;
    } on FormatException {
      body = null;
    }
    final detail = body?['detailedImportResult'] as GarminJson?;
    final successes = (detail?['successes'] as List?) ?? const [];
    final failures = (detail?['failures'] as List?) ?? const [];
    String? idOf(List items) {
      for (final item in items) {
        if (item is GarminJson && item['internalId'] != null) {
          return item['internalId'].toString();
        }
      }
      return null;
    }

    final duplicate =
        res.statusCode == 409 ||
        failures.any(
          (f) =>
              f is GarminJson &&
              ((f['messages'] as List?) ?? const []).any(
                (m) =>
                    m is GarminJson &&
                    (m['code'] == 202 ||
                        '${m['content']}'.toLowerCase().contains('duplicate')),
              ),
        );
    if (duplicate) return (kind: 'duplicate', activityId: idOf(failures));
    if (res.statusCode >= 200 && res.statusCode < 300 && failures.isEmpty) {
      return (kind: 'uploaded', activityId: idOf(successes));
    }
    throw GarminFailure(switch (res.statusCode) {
      401 =>
        'Die Garmin-Anmeldung ist abgelaufen. Bitte erneut mit Garmin anmelden',
      403 => 'Garmin hat den Upload abgelehnt (HTTP 403)',
      429 => 'Garmin bremst gerade. Wird später wiederholt',
      _ => 'Garmin hat das Training nicht angenommen (HTTP ${res.statusCode})',
    }, res.statusCode);
  }

  Future<void> _renew() async {
    session = await GarminLogin.refresh(client, session);
    await onSession?.call(session);
  }
}
