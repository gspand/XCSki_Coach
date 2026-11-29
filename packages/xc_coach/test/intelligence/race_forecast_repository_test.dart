import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/schema.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/race_forecast/race_forecast_model.dart';
import 'package:xc_coach/intelligence/race_forecast/race_forecast_repository.dart';

// Software-Test der Speicherung (Migration v33, Ablage, Vorgängerwahl).
// Keine Aussage über die Prognosegüte.

void main() {
  late GiuliaDatabase db;
  late RaceForecastRepository repo;
  const athleteId = 'ath_f';
  final nowUs = DateTime.utc(2026, 12, 2).microsecondsSinceEpoch;

  setUp(() {
    db = GiuliaDatabase.inMemory();
    db.raw.execute(
      "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_f', 'Forecast', 'club', ?, ?)",
      [nowUs, nowUs],
    );
    db.raw.execute(
      "INSERT INTO athlete(id, organization_id, name, created_at_utc_us, updated_at_utc_us) VALUES (?, 'org_f', 'Forecast Athlete', ?, ?)",
      [athleteId, nowUs, nowUs],
    );
    repo = RaceForecastRepository(db);
  });

  tearDown(() => db.raw.dispose());

  RaceForecastSnapshot compute(CalendarDay day, {RaceForecastSnapshot? prev}) =>
      computeRaceForecast(
        today: day,
        previous: prev,
        input: ForecastInput(
          basis: ForecastBasis(
            key: 'garmin-activity-1',
            day: CalendarDay(2026, 12, 1),
            distanceKm: 25,
            seconds: 3600,
          ),
          targetDistanceKm: 50,
          formFactor: 1.0,
          tsb: -12,
        ),
      );

  test('Migration legt race_forecast_snapshot an und Version ist aktuell', () {
    final v = db.raw.select('PRAGMA user_version').first.values.first! as int;
    expect(v, giuliaSchemaVersion);
    final t = db.raw.select(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='race_forecast_snapshot'",
    );
    expect(t, hasLength(1));
  });

  test('speichert und lädt einen Tageswert vollständig', () {
    final s = compute(CalendarDay(2026, 12, 2));
    repo.save(athleteId: athleteId, snapshot: s, nowUtcUs: nowUs);

    final back = repo.history(athleteId);
    expect(back, hasLength(1));
    final b = back.single;
    expect(b.centralSeconds, s.centralSeconds);
    expect(b.lowSeconds, s.lowSeconds);
    expect(b.highSeconds, s.highSeconds);
    expect(b.signature, s.signature);
    expect(b.basis.key, 'garmin-activity-1');
    expect(b.fatigueTsb, -12);
    expect(b.reasoning, s.reasoning);
  });

  test('latestBefore liefert den Vortag als Vorgänger', () {
    final d1 = compute(CalendarDay(2026, 12, 2));
    repo.save(athleteId: athleteId, snapshot: d1, nowUtcUs: nowUs);
    final d2 = compute(
      CalendarDay(2026, 12, 3),
      prev: repo.latestBefore(athleteId, CalendarDay(2026, 12, 3)),
    );
    repo.save(athleteId: athleteId, snapshot: d2, nowUtcUs: nowUs);

    final prev = repo.latestBefore(athleteId, CalendarDay(2026, 12, 4));
    expect(prev?.day, CalendarDay(2026, 12, 3));
    expect(repo.latestBefore(athleteId, CalendarDay(2026, 12, 2)), isNull);
  });

  test(
    'zweiter Lauf am selben Tag ersetzt die Zeile statt sie zu duplizieren',
    () {
      final s = compute(CalendarDay(2026, 12, 2));
      repo.save(athleteId: athleteId, snapshot: s, nowUtcUs: nowUs);
      repo.save(athleteId: athleteId, snapshot: s, nowUtcUs: nowUs + 1);
      expect(repo.history(athleteId), hasLength(1));
    },
  );
}
