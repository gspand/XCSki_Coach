/// Plan und Daten auf jedem Gerät gleich (XC-KONTO-1).
///
/// Ein Konto gehört einem Profil (XC-KONTO-4). Liegen auf einem Gerät
/// mehrere Profile (am Mac Jan und Karina), kommt nur das Profil aufs
/// Konto, das beim Verbinden offen war. Die anderen bleiben auf dem Gerät
/// und werden beim Übernehmen vom Konto nie angefasst.
///
/// Ablauf mit Konto:
/// * Das erste Gerät lädt sein ganzes Archiv als Sicherungsdatei
///   (XC-SICHERUNG-1) aufs Konto. Am besten der Mac: dort liegt alles.
/// * Jedes weitere Gerät holt diese Datei. Hat es selbst schon Daten,
///   entscheidet der Sportler: «Daten vom Konto übernehmen» (der bisherige
///   Stand bleibt als «vorheriger Stand» auf dem Gerät und lässt sich unter
///   Sichern & übertragen zurückholen) oder «Dieses Gerät aufs Konto laden»
///   (der Kontostand vorher bleibt auf den anderen Geräten, bis sie neu
///   laden). Es wird nie still etwas überschrieben.
/// * Danach gleicht jedes Gerät nur noch Änderungen ab ([SyncLog]): erst
///   holen, was andere Geräte geschickt haben, dann eigene Änderungen
///   senden. Wer zuletzt ändert, gewinnt pro Zeile.
library;

import 'package:clock/clock.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:sqlite3/sqlite3.dart';
import 'package:xc_coach/database/schema.dart';

import 'account_client.dart';
import 'account_trainings.dart';
import 'archive_backup.dart';
import 'archive_stream.dart';
import 'coach_store.dart';
import 'giulia_import.dart';
import 'sync_log.dart';

/// Was nach der Anmeldung zu tun ist.
enum FirstSync {
  /// Konto ist leer: dieses Gerät lädt sein Archiv hoch.
  upload,

  /// Gerät ist leer: Daten vom Konto holen.
  download,

  /// Beide haben Daten: der Sportler entscheidet.
  ask,
}

class SyncPlan {
  const SyncPlan(this.kind, this.state, this.local);
  final FirstSync kind;
  final SyncState state;
  final ArchiveSummary local;
}

class SyncResult {
  const SyncResult({
    this.received = 0,
    this.sent = 0,
    this.touched = const {},
    this.reloaded = false,
    this.needsSetup = false,
    this.trainings,
  });
  final int received;

  /// Was vom Konto an GIULIA-Trainings neu ins Trainingsbuch kam.
  final GiuliaImportReport? trainings;
  final int sent;
  final Set<String> touched;

  /// Das Konto wurde von einem anderen Gerät neu geladen: dieses Profil hat
  /// jetzt den Stand des Kontos (eigene offene Änderungen kamen danach
  /// wieder dazu). Die App bewertet alles neu.
  final bool reloaded;

  /// Angemeldet, aber dieses Gerät ist noch nicht verbunden.
  final bool needsSetup;
}

typedef SyncProgress = void Function(String step, double? fraction);
void _quiet(String step, double? fraction) {}

String _sha256File(String path) {
  final out = _DigestSink();
  final input = crypto.sha256.startChunkedConversion(out);
  final raf = File(path).openSync();
  try {
    while (true) {
      final chunk = raf.readSync(1 << 20);
      if (chunk.isEmpty) break;
      input.add(chunk);
    }
  } finally {
    raf.closeSync();
  }
  input.close();
  return out.value.toString();
}

/// Top-level, damit das Isolate nur den Pfad mitnimmt, nie die Datenbank.
Future<String> _hashInBackground(String path) =>
    Isolate.run(() => _sha256File(path));

class _DigestSink implements Sink<crypto.Digest> {
  late crypto.Digest value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}

