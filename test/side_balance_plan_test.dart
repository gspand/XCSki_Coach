import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/side_balance.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/workout_selection/ercolina_focus.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _a = 'own-athlete';
const _b = 'karina-puercher';

void main() {
  final now = DateTime(2026, 11, 29, 20);

  CoachStore store() {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    addTearDown(s.db.dispose);
    return s;
  }

  /// Synthetic Ercolina sessions every other day; [right]: work per stroke of
  /// the right side in J, the left side does 30 J.
  void history(CoachStore s, String athlete, {double? right}) {
    for (var d = 1; d <= 28; d += 2) {
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: '$athlete-e$d',
          athleteId: athlete,
          source: NormalizedSessionSource.ercolina,
          sourceId: 'e$d',
          startedAtUtcUs: now
              .subtract(Duration(days: d))
              .toUtc()
              .microsecondsSinceEpoch,
          durationSeconds: 3000,
          movingTimeSeconds: 3000,
          modality: XcModality.ercolinaDoublePoling,
          isIndoor: true,
          title: 'Ercolina',
          dataQuality: const SessionDataQuality(
            confidence: 1,
            calibrationConfidence: 1,
          ),
          rawMetadata: {
            if (right != null)
              SideBlock.metadataKey: [
                for (var i = 0; i < 4; i++)
                  [i, 290, 200, 200, 6000, 200 * right],
              ],
          },
        ),
        nowUtcUs: 1,
      );
    }
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var wd = 1; wd <= 7; wd++)
          WeekdayAvailability(
            weekday: wd,
            minutes: wd == 4 ? 0 : 60,
            restDay: wd == 4,
            modalities: wd == 4
                ? const {}
                : const {TrainingModality.running, TrainingModality.ercolina},
            secondMinutes: 0,
            longDay: wd == 7,
          ),
      ]),
      organizationId: organization,
      athleteId: athlete,
      nowUtcUs: 1,
    );
    s
      ..clearEquipmentCache(athlete)
      ..today.invalidate(athlete);
  }

  /// Ids of the free easy Ercolina sessions per calendar week, in order.
  Map<String, List<String>> easyErcolina(CoachStore s, String athlete) {
    final out = <String, List<String>>{};
    for (final d in s.today.week(athlete, now: now, days: 14)) {
      for (final p in [d.prescription, d.second?.prescription]) {
        if (p != null && p.isFreeErcolinaEasy) {
          (out[d.day.weekStart.key] ??= []).add(p.id);
        }
      }
    }
    return out;
  }

  test('wiederkehrender Unterschied: Diagonal jede Woche, abschaltbar', () {
    withClock(Clock.fixed(now), () {
      for (final athlete in [_a, _b]) {
        final s = store();
        history(s, athlete, right: 26);
        expect(s.today.sideFinding(athlete).kind, SideFindingKind.recurring);
        expect(s.today.diagonalWeekly(athlete), isTrue);
        final weeks = easyErcolina(s, athlete);
        expect(weeks, isNotEmpty, reason: athlete);
        for (final ids in weeks.values) {
          expect(ids.first, endsWith('_diagonal'));
          expect(ids.where((i) => i.endsWith('_diagonal')), hasLength(1));
        }

        s.setWeakSide(athlete, false);
        expect(s.today.diagonalWeekly(athlete), isFalse);

        s.setDiagonalMinutes(athlete, 7);
        expect(s.today.diagonalProgression(athlete).blockMinutes, 7);
        s.setDiagonalMinutes(athlete, null);
        expect(s.today.diagonalProgression(athlete).ownBlockMinutes, isNull);
      }
    });
  });

  test('ohne Diagonal-Daten: Plan steht, kurze Blöcke, kein Befund', () {
    withClock(Clock.fixed(now), () {
      for (final withErcolina in [true, false]) {
        final s = store();
        if (withErcolina) history(s, _b);
        expect(s.today.sideFinding(_b).kind, SideFindingKind.noData);
        expect(s.today.diagonalWeekly(_b), isFalse);
        expect(s.today.diagonalProgression(_b).blockMinutes, 5);
        expect(s.today.week(_b, now: now, days: 14), isNotEmpty);
      }
    });
  });

  test('die Daten eines Athleten wirken nicht auf den anderen', () {
    withClock(Clock.fixed(now), () {
      final s = store();
      history(s, _a, right: 26);
      expect(s.today.diagonalWeekly(_a), isTrue);
      expect(s.today.diagonalWeekly(_b), isFalse);
    });
  });
}
