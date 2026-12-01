// The strength rule and the season arc share the start of the specific phase.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/intensity_model.dart';
import 'package:xc_coach/training/active_recovery_planner.dart';

void main() {
  test('Kraft 1× ab dem Beginn der wettkampfspezifischen Phase', () {
    expect(specificPhaseDays, IntensityModel.raceApproachDays);
  });
}
