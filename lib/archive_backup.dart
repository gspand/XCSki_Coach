/// Sicherung und Übertragung des Trainingsarchivs (XC-SICHERUNG-1).
///
/// Jedes Gerät hat ein eigenes lokales Archiv, es gibt keine Cloud-Kopie.
/// Damit die Daten auf ein neues iPhone (oder vom Mac aufs iPhone) kommen,
/// schreibt die App das ganze Archiv als eine Datei und liest eine solche
/// Datei wieder ein.
///
/// Die Datei ist ein gzip-komprimierter, konsistenter SQLite-Schnappschuss
/// (`VACUUM INTO`; Jans Mac-Archiv: 2,9 GB → etwa 0,5 GB), also
/// genau die Daten, die der Coach nutzt: Profile, Trainingsbuch, Laktattests,
/// Ziele, Trainingswoche, Tagesentscheidungen, Check-ins und Einstellungen.
/// Nicht darin ist der Garmin-Geräteschlüssel; er liegt im Schlüsselbund des
/// Geräts und wird nach dem Einlesen mit «Mit Garmin verbinden» neu vergeben.
///
/// Bewusst vollständig, auch für ein Telefon: 64 % des Mac-Archivs sind die
/// rohen Ercolina-Gerätedaten (`raw_device_frame`), aus denen Auswertung und
/// Export neu rechnen. Sie wegzulassen spräche gegen «nie Daten verlieren»;
/// komprimiert sind sie für AirDrop klein genug.
///
/// Einlesen ist alles oder nichts: die Datei wird in eine Kopie neben dem
/// Archiv geholt, geprüft und auf den Stand dieser App gebracht. Erst danach
/// ersetzt ein einziges `rename` das Archiv. Der bisherige Stand bleibt als
/// eigene Datei liegen und lässt sich zurückholen.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:sqlite3/sqlite3.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/schema.dart';

import 'coach_store.dart' show privateProfiles;

/// Endung der Sicherungsdatei.
const backupExtension = 'xcbackup';

/// Dateiname des Archivs im App-Support-Ordner.
const archiveFileName = 'xc-coach.db';

/// Stand vor dem letzten Einlesen, neben dem Archiv.
const previousArchiveFileName = 'xc-coach.vor-import.db';

const _stagingFileName = 'xc-coach.import.db';

/// Was eine Sicherung (oder das Archiv auf diesem Gerät) enthält.
class ArchiveSummary {
  const ArchiveSummary({
    required this.profiles,
    required this.sessions,
    required this.tests,
    required this.lastSession,
    required this.bytes,
  });

  /// Vornamen der Profile, die die App zeigt.
  final List<String> profiles;

  /// Aufzeichnungen im Trainingsbuch (wie Datenstatus sie zählt).
  final int sessions;

  /// Leistungsdiagnostik (Stufentests).
  final int tests;
  final DateTime? lastSession;
  final int bytes;

  bool get isEmpty => sessions == 0 && tests == 0;
}

/// Liest, was ein offenes Archiv enthält.
ArchiveSummary summarizeArchive(GiuliaDatabase db, {int bytes = 0}) {
  final visible = <String>[];
  for (final row in db.raw.select(
    'SELECT id, name FROM athlete WHERE archived_at_utc_us IS NULL '
    'ORDER BY name',
  )) {
    final id = row['id'] as String;
    final enabled = db.raw.select(
      'SELECT 1 FROM app_state WHERE key = ? AND value = ?',
      ['xc.profile.$id.enabled', '1'],
    );
    if (privateProfiles.containsKey(id) || enabled.isNotEmpty) {
      visible.add((row['name'] as String).split(' ').first);
    }
  }
  final sessions = db.raw
      .select(
        'SELECT count(*) AS n, max(started_at_utc_us) AS last '
        'FROM xc_normalized_session',
      )
      .single;
  final tests =
      db.raw.select('SELECT count(*) AS n FROM xc_performance_test').single['n']
          as int;
  final last = sessions['last'] as int?;
  return ArchiveSummary(
    profiles: visible,
    sessions: sessions['n'] as int,
    tests: tests,
    lastSession: last == null
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(last, isUtc: true).toLocal(),
    bytes: bytes,
  );
}

