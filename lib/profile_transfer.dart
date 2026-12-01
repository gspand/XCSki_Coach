/// Ein Profil als Datei weitergeben und auf einem anderen Gerät ergänzen
/// (XC-PROFIL-1).
///
/// Anders als die Sicherung ersetzt das Ergänzen nichts: Es legt nur
/// Aufzeichnungen, Tests und Auswertungen dazu, die auf dem Gerät noch
/// fehlen. Profil und Einstellungen des Geräts bleiben. Ist das Gerät mit
/// einem Konto verbunden, gehen die neuen Daten mit dem nächsten Abgleich
/// ins Konto.
library;

import 'dart:convert';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'sync_log.dart';

const profileFileExtension = 'xcprofil';

/// «XC-Profil Karina 2026-12-01.xcprofil»
String profileFileName(String name, DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  final first = name.trim().split(' ').first;
  return 'XC-Profil $first ${now.year}-${two(now.month)}-${two(now.day)}'
      '.$profileFileExtension';
}

/// Schreibt Profil [profile] (Zeilen wie im Konto-Abgleich, gzip) nach
/// [path]. Gibt die Zahl der Zeilen zurück.
int writeProfileFile(Database db, String profile, String path) {
  final name = db.select('SELECT name FROM athlete WHERE id = ?', [
    profile,
  ]).firstOrNull?['name'];
  if (name == null) throw StateError('Profil $profile fehlt');
  final partial = File('$path.partial');
  final file = partial.openSync(mode: FileMode.write);
  final gz = gzip.encoder.startChunkedConversion(_FileSink(file));
  var rows = 0;
  void add(String line) => gz.add(utf8.encode('$line\n'));
  db.execute('BEGIN');
  try {
    add(
      jsonEncode({
        'v': 1,
        'kind': profileFileKind,
        'profile': profile,
        'name': name,
        'schema': mergeSchemaBase + db.userVersion,
        'device': 'Profil-Datei $name',
        'created': DateTime.now().toUtc().toIso8601String(),
      }),
    );
    for (final line in SyncLog(
      db,
    ).exportProfile(profile, observationsOnly: true)) {
      add(line);
      rows++;
    }
    gz.close();
  } catch (_) {
    file.closeSync();
    if (partial.existsSync()) partial.deleteSync();
    rethrow;
  } finally {
    db.execute('COMMIT');
  }
  partial.renameSync(path);
  return rows;
}

/// Schreibt gleich auf die Platte: nie die ganze Datei im Speicher.
class _FileSink implements Sink<List<int>> {
  _FileSink(this.file);
  final RandomAccessFile file;
  @override
  void add(List<int> data) => file.writeFromSync(data);
  @override
  void close() => file.closeSync();
}

/// Kopf einer Profil-Datei: Name und Quell-ID, ohne den Rest zu lesen.
Future<({String profile, String name})> readProfileHeader(String path) async {
  final first = await _lines(path).first;
  final m = jsonDecode(first) as Map<String, Object?>;
  if (m['kind'] != profileFileKind) {
    throw const FormatException('Das ist keine XC-Profil-Datei.');
  }
  return (profile: m['profile'] as String, name: m['name'] as String? ?? '');
}

/// Ergänzt Profil [target] um das, was die Datei mehr hat.
Future<ProfileMerge> mergeProfileFile(
  Database db,
  String path,
  String target,
) => SyncLog(db).mergeProfile(target, () => _lines(path));

Stream<String> _lines(String path) => File(path)
    .openRead()
    .transform(gzip.decoder)
    .transform(utf8.decoder)
    .transform(const LineSplitter());
