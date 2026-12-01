import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/personal_rules/weekly_volume_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/training_week_page.dart' show limitSentence;

// XC-UMFANG-5 · Eigener Umfang über dem, was die Bauregeln in die Tage
// legen: Die Woche sagt, welche Regel kürzt und was der Athlet ändert.
// Synthetischer Athlet (kurze Wochentage, ein Ruhetag, lange
// Wochenendtage), keine echten Werte.
const _a = 'own-athlete';
final _now = DateTime(2026, 12, 1, 7);

void main() {
  test(
    '13 h eingestellt, die Bauregeln legen weniger: die Woche sagt warum',
    () => withClock(Clock.fixed(_now), () {
      final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
      const base = {
        TrainingModality.ercolina,
        TrainingModality.bikeIndoor,
        TrainingModality.bikeOutdoor,
        TrainingModality.running,
      };
      s.goals.saveAvailability(
        WeeklyAvailability([
          for (var wd = 1; wd <= 7; wd++)
            WeekdayAvailability(
              weekday: wd,
              minutes: const [60, 60, 45, 60, 120, 240, 240][wd - 1],
              restDay: wd == 4,
              modalities: wd >= 6
                  ? {
                      ...base,
                      TrainingModality.skiSkating,
                      TrainingModality.skiClassic,
                    }
                  : base,
            ),
        ]),
        organizationId: organization,
        athleteId: _a,
        nowUtcUs: 1,
      );
      s.goals.saveGoal(
        TrainingGoal(
          name: 'Volkslauf',
          day: const CalendarDay(2027, 1, 30),
          modality: TrainingModality.skiSkating,
          distanceKm: 50,
          targetSeconds: 8100,
        ),
        id: 'g',
        organizationId: organization,
        athleteId: _a,
        nowUtcUs: 1,
      );
      var n = 0;
      for (var d = 2; d <= 60; d++) {
        if (d % 7 == 3) continue;
        final m = d % 7 == 0 ? 120 : 50;
        final start = _now.subtract(Duration(days: d));
        final mod = d % 3 == 0 ? XcModality.cycling : XcModality.skiSkating;
        s.storage.saveNormalizedSession(
          NormalizedSession(
            id: 'h${n++}',
            athleteId: _a,
            source: NormalizedSessionSource.manual,
            sourceId: 'h$n',
            startedAtUtcUs: start.toUtc().microsecondsSinceEpoch,
            durationSeconds: m * 60,
            movingTimeSeconds: m * 60,
            modality: mod,
            isIndoor: false,
            title: 'h$n',
            distanceMetres: 8000,
            internalMetrics: const SessionInternalMetrics(
              averageHeartRateBpm: 135,
            ),
          ),
          nowUtcUs: 1,
        );
      }
      s.setOwnWeeklyMinutes(_a, 780);
      s.rules.save(
        _a,
        s.rules.rulesOf(_a).withVolume(const VolumeSettings(autoRampUp: false)),
        nowUtcUs: 2,
      );
      s.platform.setAppState(
        key: 'xc.limit.$_a.cyclingMinutes',
        value: '90',
        nowUtcUs: 3,
      );
      s.today.invalidate(_a);
      final w = s.today.weekVolume(
        _a,
        const CalendarDay(2026, 11, 30),
        now: _now,
      );
      expect(
        w.composedShort,
        isTrue,
        reason: '${w.composedMinutes}/${w.frameMinutes}',
      );
      expect(w.shortRule, 'unter-eigenem-umfang');
      final text = limitSentence(w, 780);
      expect(text, contains('zwei sehr lange Tage'));
      expect(text, contains('Doppeltag'));
      expect(text, isNot(contains('reicht nur')));
      s.db.dispose();
    }),
  );
}