class AccountSync {
  AccountSync({
    required this.store,
    required this.archivePath,
    required this.client,
    this.owner,
  });

  final CoachStore store;
  final String archivePath;
  final AccountClient client;

  /// Das geöffnete Profil. Beim Verbinden wird es das Profil des Kontos;
  /// danach gilt immer das gespeicherte ([profile]).
  final String? owner;

  /// Das Profil, das mit dem Konto abgeglichen wird.
  String? get profile => log.installed ? log.meta('profile') : null;

  /// Kennzeichen der Profil-Schnappschüsse (XC-KONTO-4) in `X-XC-Schema`.
  /// Ältere Schnappschüsse sind ganze Archive aller Profile; sie werden
  /// nie eingelesen, sondern beim Verbinden ersetzt. Eine ältere App sieht
  /// eine «neuere Version» und gleicht nicht mehr ab, bis sie aktualisiert
  /// ist.
  static const profileFormat = 100000;

  static bool isProfileSnapshot(SnapshotInfo? s) =>
      s != null && s.schema >= profileFormat;

  static bool _running = false;
  static bool get running => _running;

  Database get _db => store.db.raw;
  SyncLog get log => SyncLog(_db);
  String get _dir => File(archivePath).parent.path;
  String get _stashPath => '$_dir/xc-coach.abgleich-offen.gz';

  int _meta(String key) => int.tryParse(log.meta(key) ?? '') ?? 0;

  /// Mit diesem Konto verbunden (Archiv hat den Abgleichstand).
  String? get linkedAccount =>
      log.installed && log.meta('profile') != null ? log.meta('account') : null;

  DateTime? get lastSync {
    final v = int.tryParse(log.installed ? log.meta('last') ?? '' : '');
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  int get pendingChanges => log.pending;

  Future<T> _exclusive<T>(Future<T> Function() work) async {
    if (_running) {
      throw const AccountFailure('Der Abgleich läuft bereits.');
    }
    _running = true;
    final abort = _abort = Completer<void>();
    final done = Completer<void>();
    _current = done.future;
    try {
      return await work();
    } finally {
      _running = false;
      if (identical(_abort, abort)) _abort = null;
      _current = null;
      done.complete();
    }
  }

  static Completer<void>? _abort;
  static Future<void>? _current;

  /// Bricht ein laufendes Hoch- oder Herunterladen ab und wartet, bis es
  /// beendet ist. Am Konto ändert sich dadurch nichts.
  static Future<void> cancel() async {
    final a = _abort;
    if (a != null && !a.isCompleted) a.complete();
    await _current;
  }

  Future<void>? get _abortTrigger => _abort?.future;

  void _checkCancelled() {
    if (_abort?.isCompleted ?? false) throw accountCancelled;
  }

  /// Nach der Anmeldung: was liegt am Konto, was auf dem Gerät (nur das
  /// geöffnete Profil)? Ein Schnappschuss im alten Format zählt als leer.
  Future<SyncPlan> plan() async {
    final state = await client.state();
    final local = summarizeProfile(store.db, _owner);
    final kind = !isProfileSnapshot(state.snapshot)
        ? FirstSync.upload
        : local.isEmpty
        ? FirstSync.download
        : FirstSync.ask;
    return SyncPlan(kind, state, local);
  }

  String get _owner {
    final o = owner;
    if (o == null) {
      throw const AccountFailure('Kein Profil geöffnet.');
    }
    return o;
  }

  /// Lädt das geöffnete Profil aufs Konto, ohne andere Profile. [replace]:
  /// auch wenn das Konto schon Daten hat (der Sportler hat es so gewählt).
  Future<void> upload({bool replace = false, SyncProgress progress = _quiet}) =>
      _exclusive(() async {
        final account = await client.me();
        final state = await client.state();
        final profile = _owner;
        // Ein Schnappschuss im alten Format (ganzes Archiv) wird ersetzt,
        // samt seiner Änderungen.
        if (state.snapshot != null && !isProfileSnapshot(state.snapshot)) {
          replace = true;
        }
        // Erst aufzeichnen, dann den Schnappschuss nehmen: was während des
        // Hochladens geändert wird, geht danach als Änderung mit.
        log.install();
        log.clear();
        log.setMeta('account', account.id);
        log.setMeta('profile', profile);
        log.setMeta('epoch', '0');
        log.setMeta('cursor', '0');
        try {
          // Ohne Kopie auf der Platte: der Mac hat dafür keinen Platz.
          final source = ArchiveStream.profile(
            archivePath,
            profile: profile,
            schema: giuliaSchemaVersion,
            device: deviceLabel(),
            progress: (f) => progress('Hochladen', f),
          );
          progress('Hochladen', null);
          _checkCancelled();
          final done = await _putInParts(
            source,
            coversSeq: state.headSeq,
            replace: replace,
            progress: progress,
          );
          if (done.sha256 != await source.sha256) {
            throw const AccountFailure(
              'Die Daten kamen am Server nicht vollständig an. Bitte erneut '
              'versuchen.',
            );
          }
          log.setMeta('epoch', '${done.epoch}');
          log.setMeta('cursor', '${done.seq}');
          log.setMeta('last', '${clock.now().millisecondsSinceEpoch}');
        } catch (e) {
          // Ohne Kontostand gilt das Gerät als nicht verbunden.
          log.setMeta('account', null);
          log.setMeta('profile', null);
          recordError('Hochladen: $e');
          rethrow;
        }
      });

  /// Größe eines Teils beim Hochladen. Klein genug, dass ein Teil auch über
  /// eine langsame Leitung in einer Minute durch ist, und dass ein Abbruch
  /// höchstens diesen Teil kostet.
  static int partBytes = 8 << 20;

  /// Wie oft ein Teil nach einem Verbindungsfehler wiederholt wird, und
  /// wie lange davor gewartet wird.
  static List<Duration> retryDelays = const [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 20),
    Duration(seconds: 30),
    Duration(seconds: 60),
    Duration(seconds: 60),
    Duration(seconds: 60),
  ];

