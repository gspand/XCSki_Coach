/// Das ganze Archiv als gzip-Strom, ohne Kopie auf der Platte (XC-KONTO-1).
///
/// Für das Hochladen aufs Konto. Eine Sicherungsdatei (`VACUUM INTO`)
/// braucht so viel freien Platz wie das Archiv, auf Jans Mac also etwa
/// 3 GB, und die hat der Mac nicht. Hier liest ein Hintergrund-Isolate die
/// Archivdatei selbst, und zwar in einer Lesetransaktion direkt nach einem
/// vollständigen WAL-Checkpoint. Solange diese Transaktion offen ist, darf
/// SQLite keine neueren Seiten in die Datei zurückschreiben. Die gelesene
/// Datei ist darum genau der Stand dieses Zeitpunkts, auch wenn die App
/// währenddessen weiterschreibt (das landet im WAL). Das Ziel prüft die
/// Datei beim Einlesen wie jede Sicherung (Kopf, integrity_check, Schema).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:sqlite3/sqlite3.dart';

import 'sync_log.dart';

class ArchiveStream {
  ArchiveStream._(this.stream, this.sha256);

  /// gzip-Daten der Archivdatei.
  final Stream<List<int>> stream;

  /// SHA-256 der gesendeten (komprimierten) Bytes, wenn der Strom zu Ende ist.
  final Future<String> sha256;

  static ArchiveStream open(
    String source, {
    void Function(double fraction)? progress,
  }) => _spawn(_work, source, progress);

  /// Nur ein Profil (XC-KONTO-4): seine Zeilen und die geteilten
  /// Stammdaten als gzip-Änderungsdatei, gelesen in einer Lesetransaktion.
  /// Zeilen anderer Profile verlassen das Gerät nicht.
  static ArchiveStream profile(
    String source, {
    required String profile,
    required int schema,
    required String device,
    void Function(double fraction)? progress,
  }) => _spawn(
    _workProfile,
    jsonEncode({
      'source': source,
      'profile': profile,
      'schema': schema,
      'device': device,
    }),
    progress,
  );

  static ArchiveStream _spawn(
    Future<void> Function((SendPort, String)) entry,
    String source,
    void Function(double fraction)? progress,
  ) {
    final hash = Completer<String>();
    late StreamController<List<int>> out;
    SendPort? worker;
    var waiting = false;
    ReceivePort? inbox;
    Isolate? isolate;

    void more() {
      if (worker == null) return;
      if (out.isPaused) {
        waiting = true;
      } else {
        waiting = false;
        worker!.send('more');
      }
    }

    void finish() {
      inbox?.close();
      isolate?.kill(priority: Isolate.immediate);
    }

    out = StreamController<List<int>>(
      onListen: () async {
        inbox = ReceivePort();
        inbox!.listen((m) {
          switch (m) {
            case SendPort p:
              worker = p;
              p.send('more');
            case TransferableTypedData t:
              out.add(t.materialize().asUint8List());
              more();
            case ('progress', double f):
              progress?.call(f);
            case ('done', String sha):
              hash.complete(sha);
              finish();
              out.close();
            case ('error', String e):
              final error = StateError(e);
              if (!hash.isCompleted) hash.completeError(error);
              finish();
              out.addError(error);
              out.close();
          }
        });
        isolate = await Isolate.spawn(entry, (inbox!.sendPort, source));
      },
      onResume: () {
        if (waiting) more();
      },
      onCancel: () {
        worker?.send('cancel');
        finish();
        if (!hash.isCompleted) {
          hash.completeError(StateError('Abgebrochen'));
        }
      },
    );
    hash.future.ignore();
    return ArchiveStream._(out.stream, hash.future);
  }
}