/// Wie [summarizeArchive], aber nur für ein Profil (Konto-Abgleich).
ArchiveSummary summarizeProfile(GiuliaDatabase db, String athleteId) {
  final name =
      db.raw.select('SELECT name FROM athlete WHERE id = ?', [
            athleteId,
          ]).firstOrNull?['name']
          as String?;
  final sessions = db.raw.select(
    'SELECT count(*) AS n, max(started_at_utc_us) AS last '
    'FROM xc_normalized_session WHERE athlete_id = ?',
    [athleteId],
  ).single;
  final tests =
      db.raw.select(
            'SELECT count(*) AS n FROM xc_performance_test WHERE athlete_id = ?',
            [athleteId],
          ).single['n']
          as int;
  final last = sessions['last'] as int?;
  return ArchiveSummary(
    profiles: [if (name != null) name.split(' ').first],
    sessions: sessions['n'] as int,
    tests: tests,
    lastSession: last == null
        ? null
        : DateTime.fromMicrosecondsSinceEpoch(last, isUtc: true).toLocal(),
    bytes: 0,
  );
}

/// Nutzerlesbarer Grund, warum eine Datei nicht eingelesen wird.
class BackupRejected implements Exception {
  const BackupRejected(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Fortschritt für die Anzeige: Schritt und Anteil (null = unbestimmt).
typedef BackupProgress = void Function(String step, double? fraction);

void _silent(String step, double? fraction) {}

/// Schreibt einen konsistenten, gzip-komprimierten Schnappschuss des
/// Archivs [source] nach [destination].
///
/// Läuft über eine eigene Verbindung, damit es in einem Hintergrund-Isolate
/// laufen kann, während die App ihre Verbindung offen hält. `VACUUM INTO`
/// liest in einer Lesetransaktion, enthält also alle abgeschlossenen
/// Schreibvorgänge (auch die noch im WAL) und nichts Halbes. Der
/// Schnappschuss wird geprüft, dann komprimiert; erst die fertige Datei
/// erhält ihren Namen.
ArchiveSummary writeBackup(
  String source,
  String destination, {
  BackupProgress progress = _silent,
}) {
  final target = File(destination);
  if (target.existsSync()) target.deleteSync();
  final snapshot = '$destination.snapshot';
  final partial = File('$destination.partial');
  _deleteDatabaseFiles(snapshot);
  if (partial.existsSync()) partial.deleteSync();
  try {
    return _diskFull(() {
      progress('Schnappschuss', null);
      final db = sqlite3.open(source);
      try {
        db.execute('PRAGMA busy_timeout = 5000');
        db.execute('VACUUM INTO ?', [snapshot]);
      } finally {
        db.dispose();
      }
      final copy = sqlite3.open(snapshot);
      try {
        final mode = copy
            .select('PRAGMA journal_mode=DELETE')
            .single
            .values
            .single;
        if (mode != 'delete') {
          throw StateError('Die Sicherung konnte nicht abgeschlossen werden.');
        }
        progress('Prüfen', null);
        if (copy.select('PRAGMA integrity_check').single.values.single !=
            'ok') {
          throw StateError(
            'Die Sicherung ist nach dem Schreiben nicht lesbar.',
          );
        }
      } finally {
        copy.dispose();
      }
      final check = GiuliaDatabase.readOnly(snapshot);
      final ArchiveSummary summary;
      try {
        summary = summarizeArchive(check);
      } finally {
        check.dispose();
      }
      _transfer(
        snapshot,
        partial.path,
        compress: true,
        progress: (f) => progress('Komprimieren', f),
      );
      partial.renameSync(destination);
      return ArchiveSummary(
        profiles: summary.profiles,
        sessions: summary.sessions,
        tests: summary.tests,
        lastSession: summary.lastSession,
        bytes: File(destination).lengthSync(),
      );
    });
  } finally {
    _deleteDatabaseFiles(snapshot);
    if (partial.existsSync()) partial.deleteSync();
  }
}

/// Läuft im Hintergrund-Isolate und meldet Schritt und Anteil über [port].
Future<T> _inBackground<T>(
  T Function(BackupProgress progress) work,
  void Function(String step, double? fraction) onProgress,
) async {
  final port = ReceivePort();
  port.listen((m) {
    if (m case (final String step, final double? fraction)) {
      onProgress(step, fraction);
    }
  });
  final send = port.sendPort;
  try {
    return await Isolate.run(() => work((s, f) => send.send((s, f))));
  } finally {
    port.close();
  }
}

/// Sichern im Hintergrund-Isolate, mit Fortschritt.
///
// Die Arbeit wird hier, außerhalb der Seite, als Closure gebaut: sie darf
// nur Pfade und den SendPort an das Isolate mitnehmen, nie den State.
Future<ArchiveSummary> writeBackupInBackground(
  String source,
  String destination,
  void Function(String, double?) onProgress,
) => _inBackground(
  (p) => writeBackup(source, destination, progress: p),
  onProgress,
);

Future<StagedImport> stageImportInBackground(
  String source,
  String directory,
  void Function(String, double?) onProgress,
) => _inBackground(
  (p) => stageImport(source, directory, progress: p),
  onProgress,
);

/// Speicher, den das Einlesen von [source] auf dem Gerät braucht: die
/// entpackte Arbeitskopie, die Kopie des bisherigen Archivs [livePath]
/// («vorheriger Stand») und eine Reserve für Migrationen.
int importSpaceNeeded(String source, String livePath) {
  final file = File(source);
  final size = file.lengthSync();
  var unpacked = size;
  if (_isGzip(source)) {
    // gzip speichert die entpackte Größe modulo 4 GiB am Dateiende.
    final raf = file.openSync();
    try {
      raf.setPositionSync(size - 4);
      final b = raf.readSync(4);
      unpacked = b[0] | b[1] << 8 | b[2] << 16 | b[3] << 24;
    } finally {
      raf.closeSync();
    }
    while (unpacked < size) {
      unpacked += 1 << 32;
    }
  }
  final live = File(livePath);
  final current = live.existsSync() ? live.lengthSync() : 0;
  return unpacked + current + 200 * 1024 * 1024;
}

/// Eine geprüfte, auf den App-Stand gebrachte Kopie neben dem Archiv.
class StagedImport {
  const StagedImport(this.path, this.summary);
  final String path;
  final ArchiveSummary summary;

  void discard() => _deleteDatabaseFiles(path);
}

/// Holt [source] als Kopie in [directory], prüft sie und bringt sie auf den
/// Stand dieser App. Das Archiv auf dem Gerät wird dabei nicht berührt.
StagedImport stageImport(
  String source,
  String directory, {
  BackupProgress progress = _silent,
}) {
  final staged = '$directory/$_stagingFileName';
  _deleteDatabaseFiles(staged);
  try {
    return _diskFull(() => _stage(source, staged, progress));
  } catch (_) {
    _deleteDatabaseFiles(staged);
    rethrow;
  }
}

StagedImport _stage(String source, String staged, BackupProgress progress) {
  {
    if (!File(source).existsSync()) {
      throw const BackupRejected('Die Datei ist nicht mehr vorhanden.');
    }
    final packed = _isGzip(source);
    _transfer(
      source,
      staged,
      decompress: packed,
      progress: (f) => progress(packed ? 'Entpacken' : 'Kopieren', f),
    );
    _checkHeader(staged);
    if (packed) _checkUnpackedSize(source, staged);
    _checkPageCount(staged);
    progress('Prüfen', null);
    final probe = sqlite3.open(staged);
    try {
      if (probe.select('PRAGMA integrity_check').single.values.single != 'ok') {
        throw const BackupRejected(
          'Die Datei ist beschädigt. Bitte die Sicherung neu erstellen.',
        );
      }
      final version =
          probe.select('PRAGMA user_version').single.values.single as int;
      final tables = {
        for (final r in probe.select(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ))
          r['name'] as String,
      };
      if (version == 0 ||
          !tables.containsAll(const ['athlete', 'session', 'app_state'])) {
        throw const BackupRejected(
          'Diese Datei ist keine Sicherung von XC Ski Coach.',
        );
      }
      if (version > giuliaSchemaVersion) {
        throw const BackupRejected(
          'Die Sicherung stammt aus einer neueren App-Version. Bitte zuerst '
          'XC Ski Coach auf diesem Gerät aktualisieren.',
        );
      }
    } finally {
      probe.dispose();
    }
    // Migrationen und Nachberechnungen laufen auf der Kopie, nicht erst
    // nach dem Tausch: scheitern sie, bleibt das Archiv unverändert.
    progress('Vorbereiten', null);
    final db = GiuliaDatabase.open(staged);
    try {
      final summary = summarizeArchive(db);
      if (summary.profiles.isEmpty) {
        throw const BackupRejected('In der Sicherung ist kein Profil.');
      }
      _closeAsSingleFile(db);
      return StagedImport(
        staged,
        ArchiveSummary(
          profiles: summary.profiles,
          sessions: summary.sessions,
          tests: summary.tests,
          lastSession: summary.lastSession,
          bytes: File(staged).lengthSync(),
        ),
      );
    } finally {
      db.dispose();
    }
  }
}

/// Ersetzt das Archiv [livePath] durch [staged].
///
/// [live] ist die offene Verbindung zum Archiv; sie wird hier geschlossen.
/// Vorher geht der bisherige Stand nach [previousArchiveFileName]. Der
/// eigentliche Tausch ist ein einziges `rename` im selben Ordner: danach
/// ist entweder das alte oder das neue Archiv da, nie ein halbes.
void commitImport(
  StagedImport staged, {
  required GiuliaDatabase live,
  required String livePath,
}) {
  final directory = File(livePath).parent.path;
  final previous = '$directory/$previousArchiveFileName';
  if (staged.path == previous) {
    throw StateError('Der vorherige Stand muss zuerst kopiert werden.');
  }
  _deleteDatabaseFiles('$previous.partial');
  live.raw.execute('VACUUM INTO ?', ['$previous.partial']);
  _deleteDatabaseFiles(previous);
  File('$previous.partial').renameSync(previous);
  _closeAsSingleFile(live);
  live.dispose();
  // Ein altes WAL darf nie auf die neue Datei angewendet werden.
  for (final suffix in const ['-wal', '-shm', '-journal']) {
    final f = File('$livePath$suffix');
    if (f.existsSync()) f.deleteSync();
  }
  File(staged.path).renameSync(livePath);
}

void _closeAsSingleFile(GiuliaDatabase db) {
  final checkpoint = db.raw.select('PRAGMA wal_checkpoint(TRUNCATE)').single;
  if (checkpoint['busy'] != 0) {
    throw StateError(
      'Das Archiv ist gerade beschäftigt. Bitte erneut versuchen.',
    );
  }
  db.raw.select('PRAGMA journal_mode=DELETE');
}

bool _isGzip(String path) {
  final raf = File(path).openSync();
  try {
    final head = raf.readSync(2);
    return head.length == 2 && head[0] == 0x1f && head[1] == 0x8b;
  } finally {
    raf.closeSync();
  }
}

/// Kopiert [from] nach [to] in Blöcken, wahlweise gzip-komprimiert oder
/// -entpackt, und meldet den gelesenen Anteil.
void _transfer(
  String from,
  String to, {
  bool compress = false,
  bool decompress = false,
  required void Function(double) progress,
}) {
  final input = File(from).openSync();
  final output = File(to).openSync(mode: FileMode.write);
  try {
    final sink = _FileSink(output);
    final ByteConversionSink target = compress
        ? GZipCodec(level: 6).encoder.startChunkedConversion(sink)
        : decompress
        ? GZipCodec().decoder.startChunkedConversion(sink)
        : ByteConversionSink.from(sink);
    final total = input.lengthSync();
    var read = 0;
    var reported = -1;
    while (true) {
      final chunk = input.readSync(1 << 20);
      if (chunk.isEmpty) break;
      target.add(chunk);
      read += chunk.length;
      final percent = total == 0 ? 100 : read * 100 ~/ total;
      if (percent != reported) {
        reported = percent;
        progress(percent / 100);
      }
    }
    target.close();
    output.flushSync();
  } on FormatException {
    throw const BackupRejected(
      'Die Datei ist beschädigt oder unvollständig übertragen. Bitte die '
      'Sicherung neu erstellen.',
    );
  } finally {
    input.closeSync();
    output.closeSync();
  }
}

class _FileSink implements Sink<List<int>> {
  _FileSink(this.file);
  final RandomAccessFile file;
  @override
  void add(List<int> data) => file.writeFromSync(data);
  @override
  void close() {}
}

/// Voller Speicher wird zu einer verständlichen Meldung; die Aufrufer
/// räumen ihre Teildateien in `finally` weg.
T _diskFull<T>(T Function() work) {
  try {
    return work();
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode == 28) throw const BackupRejected(_noSpace);
    rethrow;
  } on SqliteException catch (e) {
    if (e.extendedResultCode & 0xff == 13) {
      throw const BackupRejected(_noSpace);
    }
    rethrow;
  }
}

const _noSpace =
    'Zu wenig freier Speicher auf diesem Gerät. Es wurde nichts geändert. '
    'Bitte Platz schaffen (Einstellungen › Allgemein › iPhone-Speicher) und '
    'erneut versuchen.';

const _truncated = BackupRejected(
  'Die Datei ist unvollständig übertragen. Bitte die Sicherung erneut '
  'senden oder neu erstellen.',
);

/// gzip hält am Ende die entpackte Länge (modulo 4 GiB); eine abgeschnittene
/// Übertragung endet mitten im Datenstrom und passt nicht dazu.
void _checkUnpackedSize(String packed, String unpacked) {
  final raf = File(packed).openSync();
  try {
    raf.setPositionSync(raf.lengthSync() - 4);
    final b = raf.readSync(4);
    final isize = b[0] | b[1] << 8 | b[2] << 16 | b[3] << 24;
    if (File(unpacked).lengthSync() & 0xffffffff != isize) throw _truncated;
  } finally {
    raf.closeSync();
  }
}

/// Seitengröße × Seitenzahl aus dem SQLite-Kopf muss der Dateilänge
/// entsprechen, sonst fehlt ein Teil der Datenbank.
void _checkPageCount(String path) {
  final raf = File(path).openSync();
  try {
    final head = raf.readSync(32);
    if (head.length < 32) throw _truncated;
    var pageSize = head[16] << 8 | head[17];
    if (pageSize == 1) pageSize = 65536;
    final pages = head[28] << 24 | head[29] << 16 | head[30] << 8 | head[31];
    if (pages != 0 && pageSize * pages != raf.lengthSync()) throw _truncated;
  } finally {
    raf.closeSync();
  }
}

void _checkHeader(String path) {
  final raf = File(path).openSync();
  try {
    final head = raf.readSync(16);
    if (String.fromCharCodes(head) != 'SQLite format 3\u0000') {
      throw const BackupRejected(
        'Diese Datei ist keine Sicherung von XC Ski Coach.',
      );
    }
  } finally {
    raf.closeSync();
  }
}

void _deleteDatabaseFiles(String path) {
  for (final suffix in const ['', '-wal', '-shm', '-journal']) {
    final f = File('$path$suffix');
    if (f.existsSync()) f.deleteSync();
  }
}

/// «XC-Ski-Coach-2026-11-30-0912.xcbackup»
String backupFileName(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'XC-Ski-Coach-${now.year}-${two(now.month)}-${two(now.day)}'
      '-${two(now.hour)}${two(now.minute)}.$backupExtension';
}
