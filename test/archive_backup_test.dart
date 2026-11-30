import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/schema.dart';
import 'package:xc_coach/intelligence/workout_selection/user_override_context.dart';
import 'package:xc_ski_coach/archive_backup.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/provider_import.dart';

// XC-SICHERUNG-1: Sicherung erstellen → auf einem anderen Gerät einlesen.
// Software-Test der Dateilogik: alles oder nichts, nie ein halbes Archiv.

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('xc-backup-'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Ein Archiv wie auf dem alten iPhone: Profile, eine Garmin-Einheit, eine
  /// Tagesentscheidung, eine Einstellung. Die Verbindung bleibt offen (WAL),
  /// wie in der laufenden App.
  CoachStore oldPhone(String path) {
    initializeArchive(path, null);
    final s = CoachStore(GiuliaDatabase.open(path));
    final now = DateTime.utc(2026, 11, 29, 9);
    s.storage.saveNormalizedSession(
      garminSession({
        'providerActivityId': 'abc',
        'title': 'Skating',
        'activityType': 'cross_country_skiing',
        'startedAt': now.toIso8601String(),
        'elapsedTime': 3600,
        'movingTime': 3550,
        'distance': 14.5,
        'averageHr': 141,
      }, 'own-athlete'),
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    s.storage.saveUserOverride(
      athleteId: 'own-athlete',
      override: const UserOverrideContext(forcedRestDay: true),
      recordedAtUtcUs: now.microsecondsSinceEpoch,
    );
    s.platform.setAppState(
      key: 'xc.pref.own-athlete.classic',
      value: '1',
      nowUtcUs: now.microsecondsSinceEpoch,
    );
    return s;
  }

  test(
    'Sicherung vom alten Gerät ersetzt das Archiv des neuen vollständig',
    () {
      final old = oldPhone('${dir.path}/old.db');
      addTearDown(old.db.dispose);
      final backup =
          '${dir.path}/${backupFileName(DateTime(2026, 11, 30, 9, 5))}';
      expect(backup, endsWith('XC-Ski-Coach-2026-11-30-0905.xcbackup'));

      final written = writeBackup('${dir.path}/old.db', backup);
      expect(written.profiles, ['Jan', 'Karina']);
      expect(written.sessions, 1);
      expect(written.bytes, greaterThan(0));
      // Eine einzige Datei, ohne WAL daneben.
      expect(File('$backup-wal').existsSync(), isFalse);
      expect(File('$backup.partial').existsSync(), isFalse);

      // Neues iPhone: frisch eingerichtetes, leeres Archiv, offen.
      final phone = Directory('${dir.path}/phone')..createSync();
      final live = '${phone.path}/$archiveFileName';
      initializeArchive(live, null);
      final fresh = CoachStore(GiuliaDatabase.open(live));
      expect(summarizeArchive(fresh.db).sessions, 0);

      final staged = stageImport(backup, phone.path);
      expect(staged.summary.sessions, 1);
      expect(staged.summary.lastSession, isNotNull);
      // Prüfen und Vorbereiten lassen das Archiv unberührt.
      expect(summarizeArchive(fresh.db).sessions, 0);

      commitImport(staged, live: fresh.db, livePath: live);
      expect(File(staged.path).existsSync(), isFalse);
      expect(File('$live-wal').existsSync(), isFalse);

      final restored = CoachStore(GiuliaDatabase.open(live));
      addTearDown(restored.db.dispose);
      expect(
        restored.athletes.map((a) => a.id),
        containsAll(privateProfiles.keys),
      );
      expect(
        restored.storage.loadNormalizedSessions('own-athlete'),
        hasLength(1),
      );
      expect(
        restored.storage.latestUserOverride('own-athlete')!.forcedRestDay,
        isTrue,
      );
      expect(restored.platform.appState('xc.pref.own-athlete.classic'), '1');

      // Der vorherige (leere) Stand liegt daneben und lässt sich zurückholen.
      final previous = '${phone.path}/$previousArchiveFileName';
      expect(File(previous).existsSync(), isTrue);
      final back = stageImport(previous, phone.path);
      expect(back.summary.sessions, 0);
      back.discard();
    },
  );

  test('Abgelehnte Dateien lassen das Archiv unverändert', () {
    final live = '${dir.path}/$archiveFileName';
    final s = oldPhone(live);
    addTearDown(s.db.dispose);

    final text = File('${dir.path}/notiz.xcbackup')
      ..writeAsStringSync('keine Datenbank');
    expect(
      () => stageImport(text.path, dir.path),
      throwsA(isA<BackupRejected>()),
    );

    final foreign = '${dir.path}/fremd.db';
    sqlite3.open(foreign)
      ..execute('CREATE TABLE x(a)')
      ..execute('PRAGMA user_version = 3')
      ..dispose();
    expect(
      () => stageImport(foreign, dir.path),
      throwsA(isA<BackupRejected>()),
    );

    final newer = '${dir.path}/neuer.db';
    writeBackup(live, newer);
    sqlite3.open(newer)
      ..execute('PRAGMA user_version = ${giuliaSchemaVersion + 1}')
      ..dispose();
    expect(
      () => stageImport(newer, dir.path),
      throwsA(
        isA<BackupRejected>().having(
          (e) => e.message,
          'message',
          contains('neueren App-Version'),
        ),
      ),
    );

    // Keine Arbeitskopie bleibt liegen, das Archiv ist unverändert.
    expect(
      dir.listSync().map((e) => e.path.split('/').last),
      isNot(contains(startsWith('xc-coach.import'))),
    );
    expect(s.storage.loadNormalizedSessions('own-athlete'), hasLength(1));
  });

  testWidgets(
    'Einstellungen öffnen «Daten sichern & übertragen» mit dem Gerätestand',
    (tester) async {
      final live = '${dir.path}/$archiveFileName';
      final s = tester.runAsync(() async => oldPhone(live));
      final store = (await s)!;
      addTearDown(store.db.dispose);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: CoachHome(
            store: store,
            archivePath: live,
            onReplace: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Einstellungen'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const ValueKey('settings-backup')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('settings-backup')));
      await tester.pumpAndSettle();
      expect(find.text('Daten sichern & übertragen'), findsWidgets);
      expect(
        find.textContaining('Jan, Karina · 1 Aufzeichnung'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('backup-export')), findsOneWidget);
      expect(find.byKey(const ValueKey('backup-import')), findsOneWidget);
      // Noch nie eingelesen: kein «vorheriger Stand».
      expect(find.byKey(const ValueKey('backup-previous')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
