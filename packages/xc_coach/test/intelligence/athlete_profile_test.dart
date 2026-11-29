import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/schema.dart';
import 'package:xc_coach/intelligence/athlete_profile/athlete_profile.dart';

// Software-Test des Athletenprofils (Migration v34, Isolation je Athlet).
// Keine Aussage über Trainingswirkung.

void main() {
  late GiuliaDatabase db;
  late AthleteProfileRepository repo;
  final nowUs = DateTime.utc(2026, 12, 2).microsecondsSinceEpoch;

  setUp(() {
    db = GiuliaDatabase.inMemory();
    db.raw.execute(
      "INSERT INTO organization(id, name, kind, created_at_utc_us, updated_at_utc_us) VALUES ('org_p', 'Profile', 'club', ?, ?)",
      [nowUs, nowUs],
    );
    for (final id in ['ath_a', 'ath_b']) {
      db.raw.execute(
        "INSERT INTO athlete(id, organization_id, name, created_at_utc_us, updated_at_utc_us) VALUES (?, 'org_p', ?, ?, ?)",
        [id, id, nowUs, nowUs],
      );
    }
    repo = AthleteProfileRepository(db);
  });

  tearDown(() => db.raw.dispose());

  test('Migration v34 legt athlete_profile an', () {
    final v = db.raw.select('PRAGMA user_version').first.values.first! as int;
    expect(v, giuliaSchemaVersion);
  });

  test(
    'Athlet ohne Eintrag hat ein leeres Profil mit vollständigen Lücken',
    () {
      final p = repo.load('ath_a');
      expect(p.weeklyHoursMax, isNull);
      expect(p.sports, isEmpty);
      expect(p.isComplete, isFalse);
      expect(p.missingFields, [
        'weeklyHoursMax',
        'sports',
        'trainingYears',
        'devices',
      ]);
    },
  );

  test('Speichern und Laden ist je Athlet isoliert', () {
    repo.save(
      const AthleteProfile(
        athleteId: 'ath_a',
        trainingYears: 3,
        sports: ['skating'],
        weeklyHoursMax: 10,
        devices: ['garmin'],
      ),
      nowUtcUs: nowUs,
    );
    final a = repo.load('ath_a');
    final b = repo.load('ath_b');
    expect(a.sports, ['skating']);
    expect(a.weeklyHoursMax, 10);
    expect(a.isComplete, isTrue);
    expect(b.sports, isEmpty);
    expect(b.weeklyHoursMax, isNull);
  });

  test('Erneutes Speichern aktualisiert statt zu duplizieren', () {
    repo.save(
      const AthleteProfile(athleteId: 'ath_a', weeklyHoursMax: 8),
      nowUtcUs: nowUs,
    );
    repo.save(
      const AthleteProfile(athleteId: 'ath_a', weeklyHoursMax: 9),
      nowUtcUs: nowUs + 1,
    );
    expect(repo.load('ath_a').weeklyHoursMax, 9);
    final n = db.raw.select(
      "SELECT COUNT(*) AS n FROM athlete_profile WHERE athlete_id='ath_a'",
    );
    expect(n.first['n'], 1);
  });

  test('Ungültige Stunden werden von der Datenbank abgelehnt', () {
    expect(
      () => repo.save(
        const AthleteProfile(athleteId: 'ath_a', weeklyHoursMax: -1),
        nowUtcUs: nowUs,
      ),
      throwsA(anything),
    );
  });
}
