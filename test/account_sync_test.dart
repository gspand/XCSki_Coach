import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/intelligence/workout_selection/user_override_context.dart';
import 'package:xc_ski_coach/account_client.dart';
import 'package:xc_ski_coach/account_sync.dart';
import 'package:xc_ski_coach/archive_backup.dart';
import 'package:xc_ski_coach/archive_stream.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;
import 'package:crypto/crypto.dart' as crypto;
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/provider_import.dart';
import 'package:xc_ski_coach/sync_log.dart';

// XC-KONTO-1: Mac und iPhone mit einem Konto. Läuft gegen den echten
// Konto-Dienst (server/account, Node ≥ 22.13) auf einem freien Port.

final _now = DateTime.utc(2026, 11, 30, 9);
int get _us => DateTime.now().microsecondsSinceEpoch;

void _session(
  CoachStore s,
  String id,
  DateTime at, {
  String athlete = 'own-athlete',
}) => s.storage.saveNormalizedSession(
  garminSession({
    'providerActivityId': id,
    'title': 'Skating $id',
    'activityType': 'cross_country_skiing',
    'startedAt': at.toIso8601String(),
    'elapsedTime': 3600,
    'movingTime': 3550,
    'distance': 14.5,
    'averageHr': 141,
  }, athlete),
  nowUtcUs: at.microsecondsSinceEpoch,
);

int _own(CoachStore s, [String athlete = 'own-athlete']) =>
    summarizeProfile(s.db, athlete).sessions;

String? _state(CoachStore s, String key) => s.platform.appState(key);
void _set(CoachStore s, String key, String value) =>
    s.platform.setAppState(key: key, value: value, nowUtcUs: _us);

/// Ein Gerät: Archivdatei, offene App-Verbindung, eigener Schlüsselbund.
class _Device {
  _Device(this.dir, this.base) {
    Directory(dir).createSync(recursive: true);
    if (!File(path).existsSync()) initializeArchive(path, null);
    store = CoachStore(GiuliaDatabase.open(path));
  }
  final String dir;
  final String base;
  final vault = MemoryTokenVault();
  final http.Client http_ = http.Client();
  late CoachStore store;
  String get path => '$dir/$archiveFileName';
  AccountClient get client => AccountClient(http_, base: base, vault: vault);
  AccountSync get sync => AccountSync(
    store: store,
    archivePath: path,
    client: client,
    owner: 'own-athlete',
  );

  void close() {
    store.db.dispose();
    http_.close();
  }
}

