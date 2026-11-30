/// Plan und Daten auf jedem Gerät gleich (XC-KONTO-1).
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

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' as crypto;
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
    this.reload,
    this.needsSetup = false,
    this.trainings,
  });
  final int received;

  /// Was vom Konto an GIULIA-Trainings neu ins Trainingsbuch kam.
  final GiuliaImportReport? trainings;
  final int sent;
  final Set<String> touched;

  /// Das Konto wurde von einem anderen Gerät neu geladen: die App tauscht
  /// ihr Archiv gegen diesen Stand (eigene offene Änderungen kommen danach
  /// wieder dazu).
  final StagedImport? reload;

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

  /// Das eigene Profil auf diesem Gerät; bekommt GIULIA-Trainings eines
  /// hier noch unbekannten GIULIA-Profils ([importAccountTrainings]).
  final String? owner;

  static bool _running = false;
  static bool get running => _running;

  Database get _db => store.db.raw;
  SyncLog get log => SyncLog(_db);
  String get _dir => File(archivePath).parent.path;
  String get _stashPath => '$_dir/xc-coach.abgleich-offen.gz';

  int _meta(String key) => int.tryParse(log.meta(key) ?? '') ?? 0;

  /// Mit diesem Konto verbunden (Archiv hat den Abgleichstand).
  String? get linkedAccount => log.installed ? log.meta('account') : null;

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
    try {
      return await work();
    } finally {
      _running = false;
    }
  }

  /// Nach der Anmeldung: was liegt am Konto, was auf dem Gerät?
  Future<SyncPlan> plan() async {
    final state = await client.state();
    final local = summarizeArchive(store.db);
    final kind = state.snapshot == null
        ? FirstSync.upload
        : local.isEmpty
        ? FirstSync.download
        : FirstSync.ask;
    return SyncPlan(kind, state, local);
  }

  /// Lädt das ganze Archiv dieses Geräts aufs Konto. [replace]: auch wenn
  /// das Konto schon Daten hat (der Sportler hat es so gewählt).
  Future<void> upload({bool replace = false, SyncProgress progress = _quiet}) =>
      _exclusive(() async {
        final account = await client.me();
        final state = await client.state();
        // Erst aufzeichnen, dann den Schnappschuss nehmen: was während des
        // Hochladens geändert wird, geht danach als Änderung mit.
        log.install();
        log.clear();
        log.setMeta('account', account.id);
        log.setMeta('epoch', '0');
        log.setMeta('cursor', '0');
        try {
          // Ohne Kopie auf der Platte: der Mac hat dafür keinen Platz.
          final source = ArchiveStream.open(
            archivePath,
            progress: (f) => progress('Hochladen', f),
          );
          progress('Hochladen', 0);
          final done = await client.putSnapshot(
            source.stream,
            coversSeq: state.headSeq,
            schema: giuliaSchemaVersion,
            replace: replace,
          );
          if (done.sha256 != await source.sha256) {
            throw const AccountFailure(
              'Die Daten kamen am Server nicht vollständig an. Bitte erneut '
              'versuchen.',
            );
          }
          log.setMeta('epoch', '${done.epoch}');
          log.setMeta('cursor', '${done.seq}');
          log.setMeta('last', '${DateTime.now().millisecondsSinceEpoch}');
        } catch (_) {
          // Ohne Kontostand gilt das Gerät als nicht verbunden.
          log.setMeta('account', null);
          rethrow;
        }
      });

  /// Holt das Archiv des Kontos als geprüfte Kopie. Die App tauscht danach
  /// ihr Archiv (bisheriger Stand bleibt als «vorheriger Stand»).
  Future<StagedImport> download({SyncProgress progress = _quiet}) =>
      _exclusive(() => _download(progress));

  Future<StagedImport> _download(SyncProgress progress) async {
    final account = await client.me();
    final state = await client.state();
    final snap = state.snapshot;
    if (snap == null) {
      throw const AccountFailure('Am Konto liegen noch keine Daten.');
    }
    if (snap.schema > giuliaSchemaVersion) {
      throw const AccountFailure(
        'Die Daten am Konto stammen aus einer neueren App-Version. Bitte '
        'zuerst XC Ski Coach aktualisieren.',
      );
    }
    final file = File('$_dir/xc-coach.konto-download.$backupExtension');
    try {
      progress('Herunterladen', 0);
      await client.downloadSnapshot(
        file,
        progress: (f) => progress('Herunterladen', f),
      );
      progress('Prüfsumme', null);
      final path = file.path;
      if (await _hashInBackground(path) != snap.sha256) {
        throw const AccountFailure(
          'Die Daten kamen unvollständig an. Bitte erneut versuchen.',
        );
      }
      final staged = await stageImportInBackground(path, _dir, progress);
      try {
        final db = sqlite3.open(staged.path);
        try {
          final copy = SyncLog(db);
          copy.install();
          copy.clear();
          copy.setMeta('account', account.id);
          copy.setMeta('epoch', '${state.epoch}');
          copy.setMeta('cursor', '${snap.seq}');
          copy.setMeta('applying', null);
          if (File(_stashPath).existsSync()) copy.setMeta('stash', _stashPath);
        } finally {
          db.dispose();
        }
      } catch (_) {
        staged.discard();
        rethrow;
      }
      return staged;
    } finally {
      if (file.existsSync()) file.deleteSync();
    }
  }

  /// Ein Abgleich: holen, dann senden.
  Future<SyncResult> sync({SyncProgress progress = _quiet}) =>
      _exclusive(() async {
        if (await client.vault.read() == null) return const SyncResult();
        final account = log.installed ? log.meta('account') : null;
        if (account == null) return const SyncResult(needsSetup: true);
        log.install(); // neue oder migrierte Tabellen
        _replayStash();
        var received = 0;
        var sent = 0;
        final touched = <String>{};
        GiuliaImportReport? trainings;
        for (var round = 0; round < 4; round++) {
          final state = await client.state();
          final cursor = _meta('cursor');
          if (state.snapshot == null) {
            // Das Konto wurde gelöscht und neu angelegt.
            log.setMeta('account', null);
            return const SyncResult(needsSetup: true);
          }
          if (state.epoch != _meta('epoch') ||
              (state.batches.isNotEmpty && cursor + 1 < state.oldestSeq) ||
              cursor > state.headSeq) {
            return SyncResult(reload: await _reload(progress));
          }
          for (final b in state.batches.where((b) => b.seq > cursor)) {
            progress('Empfangen', null);
            final bytes = await client.batch(b.seq);
            if (crypto.sha256.convert(bytes).toString() != b.sha256) {
              throw const AccountFailure(
                'Eine Änderung kam unvollständig an. Bitte erneut abgleichen.',
              );
            }
            final (header, records) = SyncLog.decodeBatch(bytes);
            if ((header['schema'] as int? ?? 0) > giuliaSchemaVersion) {
              throw const AccountFailure(
                'Ein anderes Gerät hat eine neuere App-Version. Bitte XC Ski '
                'Coach aktualisieren, dann gleicht es wieder ab.',
              );
            }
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
          final stale = await _push(state.epoch, (n) => sent += n, progress);
          if (!stale) {
            log.setMeta('last', '${DateTime.now().millisecondsSinceEpoch}');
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
      final r = await importAccountTrainings(store, client, owner: owner);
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
    void Function(int) count,
    SyncProgress progress,
  ) async {
    while (true) {
      final batch = log.collect(
        schema: giuliaSchemaVersion,
        device: deviceLabel(),
      );
      if (batch == null) return false;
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
  Future<StagedImport> _reload(SyncProgress progress) async {
    final all = log.collect(
      schema: giuliaSchemaVersion,
      device: deviceLabel(),
      maxBytes: 1 << 62,
    );
    if (all != null) File(_stashPath).writeAsBytesSync(all.bytes, flush: true);
    return _download(progress);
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
    await client.logout();
    log.uninstall();
  }

  /// Konto und alle Daten am Server löschen. Die Daten auf diesem Gerät
  /// bleiben.
  Future<void> deleteAccount(String password) async {
    await client.deleteAccount(password);
    log.uninstall();
  }
}

/// Für Diagnose und Tests: Text der Änderungsdatei.
String describeBatch(List<int> gz) => utf8.decode(gzip.decode(gz));
