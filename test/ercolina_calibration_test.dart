import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/ercolina_calibration.dart';
import 'package:xc_coach/app/training_profiles.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/session_repository.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/training_targets.dart';

/// XC-ERCOLINA-KALIB-1: absolute Ercolina watts only from calibrated
/// firmware, for every Ercolina, decided by the firmware in each session.
void main() {
  const athlete = 'athlete-test';
  final now = DateTime.utc(2026, 12, 1, 12);
  final nowUs = now.microsecondsSinceEpoch;

  CoachStore store() =>
      CoachStore(GiuliaDatabase.inMemory())
        ..createProfiles(profiles: {athlete: 'Test'});

  /// A 25-minute session at constant [watt] (2-s strokes).
  void session(
    CoachStore s,
    String id, {
    required String? firmware,
    required double watt,
    int daysAgo = 3,
  }) {
    final start = nowUs - Duration(days: daysAgo).inMicroseconds;
    s.db.raw.execute(
      '''INSERT INTO session(id, organization_id, athlete_id,
           started_at_utc_us, ended_at_utc_us, movement_type,
           algorithm_version, processing_config_json, updated_at_utc_us,
           sensor_snapshot_json)
         VALUES (?, ?, ?, ?, ?, 'ercolina_double_poling', 'v1', '{}', ?, ?)''',
      [
        id,
        organization,
        athlete,
        start,
        start + const Duration(minutes: 25).inMicroseconds,
        start,
        firmware == null ? '{}' : '{"firmware_version":"$firmware"}',
      ],
    );
    for (var i = 0; i < 750; i++) {
      final t = start + i * 2000000;
      s.db.raw.execute(
        '''INSERT INTO stroke(id, session_id, ordinal, start_us, end_us,
             recovery_us, work_j, impulse_ns, mean_power_w, peak_power_w,
             peak_force_n, left_work_j, right_work_j, quality,
             algorithm_version)
           VALUES (?, ?, ?, ?, ?, 1300000, ?, 80, ?, ?, 300, ?, ?, 'good',
                   'v1')''',
        ['$id-$i', id, i, t, t + 700000, watt * 2, watt, watt * 2, watt, watt],
      );
    }
  }

  group('ercolinaPowerCalibrated', () {
    test('from $ercolinaCalibratedSinceFirmware on, build suffix ignored', () {
      expect(ercolinaPowerCalibrated('0.23.41'), isTrue);
      expect(ercolinaPowerCalibrated('0.23.43+0'), isTrue);
      expect(ercolinaPowerCalibrated('0.24.0'), isTrue);
      expect(ercolinaPowerCalibrated('1.0.0'), isTrue);
      expect(ercolinaPowerCalibrated('0.23.40'), isFalse);
      expect(ercolinaPowerCalibrated('0.22.46+0'), isFalse);
      expect(ercolinaPowerCalibrated('0.9.0'), isFalse);
      expect(ercolinaPowerCalibrated(null), isFalse);
      expect(ercolinaPowerCalibrated('unbekannt'), isFalse);
    });
  });

  test('the session summary carries the firmware of its sensor snapshot', () {
    final s = store();
    session(s, 'cal', firmware: '0.23.44', watt: 80);
    final sessions = SessionRepository(s.db);
    expect(sessions.sessionById('cal')?.firmwareVersion, '0.23.44');
    expect(
      sessions.sessionsOfAthlete(athlete).single.firmwareVersion,
      '0.23.44',
    );
  });

  test(
    'threshold only from calibrated sessions, a stronger old one is ignored',
    () {
      final s = store();
      session(s, 'old', firmware: '0.23.27', watt: 120);
      session(s, 'cal', firmware: '0.23.41', watt: 80);
      session(s, 'none', firmware: null, watt: 150);
      final estimate = TrainingProfiles(
        platform: s.platform,
        sessions: SessionRepository(s.db),
      ).refreshEstimate(athlete, nowUtcUs: nowUs);
      expect(estimate?.sessionId, 'cal');
      expect(estimate!.watt, closeTo(80 * 0.95, 1));
    },
  );

  test('without a calibrated session there is no threshold and no watts', () {
    final s = store();
    session(s, 'old', firmware: '0.23.35', watt: 120);
    final estimate = TrainingProfiles(
      platform: s.platform,
      sessions: SessionRepository(s.db),
    ).refreshEstimate(athlete, nowUtcUs: nowUs);
    expect(estimate, isNull);
    expect(
      IntensityReferences.load(s, athlete, now: now).ercolinaThreshold,
      isNull,
    );
  });

  test('a stored threshold from uncalibrated firmware is not used', () {
    final s = store();
    session(s, 'old', firmware: '0.23.27', watt: 120);
    s.platform.setAppState(
      key: profileEstimateStateKey(athlete),
      value: const PerformanceEstimate(
        watt: 114,
        bestWatt: 120,
        window: Duration(minutes: 20),
        sessionId: 'old',
        sessionStartedAtUtcUs: 0,
      ).encode(),
      nowUtcUs: nowUs,
    );
    expect(
      IntensityReferences.load(s, athlete, now: now).ercolinaThreshold,
      isNull,
    );

    session(s, 'cal', firmware: '0.23.45', watt: 80);
    TrainingProfiles(
      platform: s.platform,
      sessions: SessionRepository(s.db),
    ).refreshEstimate(athlete, nowUtcUs: nowUs);
    expect(
      IntensityReferences.load(s, athlete, now: now).ercolinaThreshold,
      closeTo(76, 1),
    );
  });
}
