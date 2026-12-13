/// XC-WOCHE-12 · Bauregeln eines Langlauf-Mikrozyklus als prüfbare
/// Invarianten und eine Qualitätszahl je Woche.
///
/// Der [WeekComposer] baut die Woche; [WeekQuality] prüft sie unabhängig
/// davon gegen die Struktur, die die Weltklasse im Skilanglauf trainiert
/// (Sandbakk & Holmberg 2017, doi:10.1123/ijspp.2016-0749; Tønnessen et al.
/// 2014, doi:10.1371/journal.pone.0101796; Solli et al. 2017,
/// doi:10.3389/fphys.2017.01069; Seiler 2010, doi:10.1123/ijspp.5.3.276).
/// Jede Regel hat eine Quelle oder ist als Trainingspraxis gekennzeichnet;
/// die Herleitung steht in docs/COACH_RULES.md (XC-WOCHE-12).
///
/// Ein Verstoß, den die eigene Verfügbarkeit erzwingt, ist kein Fehler des
/// Planers, aber der Athlet erfährt ihn: [WeekViolation.byAvailability]
/// sagt, dass die eingetragene Zeit die Woche so formt, und [lever] was er
/// ändern kann.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import '../../domain/training_plan.dart';
import 'week_composer.dart';

/// Eine verletzte Bauregel.
class WeekViolation {
  const WeekViolation(
    this.rule,
    this.text, {
    this.byAvailability = false,
    this.penalty = 10,
    this.guarded = false,
    this.bySwap = false,
  });

  /// XC-TAUSCH-1: the athlete swapped two days and the swap causes this
  /// (the unswapped week did not have it). The coach warned; the athlete
  /// decides – not a planner fault.
  final bool bySwap;

  WeekViolation asSwap() => WeekViolation(
    rule,
    text,
    byAvailability: byAvailability,
    penalty: penalty,
    guarded: guarded,
    bySwap: true,
  );

  /// XC-FOLGE-1: eine Schutzregel (gestern dieselbe Sportart, Laufgrenze)
  /// formt die Woche, weil keine andere Sportart eingetragen ist.
  final bool guarded;

  /// Kurzname der Regel, z. B. `zwei-lange-am-stueck`.
  final String rule;

  /// Ein Satz für den Athleten.
  final String text;

  /// Die eingetragene Verfügbarkeit lässt keine bessere Woche zu.
  final bool byAvailability;

  /// Abzug von der Qualitätszahl.
  final int penalty;

  @override
  String toString() =>
      '$rule${byAvailability ? ' (Verfügbarkeit)' : ''}'
      '${bySwap ? ' (Tausch)' : ''}: $text';
}

/// Die Prüfung einer Kalenderwoche.
class WeekQuality {
  const WeekQuality(this.violations, {this.noSport = const []});

  final List<WeekViolation> violations;

  /// Tage mit eingetragener Zeit, die keine Sportart füllen kann (nur Ski
  /// und unter 90 min): der erste Hebel, wenn die Woche dadurch leidet.
  final List<CalendarDay> noSport;

  /// 100: die Woche folgt allen Bauregeln. Verstöße, die die Verfügbarkeit
  /// erzwingt, zählen halb.
  int get score {
    var s = 100.0;
    for (final v in violations) {
      s -= v.byAvailability ? v.penalty / 2 : v.penalty;
    }
    return s.clamp(0, 100).round();
  }

  /// Verstöße, die der Planer hätte vermeiden können.
  List<WeekViolation> get plannerFaults => [
    for (final v in violations)
      if (!v.byAvailability && !v.bySwap) v,
  ];

  /// XC-TAUSCH-1: this week after the athlete's swap, measured against the
  /// same week [unswapped]: what only the swap brings is the athlete's.
  WeekQuality markSwap(WeekQuality unswapped) => WeekQuality([
    for (final v in violations)
      unswapped.violations.any((u) => u.rule == v.rule) ? v : v.asSwap(),
  ], noSport: noSport);

