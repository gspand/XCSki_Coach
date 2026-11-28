import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/external_data/strava/strava_activity.dart';

void main() {
  test('Strava start uses the UTC start_date, not the local wall time', () {
    final activity = StravaActivity.fromJson({
      'id': 1,
      'name': 'Summer ride',
      'sport_type': 'Ride',
      'start_date': '2026-08-30T15:13:52Z',
      'start_date_local': '2026-08-30T17:13:52Z',
      'moving_time': 4098,
    });

    expect(activity.startDateLocal.isUtc, isTrue);
    expect(activity.startDateLocal, DateTime.utc(2026, 8, 30, 15, 13, 52));
  });

  test('toJson round trip keeps the UTC instant', () {
    final original = StravaActivity.fromJson({
      'id': 2,
      'sport_type': 'Ride',
      'start_date': '2026-08-30T15:13:52Z',
      'start_date_local': '2026-08-30T17:13:52Z',
      'moving_time': 4098,
    });

    final restored = StravaActivity.fromJson(original.toJson());

    expect(restored.startDateLocal, DateTime.utc(2026, 8, 30, 15, 13, 52));
  });

  test('payload without start_date is rejected instead of guessed', () {
    expect(
      () => StravaActivity.fromJson({
        'id': 3,
        'sport_type': 'Ride',
        'start_date_local': '2026-08-30T17:13:52Z',
        'moving_time': 4098,
      }),
      throwsFormatException,
    );
  });
}
