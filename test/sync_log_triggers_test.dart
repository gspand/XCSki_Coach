import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/sync_log.dart';

// Trigger einer älteren App-Fassung werden beim Installieren ersetzt, sonst
// gälte ihr alter Besitzer-Ausdruck weiter (z. B. Gurtliste mit Karina).

void main() {
  test('veraltete Trigger werden ersetzt, aktuelle bleiben', () {
    final dir = Directory.systemTemp.createTempSync('sync-log-triggers');
    addTearDown(() => dir.deleteSync(recursive: true));
    final store = CoachStore(GiuliaDatabase.open('${dir.path}/xc.db'))
      ..createProfiles();
    addTearDown(store.db.dispose);
    final db = store.db.raw;
    final log = SyncLog(db)..install();
    String sql(String name) =>
        db.select("SELECT sql FROM sqlite_master WHERE name = ?", [
              name,
            ]).single['sql']
            as String;
    final name =
        db
                .select(
                  "SELECT name FROM sqlite_master WHERE type = 'trigger' "
                  "AND tbl_name = 'app_state' AND name LIKE '%i_app_state'",
                )
                .single['name']
            as String;
    final current = sql(name);
    // Wie eine ältere Fassung: zeichnet alles als geteilt auf.
    db.execute('DROP TRIGGER "$name"');
    db.execute(
      'CREATE TRIGGER "$name" AFTER INSERT ON app_state BEGIN '
      "INSERT OR REPLACE INTO xc_sync_change(tbl, pk, stamp, owner) "
      "VALUES ('app_state', json_array(NEW.key), 0, ''); END",
    );
    log.install();
    expect(sql(name), current);
    store.platform.setAppState(
      key: 'heart_rate.saved_straps',
      value: 'B\tHRM200\tkarina-puercher',
      nowUtcUs: 1,
    );
    final owner = db.select(
      "SELECT owner FROM xc_sync_change WHERE pk = json_array('heart_rate.saved_straps')",
    );
    expect(owner.single['owner'], '?');
  });
}
