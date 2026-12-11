// XC-KRANK-1 (Jan, 11.12.2026: «das muss einfacher gehen! und wenn ich
// krank auswähle dann muss mein training danach ja auch angepasst
// werden»). Der Plan während einer Krankheit und danach, mit einem
// synthetischen Profil.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/plan_span.dart';
import 'package:xc_coach/domain/platform.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/workout_selection/illness_return.dart';
import 'package:xc_ski_coach/coach_store.dart';

const _a = 'own-athlete';

void main() {
  final now = DateTime(2026, 11, 26, 8);
  final today = CalendarDay.ofLocal(now);

  /// 120 Tage, jeden Tag 60 min locker (einmal pro Woche frei), sieben
  /// Tage 90 min mit Lauf und Rolle.
  CoachStore build() {
    final s = CoachStore(GiuliaDatabase.inMemory())..createProfiles();
    final us = now.microsecondsSinceEpoch;
    s.goals.saveAvailability(
      WeeklyAvailability([
        for (var weekday = 1; weekday <= 7; weekday++)
          WeekdayAvailability(
            weekday: weekday,
            minutes: 90,
            restDay: weekday == DateTime.monday,
            modalities: {TrainingModality.running, TrainingModality.bikeIndoor},
          ),
      ]),
      organizationId: organization,
      athleteId: _a,
      nowUtcUs: us,
    );
    for (var i = 1; i <= 120; i++) {
      final d = today.addDays(-i);
      if (DateTime(d.year, d.month, d.day).weekday == DateTime.monday) {
        continue;
      }
      final start = DateTime(d.year, d.month, d.day, 7).toUtc();
      s.storage.saveNormalizedSession(
        NormalizedSession(
          id: 'e${d.key}',
          athleteId: _a,
          source: NormalizedSessionSource.manual,
          sourceId: 'e${d.key}',
          startedAtUtcUs: start.microsecondsSinceEpoch,
          durationSeconds: 3600,
          movingTimeSeconds: 3600,
          modality: XcModality.running,
          isIndoor: false,
          title: 'easy',
          internalMetrics: const SessionInternalMetrics(
            averageHeartRateBpm: 135,
          ),
        ),
        nowUtcUs: us,
      );
    }
    return s;
  }

  List<CoachDay> plan(CoachStore s) => s.today.week(_a, now: now, days: 14);

  bool trains(CoachDay d) => d.minutes > 0 || d.prescription != null;

  test('ohne Krankheit: der Plan trainiert heute und hat harte Tage', () {
    final s = build();
    addTearDown(s.db.dispose);
    final p = plan(s);
    expect(trains(p.first), isTrue, reason: p.first.reason);
    expect(p.any((d) => d.isIntense), isTrue);
  });

  test('krank mit Fieber: heute kein Training, danach behutsam', () {
    final s = build();
    addTearDown(s.db.dispose);
    s.startIllness(_a, today, systemic: true);
    final p = plan(s);
    expect(trains(p.first), isFalse, reason: p.first.reason);
    expect(p.first.reason, startsWith(IllnessReturn.sickPrefix));
    // Offen: ab morgen gilt der Wiedereinstieg, Tag 1–2 höchstens die
    // halbe übliche Zeit (60 min) und locker; ein Tag krank: frühestens
    // an Tag 3 wieder hart.
    for (final d in p.skip(1).take(2)) {
      expect(d.isIntense, isFalse, reason: d.reason);
      expect(d.minutes, inInclusiveRange(1, 30), reason: d.reason);
      expect(d.reason, startsWith(IllnessReturn.returnPrefix));
    }
  });

  test('nur oberhalb des Halses: kurz und locker', () {
    final s = build();
    addTearDown(s.db.dispose);
    s.startIllness(_a, today, systemic: false);
    final d = plan(s).first;
    expect(d.reason, contains('Neck-Check'));
    expect(d.isIntense, isFalse);
    expect(d.minutes, inInclusiveRange(1, 45));
  });

  test('wieder gesund: erste harte Einheit erst nach der Krankheitsdauer', () {
    final s = build();
    addTearDown(s.db.dispose);
    // Fünf Tage krank, seit gestern ohne Beschwerden: heute Tag 2.
    s.restoreIllnesses(_a, [
      IllnessEpisode(
        id: 'k',
        from: today.addDays(-6),
        to: today.addDays(-2),
        systemic: true,
      ),
    ]);
    final p = plan(s);
    expect(p.first.reason, startsWith(IllnessReturn.returnPrefix));
    expect(p.first.minutes, lessThanOrEqualTo(30), reason: p.first.reason);
    // Tag 6 ohne Beschwerden ist heute + 4: davor nichts Hartes.
    for (final d in p.take(4)) {
      expect(d.isIntense, isFalse, reason: '${d.day.key}: ${d.reason}');
    }
    expect(p[1].reason, contains('Tag 3 ohne Beschwerden'));
    expect(p.skip(4).any((d) => d.isIntense), isTrue);
  });

  test('die übrigen Tage holen die Krankheit nicht nach', () {
    final healthy = build();
    addTearDown(healthy.db.dispose);
    final sick = build();
    addTearDown(sick.db.dispose);
    sick.startIllness(_a, today, systemic: true);
    int week(CoachStore s) => plan(s)
        .where((d) => d.day.weekStart == today.weekStart && d.day != today)
        .fold(0, (a, d) => a + d.minutes);
    expect(week(sick), lessThanOrEqualTo(week(healthy)));
  });

  test('nach einer längeren Krankheit holt die Woche nichts nach', () {
    final s = build();
    addTearDown(s.db.dispose);
    // Eigener Umfang 900 min, weit über dem Schnitt (6 × 60 = 360 min).
    s.setOwnWeeklyMinutes(_a, 900);
    int next() => s.today
        .seasonArc(_a, now: now)
        .weeks
        .firstWhere((w) => w.monday == today.weekStart.addDays(7))
        .prescription
        .minutes;
    final before = next();
    s.restoreIllnesses(_a, [
      IllnessEpisode(
        id: 'k',
        from: today.addDays(-6),
        to: today.addDays(-1),
        systemic: true,
      ),
    ]);
    expect(next(), lessThanOrEqualTo(360 + 15));
    expect(next(), lessThan(before));
  });

  test('der Athlet entscheidet: eine gewählte Sportart trainiert', () {
    final s = build();
    addTearDown(s.db.dispose);
    s.startIllness(_a, today, systemic: true);
    s.chooseModality(_a, today, XcModality.running);
    expect(trains(plan(s).first), isTrue);
  });

  test('Wieder gesund am selben Tag und Löschen heben alles auf', () {
    final s = build();
    addTearDown(s.db.dispose);
    s.startIllness(_a, today, systemic: true);
    expect(s.openIllness(_a), isNotNull);
    s.endIllness(_a, today);
    expect(s.illnesses(_a), isEmpty);
    s.startIllness(_a, today.addDays(-3), systemic: true);
    s.endIllness(_a, today);
    expect(s.illnesses(_a).single.to, today.addDays(-1));
    s.removeIllness(_a, s.illnesses(_a).single.id);
    expect(trains(plan(s).first), isTrue);
  });

  test('Heute frei: heute 0 min', () {
    final s = build();
    addTearDown(s.db.dispose);
    s.saveSpan(
      _a,
      PlanSpan(
        id: 'frei-${today.key}',
        from: today,
        to: today,
        kind: SpanKind.pause,
        note: 'Heute frei',
      ),
    );
    final d = plan(s).first;
    expect(d.minutes, 0, reason: d.reason);
    expect(trains(d), isFalse);
  });
}
