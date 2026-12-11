// XC-KRANK-1 (Jan, 11.12.2026: «das muss einfacher gehen! und wenn ich
// krank auswähle dann muss mein training danach ja auch angepasst
// werden»). Die Regel für Krankheit und Wiedereinstieg, mit synthetischen
// Werten.
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/workout_selection/illness_return.dart';

void main() {
  const today = CalendarDay(2026, 12, 11);

  IllnessDay? on(
    CalendarDay day,
    IllnessEpisode e, {
    int dayMinutes = 90,
    int? usual,
  }) => IllnessReturn.on(
    day,
    [e],
    today: today,
    dayMinutes: dayMinutes,
    usualMinutes: usual,
  );

  group('während der Krankheit', () {
    test('systemisch: kein Training, mit Quelle', () {
      final e = IllnessEpisode(id: 'a', from: today, systemic: true);
      final d = on(today, e)!;
      expect(d.stage, IllnessStage.sickSystemic);
      expect(d.rest, isTrue);
      expect(d.reason, startsWith(IllnessReturn.sickPrefix));
      expect(d.reason, contains('Schwellnus et al. 2016'));
    });

    test('nur oberhalb des Halses: höchstens 45 min und die halbe Zeit', () {
      final e = IllnessEpisode(id: 'a', from: today, systemic: false);
      expect(on(today, e, dayMinutes: 120)!.maxMinutes, 45);
      expect(on(today, e, dayMinutes: 60)!.maxMinutes, 30);
      final d = on(today, e)!;
      expect(d.stage, IllnessStage.sickAboveNeck);
      expect(d.reason, contains('Eichner 1993'));
      expect(d.reason, contains('Trainingspraxis'));
    });

    test('zu wenig Zeit für eine kurze Einheit: Ruhetag', () {
      final e = IllnessEpisode(id: 'a', from: today, systemic: false);
      expect(on(today, e, dayMinutes: 30)!.rest, isTrue);
    });

    test('vor der Episode und ohne Episode: keine Einschränkung', () {
      final e = IllnessEpisode(id: 'a', from: today, systemic: true);
      expect(on(today.addDays(-1), e), isNull);
      expect(
        IllnessReturn.on(today, const [], today: today, dayMinutes: 90),
        isNull,
      );
    });
  });

  group('Wiedereinstieg', () {
    // Krank vom 4. bis 8.12. (fünf Tage), systemisch.
    final e = IllnessEpisode(
      id: 'a',
      from: const CalendarDay(2026, 12, 4),
      to: const CalendarDay(2026, 12, 8),
      systemic: true,
    );

    test('Tag 1–2: locker, höchstens die halbe übliche Zeit', () {
      final d1 = on(const CalendarDay(2026, 12, 9), e, usual: 80)!;
      final d2 = on(const CalendarDay(2026, 12, 10), e, usual: 80)!;
      for (final d in [d1, d2]) {
        expect(d.stage, IllnessStage.returnShort);
        expect(d.maxMinutes, 40);
        expect(d.reason, startsWith(IllnessReturn.returnPrefix));
        expect(d.reason, contains('Elliott et al. 2020'));
      }
      expect(d1.symptomFreeDay, 1);
      expect(d2.symptomFreeDay, 2);
    });

    test('ab Tag 3: normale lockere Zeit, noch nicht hart', () {
      final d = on(const CalendarDay(2026, 12, 11), e, usual: 80)!;
      expect(d.stage, IllnessStage.returnEasy);
      expect(d.maxMinutes, 80);
      expect(d.hardFromDay, 6);
    });

    test('erste harte Einheit nach so vielen Tagen, wie sie dauerte', () {
      // Fünf Tage krank: Tag 6 ohne Beschwerden ist wieder frei.
      expect(on(const CalendarDay(2026, 12, 13), e), isNotNull);
      expect(on(const CalendarDay(2026, 12, 14), e), isNull);
    });

    test('Grenzen: mindestens 2 (oberhalb des Halses 1), höchstens 7', () {
      expect(IllnessReturn.hardFromDay(1, systemic: true), 3);
      expect(IllnessReturn.hardFromDay(1, systemic: false), 3);
      expect(IllnessReturn.hardFromDay(5, systemic: true), 6);
      expect(IllnessReturn.hardFromDay(14, systemic: true), 8);
    });

    test('offene Episode: morgen gilt als Tag 1 ohne Beschwerden', () {
      final open = IllnessEpisode(
        id: 'b',
        from: today.addDays(-2),
        systemic: true,
      );
      expect(on(today, open)!.rest, isTrue);
      final tomorrow = on(today.addDays(1), open, usual: 60)!;
      expect(tomorrow.stage, IllnessStage.returnShort);
      expect(tomorrow.maxMinutes, 30);
      // Drei Tage krank: Tag 4 ohne Beschwerden ist wieder frei.
      expect(on(today.addDays(3), open), isNotNull);
      expect(on(today.addDays(4), open), isNull);
    });
  });

  group('Woche danach und Speichern', () {
    test('eine längere Krankheit hält die Woche danach', () {
      final e = IllnessEpisode(
        id: 'a',
        from: const CalendarDay(2026, 12, 2),
        to: const CalendarDay(2026, 12, 6),
        systemic: true,
      );
      // Montag 7.12.: Ende am Sonntag davor.
      expect(
        IllnessReturn.longerBefore(const CalendarDay(2026, 12, 7), [
          e,
        ], today: today),
        isNotNull,
      );
      expect(
        IllnessReturn.longerBefore(const CalendarDay(2026, 12, 21), [
          e,
        ], today: today),
        isNull,
      );
      final short = IllnessEpisode(
        id: 'b',
        from: const CalendarDay(2026, 12, 6),
        to: const CalendarDay(2026, 12, 6),
        systemic: true,
      );
      expect(
        IllnessReturn.longerBefore(const CalendarDay(2026, 12, 7), [
          short,
        ], today: today),
        isNull,
      );
    });

    // XC-KRANK-1: eingetragene Termine sagt der Coach nicht ab, er
    // empfiehlt es.
    test('Empfehlung für eingetragene Termine', () {
      final fever = [IllnessEpisode(id: 'f', from: today, systemic: true)];
      final cold = [IllnessEpisode(id: 'c', from: today, systemic: false)];
      String? advice(
        List<IllnessEpisode> e,
        CalendarDay day, {
        int minutes = 30,
        bool hard = false,
        bool race = false,
      }) => IllnessReturn.appointmentAdvice(
        day,
        e,
        today: today,
        minutes: minutes,
        hard: hard,
        race: race,
      );
      // Systemisch krank: jeder Termin, mit Quelle.
      expect(advice(fever, today), contains('Schwellnus et al. 2016'));
      expect(advice(fever, today), contains('bei Fieber kein Wettkampf'));
      // Nur oberhalb des Halses: Rennen, hart, über 45 min.
      expect(advice(cold, today, minutes: 45), isNull);
      expect(advice(cold, today, minutes: 60), contains('60 min'));
      expect(advice(cold, today, hard: true), contains('harte Einheit'));
      expect(advice(cold, today, race: true), contains('Rennen'));
      // Wiedereinstieg: ein Tag krank, harte Einheit ab Tag 3.
      final tomorrow = today.addDays(1);
      expect(advice(fever, tomorrow), isNull);
      expect(advice(fever, tomorrow, race: true), contains('Tag 3'));
      expect(advice(fever, today.addDays(2), hard: true), isNotNull);
      expect(advice(fever, today.addDays(3), race: true), isNull);
      // Ohne Krankheit nichts.
      expect(advice(const [], today, race: true), isNull);
    });

    test('JSON hin und zurück', () {
      final list = [
        IllnessEpisode(id: 'a', from: today, systemic: false),
        IllnessEpisode(
          id: 'b',
          from: const CalendarDay(2026, 11, 1),
          to: const CalendarDay(2026, 11, 3),
          systemic: true,
        ),
      ];
      final back = IllnessEpisode.decodeAll(IllnessEpisode.encodeAll(list));
      expect(back.map((e) => e.id), ['b', 'a']);
      expect(back.last.open, isTrue);
      expect(back.last.systemic, isFalse);
      expect(back.first.to, const CalendarDay(2026, 11, 3));
      expect(IllnessEpisode.decodeAll('kaputt'), isEmpty);
    });
  });
}
