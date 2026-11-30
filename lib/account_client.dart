/// Das gemeinsame Konto von GIULIA und XC Ski Coach (XC-KONTO-1).
///
/// Ein Konto, zwei Apps: XC meldet sich mit dem GIULIA-Konto an. Wie GIULIA
/// holt sich das Gerät einen Installations-Schlüssel (`POST /install`), und
/// die Anmeldung verknüpft diesen Schlüssel mit dem Konto. Der Schlüssel
/// liegt im Schlüsselbund; der Server speichert nur seinen Hash. Nach dem
/// Abmelden wird er verworfen, beim nächsten Anmelden gibt es einen neuen.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

const accountBase = 'https://bikepacking.skybasevario.com/giulia/api';

/// Der Sportler hat abgebrochen. Am Konto hat sich nichts geändert: der
/// Server übernimmt einen Schnappschuss erst, wenn er vollständig ist.
const accountCancelled = AccountFailure('Abgebrochen.', code: 'cancelled');

class AccountFailure implements Exception {
  const AccountFailure(this.message, {this.status = 0, this.code = ''});
  final String message;
  final int status;
  final String code;
  @override
  String toString() => message;
}

class AccountInfo {
  const AccountInfo(this.id, this.email);
  AccountInfo.fromUser(Map<String, Object?> u)
    : id = u['id'] as String,
      email = u['email'] as String? ?? '';
  final String id;
  final String email;
}

/// Ein Training, das GIULIA für dieses Konto hochgeladen hat.
class AccountTraining {
  AccountTraining(Map<String, Object?> j)
    : installation = j['installation_id'] as String,
      upload = j['upload_id'] as String,
      sessionId = j['session_id'] as String,
      startedUs = j['started_at_utc_us'] as int? ?? 0,
      sha256 = j['sha256'] as String? ?? '',
      healthSha256 = j['health_sha256'] as String? ?? '';
  final String installation;
  final int startedUs;

  /// Leer, wenn GIULIA zu dieser Einheit keine Herzfrequenz hochgeladen hat.
  final String healthSha256;
  final String upload;
  final String sessionId;
  final String sha256;
}

/// Hält den Geräteschlüssel; im Test ein Speicher im Arbeitsspeicher.
abstract class TokenVault {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> delete();
}

class SecureTokenVault implements TokenVault {
  const SecureTokenVault();
  static const _key = 'xc.account.token';
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(
      usesDataProtectionKeychain: false,
      accountName: 'XC Ski Coach · Konto',
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );
  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String token) => _storage.write(key: _key, value: token);
  @override
  Future<void> delete() => _storage.delete(key: _key);
}

class MemoryTokenVault implements TokenVault {
  String? token;
  @override
  Future<String?> read() async => token;
  @override
  Future<void> write(String token) async => this.token = token;
  @override
  Future<void> delete() async => token = null;
}

/// Was der Server über den Abgleich weiß.
class SyncState {
  SyncState(Map<String, Object?> j)
    : headSeq = j['head_seq'] as int,
      epoch = j['epoch'] as int,
      oldestSeq = j['oldest_seq'] as int,
      snapshot = j['snapshot'] == null
          ? null
          : SnapshotInfo(j['snapshot'] as Map<String, Object?>),
      batches = [
        for (final b in (j['batches'] as List).cast<Map<String, Object?>>())
          (
            seq: b['seq'] as int,
            bytes: b['bytes'] as int,
            sha256: b['sha256'] as String,
          ),
      ];
  final int headSeq;
  final int epoch;
  final int oldestSeq;
  final SnapshotInfo? snapshot;
  final List<({int seq, int bytes, String sha256})> batches;
}

class SnapshotInfo {
  SnapshotInfo(Map<String, Object?> j)
    : generation = j['generation'] as int,
      seq = j['seq'] as int,
      schema = j['schema'] as int,
      bytes = j['bytes'] as int,
      sha256 = j['sha256'] as String,
      device = j['device'] as String? ?? '',
      createdS = j['created_s'] as int? ?? 0;
  final int generation;
  final int seq;
  final int schema;
  final int bytes;
  final String sha256;
  final String device;
  final int createdS;
}

/// Gerätename für die Liste der Anmeldungen.
String deviceLabel() {
  final kind = Platform.isIOS
      ? 'iPhone'
      : Platform.isMacOS
      ? 'Mac'
      : Platform.isAndroid
      ? 'Android'
      : Platform.isWindows
      ? 'Windows'
      : Platform.isLinux
      ? 'Linux'
      : 'Device';
  return kind;
}

