import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session_adapters.dart';
import 'package:xc_coach/domain/xc_modality.dart';

void main() {
  test('Garmin activity type keys map to the right sport', () {
    XcModality of(String sport, [String title = '']) =>
        EvidenceBasedModalityClassifier.classify(
          sport: sport,
          title: title,
        ).modality;
    expect(of('road_biking'), XcModality.cycling);
    expect(of('virtual_ride'), XcModality.cycling);
    expect(of('mountain_biking'), XcModality.cycling);
    expect(of('indoor_cycling'), XcModality.cycling);
    expect(of('skate_skiing_ws'), XcModality.skiSkating);
    expect(
      of('cross_country_skiing_ws', 'Preitenegg XC Ski'),
      XcModality.skiNordicUnknown,
    );
    expect(of('hiking'), XcModality.running);
    expect(of('lap_swimming'), XcModality.other);
    expect(of('backcountry_skiing'), XcModality.other);
    expect(of('inline_skating', 'Inline Skating'), XcModality.other);
    expect(of('yoga'), XcModality.unknown);
  });
}