void main() {
  late Directory dir;
  late Process server;
  late String base;
  var available = true;

  setUpAll(() async {
    try {
      final v = await Process.run('node', ['--version']);
      final major = int.parse((v.stdout as String).substring(1).split('.')[0]);
      if (major < 22) available = false;
    } catch (_) {
      available = false;
    }
    if (!available) return;
    dir = Directory.systemTemp.createTempSync('xc-konto-');
    final port = 20000 + Random().nextInt(20000);
    final key = List.generate(
      32,
      (_) => Random.secure().nextInt(256),
    ).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    server = await Process.start(
      'node',
      ['server/account/src/serve.js', '${dir.path}/server', '$port'],
      environment: {'XC_ACCOUNT_KEY': key},
    );
    final ready = Completer<void>();
    server.stdout.transform(utf8.decoder).listen((l) {
      if (l.contains('giulia fake') && !ready.isCompleted) ready.complete();
    });
    server.stderr.transform(utf8.decoder).listen(stderr.write);
    await ready.future.timeout(const Duration(seconds: 20));
    base = 'http://127.0.0.1:$port/giulia/api';
  });

  tearDownAll(() {
    if (!available) return;
    server.kill();
    dir.deleteSync(recursive: true);
  });

  test(
    'Mac lädt hoch, iPhone übernimmt, Änderungen gehen hin und her',
    () async {
      if (!available) return markTestSkipped('Node 22 fehlt');
      final mac = _Device('${dir.path}/mac', base);
      final phone = _Device('${dir.path}/phone', base);
      addTearDown(mac.close);
      addTearDown(phone.close);

      // Mac: Jans Archiv, eine Einstellung, eine Tagesentscheidung, und
      // Karinas Profil, das nie aufs Konto darf.
      _session(mac.store, 'k1', _now, athlete: 'karina-puercher');
      _set(mac.store, 'xc.pref.karina-puercher.classic', 'karina');
      _session(mac.store, 'a1', _now);
      _session(mac.store, 'a2', _now.add(const Duration(days: 1)));
      _set(mac.store, 'xc.pref.own-athlete.classic', '1');
      _set(mac.store, 'xc.ui.theme', 'dark');
      mac.store.storage.saveUserOverride(
        athleteId: 'own-athlete',
        override: const UserOverrideContext(forcedRestDay: true),
        recordedAtUtcUs: _now.microsecondsSinceEpoch,
      );

      await mac.client.register('jan@example.com', 'geheim123');
      final macPlan = await mac.sync.plan();
      expect(macPlan.kind, FirstSync.upload);
      await mac.sync.upload();
      expect(mac.sync.linkedAccount, isNotNull);

      // Neues iPhone: leer. Gleiche Anmeldung wie in GIULIA.
      await phone.client.login('JAN@example.com', 'geheim123');
      final phonePlan = await phone.sync.plan();
      expect(phonePlan.kind, FirstSync.download);
      await phone.sync.download();
      expect(_own(phone.store), 2);
      expect(_state(phone.store, 'xc.pref.own-athlete.classic'), '1');
      // Nichts von Karina hat das Gerät verlassen.
      expect(_own(phone.store, 'karina-puercher'), 0);
      expect(_state(phone.store, 'xc.pref.karina-puercher.classic'), isNull);
      expect(await phone.sync.sync(), isA<SyncResult>());

      // iPhone ändert: Einstellung, neue Einheit, Gerätewert bleibt lokal.
      _set(phone.store, 'xc.pref.own-athlete.classic', '0');
      _set(phone.store, 'xc.pref.own-athlete.hardOnFoot', '1');
      _set(phone.store, 'xc.ui.theme', 'light');
      _session(phone.store, 'p1', _now.add(const Duration(days: 2)));
      final sent = await phone.sync.sync();
      expect(sent.sent, greaterThan(0));
      expect(phone.sync.pendingChanges, 0);

      // Karina trainiert am Mac: bleibt dort.
      _session(mac.store, 'k2', _now, athlete: 'karina-puercher');
      _set(mac.store, 'xc.pref.karina-puercher.classic', 'neu');

      final got = await mac.sync.sync();
      expect(got.received, greaterThan(0));
      expect(_state(mac.store, 'xc.pref.own-athlete.classic'), '0');
      expect(_state(mac.store, 'xc.pref.own-athlete.hardOnFoot'), '1');
      expect(_state(mac.store, 'xc.ui.theme'), 'dark');
      expect(_own(mac.store), 3);
      expect(_own(mac.store, 'karina-puercher'), 2);
      // Eingespielt, nicht erneut aufgezeichnet.
      expect(mac.sync.pendingChanges, 0);

      // Löschen kommt an.
      mac.store.db.raw.execute(
        "DELETE FROM app_state WHERE key = 'xc.pref.own-athlete.hardOnFoot'",
      );
      await mac.sync.sync();
      await phone.sync.sync();
      expect(_state(phone.store, 'xc.pref.own-athlete.hardOnFoot'), isNull);
      expect(_own(phone.store, 'karina-puercher'), 0);
      expect(_state(phone.store, 'xc.pref.karina-puercher.classic'), isNull);

      // Beide ändern denselben Wert offline: wer zuletzt abgleicht, gewinnt,
      // und am Ende stimmen beide überein.
      _set(phone.store, 'xc.pref.own-athlete.classic', 'phone');
      _set(mac.store, 'xc.pref.own-athlete.classic', 'mac');
      _set(phone.store, 'xc.pref.own-athlete.untracked', '30');
      await phone.sync.sync();
      await mac.sync.sync();
      await phone.sync.sync();
      expect(_state(mac.store, 'xc.pref.own-athlete.classic'), 'mac');
      expect(_state(phone.store, 'xc.pref.own-athlete.classic'), 'mac');
      expect(_state(mac.store, 'xc.pref.own-athlete.untracked'), '30');

      // Der Mac lädt sein Archiv bewusst neu aufs Konto. Das iPhone hat eine
      // offene Änderung: es lädt neu und behält sie.
      _set(phone.store, 'xc.pref.own-athlete.controlTest', 'offen');
      _set(mac.store, 'xc.pref.own-athlete.intensityModel', 'mac-neu');
      await mac.sync.upload(replace: true);
      final reload = await phone.sync.sync();
      expect(reload.reloaded, isTrue);
      expect(
        _state(phone.store, 'xc.pref.own-athlete.intensityModel'),
        'mac-neu',
      );
      await phone.sync.sync();
      expect(_state(phone.store, 'xc.pref.own-athlete.controlTest'), 'offen');
      await mac.sync.sync();
      expect(_state(mac.store, 'xc.pref.own-athlete.controlTest'), 'offen');
      expect(_own(phone.store), 3);
      expect(_own(phone.store, 'karina-puercher'), 0);
    },
  );

  test('Gerät mit eigenen Daten fragt; Abmelden und Konto löschen', () async {
    if (!available) return markTestSkipped('Node 22 fehlt');
    final a = _Device('${dir.path}/a', base);
    final b = _Device('${dir.path}/b', base);
    addTearDown(a.close);
    addTearDown(b.close);
    _session(a.store, 'x1', _now);
    _session(b.store, 'y1', _now);
    await a.client.register('karina@example.com', 'geheim123');
    await a.sync.upload();
    await b.client.login('karina@example.com', 'geheim123');
    final plan = await b.sync.plan();
    expect(plan.kind, FirstSync.ask);
    expect(plan.local.sessions, 1);
    // Ohne Wahl gleicht das Gerät nicht ab und ändert nichts.
    expect((await b.sync.sync()).needsSetup, isTrue);
    expect(summarizeArchive(b.store.db).sessions, 1);

    // «Daten vom Konto übernehmen» ersetzt nur das eigene Profil.
    _session(b.store, 'kb', _now, athlete: 'karina-puercher');
    await b.sync.download();
    expect(_own(b.store), 1);
    expect(
      b.store.db.raw
          .select(
            "SELECT count(*) n FROM normalized_session_record WHERE source_id LIKE '%y1%'",
          )
          .single['n'],
      0,
    );
    expect(_own(b.store, 'karina-puercher'), 1);

    await b.sync.signOut();
    expect(await b.vault.read(), isNull);
    expect(SyncLog(b.store.db.raw).installed, isFalse);

    expect(
      () => a.sync.deleteAccount('falsch!!'),
      throwsA(isA<AccountFailure>()),
    );
    await a.sync.deleteAccount('geheim123');
    expect(SyncLog(a.store.db.raw).installed, isFalse);
    // Daten auf dem Gerät bleiben.
    expect(summarizeArchive(a.store.db).sessions, 1);
    expect(
      () => b.client.login('karina@example.com', 'geheim123'),
      throwsA(isA<AccountFailure>()),
    );
  });

  test(
    'Altes Gesamtarchiv am Konto wird durch das eigene Profil ersetzt',
    () async {
      if (!available) return markTestSkipped('Node 22 fehlt');
      final old = _Device('${dir.path}/old', base);
      final mac = _Device('${dir.path}/mac2', base);
      addTearDown(old.close);
      addTearDown(mac.close);
      await old.client.register('alt@example.com', 'geheim123');
      // Wie Build 85: ganzes Archiv, Schema ohne Profil-Kennzeichen.
      await old.client.putSnapshot(
        Stream.value(gzip.encode(utf8.encode('ganzes Archiv'))),
        coversSeq: 0,
        schema: 36,
      );
      _session(mac.store, 'm1', _now);
      _session(mac.store, 'mk', _now, athlete: 'karina-puercher');
      await mac.client.login('alt@example.com', 'geheim123');
      expect((await mac.sync.plan()).kind, FirstSync.upload);
      await mac.sync.upload();
      final state = await mac.client.state();
      expect(AccountSync.isProfileSnapshot(state.snapshot), isTrue);
      expect(state.epoch, 2);
      // Der hochgeladene Stand enthält Karina nicht.
      final file = File('${dir.path}/snap.gz');
      await mac.client.downloadSnapshot(file);
      final text = utf8.decode(gzip.decode(file.readAsBytesSync()));
      expect(text, contains('own-athlete'));
      expect(text, isNot(contains('karina-puercher')));
      expect(text, isNot(contains('mk')));
    },
  );

  test(
    'Archiv-Strom: konsistenter Stand, obwohl die App weiterschreibt',
    () async {
      final tmp = Directory.systemTemp.createTempSync('xc-stream-');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final device = _Device(tmp.path, 'http://127.0.0.1:9');
      addTearDown(device.close);
      for (var i = 0; i < 40; i++) {
        _session(device.store, 's$i', _now.add(Duration(hours: i)));
      }
      // Ungecheckpointete Schreibvorgänge liegen im WAL.
      _set(device.store, 'xc.pref.own-athlete.classic', 'vorher');
      final stream = ArchiveStream.open(device.path);
      final bytes = <int>[];
      var wrote = false;
      await for (final chunk in stream.stream) {
        bytes.addAll(chunk);
        if (!wrote) {
          wrote = true;
          _set(device.store, 'xc.pref.own-athlete.classic', 'nachher');
        }
      }
      expect(await stream.sha256, crypto.sha256.convert(bytes).toString());
      final copy = File('${tmp.path}/copy.db')
        ..writeAsBytesSync(gzip.decode(bytes));
      final db = sqlite3.open(copy.path);
      addTearDown(db.dispose);
      expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
      expect(
        db
            .select(
              "SELECT value FROM app_state WHERE key = 'xc.pref.own-athlete.classic'",
            )
            .single['value'],
        'vorher',
      );
      expect(
        db
            .select('SELECT count(*) AS n FROM normalized_session_record')
            .single['n'],
        40,
      );
      expect(_state(device.store, 'xc.pref.own-athlete.classic'), 'nachher');
    },
  );

  test(
    'Hochladen lässt sich abbrechen; am Konto bleibt nichts liegen',
    () async {
      if (!available) return markTestSkipped('Node 22 fehlt');
      final mac = _Device('${dir.path}/abbruch', base);
      addTearDown(mac.close);
      _session(mac.store, 'c1', _now);
      await mac.client.register('abbruch@example.com', 'geheim123');

      // Mitten im Senden: der Strom bleibt offen, dann wird abgebrochen.
      final body = StreamController<List<int>>();
      body.add(List.filled(64 * 1024, 7));
      final abort = Completer<void>();
      var sent = 0;
      final put = mac.client.putSnapshot(
        body.stream,
        coversSeq: 0,
        schema: AccountSync.profileFormat + 1,
        abort: abort.future,
        sent: (b) => sent = b,
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(sent, 64 * 1024);
      abort.complete();
      await expectLater(
        put,
        throwsA(
          isA<AccountFailure>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      await body.close();
      expect((await mac.client.state()).snapshot, isNull);

      // Über AccountSync: Abbrechen vor dem Senden, dann normal hochladen.
      final sync = mac.sync;
      final steps = <String>[];
      await expectLater(
        sync.upload(
          progress: (step, _) {
            steps.add(step);
            if (step == 'Hochladen') unawaited(AccountSync.cancel());
          },
        ),
        throwsA(
          isA<AccountFailure>().having((e) => e.code, 'code', 'cancelled'),
        ),
      );
      expect(AccountSync.running, isFalse);
      expect(sync.linkedAccount, isNull);
      expect((await mac.client.state()).snapshot, isNull);

      steps.clear();
      await sync.upload(progress: (step, _) => steps.add(step));
      expect(sync.linkedAccount, isNotNull);
      expect(steps.any((s) => s.startsWith('Hochladen · ')), isTrue);
      expect((await mac.client.state()).snapshot, isNotNull);

      // Abmelden geht auch, wenn gerade nichts läuft, und trennt das Gerät.
      await sync.signOut();
      expect(sync.linkedAccount, isNull);
    },
  );
}