class AccountClient {
  AccountClient(this.client, {this.base = accountBase, TokenVault? vault})
    : vault = vault ?? const SecureTokenVault();
  final http.Client client;
  final String base;
  final TokenVault vault;

  static String _message(int status, String code) => switch (code) {
    'invalid_credentials' => 'E-Mail oder Passwort stimmt nicht.',
    'email_taken' =>
      'Für diese E-Mail gibt es schon ein GIULIA-Konto. Bitte anmelden.',
    'invalid_email' => 'Bitte eine gültige E-Mail-Adresse eingeben.',
    'password_too_short' => 'Das Passwort braucht mindestens 8 Zeichen.',
    'password_too_long' => 'Das Passwort darf höchstens 200 Zeichen haben.',
    'too_many_attempts' || 'too_many_requests' || 'too_many_installations' =>
      'Zu viele Versuche. Bitte in 15 Minuten erneut versuchen.',
    'too_many_registrations' =>
      'Von diesem Gerät wurden schon zu viele Konten angelegt.',
    'registration_closed' => 'Neue Konten sind gerade nicht möglich.',
    'confirmation_mismatch' => 'Die Bestätigung stimmt nicht.',
    'provider_not_configured' || 'unknown_provider' =>
      'Diese Anmeldung ist am Server noch nicht eingerichtet. Bitte mit '
          'E-Mail anmelden.',
    'email_unverified' =>
      'Die E-Mail dieses Kontos ist beim Anbieter nicht bestätigt.',
    'login_expired' || 'foreign_or_expired_login' =>
      'Die Anmeldung hat zu lange gedauert. Bitte erneut versuchen.',
    'provider_rejected' ||
    'invalid_id_token' => 'Der Anbieter hat die Anmeldung nicht bestätigt.',
    'provider_unreachable' =>
      'Der Anbieter ist gerade nicht erreichbar. Bitte später erneut versuchen.',
    'unauthorized' => 'Die Anmeldung ist abgelaufen. Bitte neu anmelden.',
    'checksum_mismatch' =>
      'Die Übertragung war unvollständig. Bitte erneut versuchen.',
    'too_large' => 'Die Daten sind zu groß für die Übertragung.',
    'quota_exceeded' =>
      'Am Konto ist der Platz für Änderungen voll. Bitte unter Konto & '
          'Abgleich «Dieses Gerät aufs Konto laden» wählen.',
    'insufficient_storage' =>
      'Der Server hat gerade zu wenig Platz. Bitte später erneut versuchen.',
    _ =>
      status == 404
          ? 'Dieser Dienst ist auf dem Server noch nicht verfügbar.'
          : status >= 500
          ? 'Der Server ist gerade nicht erreichbar. Bitte später erneut versuchen.'
          : 'Der Server hat die Anfrage abgelehnt (HTTP $status).',
  };

  Future<Never> _fail(int status, List<int> body) async {
    var code = '';
    try {
      code = (jsonDecode(utf8.decode(body)) as Map)['error'] as String? ?? '';
    } catch (_) {}
    // GIULIA: der Schlüssel ist unbekannt oder mit keinem Konto mehr
    // verknüpft (Abmeldung auf einem anderen Gerät, Passwort geändert,
    // Konto gelöscht). Für die App heißt beides: nicht angemeldet.
    if (status == 401 &&
        const {'not_signed_in', 'invalid_installation'}.contains(code)) {
      await vault.delete();
      code = 'unauthorized';
    }
    throw AccountFailure(_message(status, code), status: status, code: code);
  }

  Future<Map<String, String>> _headers({bool auth = true}) async {
    final h = {'Accept': 'application/json'};
    if (auth) {
      final token = await vault.read();
      if (token == null) {
        throw const AccountFailure(
          'Nicht angemeldet.',
          status: 401,
          code: 'unauthorized',
        );
      }
      h['Authorization'] = 'Bearer $token';
    }
    return h;
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, Object?>? json,
    List<int>? body,
    Map<String, String> headers = const {},
    bool auth = true,
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final req = http.Request(method, Uri.parse('$base$path'))
      ..headers.addAll(await _headers(auth: auth))
      ..headers.addAll(headers);
    if (json != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(json);
    } else if (body != null) {
      req.headers['Content-Type'] = 'application/octet-stream';
      req.bodyBytes = body;
    }
    final http.Response res;
    try {
      res = await client
          .send(req)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      throw const AccountFailure(
        'Der Server antwortet nicht. Bitte später erneut versuchen.',
      );
    } on SocketException {
      throw const AccountFailure('Keine Verbindung zum Server.');
    } on http.ClientException {
      throw const AccountFailure('Keine Verbindung zum Server.');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await _fail(res.statusCode, res.bodyBytes);
    }
    return res;
  }

