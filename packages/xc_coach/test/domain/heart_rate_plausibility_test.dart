import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';

void main() {
  test('Histogramm: Sekunden über 220 bpm zählen in keiner Zone', () {
    final zones = heartRateZonesFromStreamFeatures({
      heartRateSecondsByBpmKey: {'120': 600, '254': 300},
    }, maxHeartRateBpm: 196);
    expect(zones.values.fold<int>(0, (a, b) => a + b), 600);
    expect(zones['z5'], isNull);
  });
}