  /// Der Schnappschuss in Teilen: jeder Teil wird bei einem Abbruch
  /// wiederholt, bereits angekommene Teile bleiben am Server. Erst das
  /// Zusammenfügen macht ihn zum Stand des Kontos.
  Future<({int epoch, int seq, String sha256})> _putInParts(
    ArchiveStream source, {
    required int coversSeq,
    required bool replace,
    required SyncProgress progress,
  }) async {
    final rnd = Random.secure();
    final upload = [
      for (var i = 0; i < 16; i++)
        rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    final parts = StreamIterator(source.stream);
    final buffer = BytesBuilder(copy: false);
    var count = 0;
    var sent = 0;
    Future<void> flush() async {
      final all = buffer.takeBytes();
      final bytes = all.length > partBytes
          ? Uint8List.sublistView(all, 0, partBytes)
          : all;
      if (all.length > partBytes) {
        buffer.add(Uint8List.sublistView(all, partBytes));
      }
      final step = 'Hochladen · ${megabytes(sent)}';
      await _retrying(
        step,
        progress,
        () => client.putPart(upload, count, bytes, abort: _abortTrigger),
      );
      count++;
      sent += bytes.length;
      progress('Hochladen · ${megabytes(sent)}', null);
    }

    try {
      while (await parts.moveNext()) {
        buffer.add(parts.current);
        while (buffer.length >= partBytes) {
          await flush();
        }
      }
      while (buffer.length > 0 || count == 0) {
        await flush();
      }
    } finally {
      await parts.cancel();
    }
    final sha = await source.sha256;
    progress('Zusammenfügen am Server', null);
    final before = await _retrying(
      'Zusammenfügen am Server',
      progress,
      client.state,
    );
    return _retrying('Zusammenfügen am Server', progress, () async {
      try {
        return await client.commitParts(
          upload,
          count,
          coversSeq: coversSeq,
          schema: profileFormat + giuliaSchemaVersion,
          sha256: sha,
          replace: replace,
          abort: _abortTrigger,
        );
      } on AccountFailure catch (e) {
        // Die Antwort ging verloren, zusammengefügt war es aber schon.
        if (e.status != 409) rethrow;
        final now = await client.state();
        final snap = now.snapshot;
        if (snap != null &&
            snap.sha256 == sha &&
            snap.generation != before.snapshot?.generation) {
          return (epoch: now.epoch, seq: snap.seq, sha256: sha);
        }
        rethrow;
      }
    });
  }

  /// Wiederholt [work] nach Verbindungsfehlern und Serverfehlern (5xx),
  /// nicht nach Abbruch oder einer klaren Absage des Servers.
  Future<T> _retrying<T>(
    String step,
    SyncProgress progress,
    Future<T> Function() work,
  ) async {
    for (var attempt = 0; ; attempt++) {
      _checkCancelled();
      try {
        return await work();
      } on AccountFailure catch (e) {
        final transient =
            e.code != 'cancelled' &&
            (e.status == 0 || (e.status >= 500 && e.status != 507));
        if (!transient || attempt >= retryDelays.length) rethrow;
        final wait = retryDelays[attempt];
        recordError('$step: $e (Versuch ${attempt + 1})');
        progress(
          '$step · Verbindung unterbrochen, neuer Versuch in '
          '${wait.inSeconds} s',
          null,
        );
        await Future.any([Future<void>.delayed(wait), ?_abortTrigger]);
      }
    }
  }

  /// Letzter Fehler beim Abgleich, nur auf diesem Gerät, zum Nachsehen.
  void recordError(String message) {
    debugPrint('Konto-Abgleich: $message');
    if (!log.installed) return;
    log.setMeta('error', '${clock.now().toUtc().toIso8601String()} $message');
  }

  /// Letzter gespeicherter Fehler (Zeitpunkt UTC und Text).
  String? get lastError => log.installed ? log.meta('error') : null;

  /// Übernimmt den Stand des Kontos für das geöffnete Profil. Nur dessen
  /// Zeilen werden ersetzt; andere Profile auf dem Gerät bleiben, wie sie
  /// sind.
  Future<void> download({SyncProgress progress = _quiet}) =>
      _exclusive(() => _download(progress, _owner));

  Future<void> _download(SyncProgress progress, String profile) async {
    final account = await client.me();
    final state = await client.state();
    final snap = state.snapshot;
    if (snap == null || !isProfileSnapshot(snap)) {
      throw const AccountFailure('Am Konto liegen noch keine Daten.');
    }
    if (snap.schema - profileFormat > giuliaSchemaVersion) {
      throw const AccountFailure(
        'Die Daten am Konto stammen aus einer neueren App-Version. Bitte '
        'zuerst XC Ski Coach aktualisieren.',
      );
    }
    final file = File('$_dir/xc-coach.konto-download.gz');
    try {
      progress('Herunterladen', 0);
      await _retrying(
        'Herunterladen',
        progress,
        () => client.downloadSnapshot(
          file,
          progress: (f) => progress('Herunterladen', f),
          abort: _abortTrigger,
        ),
      );
      _checkCancelled();
      progress('Prüfsumme', null);
      if (await _hashInBackground(file.path) != snap.sha256) {
        throw const AccountFailure(
          'Die Daten kamen unvollständig an. Bitte erneut versuchen.',
        );
      }
      progress('Übernehmen', null);
      log.install();
      final lines = file
          .openRead()
          .transform(gzip.decoder)
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      await log.replaceProfile(
        profile,
        lines,
        afterApply: () {
          log.clear();
          log.setMeta('account', account.id);
          log.setMeta('profile', profile);
          log.setMeta('epoch', '${state.epoch}');
          log.setMeta('cursor', '${snap.seq}');
          log.setMeta('last', '${clock.now().millisecondsSinceEpoch}');
        },
      );
      store.today.invalidate(profile);
    } finally {
      if (file.existsSync()) file.deleteSync();
    }
  }

  /// Ein Abgleich: holen, dann senden.
  Future<SyncResult> sync({SyncProgress progress = _quiet}) =>
      _exclusive(() async {
        if (await client.vault.read() == null) return const SyncResult();
        final account = linkedAccount;
        final profile = this.profile;
        if (account == null || profile == null) {
          return const SyncResult(needsSetup: true);
        }
        log.install(); // neue oder migrierte Tabellen
        _replayStash();
        var received = 0;
        var sent = 0;
        final touched = <String>{};
        GiuliaImportReport? trainings;
        for (var round = 0; round < 4; round++) {
          _checkCancelled();
          final state = await client.state();
          final cursor = _meta('cursor');
          if (state.snapshot == null) {
            // Das Konto wurde gelöscht und neu angelegt.
            log.setMeta('account', null);
            return const SyncResult(needsSetup: true);
          }
          if (!isProfileSnapshot(state.snapshot)) {
            // Ein Gerät mit einer älteren App hat das ganze Archiv geladen.
            // Dieses Gerät lädt sein Profil neu hoch; das alte fällt weg.
            log.setMeta('account', null);
            return const SyncResult(needsSetup: true);
          }
          if (state.epoch != _meta('epoch') ||
              (state.batches.isNotEmpty && cursor + 1 < state.oldestSeq) ||
              cursor > state.headSeq) {
            await _reload(progress, profile);
            return const SyncResult(reloaded: true);
          }
          for (final b in state.batches.where((b) => b.seq > cursor)) {
            progress('Empfangen', null);
            final bytes = await client.batch(b.seq);
            if (crypto.sha256.convert(bytes).toString() != b.sha256) {
              throw const AccountFailure(
                'Eine Änderung kam unvollständig an. Bitte erneut abgleichen.',
              );
            }
            // Erst nur der Kopf: eine dazugelegte Profil-Datei kann sehr groß
            // sein und wird gestreamt, nie ganz entpackt.
            final header = await SyncLog.batchHeader(bytes);
            var schema = header['schema'] as int? ?? 0;
            final merge = header['kind'] == profileFileKind;
            if (merge) schema -= mergeSchemaBase;
            if (schema > giuliaSchemaVersion) {
              throw const AccountFailure(
                'Ein anderes Gerät hat eine neuere App-Version. Bitte XC Ski '
                'Coach aktualisieren, dann gleicht es wieder ab.',
              );
            }
            if (merge) {
              // Ein dazugelegtes Profil (z. B. Leistungsdiagnostik von einem
              // anderen Gerät): ergänzt nur, was hier fehlt, unter der
              // eigenen Profil-ID. Es kam vom Konto, geht also nicht zurück.
              final seq = b.seq;
              final result = await log.mergeProfile(
                profile,
                () => SyncLog.gzipLines(bytes),
                record: false,
                afterApply: () => log.setMeta('cursor', '$seq'),
              );
              touched.addAll(result.added.keys);
              received += result.total;
              continue;
            }
            final (_, records) = SyncLog.decodeBatch(bytes);
            touched.addAll(
              log.apply(
                records,
                afterApply: () => log.setMeta('cursor', '${b.seq}'),
              ),
            );
            received += records.length;
          }
          // Nach dem Holen: was ein anderes Gerät schon übernommen hat, ist
          // jetzt da und wird nicht doppelt geladen. Neues geht gleich mit.
          if (round == 0) {
            progress('Trainings', null);
            trainings = await _trainings();
          }
          final stale = await _push(
            state.epoch,
            profile,
            (n) => sent += n,
            progress,
          );
          if (!stale) {
            log.setMeta('last', '${clock.now().millisecondsSinceEpoch}');
            return SyncResult(
              received: received,
              sent: sent,
              touched: touched,
              trainings: trainings,
            );
          }
        }
        throw const AccountFailure(
          'Andere Geräte senden gerade viel. Bitte gleich erneut abgleichen.',
        );
      });

  /// GIULIA-Trainings des Kontos. Ein Fehler hier hält den Abgleich der
  /// übrigen Daten nicht auf; der nächste Lauf versucht es wieder.
  Future<GiuliaImportReport?> _trainings() async {
    try {
      final r = await importAccountTrainings(store, client, owner: profile);
      return r.imported.isEmpty && r.rejected.isEmpty && r.heartRates == 0
          ? null
          : r;
    } on AccountFailure catch (e) {
      if (e.code == 'unauthorized') rethrow;
      return null;
    }
  }

  /// Sendet offene Änderungen; true, wenn ein anderes Gerät schneller war.
  Future<bool> _push(
    int epoch,
    String profile,
    void Function(int) count,
    SyncProgress progress,
  ) async {
    while (true) {
      final batch = log.collect(
        schema: giuliaSchemaVersion,
        device: deviceLabel(),
        profile: profile,
      );
      if (batch == null) return false;
      if (batch.records == 0) {
        // Nur Zeilen anderer Profile: sie bleiben hier.
        log.acknowledge(batch.entries);
        continue;
      }
      progress('Senden', null);
      try {
        final seq = await client.postBatch(
          batch.bytes,
          baseSeq: _meta('cursor'),
          epoch: epoch,
          schema: giuliaSchemaVersion,
          sha256: crypto.sha256.convert(batch.bytes).toString(),
        );
        log.acknowledge(
          batch.entries,
          afterAck: () => log.setMeta('cursor', '$seq'),
        );
        count(batch.records);
      } on AccountFailure catch (e) {
        if (e.status == 409) return true;
        rethrow;
      }
    }
  }

  /// Ein anderes Gerät hat das Konto neu geladen: eigene offene Änderungen
  /// zurückstellen, Kontostand holen; nach dem Tausch kommen sie wieder dazu.
  Future<void> _reload(SyncProgress progress, String profile) async {
    final all = log.collect(
      schema: giuliaSchemaVersion,
      device: deviceLabel(),
      profile: profile,
      maxBytes: 1 << 62,
    );
    if (all != null && all.records > 0) {
      File(_stashPath).writeAsBytesSync(all.bytes, flush: true);
      log.setMeta('stash', _stashPath);
    }
    await _download(progress, profile);
    _replayStash();
  }

  void _replayStash() {
    final path = log.meta('stash');
    if (path == null) return;
    final f = File(path);
    if (f.existsSync()) {
      final (_, records) = SyncLog.decodeBatch(f.readAsBytesSync());
      log.replayAsLocal(records);
      f.deleteSync();
    }
    log.setMeta('stash', null);
  }

  /// Abmelden: das Gerät behält seine Daten, gleicht aber nicht mehr ab.
  Future<void> signOut() async {
    await cancel();
    await client.logout();
    log.uninstall();
  }

  /// Konto und alle Daten am Server löschen. Die Daten auf diesem Gerät
  /// bleiben.
  Future<void> deleteAccount(String password) async {
    await cancel();
    await client.deleteAccount(password);
    log.uninstall();
  }
}

/// «12,3 MB» für die Fortschrittsanzeige.
String megabytes(int bytes) {
  final mb = bytes / 1e6;
  return '${mb.toStringAsFixed(mb < 10 ? 1 : 0).replaceAll('.', ',')} MB';
}

/// Für Diagnose und Tests: Text der Änderungsdatei.
String describeBatch(List<int> gz) => utf8.decode(gzip.decode(gz));