  Map<String, Object?> _json(http.Response r) =>
      jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, Object?>;

  /// Der Installations-Schlüssel dieses Geräts; beim ersten Mal vom Server.
  Future<void> _installation() async {
    if (await vault.read() != null) return;
    final r = _json(await _send('POST', '/install', auth: false));
    await vault.write(r['token'] as String);
  }

  Future<AccountInfo> _signIn(
    String path,
    String email,
    String password,
  ) async {
    await _installation();
    try {
      final r = _json(
        await _send(
          'POST',
          path,
          json: {'email': email.trim(), 'password': password},
        ),
      );
      return AccountInfo.fromUser(r['user'] as Map<String, Object?>);
    } catch (_) {
      // Ein Schlüssel ohne Konto zählt nicht als angemeldet.
      await vault.delete();
      rethrow;
    }
  }

  /// Anmelden mit Apple oder Google über GIULIAs Konto. Die Anmeldung
  /// läuft im System-Browser; der Server prüft das ID-Token selbst und
  /// schickt über `xcski://account/callback` zurück in die App.
  Future<AccountInfo> signInWith(
    String provider,
    Future<Uri> Function(Uri authorization) browser,
  ) async {
    await _installation();
    try {
      final start = _json(
        await _send(
          'POST',
          '/account/oauth/start',
          json: {'provider': provider, 'app': 'xc'},
        ),
      );
      final back = await browser(
        Uri.parse(start['authorization_url'] as String),
      );
      final q = back.queryParameters;
      if (q['error'] != null || q['code'] == null) {
        throw const AccountFailure(
          'Die Anmeldung wurde abgebrochen.',
          code: 'canceled',
        );
      }
      if (q['state'] != start['state']) {
        throw const AccountFailure(
          'Die Anmeldung passt nicht zu dieser Anfrage. Bitte erneut versuchen.',
        );
      }
      final r = _json(
        await _send(
          'POST',
          '/account/oauth/complete',
          json: {'state': q['state'], 'code': q['code']},
        ),
      );
      return AccountInfo.fromUser(r['user'] as Map<String, Object?>);
    } catch (_) {
      await vault.delete();
      rethrow;
    }
  }

  Future<AccountInfo> register(String email, String password) =>
      _signIn('/account/register', email, password);

  Future<AccountInfo> login(String email, String password) =>
      _signIn('/account/login', email, password);

  Future<AccountInfo> me() async => AccountInfo.fromUser(
    _json(await _send('GET', '/account/me'))['user'] as Map<String, Object?>,
  );

  Future<void> logout() async {
    try {
      await _send('POST', '/account/logout');
    } on AccountFailure {
      // Offline abmelden geht trotzdem: der Schlüssel verschwindet hier.
    }
    await vault.delete();
  }

  Future<void> changePassword(String current, String next) => _send(
    'POST',
    '/account/password',
    json: {'current_password': current, 'new_password': next},
  );

  Future<void> deleteAccount(String password) async {
    await _send('POST', '/account/delete', json: {'password': password});
    await vault.delete();
  }

  // ------------------------------------------------------------ trainings

  /// Alle Trainings, die GIULIA-Geräte dieses Kontos hochgeladen haben.
  Future<List<AccountTraining>> trainings() async => [
    for (final t
        in (_json(await _send('GET', '/account/trainings'))['trainings']
                as List)
            .cast<Map<String, Object?>>())
      AccountTraining(t),
  ];

  /// Das Trainingspaket (gzip, `giulia.raw-session.v2`).
  Future<List<int>> trainingData(AccountTraining t) async => (await _send(
    'GET',
    '/account/trainings/${Uri.encodeComponent(t.installation)}/'
        '${Uri.encodeComponent(t.upload)}/data',
    timeout: const Duration(minutes: 3),
  )).bodyBytes;

  /// Die Herzfrequenz einer Einheit (gzip, `giulia.health.v1`). GIULIA lädt
  /// sie getrennt hoch, nur mit Einwilligung des Sportlers.
  Future<List<int>> trainingHealth(AccountTraining t) async => (await _send(
    'GET',
    '/account/trainings/${Uri.encodeComponent(t.installation)}/'
        '${Uri.encodeComponent(t.upload)}/health',
    timeout: const Duration(minutes: 2),
  )).bodyBytes;

