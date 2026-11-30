import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_ski_coach/archive_backup.dart';

// XC-SICHERUNG-1 mit echten Daten: Sicherung einer Kopie des Mac-Archivs
// erstellen und wie auf einem neuen Gerät prüfen und vorbereiten.
//
//   XC_BACKUP_DB=<Kopie von xc-coach.db> XC_BACKUP_TMP=<Ordner mit Platz> \
//     flutter test test/gate/real_backup_test.dart
//
// Ohne XC_BACKUP_DB wird der Test übersprungen. Rohdaten bleiben lokal.
void main() {
  final source = Platform.environment['XC_BACKUP_DB'];
  test(
    'echte Sicherung: Erstellen und Einlesen ergeben denselben Stand',
    () {
      final root = Platform.environment['XC_BACKUP_TMP'];
      final dir = (root == null ? Directory.systemTemp : Directory(root))
          .createTempSync('xc-backup-real-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final watch = Stopwatch()..start();
      final backup = '${dir.path}/${backupFileName(DateTime.now())}';
      final written = writeBackup(source!, backup);
      final writeMs = watch.elapsedMilliseconds;
      final staged = stageImport(backup, dir.path);
      // ignore: avoid_print
      print(
        'Sicherung: ${written.profiles.join(', ')} · ${written.sessions} '
        'Aufzeichnungen · ${written.tests} Stufentests · '
        '${(written.bytes / 1024 / 1024).toStringAsFixed(0)} MB · '
        'schreiben ${writeMs} ms · einlesen '
        '${watch.elapsedMilliseconds - writeMs} ms',
      );
      expect(staged.summary.profiles, written.profiles);
      expect(staged.summary.sessions, written.sessions);
      expect(staged.summary.tests, written.tests);
      expect(staged.summary.lastSession, written.lastSession);
      staged.discard();
    },
    skip: source == null ? 'XC_BACKUP_DB nicht gesetzt' : false,
    timeout: const Timeout(Duration(minutes: 20)),
  );
}
