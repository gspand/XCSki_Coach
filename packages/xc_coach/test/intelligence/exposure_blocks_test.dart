// XC-GATE-2: eine Einheit ist ein Trainingsblock, keine Aufzeichnung. Jans
// Ercolina-Historie hatte 117 Aufzeichnungen in 28 Tagen (Intervalle,
// Neustarts); der Coach zählte sie als 117 Einheiten.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/xc_athlete_state_builder.dart';

void main() {
  test('Aufzeichnungen eines Blocks zählen als eine Einheit', () {
    final asOf = DateTime.utc(2026, 11, 30, 12);
    final sessions = <NormalizedSession>[
      // Zehn Tage, je vier Intervalle à 8 min mit 3 min Pause.
      for (var d = 1; d <= 10; d++)
        for (var k = 0; k < 4; k++)
          NormalizedSession(
            id: 'e$d-$k',
            athleteId: 'a',
            source: NormalizedSessionSource.ercolina,
            sourceId: 'e$d-$k',
            startedAtUtcUs: asOf
                .subtract(Duration(days: d, hours: 2))
                .add(Duration(minutes: k * 11))
                .microsecondsSinceEpoch,
            durationSeconds: 480,
            movingTimeSeconds: 480,
            modality: XcModality.ercolinaDoublePoling,
            isIndoor: true,
            title: 'Intervall',
          ),
    ];
    final state = const XCAthleteStateBuilder().buildState(
      athleteId: 'a',
      asOf: asOf,
      sessions: sessions,
    );
    final e = state.skiExposure.exposureOf(XcModality.ercolinaDoublePoling);
    expect(e.sessionCount28d, 10);
    expect(e.sessionCount90d, 10);
    expect(e.longestMinutes90d, 32);
    expect(e.durationSeconds28d, 40 * 480);
  });
}