  // ---------------------------------------------------------------- sync

  Future<SyncState> state() async =>
      SyncState(_json(await _send('GET', '/xc/sync/state')));

  Future<int> postBatch(
    List<int> bytes, {
    required int baseSeq,
    required int epoch,
    required int schema,
    required String sha256,
  }) async {
    final r = await _send(
      'POST',
      '/xc/sync/batches',
      body: bytes,
      headers: {
        'X-XC-Base-Seq': '$baseSeq',
        'X-XC-Epoch': '$epoch',
        'X-XC-Schema': '$schema',
        'X-XC-Sha256': sha256,
        'X-XC-Device': deviceLabel(),
      },
      timeout: const Duration(minutes: 5),
    );
    return _json(r)['seq'] as int;
  }

  Future<List<int>> batch(int seq) async => (await _send(
    'GET',
    '/xc/sync/batches/$seq',
    timeout: const Duration(minutes: 5),
  )).bodyBytes;

  /// Lädt das ganze Archiv als gzip-Strom hoch. Der Server meldet die
  /// Prüfsumme dessen, was ankam; der Aufrufer vergleicht sie.
  Future<({int epoch, int seq, String sha256})> putSnapshot(
    Stream<List<int>> body, {
    required int coversSeq,
    required int schema,
    bool replace = false,
    Future<void>? abort,
    void Function(int bytes)? sent,
  }) async {
    var bytes = 0;
    final counted = body.map((c) {
      bytes += c.length;
      sent?.call(bytes);
      return c;
    });
    final req =
        http.AbortableStreamedRequest(
            'PUT',
            Uri.parse('$base/xc/sync/snapshot'),
            abortTrigger: abort,
          )
          ..headers.addAll(await _headers())
          ..headers.addAll({
            'Content-Type': 'application/octet-stream',
            'X-XC-Covers-Seq': '$coversSeq',
            'X-XC-Schema': '$schema',
            'X-XC-Device': deviceLabel(),
            if (replace) 'X-XC-Replace': '1',
          });
    final sending = client.send(req);
    Object? sourceError;
    final feeding = req.sink
        .addStream(counted)
        .catchError((Object e) => sourceError = e)
        .whenComplete(req.sink.close);
    final http.Response res;
    try {
      res = await http.Response.fromStream(await sending);
    } on http.RequestAbortedException {
      throw accountCancelled;
    } on SocketException {
      throw const AccountFailure(
        'Die Verbindung ist beim Hochladen abgebrochen.',
      );
    } on http.ClientException {
      throw const AccountFailure(
        'Die Verbindung ist beim Hochladen abgebrochen.',
      );
    }
    await feeding;
    if (sourceError != null) {
      throw AccountFailure('Das Archiv ließ sich nicht lesen: $sourceError');
    }
    if (res.statusCode < 200 || res.statusCode >= 300) {
      await _fail(res.statusCode, res.bodyBytes);
    }
    final j = _json(res);
    return (
      epoch: j['epoch'] as int,
      seq: j['seq'] as int,
      sha256: j['sha256'] as String,
    );
  }

  /// Lädt das Archiv des Kontos nach [file] herunter.
  Future<void> downloadSnapshot(
    File file, {
    void Function(double)? progress,
    Future<void>? abort,
  }) async {
    final req = http.AbortableRequest(
      'GET',
      Uri.parse('$base/xc/sync/snapshot'),
      abortTrigger: abort,
    )..headers.addAll(await _headers());
    final http.StreamedResponse res;
    try {
      res = await client.send(req);
    } on http.RequestAbortedException {
      throw accountCancelled;
    }
    if (res.statusCode != 200) {
      await _fail(res.statusCode, await res.stream.toBytes());
    }
    final total = int.tryParse(res.headers['x-xc-bytes'] ?? '') ?? 0;
    final sink = file.openWrite();
    var got = 0;
    try {
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) progress?.call(got / total);
      }
    } on http.RequestAbortedException {
      throw accountCancelled;
    } on SocketException {
      throw const AccountFailure(
        'Die Verbindung ist beim Herunterladen abgebrochen.',
      );
    } on http.ClientException {
      throw const AccountFailure(
        'Die Verbindung ist beim Herunterladen abgebrochen.',
      );
    } finally {
      await sink.close();
    }
  }
}
