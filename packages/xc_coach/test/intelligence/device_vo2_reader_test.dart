import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/device_vo2_reader.dart';

void _put(GiuliaDatabase db, String day, Object? value) {
  db.raw.execute(
    'INSERT INTO app_state (key, value, updated_at_utc_us) VALUES (?, ?, 0)',
    ['xc.personal.own-athlete.day.$day.vo2', jsonEncode(value)],
  );
}

Map<String, Object?> _vo2(double running, double cycling) => {
  'generic': {'vo2MaxPreciseValue': running},
  'cycling': {'vo2MaxPreciseValue': cycling},
};

void main() {
  test('liest Laufwert, ignoriert Radwert und Zukunftswerte', () {
    final db = GiuliaDatabase.inMemory();
    try {
      _put(db, '2026-11-20', [_vo2(55.2, 56.0)]);
      _put(db, '2026-12-01', [_vo2(60.0, 60.0)]);
      _put(db, '2026-11-25', [
        {'cycling': {}},
      ]);

      final list = readDeviceVo2Observations(
        db,
        athleteId: 'own-athlete',
        asOf: DateTime.utc(2026, 11, 26),
      );

      expect(list, hasLength(1));
      expect(list.single.value, 55.2);
      expect(list.single.date, DateTime.utc(2026, 11, 20));
      expect(list.single.source, 'garmin');
    } finally {
      db.dispose();
    }
  });
}
