import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/intelligence/athlete_profile/athlete_profile.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/athlete_capacity_state.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/race_forecast_service.dart';

// Software-Test: Athlet ohne Historie, ohne Garmin, ohne Laktattest.
// Prüft nur, dass nichts geraten wird. Keine Aussage über Prognosegüte.

const _newAthlete = 'ath_newcomer';

void main() {
  late GiuliaDatabase db;
  late CoachStore store;
  final now = DateTime.utc(2026, 11, 28, 8, 0);

  setUp(() {
    db = GiuliaDatabase.inMemory();
    final us = now.microsecondsSinceEpoch;
    db.raw.execute(
      "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_n', 'Neu', 'club', ?, ?)",
      [us, us],
    );
    db.raw.execute(
      "INSERT INTO athlete(id, organization_id, name, created_at_utc_us, updated_at_utc_us) VALUES (?, 'org_n', 'Neuer Athlet', ?, ?)",
      [_newAthlete, us, us],
    );
    store = CoachStore(db);
  });

  tearDown(() => db.raw.dispose());

  test('Profil ohne Angaben meldet alle Lücken, ohne Werte zu erfinden', () {
    final p = AthleteProfileRepository(db).load(_newAthlete);
    expect(p.isComplete, isFalse);
    expect(p.weeklyHoursMax, isNull);
    expect(p.missingFields, isNotEmpty);
  });

  test('Ohne Historie bleibt der Zustand unbekannt statt geschätzt', () {
    final today = store.today.of(_newAthlete, now: now);
    final capacity = AthleteCapacityState.from(today.state);
    for (final entry in capacity.components.entries) {
      expect(
        entry.value.kind,
        isNot(CapacityKind.measured),
        reason: '${entry.key} darf ohne Daten nicht als gemessen gelten',
      );
    }
    expect(capacity['vo2max']!.value, isNull);
    expect(capacity['acuteChronicRatio']!.value, isNull);
    expect(capacity['lt2']!.value, isNull);
  });

  test('Ohne Daten gibt es keine Prognose mit Scheingenauigkeit', () {
    final forecast = RaceForecastService.refresh(
      store,
      _newAthlete,
      distanceKm: 50,
      targetSeconds: 8100,
      now: now,
    );
    expect(forecast, isNull);
  });

  test('Der Tagesentscheid läuft ohne Absturz durch', () {
    final today = store.today.of(_newAthlete, now: now);
    expect(today.decision, isNotNull);
  });
}