  /// Was der Athlet ändern kann, wenn seine Verfügbarkeit die Woche formt;
  /// null, wenn nichts zu sagen ist.
  String? get lever {
    final own = violations.where((v) => v.byAvailability).toList()
      ..sort((a, b) => b.penalty.compareTo(a.penalty));
    if (own.isEmpty) return null;
    // The volume that does not fit first: it is what the athlete set.
    own.sort(
      (a, b) =>
          (b.rule == 'unter-eigenem-umfang' ? 1 : 0) -
          (a.rule == 'unter-eigenem-umfang' ? 1 : 0),
    );
    if (noSport.isNotEmpty) {
      String d(CalendarDay x) =>
          '${const ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'][DateTime(x.year, x.month, x.day).weekday - 1]} ${x.day}.${x.month}.';
      return '${own.first.text} An ${noSport.map(d).join(', ')} passt keine '
          'Sportart in die Zeit: Ski plant der Coach erst ab 90 min. Trag '
          'dort Laufen ein (Trainingswoche) oder ein Gerät (Einstellungen › '
          'Sportarten & Geräte).';
    }
    // XC-DOSIS-PLAN: more time does not help; repetition does.
    if (own.first.rule == 'dosis') {
      return '${own.first.text} Mit eigenem Wochenumfang und '
          'ausgeschalteter Steigerungsgrenze (Trainingswoche) füllt der Plan '
          'die Woche.';
    }
    if (own.first.guarded) {
      return '${own.first.text} Mit Rad, Rollski oder Ercolina an diesen '
          'Tagen (Trainingswoche) plant der Coach dort Training.';
    }
    return '${own.first.text} Trag an den kurzen Tagen mehr Zeit oder ein '
        'zweites Zeitfenster (Doppeltag) ein, dann verteilt sich der Umfang '
        'besser.';
  }

  /// Ab dieser Dauer ist eine Einheit sehr lang (Trainingspraxis: über
  /// 2,5 h sind die Kohlenhydratspeicher weitgehend geleert).
  static const veryLongMinutes = 150;

  /// Die lange Einheit trägt höchstens ein Drittel der Woche (mindestens
  /// 90 min), plus eine Viertelstunde Rundung.
  static int longCap(int weekMinutes) =>
      (weekMinutes / 3).round().clamp(90, 1 << 30) + 15;

  /// Prüft [slots] einer Kalenderwoche (Montag bis Sonntag, auch
  /// angeschnitten). [days] sind dieselben Tage, wie der Planer sie sah.
  /// [before]: Minuten der Tage vor der Woche (für die Nachbarschaft über
  /// den Montag). [budget]: Wochenumfang der Vorgabe; [fill]: eigener
  /// Umfang ohne Steigerungsgrenze. [minHardGapDays] wie im Planer.
  /// [longMax]: Obergrenze der langen Einheit vor dem Rennen (XC-TAPER-2).
  static WeekQuality of({
    required List<DaySlot> slots,
    required List<ComposerDay> days,
    Map<CalendarDay, int> before = const {},
    Set<CalendarDay> intenseBefore = const {},
    int? budget,
    bool taper = false,
    int? longMax,
    bool fill = false,
    int minHardGapDays = 3,
    int ercolinaMaxMinutes = 75,
  }) {
    final out = <WeekViolation>[];
    if (slots.isEmpty) return const WeekQuality([]);
    ComposerDay? dayOf(CalendarDay d) =>
        days.where((x) => x.day == d).firstOrNull;
    final byDay = {for (final s in slots) s.day: s};
    int minutesOn(CalendarDay d) => byDay[d]?.totalMinutes ?? before[d] ?? 0;
    bool intenseOn(CalendarDay d) => byDay[d] != null
        ? byDay[d]!.kind.isHard ||
              (byDay[d]!.locked && (dayOf(d)?.locked?.intense ?? false))
        : intenseBefore.contains(d);
    final total = slots.fold(0, (a, s) => a + s.totalMinutes);
    // The whole calendar week: planned days plus the days of the week
    // before the first planned day (already trained). Only for the rest
    // pair: the budget is spent when the trained days spent it (gate,
    // 03.12.2026). Over-budget looks at the planned days only, the
    // trained days are not the planner's.
    final firstDay = slots
        .map((s) => s.day)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    var weekTotal = total;
    for (var d = firstDay.weekStart; d.isBefore(firstDay); d = d.addDays(1)) {
      weekTotal += before[d] ?? 0;
    }
    final planned = [
      for (final s in slots)
        if (!s.locked) s,
    ];
    String date(CalendarDay d) =>
        '${const ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'][DateTime(d.year, d.month, d.day).weekday - 1]} ${d.day}.${d.month}.';
    final restDays = slots.where((s) => s.totalMinutes == 0).length;
    int available(CalendarDay d) {
      final s = byDay[d];
      // A programme directly after the main session shares the day's window
      // when the day has no second window of its own (XC-ERCOLINA-3).
      final shared = s == null || (dayOf(d)?.secondMinutes ?? 0) > 0
          ? 0
          : s.secondMinutes;
      final a = (dayOf(d)?.availableMinutes ?? 0) - shared;
      if (s == null) return a;
      // The one rest day of the week is no room for more training.
      if (s.totalMinutes == 0 && restDays <= 1) return 0;
      // Hard days carry at most [WeekComposer.maxHardSlotMinutes], easy
      // runs and Ercolina their sport's limit.
      final cap = s.kind.isHard
          ? WeekComposer.maxHardSlotMinutes
          : s.kind == SlotKind.easy
          ? WeekComposer.sportCap(s.sport, ercolinaMaxMinutes)
          : 1 << 20;
      return a < cap ? a : cap;
    }

    // Room a day has without becoming a very long session itself.
    int roomBelowLong(CalendarDay d) {
      final a = available(d);
      return a < veryLongMinutes - 15 ? a : veryLongMinutes - 15;
    }

    // 1. Genau eine lange Einheit: Die Weltklasse trainiert eine lange
    // Einheit pro Woche, der übrige Umfang liegt in mittellangen Einheiten
    // (Sandbakk & Holmberg 2017; Solli et al. 2017).
    final veryLong = [
      for (final s in planned)
        if (s.minutes >= veryLongMinutes) s,
    ];
    if (veryLong.length > 1) {
      final short = [
        for (final s in slots)
          if (!veryLong.contains(s) &&
              !s.locked &&
              !(dayOf(s.day)?.fixedRest ?? false) &&
              s.minutes + 30 <= roomBelowLong(s.day))
            s,
      ];
      out.add(
        WeekViolation(
          'mehrere-lange',
          '${veryLong.length} Einheiten über ${veryLongMinutes ~/ 60}:'
              '${(veryLongMinutes % 60).toString().padLeft(2, '0')} h '
              '(${veryLong.map((s) => date(s.day)).join(', ')}).',
          byAvailability: short.isEmpty,
          penalty: 15,
        ),
      );
    }

    // 2. Keine zwei sehr langen Tage hintereinander (Trainingspraxis:
    // Ermüdung und leere Speicher summieren sich; Ultra-Praxis, nicht
    // Langlauf).
    for (final s in planned) {
      final prev = s.day.addDays(-1);
      if (s.minutes >= veryLongMinutes && minutesOn(prev) >= veryLongMinutes) {
        final elsewhere = [
          for (final o in slots)
            if (o.day != s.day &&
                o.day != prev &&
                !o.locked &&
                !(dayOf(o.day)?.fixedRest ?? false) &&
                o.minutes + 30 <= roomBelowLong(o.day))
              o,
        ];
        out.add(
          WeekViolation(
            'zwei-lange-am-stueck',
            '${date(prev)} und ${date(s.day)} sind beide über '
                '${veryLongMinutes ~/ 60}:${(veryLongMinutes % 60).toString().padLeft(2, '0')} h.',
            byAvailability: elsewhere.isEmpty,
            penalty: 20,
          ),
        );
      }
    }

    // 3. Anteil der langen Einheit: höchstens ein Drittel der Woche
    // (Trainingspraxis; in der Weltklasse 15–25 %, Solli et al. 2017).
    final week = budget ?? total;
    for (final s in planned) {
      if (s.kind == SlotKind.long && s.minutes > longCap(week)) {
        out.add(
          WeekViolation(
            'lange-zu-gross',
            'Die lange Einheit am ${date(s.day)} trägt ${s.minutes} von '
                '$week min der Woche.',
            penalty: 10,
          ),
        );
      }
    }

    // 4. Ruhetage nicht am Stück, wenn die Verfügbarkeit Training zulässt
    // (XC-WOCHE-1/10; Trainingspraxis).
    for (final s in planned) {
      final prev = s.day.addDays(-1);
      final prevSlot = byDay[prev];
      if (s.totalMinutes > 0 || prevSlot == null || prevSlot.totalMinutes > 0) {
        continue;
      }
      if (taper) continue;
      bool trainable(CalendarDay d) =>
          !(dayOf(d)?.fixedRest ?? true) && available(d) >= 30;
      if (budget != null && weekTotal + 30 > budget) continue;
      // XC-FOLGE-1: a rest a protective rule forces (yesterday the same
      // sport, the running limit) on a day with no other sport entered.
      final guarded = s.guarded || prevSlot.guarded;
      out.add(
        WeekViolation(
          'ruhetage-am-stueck',
          guarded
              ? '${date(prev)} und ${date(s.day)} sind beide Ruhetage: an '
                    'einem davon pausiert die einzige eingetragene Sportart.'
              : '${date(prev)} und ${date(s.day)} sind beide Ruhetage.',
          byAvailability: guarded || !trainable(s.day) || !trainable(prev),
          guarded: guarded,
          penalty: 10,
        ),
      );
    }

    // 5. Mindestens ein Ruhetag in einer vollen Woche (XC-WOCHE-1).
    if (slots.length == 7 && slots.every((s) => s.totalMinutes > 0)) {
      out.add(
        const WeekViolation(
          'kein-ruhetag',
          'Die Woche hat keinen Ruhetag.',
          penalty: 15,
        ),
      );
    }

    // 6. Harte Einheiten mit Abstand: mindestens zwei lockere Tage
    // dazwischen in der Vorbereitung (Walther et al. 2025; Seiler 2010:
    // 48–72 h zwischen intensiven Reizen).
    final hard = [
      for (
        var d = slots.first.day.addDays(-minHardGapDays);
        !slots.last.day.isBefore(d);
        d = d.addDays(1)
      )
        if (intenseOn(d)) d,
    ];
    for (var i = 1; i < hard.length; i++) {
      final gap = hard[i - 1].daysUntil(hard[i]);
      final inWeek = byDay.containsKey(hard[i]);
      final planner =
          inWeek && (byDay[hard[i]]!.kind.isHard) && !byDay[hard[i]]!.locked;
      if (gap < 2 && planner) {
        out.add(
          WeekViolation(
            'harte-tage-hintereinander',
            '${date(hard[i - 1])} und ${date(hard[i])} sind beide intensiv.',
            penalty: 20,
          ),
        );
      }
    }

    // 7. Polarisiert: höchstens drei intensive Einheiten in einer
    // Kalenderwoche, 75–90 % der Zeit locker (Seiler 2010; Tønnessen et al.
    // 2014).
    final hardInWeek = planned.where((s) => s.kind.isHard).toList();
    if (hardInWeek.length > 3) {
      out.add(
        WeekViolation(
          'zu-viel-intensitaet',
          '${hardInWeek.length} intensive Einheiten in einer Woche.',
          penalty: 15,
        ),
      );
    }

    // 8. Lange Einheit auf frischen Beinen, nicht am Tag nach den
    // Intervallen (Trainingspraxis). Ein anderer Tag zählt nur, wenn er die
    // Sportart der langen Einheit bietet: Schnee nur am Wochenende trägt
    // die harte und die lange Einheit auf Schnee (XC-WOCHE-11 «Schnee vor
    // anderer Sportart»).
    for (final s in planned) {
      if (s.kind != SlotKind.long) continue;
      if (!intenseOn(s.day.addDays(-1))) continue;
      final others = [
        for (final o in slots)
          if (o.kind == SlotKind.easy || o.kind == SlotKind.rest)
            if (!intenseOn(o.day.addDays(-1)) &&
                available(o.day) >= s.minutes &&
                (s.sport == null ||
                    (dayOf(o.day)?.sports.contains(s.sport) ?? false)))
              o,
      ];
      out.add(
        WeekViolation(
          'lang-nach-hart',
          'Die lange Einheit am ${date(s.day)} folgt direkt auf einen harten '
              'Tag.',
          byAvailability: others.isEmpty,
          penalty: 5,
        ),
      );
    }

    // 9. Zweiteinheiten: nur locker, nur an lockeren Tagen, höchstens
    // [WeekComposer.maxSecondMinutes] (XC-DOPPEL-1).
    for (final s in slots) {
      if (s.secondMinutes == 0) continue;
      if (s.kind != SlotKind.easy ||
          s.secondMinutes > WeekComposer.maxSecondMinutes) {
        out.add(
          WeekViolation(
            'zweiteinheit',
            'Zweiteinheit am ${date(s.day)} an einem ${s.kind.name}-Tag oder '
                'zu lang.',
            penalty: 15,
          ),
        );
      }
    }

    // 10. Der Wochenumfang wird nicht überschritten (eine halbe Stunde
    // Rundung).
    // Short sessions that break a third rest day in a row (XC-WOCHE-10)
    // outrank the budget of a very small week.
    final breakers = slots
        .where((s) => s.kind == SlotKind.easy && s.minutes <= 30)
        .fold(0, (a, s) => a + s.minutes);
    if (budget != null &&
        total > budget + 30 + breakers &&
        !slots.any((s) => s.locked)) {
      out.add(
        WeekViolation(
          'ueber-budget',
          '$total min geplant, $budget min vorgesehen.',
          penalty: 10,
        ),
      );
    }
    // 12. XC-TAPER-2: before the race the long session stays at the race
    // duration. When the other days cannot carry the rest of the week, the
    // week is shorter, and the athlete learns why.
    if (!fill &&
        !taper &&
        budget != null &&
        longMax != null &&
        total < budget - 30 &&
        planned.any((s) => s.kind == SlotKind.long && s.minutes >= longMax)) {
      out.add(
        WeekViolation(
          'lange-vor-dem-rennen',
          'Vor dem Rennen bleibt die lange Einheit bei höchstens $longMax min '
              '(Renndauer); die übrigen Tage tragen den Rest nicht, die Woche '
              'hat $total von $budget min.',
          byAvailability: true,
          penalty: 2,
        ),
      );
    }
    // 13. XC-DOSIS-PLAN: without the athlete's own volume (or with the
    // Steigerungsgrenze) each session stays at the dose of its sport, as
    // the day unit does. Where that keeps the week short, the athlete
    // learns why and what lets it grow.
    if (!fill && !taper && budget != null && total < budget - 30) {
      final atDose = <SlotSport, int>{
        for (final s in planned)
          if (s.minutes > 0 && s.sport != null)
            if (dayOf(s.day)?.doseCaps[s.sport] case final cap?
                when s.minutes >= cap)
              s.sport!: cap,
      };
      if (atDose.isNotEmpty) {
        final list = atDose.entries
            .map((e) => '${e.key.label} ${e.value} min')
            .join(', ');
        out.add(
          WeekViolation(
            'dosis',
            '$total von $budget min: Jede Einheit bleibt bei der Dauer, '
                'die deine Historie für ihre Sportart belegt ($list). Sie '
                'wächst, wenn du diese Dauer wiederholst.',
            byAvailability: true,
            penalty: 2,
          ),
        );
      }
    }
    // 11. Eigener Umfang (XC-UMFANG-4): Was nicht in die Woche passt, ohne
    // eine Bauregel zu brechen, bleibt weg – und der Athlet erfährt es.
    if (fill &&
        !taper &&
        budget != null &&
        total < budget - 30 &&
        slots.length == 7) {
      // Beside a very long day a session stays at most
      // [WeekComposer.neighbourShare] of it.
      int roomOf(DaySlot s) {
        var r = roomBelowLong(s.day);
        for (final n in [s.day.addDays(-1), s.day.addDays(1)]) {
          final m = minutesOn(n);
          if (m >= veryLongMinutes) {
            final limit = (m * WeekComposer.neighbourShare).round();
            if (limit < r) r = limit;
          }
        }
        return r;
      }

      // The main session has its window; the day as a whole (with a second
      // session) stays below a very long day (XC-GATE-2).
      final room = [
        for (final s in planned)
          if (s.totalMinutes > 0 &&
              s.minutes + 30 <= roomOf(s) &&
              s.totalMinutes + 30 <= veryLongMinutes - 15)
            s,
      ];
      // XC-TAPER-2: before the race the long session stays at the race
      // duration; that, not a second very long day, is what limits.
      final capped =
          longMax != null &&
          planned.any((s) => s.kind == SlotKind.long && s.minutes >= longMax);
      out.add(
        WeekViolation(
          'unter-eigenem-umfang',
          capped
              ? '$total von $budget min passen in deine Woche: Vor dem Rennen '
                    'bleibt die lange Einheit bei höchstens $longMax min '
                    '(Renndauer), und die übrigen Tage sind voll.'
              : '$total von $budget min passen in deine Woche, ohne dass '
                    'zwei sehr lange Tage aufeinander folgen.',
          byAvailability: room.isEmpty,
          penalty: 5,
        ),
      );
    }
    return WeekQuality(
      out,
      noSport: [
        for (final d in days)
          if (d.noSportMinutes > 0 && byDay.containsKey(d.day)) d.day,
      ],
    );
  }
}
