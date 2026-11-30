import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_ski_coach/archive_backup.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/main.dart' show CoachHome;

// XC-KONTO-1: die Seite in den Einstellungen, am iPhone-Format.

void main() {
  setUp(() {
    // Leerer Schlüsselbund: nicht angemeldet.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async => null,
        );
  });

  testWidgets('Einstellungen › Konto & Abgleich zeigt die Anmeldung', (
    tester,
  ) async {
    final tmp = Directory.systemTemp.createTempSync('xc-konto-ui-');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final live = '${tmp.path}/$archiveFileName';
    final store = (await tester.runAsync(() async {
      initializeArchive(live, null);
      return CoachStore(GiuliaDatabase.open(live));
    }))!;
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
    final tile = find.byKey(const ValueKey('settings-account'));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    expect(find.text('Plan und Daten auf jedem Gerät gleich'), findsOneWidget);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('Konto & Abgleich'), findsWidgets);
    expect(find.byKey(const ValueKey('account-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('account-password')), findsOneWidget);
    expect(find.byKey(const ValueKey('account-apple')), findsOneWidget);
    expect(find.byKey(const ValueKey('account-google')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('account-toggle')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, 'Konto anlegen'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