Future<void> _work((SendPort, String) args) async {
  final (out, source) = args;
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  var credit = Completer<bool>();
  inbox.listen((m) {
    if (!credit.isCompleted) credit.complete(m == 'more');
  });
  Future<bool> next() async {
    final ok = await credit.future;
    credit = Completer<bool>();
    return ok;
  }

  Database? db;
  try {
    if (!await next()) return;
    db = sqlite3.open(source);
    db.execute('PRAGMA busy_timeout = 10000');
    final wal = File('$source-wal');
    var consistent = false;
    for (var attempt = 0; attempt < 40 && !consistent; attempt++) {
      db.select('PRAGMA wal_checkpoint(TRUNCATE)');
      db.execute('BEGIN');
      db.select('SELECT count(*) FROM sqlite_master');
      // Leeres WAL: der Lese-Stand ist vollständig in der Datei.
      consistent = !wal.existsSync() || wal.lengthSync() == 0;
      if (!consistent) {
        db.execute('COMMIT');
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    if (!consistent) {
      throw StateError(
        'Das Archiv wird gerade beschrieben. Bitte gleich erneut versuchen.',
      );
    }
    final digest = _Digest();
    final hasher = crypto.sha256.startChunkedConversion(digest);
    final buffer = BytesBuilder(copy: false);
    final gz = GZipCodec(level: 6).encoder.startChunkedConversion(
      _Collect((c) {
        hasher.add(c);
        buffer.add(c);
      }),
    );
    final raf = File(source).openSync();
    try {
      final total = raf.lengthSync();
      var read = 0;
      var reported = -1;
      while (true) {
        final chunk = raf.readSync(1 << 20);
        if (chunk.isEmpty) break;
        gz.add(chunk);
        read += chunk.length;
        final pct = total == 0 ? 100 : read * 100 ~/ total;
        if (pct != reported) {
          reported = pct;
          out.send(('progress', pct / 100));
        }
        if (buffer.length >= 256 * 1024) {
          out.send(TransferableTypedData.fromList([buffer.takeBytes()]));
          if (!await next()) return;
        }
      }
      gz.close();
      if (buffer.length > 0) {
        out.send(TransferableTypedData.fromList([buffer.takeBytes()]));
        if (!await next()) return;
      }
    } finally {
      raf.closeSync();
    }
    hasher.close();
    out.send(('done', digest.value.toString()));
  } catch (e) {
    out.send(('error', e is StateError ? e.message : '$e'));
  } finally {
    try {
      db?.execute('COMMIT');
    } catch (_) {}
    db?.dispose();
    inbox.close();
  }
}

Future<void> _workProfile((SendPort, String) args) async {
  final (out, json) = args;
  final a = jsonDecode(json) as Map<String, Object?>;
  final inbox = ReceivePort();
  out.send(inbox.sendPort);
  var credit = Completer<bool>();
  inbox.listen((m) {
    if (!credit.isCompleted) credit.complete(m == 'more');
  });
  Future<bool> next() async {
    final ok = await credit.future;
    credit = Completer<bool>();
    return ok;
  }

  Database? db;
  try {
    if (!await next()) return;
    db = sqlite3.open(a['source'] as String, mode: OpenMode.readOnly);
    db.execute('PRAGMA busy_timeout = 10000');
    // Eine Lesetransaktion: ein Stand, auch wenn die App weiterschreibt.
    db.execute('BEGIN');
    final digest = _Digest();
    final hasher = crypto.sha256.startChunkedConversion(digest);
    final buffer = BytesBuilder(copy: false);
    final gz = GZipCodec(level: 6).encoder.startChunkedConversion(
      _Collect((c) {
        hasher.add(c);
        buffer.add(c);
      }),
    );
    final header = jsonEncode({
      'v': 2,
      'kind': 'profile',
      'profile': a['profile'],
      'schema': a['schema'],
      'device': a['device'],
    });
    gz.add(utf8.encode('$header\n'));
    for (final line in SyncLog(db).exportProfile(a['profile'] as String)) {
      gz.add(utf8.encode('$line\n'));
      if (buffer.length >= 256 * 1024) {
        out.send(TransferableTypedData.fromList([buffer.takeBytes()]));
        if (!await next()) return;
      }
    }
    gz.close();
    if (buffer.length > 0) {
      out.send(TransferableTypedData.fromList([buffer.takeBytes()]));
      if (!await next()) return;
    }
    hasher.close();
    out.send(('progress', 1.0));
    out.send(('done', digest.value.toString()));
  } catch (e) {
    out.send(('error', e is StateError ? e.message : '$e'));
  } finally {
    try {
      db?.execute('COMMIT');
    } catch (_) {}
    db?.dispose();
    inbox.close();
  }
}

class _Collect implements Sink<List<int>> {
  _Collect(this.onData);
  final void Function(List<int>) onData;
  @override
  void add(List<int> data) => onData(data);
  @override
  void close() {}
}

class _Digest implements Sink<crypto.Digest> {
  late crypto.Digest value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
