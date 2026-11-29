import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/garmin_push.dart';
import 'package:xc_ski_coach/health_trend.dart';

void main() {
  test(
    'push health reaches daily dashboard, preserves raw series and isolates cycle consent',
    () {
      final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
      addTearDown(store.db.dispose);
      final archive = GarminArchive(store, 'karina-puercher');
      final day = CalendarDay.parse('2026-11-26');
      void receive(String kind, String type, GarminJson data) {
        storeGarminPush(archive, {
          'kind': kind,
          'type': type,
          'data': {'calendarDate': day.key, ...data},
        });
      }

      receive('health', 'sleeps', {
        'summaryId': 'first',
        'durationInSeconds': 26700,
      });
      receive('health', 'hrv', {'summaryId': 'night', 'lastNightAvg': 58});
      receive('health', 'epochs', {'summaryId': 'a'});
      receive('health', 'epochs', {'summaryId': 'b'});
      final cycle = {'summaryId': 'c', 'dayInCycle': 8};
      receive('cycle', 'mct', cycle);
      expect(HealthMeasure.sleep.series(archive, day).last, 26700);
      expect(HealthMeasure.hrv.series(archive, day).last, 58);
      expect(
        archive
            .series(day.key)
            .where((s) => s.startsWith('connectPush.epochs')),
        hasLength(2),
      );
      expect(HealthMeasure.cycle.series(archive, day).last, isNull);
      archive.setCycle(true);
      receive('cycle', 'mct', cycle);
      expect(HealthMeasure.cycle.series(archive, day).last, 8);
      final other = GarminArchive(store, 'own-athlete');
      expect(other.dates(), isEmpty);
      archive.setCycle(false);
      expect(
        archive.series(day.key).where((s) => s.startsWith('cycle')),
        isEmpty,
      );
      expect(HealthMeasure.hrv.series(archive, day).last, 58);
    },
  );

  test('every pushed Garmin field reaches a measure; the most complete '
      'interim summary of a day wins', () {
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(store.db.dispose);
    final archive = GarminArchive(store, 'own-athlete');
    final day = CalendarDay.parse('2026-11-26');
    void daily(String id, int covered, int steps) => storeGarminPush(archive, {
      'kind': 'health',
      'type': 'dailies',
      'data': {
        'summaryId': id,
        'calendarDate': day.key,
        'durationInSeconds': covered,
        'steps': steps,
        'activeKilocalories': 812,
        'floorsClimbed': 9,
        'moderateIntensityDurationInSeconds': 1200,
        'vigorousIntensityDurationInSeconds': 600,
        'minHeartRateInBeatsPerMinute': 39,
        'maxHeartRateInBeatsPerMinute': 171,
        'bodyBatteryChargedValue': 64,
      },
    });
    daily('late', 86400, 14210);
    daily('early', 47100, 6300);
    storeGarminPush(archive, {
      'kind': 'health',
      'type': 'sleeps',
      'data': {
        'summaryId': 's',
        'calendarDate': day.key,
        'durationInSeconds': 31500,
        'deepSleepDurationInSeconds': 5400,
        'remSleepInSeconds': 6600,
        'overallSleepScore': {'value': 84},
        'timeOffsetSleepRespiration': {'0': 14.0, '60': 16.0},
        'timeOffsetSleepSpo2': {'0': 95, '60': 97},
      },
    });
    storeGarminPush(archive, {
      'kind': 'health',
      'type': 'userMetrics',
      'data': {
        'summaryId': 'u',
        'calendarDate': day.key,
        'fitnessAge': 31,
        'vo2Max': 58.0,
      },
    });
    double? last(HealthMeasure m) => m.series(archive, day).last;
    expect(last(HealthMeasure.steps), 14210);
    expect(HealthMeasure.steps.show(14210), '14.210');
    expect(last(HealthMeasure.activeCalories), 812);
    expect(last(HealthMeasure.floors), 9);
    expect(last(HealthMeasure.intensity), 40);
    expect(last(HealthMeasure.minPulse), 39);
    expect(last(HealthMeasure.maxPulse), 171);
    expect(last(HealthMeasure.batteryCharged), 64);
    expect(last(HealthMeasure.sleep), 31500);
    expect(last(HealthMeasure.sleepScore), 84);
    expect(last(HealthMeasure.deepSleep), 5400);
    expect(last(HealthMeasure.remSleep), 6600);
    expect(last(HealthMeasure.respiration), 15);
    expect(last(HealthMeasure.oxygen), 96);
    expect(last(HealthMeasure.fitnessAge), 31);
    expect(last(HealthMeasure.vo2), 58);
    final month = HealthMeasure.steps.series(archive, day, days: 30);
    expect(month, hasLength(30));
    expect(month.whereType<double>(), [14210]);
    expect(
      HealthMeasure.steps.series(GarminArchive(store, 'karina-puercher'), day),
      everyElement(isNull),
    );
  });

  test('cycle data is neither shown nor stored for a male profile', () {
    final store = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(store.db.dispose);
    store.db.raw.execute("UPDATE athlete SET sex = 'm' WHERE id = ?", [
      'own-athlete',
    ]);
    final jan = GarminArchive(store, 'own-athlete')..setCycle(true);
    expect(jan.cycleApplies, isFalse);
    expect(jan.cycleEnabled, isFalse);
    storeGarminPush(jan, {
      'kind': 'cycle',
      'type': 'mct',
      'data': {'summaryId': 'c', 'calendarDate': '2026-11-26', 'dayInCycle': 3},
    });
    expect(jan.dates(), isEmpty);
    final karina = GarminArchive(store, 'karina-puercher')..setCycle(true);
    expect(karina.cycleEnabled, isTrue);
  });
}
