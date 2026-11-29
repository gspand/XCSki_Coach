import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_connect_screen.dart';
import 'package:xc_ski_coach/garmin_personal.dart';

void main() {
  testWidgets('Garmin has one way in: connect once, nothing else to set up', (
    tester,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(store.db.dispose);
    final athlete = store.athletes.first;
    await tester.pumpWidget(
      MaterialApp(
        home: GarminConnectScreen(
          archive: GarminArchive(store, athlete.id),
          name: athlete.name,
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('Mit Garmin verbinden'), findsOneWidget);
    expect(find.textContaining('alle bisherigen Trainings'), findsOneWidget);
    for (final gone in [
      'Mit Garmin anmelden',
      'Gesamte Garmin-Historie',
      'Export-ZIP importieren',
      'Optionaler Direktabruf',
      'Alles abrufen / fortsetzen',
    ]) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    // Not connected yet: no separate history sign-in is offered.
    expect(find.text('Bisherige Trainings laden'), findsNothing);
  });
}
