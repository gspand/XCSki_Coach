import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:xc_ski_coach/sync_log.dart';

// Unveränderliche Tabellen (z. B. coach_decision, athlete_state_snapshot)
// verbieten UPDATE/DELETE per RAISE. Ein Abgleich, der eine schon vorhandene
// Zeile noch einmal bringt, darf daran nicht scheitern (Fehler 1811).

Database _db() {
  final db = sqlite3.openInMemory();
  db.execute('''
CREATE TABLE athlete (id TEXT PRIMARY KEY);
CREATE TABLE fixed (id TEXT PRIMARY KEY, athlete_id TEXT NOT NULL, v TEXT);
CREATE TRIGGER fixed_no_update BEFORE UPDATE ON fixed
BEGIN SELECT RAISE(ABORT, 'unveraenderlich'); END;
CREATE TRIGGER fixed_no_delete BEFORE DELETE ON fixed
BEGIN SELECT RAISE(ABORT, 'unveraenderlich'); END;
INSERT INTO athlete VALUES ('own-athlete');
INSERT INTO fixed VALUES ('a', 'own-athlete', 'x');
''');
  return db;
}

void main() {
  test('vorhandene unveränderliche Zeile wird übersprungen', () {
    final db = _db();
    addTearDown(db.dispose);
    final log = SyncLog(db)..install();
    log.apply(const [
      SyncRecord(
        'fixed',
        ['a'],
        {'id': 'a', 'athlete_id': 'own-athlete', 'v': 'x'},
      ),
      SyncRecord(
        'fixed',
        ['b'],
        {'id': 'b', 'athlete_id': 'own-athlete', 'v': 'y'},
      ),
      SyncRecord('fixed', ['a'], null),
    ]);
    expect(db.select('SELECT id FROM fixed ORDER BY id').map((r) => r['id']), [
      'a',
      'b',
    ]);
  });

  test('Profil vom Konto übernehmen behält unveränderliche Zeilen', () async {
    final db = _db();
    addTearDown(db.dispose);
    final log = SyncLog(db)..install();
    final lines = Stream.fromIterable([
      '{}',
      '{"t":"fixed","k":["a"],"r":{"id":"a","athlete_id":"own-athlete","v":"x"}}',
      '{"t":"fixed","k":["c"],"r":{"id":"c","athlete_id":"own-athlete","v":"z"}}',
    ]);
    await log.replaceProfile('own-athlete', lines);
    expect(db.select('SELECT id FROM fixed ORDER BY id').map((r) => r['id']), [
      'a',
      'c',
    ]);
  });
}
