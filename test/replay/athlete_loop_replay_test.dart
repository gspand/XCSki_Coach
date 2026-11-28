/// Realdaten-Replay des Regelkreises auf einer geprüften Datenbankkopie.
///
/// Läuft nur, wenn `XC_REPLAY_DB` auf eine Kopie zeigt. Die Kopie wird
/// beschrieben (Prognose-Snapshots, Entscheidungen), daher niemals die
/// Produktionsdatei oder eine Sicherung angeben.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/athlete_capacity_state.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/device_vo2_reader.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/race_forecast_service.dart';

const _athlete = 'own-athlete';

void main() {
  final replayPath = Platform.environment['XC_REPLAY_DB'];

  test(
    'Replay: Zustand, Prognose und Entscheidung vor und nach einer Einheit',
    () {
      final db = GiuliaDatabase.open(replayPath!);
      final store = CoachStore(db);
      try {
        // Freitag 27.11.2026, 07:00 bzw. 20:00 Wiener Zeit (CET = UTC+1).
        // Dazwischen liegt die Garmin-Radeinheit 14:19–15:20.
        final before = DateTime.utc(2026, 11, 27, 6, 0);
        final after = DateTime.utc(2026, 11, 27, 19, 0);

        final snapshots =
            <
              String,
              ({
                AthleteCapacityState capacity,
                String needs,
                String decision,
                String forecast,
              })
            >{};
        for (final entry in {'vorher': before, 'nachher': after}.entries) {
          // Wie nach neuen Daten in der App: Tagesmerkliste verwerfen.
          store.today.invalidate(_athlete);
          final today = store.today.of(_athlete, now: entry.value);
          final capacity = AthleteCapacityState.from(
            today.state,
            deviceVo2: readDeviceVo2Observations(
              db,
              athleteId: _athlete,
              asOf: entry.value,
            ),
          );
          final forecast = RaceForecastService.refresh(
            store,
            _athlete,
            distanceKm: 50,
            targetSeconds: 8100,
            now: entry.value,
          );
          final decision = today.decision;
          final cov = today.state.dataCoverage;
          final load = today.state.trainingLoad;
          // ignore: avoid_print
          print(
            '  [${entry.key}] 28 d: Training ${cov.observedTrainingDays28d}, '
            'Uhr-trainingsfrei ${cov.deviceObservedRestDays28d}, '
            'bestätigt frei ${cov.confirmedRestDays28d}, '
            'unbekannt ${cov.unknownDays28d}, '
            'Last geschätzt ${cov.imputedLoadDays28d}, '
            'Last fehlt ${cov.unmeasuredTrainingDays28d}, '
            'TRIMP/min ${load.trimpPerMinuteReference}',
          );
          final b = load.latestBanisterState;
          // ignore: avoid_print
          print(
            '  [${entry.key}] TRIMP akut ${b?.acuteLoad.toStringAsFixed(1)}, '
            'chronisch ${b?.chronicLoad.toStringAsFixed(1)}',
          );
          for (final r in decision.rejectedAlternatives) {
            // ignore: avoid_print
            print(
              '  [${entry.key}] abgelehnt ${r.workoutTitle} '
              '(${r.rejectionStage.name}): ${r.reason}',
            );
          }
          for (final l in decision.dataLimitations) {
            // ignore: avoid_print
            print('  [${entry.key}] Datengrenze: $l');
          }
          snapshots[entry.key] = (
            capacity: capacity,
            needs: today.needs.developmentNeeds
                .map((n) => '${n.type.name}(p=${n.priority})')
                .join(', '),
            decision:
                'aktion=${decision.actionType.name}, '
                'primär=${decision.primaryNeed?.type.name}, '
                'grund=${decision.coachingReason}',
            forecast: forecast == null
                ? 'keine Prognose'
                : 'zentral=${forecast.centralSeconds}s '
                      '(${forecast.lowSeconds}–${forecast.highSeconds}s), '
                      'Status=${forecast.status.name}, '
                      'Formfaktor=${forecast.formFactor.toStringAsFixed(4)}',
          );
        }

        for (final entry in snapshots.entries) {
          final s = entry.value;
          // ignore: avoid_print
          print('=== ${entry.key} ===');
          // ignore: avoid_print
          print('Abdeckung 28 d: ${s.capacity.coverageRatio28d}');
          for (final c in s.capacity.components.values) {
            // ignore: avoid_print
            print(
              '  ${c.key}: ${c.kind.name} '
              '${c.value ?? '-'} ${c.unit ?? ''} — ${c.reason}',
            );
          }
          for (final l in s.capacity.limiters()) {
            // ignore: avoid_print
            print('  Limiter ${l.key} [${l.confidence.name}]: ${l.reason}');
          }
          // ignore: avoid_print
          print('  Bedarf: ${s.needs}');
          // ignore: avoid_print
          print('  Entscheidung: ${s.decision}');
          // ignore: avoid_print
          print('  Prognose: ${s.forecast}');
        }

        final vo2 = snapshots['nachher']!.capacity['vo2max']!;
        expect(
          vo2.kind,
          isNot(CapacityKind.measured),
          reason: 'Geräte-VO₂max darf nie als Messung gelten',
        );
        expect(
          snapshots['nachher']!.capacity['skiThreshold']!.kind,
          CapacityKind.unknown,
          reason: 'Ski-Schwelle ist ohne Ski-Messung unbekannt',
        );
      } finally {
        db.dispose();
      }
    },
    skip: replayPath == null || replayPath.isEmpty
        ? 'XC_REPLAY_DB nicht gesetzt'
        : false,
  );
}
