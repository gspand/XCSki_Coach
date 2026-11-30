/// Sicherung und Übertragung des Trainingsarchivs (XC-SICHERUNG-1).
///
/// Jedes Gerät hat ein eigenes lokales Archiv, es gibt keine Cloud-Kopie.
/// Damit die Daten auf ein neues iPhone (oder vom Mac aufs iPhone) kommen,
/// schreibt die App das ganze Archiv als eine Datei und liest eine solche
/// Datei wieder ein.
///
/// Die Datei ist ein konsistenter SQLite-Schnappschuss (`VACUUM INTO`), also
/// genau die Daten, die der Coach nutzt: Profile, Trainingsbuch, Laktattests,
/// Ziele, Trainingswoche, Tagesentscheidungen, Check-ins und Einstellungen.
/// Nicht darin ist der Garmin-Geräteschlüssel; er liegt im Schlüsselbund des
/// Geräts und wird nach dem Einlesen mit «Mit Garmin verbinden» neu vergeben.
///
/// Einlesen ist alles oder nichts: die Datei wird in eine Kopie neben dem
/// Archiv geholt, geprüft und auf den Stand dieser App gebracht. Erst danach
/// ersetzt ein einziges `rename` das Archiv. Der bisherige Stand bleibt als
/// eigene Datei liegen und lässt sich zurückholen.
library;

import 'dart:io';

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

/// Nutzerlesbarer Grund, warum eine Datei nicht eingelesen wird.
class BackupRejected implements Exception {
  const BackupRejected(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Schreibt einen konsistenten Schnappschuss des Archivs [source] nach
/// [destination].
///
/// Läuft über eine eigene Verbindung, damit es in einem Hintergrund-Isolate
/// laufen kann, während die App ihre Verbindung offen hält. `VACUUM INTO`
/// liest in einer Lesetransaktion, enthält also alle abgeschlossenen
/// Schreibvorgänge (auch die noch im WAL) und nichts Halbes. Die Datei wird
/// als Einzeldatei (ohne WAL) abgeschlossen und geprüft.
ArchiveSummary writeBackup(String source, String destination) {
  final target = File(destination);
  if (target.existsSync()) target.deleteSync();
  final partial = File('$destination.partial');
  if (partial.existsSync()) partial.deleteSync();
  try {
    final db = sqlite3.open(source);
    try {
      db.execute('PRAGMA busy_timeout = 5000');
      db.execute('VACUUM INTO ?', [partial.path]);
    } finally {
      db.dispose();
    }
    final copy = sqlite3.open(partial.path);
    try {
      final mode = copy
          .select('PRAGMA journal_mode=DELETE')
          .single
          .values
          .single;
      if (mode != 'delete') {
        throw StateError('Die Sicherung konnte nicht abgeschlossen werden.');
      }
      if (copy.select('PRAGMA integrity_check').single.values.single != 'ok') {
        throw StateError('Die Sicherung ist nach dem Schreiben nicht lesbar.');
      }
    } finally {
      copy.dispose();
    }
    partial.renameSync(destination);
  } finally {
    if (partial.existsSync()) partial.deleteSync();
  }
  final check = GiuliaDatabase.readOnly(destination);
  try {
    return summarizeArchive(check, bytes: File(destination).lengthSync());
  } finally {
    check.dispose();
  }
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
StagedImport stageImport(String source, String directory) {
  final staged = '$directory/$_stagingFileName';
  _deleteDatabaseFiles(staged);
  try {
    _checkHeader(source);
    File(source).copySync(staged);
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
  } catch (_) {
    _deleteDatabaseFiles(staged);
    rethrow;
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

void _checkHeader(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw const BackupRejected('Die Datei ist nicht mehr vorhanden.');
  }
  final raf = file.openSync();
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
