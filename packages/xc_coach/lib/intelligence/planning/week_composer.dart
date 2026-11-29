/// XC-PLAN-2 · Wochenplan von oben nach unten (Mikrozyklus).
///
/// Ein guter Trainer plant eine Woche nicht Tag für Tag, sondern setzt erst
/// die Schlüsseleinheiten – die lange Einheit, die harten Einheiten – und
/// füllt dann auf. Der frühere Planer entschied jeden Tag einzeln und
/// reparierte die Woche mit nachgeschalteten Regeln; heraus kamen
/// 30-Minuten-Läufe unter der Woche, drei Ruhetage am Stück und eine harte
/// Einheit statt zwei (Konzept, Abschnitt 2).
///
/// Der [WeekComposer] ist rein: Er kennt nur Tage, Verfügbarkeit, die
/// Vorgabe je Kalenderwoche und die echten Tage davor. Er gibt jedem Tag
/// einen [DaySlot] – Ruhe, locker, lang, Schwelle oder VO₂max, mit Minuten
/// und bevorzugter Sportart. Die konkrete Einheit wählt danach die
/// Tagesengine innerhalb dieses Platzes.
///
/// Reihenfolge je Woche (Konzept 3.5):
/// 1. feste Tage (Rennen, eigene Einheiten, heute Trainiertes, Ruhetage);
/// 2. die lange Einheit auf den Tag mit der meisten Zeit, Schnee zuerst;
/// 3. die harten Einheiten mit größtem Abstand (≥ [minHardGapDays] Tage,
///    Walther et al. 2025, C-XC05), bevorzugt skispezifisch, nicht am Tag
///    vor der langen Einheit;
/// 4. Ruhetage dort, wo am wenigsten Zeit ist, nie zwei am Stück, solange
///    die Verfügbarkeit es zulässt; mindestens einer pro Woche, höchstens
///    [maxStreak] Trainingstage in Folge;
/// 5. die lockeren Tage teilen den Rest nach verfügbarer Zeit, keiner unter
///    [minEasyMinutes];
/// 6. die Sportart je Platz nach Spezifität (Schnee > Rollski > Ercolina >
///    Laufen > Rad), mit Abwechslung an lockeren Tagen.
library;

import 'dart:math' as math;

import '../../domain/training_plan.dart';

/// Der Platz eines Tages in der Woche.
enum SlotKind {
  rest('Ruhetag'),
  easy('Locker'),
  long('Lang'),
  threshold('Schwelle'),
  vo2max('VO₂max'),
  recovery('Regeneration');

  const SlotKind(this.label);
  final String label;

  bool get isHard => this == threshold || this == vo2max;
}

/// Sportarten nach Spezifität für Skilanglauf.
enum SlotSport {
  snow('Langlauf auf Schnee'),
  rollerSki('Rollski'),
  ercolina('Ercolina'),
  running('Laufen'),
  cycling('Rad');

  const SlotSport(this.label);
  final String label;

  bool get isSkiSpecific =>
      this == snow || this == rollerSki || this == ercolina;
}

/// Was an einem Tag schon feststeht: Rennen, Aktivierung, eigene Einheit,
/// heute bereits trainiert, Regeneration nach dem Rennen.
class LockedDay {
  const LockedDay({
    required this.minutes,
    this.intense = false,
    this.reason = '',
  });

  final int minutes;
  final bool intense;
  final String reason;
}

/// Ein Tag, wie ihn der Planer sieht.
class ComposerDay {
  const ComposerDay({
    required this.day,
    required this.availableMinutes,
    this.sports = const {},
    this.fixedRest = false,
    this.locked,
    this.exception = false,
  });

  final CalendarDay day;

  /// XC-TAG-1: eine eigene Ausnahme für das Datum (Urlaub, Skitag). Ein
  /// Skitag als Ausnahme wird die lange Einheit der Woche.
  final bool exception;

  /// Verfügbare Zeit des Tages (Verfügbarkeit, Ausnahmen, persönliche
  /// Grenzen); unter 30 min ist kein Training möglich.
  final int availableMinutes;

  /// Mögliche Sportarten. [SlotSport.snow] heißt: Schnee und Zeit für eine
  /// Skieinheit.
  final Set<SlotSport> sports;

  /// In der Verfügbarkeit als Ruhetag festgelegt.
  final bool fixedRest;

  /// Bereits festgelegter Inhalt; der Planer verplant den Tag nicht.
  final LockedDay? locked;

  bool get snow => sports.contains(SlotSport.snow);
}

/// Ein echter Tag vor dem ersten geplanten Tag.
class PastDay {
  const PastDay(
    this.day,
    this.minutes, {
    this.intense = false,
    this.runningMinutes = 0,
  });
  final CalendarDay day;
  final int minutes;
  final bool intense;

  /// Davon gelaufen (XC-UMFANG-LAUF).
  final int runningMinutes;
}

/// Die Vorgabe einer Kalenderwoche aus dem Saisonmodell.
class WeekPrescription {
  const WeekPrescription({
    required this.minutes,
    this.hard = const [SlotKind.threshold, SlotKind.vo2max],
    this.longMinutes = 0,
    this.label = '',
    this.taper = false,
    this.limit = '',
  });

  /// Was den Umfang setzt, für Begründungen, z. B. «dein Wochenbudget» oder
  /// «die Steigerungsgrenze (1,3 × dein Schnitt)».
  final String limit;

  /// «Aufbauwoche, Wochenbudget 375 min (Steigerungsgrenze …)».
  String get frame =>
      '${label.isEmpty ? 'Woche' : label}, Wochenbudget $minutes min'
      '${limit.isEmpty ? '' : ' ($limit)'}';

  /// Taper (Bosquet et al. 2007): Umfang runter, Intensität bleibt – kurze
  /// Einheiten, die harte Einheit kurz und ohne Schnee-Mindestdauer.
  final bool taper;

  /// Zielumfang der ganzen Woche (Montag bis Sonntag) in Minuten.
  final int minutes;

  /// Die harten Einheiten der Woche, wichtigste zuerst.
  final List<SlotKind> hard;

  /// Ziellänge der langen Einheit; 0: keine lange Einheit.
  final int longMinutes;

  /// Kurzname für Begründungen, z. B. «Aufbauwoche», «Entlastungswoche».
  final String label;
}

/// Der Platz eines Tages.
class DaySlot {
  const DaySlot({
    required this.day,
    required this.kind,
    required this.minutes,
    this.sport,
    this.reason = '',
    this.locked = false,
  });

  final CalendarDay day;
  final SlotKind kind;
  final int minutes;

  /// Bevorzugte Sportart; null bei Ruhe oder festem Tag.
  final SlotSport? sport;

  /// Warum dieser Platz, in einem Satz für den Athleten.
  final String reason;

  /// Der Tag stand schon fest (Rennen, eigene Einheit, trainiert).
  final bool locked;

  bool get isTraining => minutes > 0;

  @override
  String toString() =>
      '${day.key} ${kind.name}${sport == null ? '' : '/${sport!.name}'} $minutes';
}

class WeekComposer {
  /// Longest hard day: intervals plus a longer easy part around them.
  static const maxHardSlotMinutes = 120;

  /// XC-UMFANG-4: the athlete set his own weekly volume and switched the
  /// Steigerungsgrenze off – minutes the easy days cannot carry go to the
  /// long session and the hard days instead of being dropped.
  final bool fillWeek;

  const WeekComposer({
    this.minEasyMinutes = 45,
    this.minHardGapDays = 3,
    this.maxStreak = 6,
    this.minHardMinutes = 60,
    this.fillWeek = false,
    this.snowMinimumMinutes = 90,
    this.lowFrequencyDays = 4,
    this.lowVolumeMinutes = 240,
    this.runningFactor,
    this.runningFloorMinutes = 90,
  });

  /// XC-UMFANG-LAUF: Laufen pro Kalenderwoche höchstens dieses Vielfache
  /// des eigenen Laufschnitts der vier Wochen davor, mindestens
  /// [runningFloorMinutes]. Knochen und Sehnen passen sich langsamer an als
  /// das Herz; Laufanfänger mit mehr als 30 % Steigerung verletzten sich
  /// häufiger (Nielsen et al. 2014, doi:10.2519/jospt.2014.5164). `null`:
  /// keine Grenze. Gilt nur an Tagen mit einer anderen Sportart.
  final double? runningFactor;
  final int runningFloorMinutes;

  /// Im Taper ist keine lockere Einheit länger (Trainingspraxis: kurze
  /// Einheiten, die Frische bringen; Bosquet et al. 2007 senken den Umfang
  /// über die Dauer, nicht über die Häufigkeit).
  static const taperEasyMaxMinutes = 60;

  /// Unter diesem Wochenumfang eine harte Einheit, keine eigene lange.
  final int lowVolumeMinutes;

  /// Bis zu so vielen Trainingstagen pro Woche gibt es eine harte Einheit.
  final int lowFrequencyDays;

  /// Keine lockere Einheit unter dieser Dauer (Trainingspraxis: kürzere
  /// Einheiten bringen kaum aeroben Reiz und zerstückeln die Woche).
  final int minEasyMinutes;

  /// Abstand zwischen harten Tagen in Tagen: 3 = zwei lockere Tage
  /// dazwischen (Walther et al. 2025: 3,6 Tage in der Vorbereitung).
  final int minHardGapDays;

  /// Höchstens so viele Trainingstage in Folge (XC-WOCHE-1).
  final int maxStreak;

  /// Kürzeste Dauer eines harten Tages: Einlaufen, Intervalle, Auslaufen.
  final int minHardMinutes;

  /// XC-SKI-90: Auf Schnee mindestens so lange, weil sich die Anfahrt lohnen
  /// muss.
  final int snowMinimumMinutes;

  /// Plätze für alle [days] (aufsteigend, lückenlos). [prescriptionOf]
  /// liefert die Vorgabe der Woche, die an [monday] beginnt; sie sieht die
  /// Minuten der bisher geplanten und echten Tage ([minutesSoFar]), damit
  /// die Steigerungsgrenze der zweiten Woche die erste kennt.
  List<DaySlot> compose({
    required List<ComposerDay> days,
    required WeekPrescription Function(
      CalendarDay monday,
      Map<CalendarDay, int> minutesSoFar,
    )
    prescriptionOf,
    List<PastDay> past = const [],
  }) {
    if (days.isEmpty) return const [];
    // Echte und geplante Tage auf einer Zeitachse: Abstände, Serien und
    // Wochensummen sehen beides gleich.
    final minutes = <CalendarDay, int>{for (final p in past) p.day: p.minutes};
    final running = <CalendarDay, int>{
      for (final p in past)
        if (p.runningMinutes > 0) p.day: p.runningMinutes,
    };
    final intense = <CalendarDay>{
      for (final p in past)
        if (p.intense) p.day,
    };
    // Vor dem ersten bekannten Tag ist nichts bekannt – kein Ruhetag.
    final historyStart = past.isEmpty
        ? days.first.day
        : past.map((p) => p.day).reduce((a, b) => a.isBefore(b) ? a : b);
    bool restBefore(CalendarDay d) =>
        !d.isBefore(historyStart) && (minutes[d] ?? 0) < 20;
    final result = <DaySlot>[];
    var i = 0;
    while (i < days.length) {
      final monday = days[i].day.weekStart;
      final week = <ComposerDay>[];
      while (i < days.length && days[i].day.weekStart == monday) {
        week.add(days[i]);
        i++;
      }
      var p = prescriptionOf(monday, Map.unmodifiable(minutes));
      // Endet der Planhorizont vor Sonntag, trägt der angeschnittene Teil
      // nur seinen Anteil der Woche – sonst landet das ganze Budget auf den
      // ersten Tagen.
      final shown = monday.daysUntil(week.last.day) + 1;
      if (shown < 7) {
        p = WeekPrescription(
          minutes: (p.minutes * shown / 7).round(),
          hard: p.hard.take(shown >= 4 ? 1 : 0).toList()
            ..addAll(p.hard.skip(1).take(shown >= 6 ? 1 : 0)),
          longMinutes: shown >= 6 ? p.longMinutes : 0,
          label: p.label,
          taper: p.taper,
          limit: p.limit,
        );
      }
      int? runLeft;
      if (runningFactor != null) {
        var before = 0;
        for (var k = 1; k <= 28; k++) {
          before += running[monday.addDays(-k)] ?? 0;
        }
        var spent = 0;
        for (var d = monday; d.isBefore(week.first.day); d = d.addDays(1)) {
          spent += running[d] ?? 0;
        }
        final cap = math.max(
          runningFloorMinutes,
          (runningFactor! * before / 4).round(),
        );
        runLeft = cap - spent;
      }
      final slots = _composeWeek(
        week,
        p,
        minutes,
        intense,
        restBefore,
        runLeft,
      );
      for (final s in slots) {
        minutes[s.day] = s.minutes;
        if (s.sport == SlotSport.running) running[s.day] = s.minutes;
        if (s.kind.isHard || (s.locked && _lockedIntense(week, s.day))) {
          intense.add(s.day);
        }
      }
      result.addAll(slots);
    }
    return result;
  }

  static bool _lockedIntense(List<ComposerDay> week, CalendarDay day) =>
      week.firstWhere((d) => d.day == day).locked?.intense ?? false;

  List<DaySlot> _composeWeek(
    List<ComposerDay> week,
    WeekPrescription p,
    Map<CalendarDay, int> minutes,
    Set<CalendarDay> intense,
    bool Function(CalendarDay) restBefore,
    int? runLeft,
  ) {
    final monday = week.first.day.weekStart;
    // Sportart je Platz; Laufen nur, solange die Laufgrenze reicht
    // (+15 min für die kürzeste Einheit).
    SlotSport? pick(
      SlotKind kind,
      ComposerDay d,
      int m,
      Map<SlotSport, int> used,
    ) {
      final sport = _sportFor(
        kind,
        d,
        m,
        used,
        runningOk: runLeft == null || m <= runLeft! + 15,
      );
      if (sport == SlotSport.running && runLeft != null) runLeft = runLeft! - m;
      return sport;
    }

    final first = week.first.day;
    // Was diese Woche schon stattfand (vor dem ersten Plantag) oder
    // feststeht.
    var spent = 0;
    var hardDone = 0;
    var longDone = false;
    for (var d = monday; d.isBefore(first); d = d.addDays(1)) {
      final m = minutes[d] ?? 0;
      spent += m;
      if (intense.contains(d)) hardDone++;
      if (p.longMinutes > 0 &&
          m >= math.max(90, (p.longMinutes * .8).round())) {
        longDone = true;
      }
    }
    final slots = <CalendarDay, DaySlot>{};
    for (final d in week) {
      final locked = d.locked;
      if (locked != null) {
        slots[d.day] = DaySlot(
          day: d.day,
          kind: locked.minutes == 0
              ? SlotKind.rest
              : locked.intense
              ? SlotKind.threshold
              : SlotKind.easy,
          minutes: locked.minutes,
          reason: locked.reason,
          locked: true,
        );
        spent += locked.minutes;
        if (locked.intense) hardDone++;
        if (p.longMinutes > 0 && locked.minutes >= 120) longDone = true;
      } else if (d.fixedRest || d.availableMinutes < 30) {
        slots[d.day] = DaySlot(
          day: d.day,
          kind: SlotKind.rest,
          minutes: 0,
          reason: d.fixedRest
              ? 'In deiner Verfügbarkeit ist dieser Wochentag als Ruhetag '
                    'festgelegt.'
              : 'Heute ist keine Trainingszeit eingetragen.',
        );
      }
    }
    // XC-WOCHE-1: Reicht eine Serie aus den echten Tagen schon über
    // [maxStreak] Tage, ist der erste freie Tag Ruhetag – bevor die Woche
    // verteilt wird, damit sein Umfang auf die anderen Tage geht.
    var pastStreak = 0;
    for (
      var d = first.addDays(-1);
      (minutes[d] ?? 0) >= 20 && pastStreak < 60;
      d = d.addDays(-1)
    ) {
      pastStreak++;
    }
    if (pastStreak >= maxStreak && !slots.containsKey(first)) {
      slots[first] = DaySlot(
        day: first,
        kind: SlotKind.rest,
        minutes: 0,
        reason:
            'Du hast $pastStreak Tage am Stück trainiert; nach höchstens '
            '${_word(maxStreak)} Trainingstagen folgt ein Ruhetag. Anpassung '
            'entsteht in der Erholung.',
      );
    }
    final free = [
      for (final d in week)
        if (!slots.containsKey(d.day)) d,
    ];
    var budget = math.max(0, p.minutes - spent);
    // Unter [lowVolumeMinutes] pro Woche: eine harte Einheit und keine
    // eigene lange Einheit – sonst bleiben für die lockeren Tage keine
    // sinnvollen Einheiten, und die Woche zerfällt in Ruhetage (XC-WOCHE-9).
    final lowVolume = p.minutes < lowVolumeMinutes;
    // Im Taper kurze Einheiten (Bosquet et al. 2007); sonst keine lockere
    // Einheit unter [minEasyMinutes]. Nur gegen drei Ruhetage am Stück
    // trägt in kleinen Wochen auch eine 30-min-Einheit (XC-WOCHE-10).
    final minEasy = p.taper ? 30 : minEasyMinutes;
    final hardWanted = p.hard
        .take(lowVolume ? 1 : p.hard.length)
        .skip(math.min(hardDone, p.hard.length))
        .toList();

    // Zeitachse inklusive dieser Woche, für Abstände und Serien.
    bool isIntense(CalendarDay d) =>
        intense.contains(d) || (slots[d]?.kind.isHard ?? false);

    // 2. Lange Einheit.
    ComposerDay? longDay;
    var longMinutes = 0;
    if (p.longMinutes >= 90 && !lowVolume && !longDone && free.isNotEmpty) {
      final candidates = free.where((d) => d.availableMinutes >= 90).toList();
      if (candidates.isNotEmpty) {
        double score(ComposerDay d) =>
            d.availableMinutes +
            (d.snow ? 600 : 0) +
            (d.snow && d.exception ? 400 : 0) +
            (d.sports.contains(SlotSport.rollerSki) ? 150 : 0) +
            (_weekday(d.day) >= 6 ? 30 : 0);
        candidates.sort((a, b) {
          final c = score(b).compareTo(score(a));
          // Bei Gleichstand der spätere Tag: Samstag hart, Sonntag lang.
          return c != 0 ? c : b.day.compareTo(a.day);
        });
        longDay = candidates.first;
        // Höchstens ein Drittel der Woche in einer Einheit (Trainingspraxis).
        final cap = math.max(90, (p.minutes / 3).round());
        // Die harten Einheiten gehen vor: die lange Einheit nimmt nur, was
        // nach ihnen vom Wochenumfang bleibt.
        final afterHard = budget - hardWanted.length * minHardMinutes;
        longMinutes = _round15(
          math.min(
            math.min(p.longMinutes, afterHard),
            math.min(longDay.availableMinutes, cap),
          ),
        );
        if (longMinutes < 90) {
          longDay = null;
          longMinutes = 0;
        }
      }
    }
    if (longDay != null) {
      slots[longDay.day] = DaySlot(
        day: longDay.day,
        kind: SlotKind.long,
        minutes: longMinutes,
        sport: pick(SlotKind.long, longDay, longMinutes, const {}),
        reason:
            'Lange Einheit der Woche auf dem Tag mit der meisten Zeit'
            '${longDay.snow ? ' und Schnee' : ''}: Grundlage und '
            'Ermüdungsresistenz für die zweite Rennhälfte.',
      );
      budget -= longMinutes;
    }

    // 3. Harte Einheiten mit größtem Abstand.
    final hardCandidates = [
      for (final d in free)
        if (!slots.containsKey(d.day) &&
            d.availableMinutes >= minHardMinutes &&
            _gapOk(d.day, isIntense))
          d,
    ];
    final chosenHard = _pickHard(
      hardCandidates,
      hardWanted.length,
      longDay?.day,
      isIntense,
      lowVolume: lowVolume,
    );
    final hardKinds = [...hardWanted];
    for (final d in chosenHard) {
      // Ist der Wochenumfang aufgebraucht, entfällt der zweite Reiz.
      if (budget < minHardMinutes - 15) break;
      final kind = hardKinds.removeAt(0);
      final m = _hardMinutes(d, kind, budget, taper: p.taper);
      slots[d.day] = DaySlot(
        day: d.day,
        kind: kind,
        minutes: m,
        sport: pick(kind, d, m, const {}),
        reason: kind == SlotKind.threshold
            ? 'Schlüsseleinheit der Woche an der Schwelle (LT2): sie hebt das '
                  'Tempo, das du über die Renndistanz halten kannst.'
            : 'Schlüsseleinheit der Woche im VO₂max-Bereich: sie hebt die '
                  'aerobe Obergrenze.',
      );
      budget -= m;
    }

    // 4./5. Lockere Tage und Ruhetage.
    var easy = [
      for (final d in free)
        if (!slots.containsKey(d.day)) d,
    ];
    // Mindestens ein Ruhetag in der Kalenderwoche (feste oder echte
    // trainingsfreie Tage zählen).
    bool weekHasRest() {
      for (var k = 0; k < 7; k++) {
        final d = monday.addDays(k);
        if (d.isBefore(first)) {
          if (restBefore(d)) return true;
        } else {
          final s = slots[d];
          if (s != null && s.minutes == 0) return true;
        }
      }
      return false;
    }

    // Wie viele lockere Tage der Rest trägt.
    var easyDays = budget <= 0 ? 0 : math.min(easy.length, budget ~/ minEasy);
    if (!weekHasRest() && easy.length + slots.length >= 7) {
      easyDays = math.min(easyDays, easy.length - 1);
    }
    easyDays = math.max(0, easyDays);
    // Trainingstage wählen: die Teilmenge der lockeren Kandidaten, die die
    // Ruhetage am besten verteilt (keine drei am Stück, möglichst keine
    // zwei), bei Gleichstand die mit der meisten Zeit.
    if (easy.length > easyDays) {
      List<ComposerDay> choose(int n) =>
          _bestTrainingDays(easy, n, monday, (d) {
            if (d.isBefore(first)) return restBefore(d);
            final slot = slots[d];
            return slot != null && slot.minutes == 0;
          }, (d) => slots[d.addDays(1)]);
      var keep = choose(easyDays);
      // Ein Schneetag kostet mindestens 90 min: passen die gewählten Tage
      // nicht ins Budget, einer weniger.
      while (keep.isNotEmpty &&
          keep.fold(0, (a, d) => a + _floor(d, minEasy)) > budget + 15) {
        easyDays--;
        keep = choose(easyDays);
      }
      for (final d in easy) {
        if (keep.contains(d)) continue;
        slots[d.day] = DaySlot(
          day: d.day,
          kind: SlotKind.rest,
          minutes: 0,
          reason: budget <= 0
              ? '${p.frame}: mit den Schlüsseleinheiten erreicht. '
                    'Anpassung entsteht in der Erholung.'
              : budget ~/ minEasy >= easy.length
              ? 'Ein Ruhetag pro Woche: Anpassung entsteht in der Erholung.'
              : '${p.frame}: Die übrigen $budget min reichen für '
                    '$easyDays lockere Einheiten ab $minEasy min; '
                    'Anpassung entsteht in der Erholung.',
        );
      }
      easy = keep;
    }

    // Lockere Minuten nach verfügbarer Zeit verteilen.
    final share = _distribute(easy, budget, minEasy, snowBump: !p.taper);
    final usedSports = <SlotSport, int>{};
    easy.sort((a, b) => a.day.compareTo(b.day));
    for (final d in easy) {
      final m = share[d.day] ?? 0;
      if (m < 30) {
        slots[d.day] = DaySlot(
          day: d.day,
          kind: SlotKind.rest,
          minutes: 0,
          reason: '${p.frame}: erreicht.',
        );
        continue;
      }
      final sport = pick(SlotKind.easy, d, m, usedSports);
      if (sport != null) usedSports[sport] = (usedSports[sport] ?? 0) + 1;
      slots[d.day] = DaySlot(
        day: d.day,
        kind: SlotKind.easy,
        minutes: m,
        sport: sport,
        reason: 'Lockerer Tag: trägt den Umfang der Woche (${p.frame}).',
      );
    }

    // XC-UMFANG-4 ([fillWeek]): are the easy days full and minutes of the
    // week still open, the long session takes them up to its time (at most a third of
    // week), then the hard days up to [maxHardSlotMinutes] – a longer easy
    // part around the intervals. Before, a budget above the easy days'
    // time was silently lost (Jan, 29.11.2026: 12 h set, 6:50 planned).
    var left =
        (budget - easy.fold<int>(0, (a, d) => a + (slots[d.day]?.minutes ?? 0)))
            .toInt();
    if (fillWeek && left >= 15 && !p.taper) {
      ComposerDay? dayOf(CalendarDay d) =>
          week.where((w) => w.day == d).firstOrNull;
      void grow(DaySlot s, int limit) {
        // Whole quarter hours, never above the day's limit.
        final m = math.min(limit, s.minutes + left) ~/ 15 * 15;
        final add = m - s.minutes;
        if (add < 15) return;
        slots[s.day] = DaySlot(
          day: s.day,
          kind: s.kind,
          minutes: m,
          sport: s.sport,
          reason: s.reason,
          locked: s.locked,
        );
        left -= add;
      }

      if (longDay != null) {
        final s = slots[longDay.day]!;
        grow(
          s,
          math.min(
            longDay.availableMinutes,
            math.max(90, (p.minutes / 3).round()),
          ),
        );
      }
      for (final d in chosenHard) {
        final s = slots[d.day];
        final day = dayOf(d.day);
        if (s == null || !s.kind.isHard || day == null || left < 15) continue;
        grow(s, math.min(day.availableMinutes, maxHardSlotMinutes));
      }
    }

    var out = [for (final d in week) slots[d.day]!];
    out = _breakStreaks(out, minutes, first);
    out = _breakRestRuns(
      out,
      week,
      restBefore,
      monday,
      first,
      lowVolume ? 30 : minEasy,
      pick,
    );
    out = _lowFrequency(out, minutes, intense, monday, first);
    return out;
  }

  /// Die [count] Trainingstage aus [easy], die die Ruhetage der Woche am
  /// besten verteilen. [restBefore] sagt für Tage außerhalb von [easy], ob
  /// sie frei sind (echte Tage, feste Ruhetage, schon gesetzte Plätze).
  List<ComposerDay> _bestTrainingDays(
    List<ComposerDay> easy,
    int count,
    CalendarDay monday,
    bool Function(CalendarDay) restOutside,
    DaySlot? Function(CalendarDay) next,
  ) {
    final sorted = [...easy]..sort((a, b) => a.day.compareTo(b.day));
    List<ComposerDay> best = const [];
    var bestScore = double.negativeInfinity;
    void search(int from, List<ComposerDay> chosen) {
      if (chosen.length == count) {
        final chosenDays = {for (final d in chosen) d.day};
        final easyDays = {for (final d in sorted) d.day};
        bool rest(CalendarDay d) =>
            easyDays.contains(d) ? !chosenDays.contains(d) : restOutside(d);
        // Ruhe-Serien von Sonntag davor bis Sonntag.
        var score = 0.0;
        var run = 0;
        for (var k = -1; k < 7; k++) {
          if (rest(monday.addDays(k))) {
            run++;
            if (run == 2) score -= 100;
            if (run >= 3) score -= 1000;
          } else {
            run = 0;
          }
        }
        for (final d in chosen) {
          score += d.availableMinutes / 10 + (d.snow ? 20 : 0);
        }
        // Ein Ruhetag vor einem harten oder langen Tag ist willkommen.
        for (final d in sorted) {
          if (chosenDays.contains(d.day)) continue;
          final n = next(d.day);
          if (n != null && (n.kind.isHard || n.kind == SlotKind.long)) {
            score += 4;
          }
        }
        if (score > bestScore) {
          bestScore = score;
          best = [...chosen];
        }
        return;
      }
      for (var k = from; k < sorted.length; k++) {
        search(k + 1, [...chosen, sorted[k]]);
      }
    }

    search(0, const []);
    return best;
  }

  /// XC-WOCHE-9: Bei höchstens [lowFrequencyDays] Trainingstagen oder
  /// unter 240 min in der Kalenderwoche bleibt eine harte Einheit; die
  /// zweite wird locker. Gemessen an der Zeit bleiben zwei harte Einheiten
  /// mit je 25–40 min Belastung ab fünf Trainingstagen und 240 min unter
  /// 20 % der Wochenzeit (Seiler 2010: 75–90 % locker nach Zeit).
  List<DaySlot> _lowFrequency(
    List<DaySlot> out,
    Map<CalendarDay, int> minutes,
    Set<CalendarDay> intense,
    CalendarDay monday,
    CalendarDay first,
  ) {
    var training = 0;
    var hard = 0;
    var past = 0;
    for (var k = 0; k < 7; k++) {
      final d = monday.addDays(k);
      if (d.isBefore(first)) {
        if ((minutes[d] ?? 0) >= 20) training++;
        if (intense.contains(d)) hard++;
        past += minutes[d] ?? 0;
      }
    }
    for (final s in out) {
      if (s.minutes >= 20) training++;
      if (s.kind.isHard) hard++;
    }
    final total = past + out.fold(0, (a, s) => a + s.minutes);
    if ((training > lowFrequencyDays && total >= lowVolumeMinutes) ||
        hard < 2) {
      return out;
    }
    final last = out.lastIndexWhere((s) => s.kind.isHard && !s.locked);
    if (last < 0) return out;
    final s = out[last];
    return [
      for (var k = 0; k < out.length; k++)
        k == last
            ? DaySlot(
                day: s.day,
                kind: SlotKind.easy,
                minutes: s.minutes,
                sport: s.sport,
                reason:
                    'Bei $training Trainingstagen ist eine harte Einheit '
                    'genug; die lockeren Einheiten tragen den Umfang '
                    '(etwa 20 % harte Einheiten, Seiler 2010).',
              )
            : out[k],
    ];
  }

  /// XC-WOCHE-10: Nie drei Ruhetage am Stück, wenn ein freier Tag darin
  /// liegt – über die Wochengrenze hinweg. Der Tag in der Mitte der Serie
  /// bekommt eine kurze lockere Einheit, auch wenn die Woche damit etwas
  /// über ihrer Vorgabe liegt: Drei Tage ohne Reiz kosten mehr, als
  /// 30–45 lockere Minuten belasten (Trainingspraxis; Mujika & Padilla
  /// 2000: Häufigkeit erhält die Anpassung).
  List<DaySlot> _breakRestRuns(
    List<DaySlot> out,
    List<ComposerDay> week,
    bool Function(CalendarDay) restBefore,
    CalendarDay monday,
    CalendarDay first,
    int minEasy,
    SlotSport? Function(SlotKind, ComposerDay, int, Map<SlotSport, int>) pick,
  ) {
    final list = [...out];
    final byDay = {for (final d in week) d.day: d};
    int indexOf(CalendarDay d) => list.indexWhere((s) => s.day == d);
    bool rest(CalendarDay d) {
      final k = indexOf(d);
      if (k >= 0) return list[k].minutes < 20;
      if (d.isBefore(first)) return restBefore(d);
      return false; // nach dem Planhorizont unbekannt
    }

    for (var guard = 0; guard < 7; guard++) {
      List<CalendarDay>? fixable;
      var run = <CalendarDay>[];
      for (
        var d = monday.addDays(-2);
        !list.last.day.isBefore(d);
        d = d.addDays(1)
      ) {
        if (rest(d)) {
          run.add(d);
          if (run.length >= 3) {
            final options = [
              for (final r in run)
                if (indexOf(r) >= 0 &&
                    !list[indexOf(r)].locked &&
                    !(byDay[r]?.fixedRest ?? true) &&
                    !_snowOnly(byDay[r]!) &&
                    (byDay[r]?.availableMinutes ?? 0) >= 30)
                  r,
            ];
            if (options.isNotEmpty) {
              fixable = [...run];
              break;
            }
          }
        } else {
          run = [];
        }
      }
      if (fixable == null) return list;
      final options = [
        for (final r in fixable)
          if (indexOf(r) >= 0 &&
              !list[indexOf(r)].locked &&
              !(byDay[r]?.fixedRest ?? true) &&
              !_snowOnly(byDay[r]!) &&
              (byDay[r]?.availableMinutes ?? 0) >= 30)
            r,
      ];
      // Der Tag, der die Serie am besten teilt: Mitte der Serie.
      final mid = fixable[fixable.length ~/ 2];
      options.sort(
        (a, b) => a.daysUntil(mid).abs().compareTo(b.daysUntil(mid).abs()),
      );
      final day = options.first;
      final d = byDay[day]!;
      final m = _round15(math.min(d.availableMinutes, minEasy));
      list[indexOf(day)] = DaySlot(
        day: day,
        kind: SlotKind.easy,
        minutes: m,
        sport: pick(SlotKind.easy, d, m, const {}),
        reason:
            'Kurze lockere Einheit, damit keine drei Ruhetage am Stück '
            'entstehen: Regelmäßigkeit hält die Anpassung.',
      );
    }
    return list;
  }

  /// Höchstens [maxStreak] Trainingstage in Folge, über die Wochengrenze
  /// hinweg: der kürzeste lockere Tag der Serie wird Ruhetag.
  List<DaySlot> _breakStreaks(
    List<DaySlot> out,
    Map<CalendarDay, int> minutes,
    CalendarDay first,
  ) {
    var streak = 0;
    for (
      var d = first.addDays(-1);
      (minutes[d] ?? 0) >= 20;
      d = d.addDays(-1)
    ) {
      streak++;
      if (streak > 14) break;
    }
    final list = [...out];
    var run = <int>[];
    for (var k = 0; k < list.length; k++) {
      if (list[k].minutes >= 20) {
        run.add(k);
        streak++;
        if (streak > maxStreak) {
          var options = [
            for (final j in run)
              if (list[j].kind == SlotKind.easy && !list[j].locked) j,
          ];
          // Reicht die Serie schon aus den echten Tagen herüber, wird auch
          // ein harter Platz Ruhetag – die Pause geht vor dem Reiz.
          if (options.isEmpty && !list[k].locked) options = [k];
          if (options.isEmpty) continue;
          options.sort((a, b) => list[a].minutes.compareTo(list[b].minutes));
          final j = options.first;
          list[j] = DaySlot(
            day: list[j].day,
            kind: SlotKind.rest,
            minutes: 0,
            reason:
                'Nach ${_word(maxStreak)} Trainingstagen am Stück folgt ein Ruhetag. '
                'Anpassung entsteht in der Erholung.',
          );
          streak = k - j;
          run = [
            for (final r in run)
              if (r > j) r,
          ];
        }
      } else {
        streak = 0;
        run = [];
      }
    }
    return list;
  }

  bool _gapOk(CalendarDay day, bool Function(CalendarDay) isIntense) {
    for (var k = 1; k < minHardGapDays; k++) {
      if (isIntense(day.addDays(-k)) || isIntense(day.addDays(k))) {
        return false;
      }
    }
    return true;
  }

  /// Die beste Kombination aus [count] harten Tagen.
  List<ComposerDay> _pickHard(
    List<ComposerDay> candidates,
    int count,
    CalendarDay? longDay,
    bool Function(CalendarDay) isIntense, {
    bool lowVolume = false,
  }) {
    if (count <= 0 || candidates.isEmpty) return const [];
    double dayScore(ComposerDay d) {
      final best = d.sports.map(_hardSpecificity).fold(0.0, math.max);
      var s = best * 10 + math.min(d.availableMinutes, 120) / 12;
      // Bei kleinem Umfang kostet ein harter Schneetag 90 min (XC-SKI-90);
      // der Schneetag bleibt dann der lockeren Skieinheit.
      if (lowVolume && d.snow) s -= 25;
      if (longDay != null) {
        final gap = d.day.daysUntil(longDay);
        // Nach der langen Einheit sind die Speicher leer: kein harter Tag
        // direkt danach, wenn es anders geht; davor ist es vertretbar.
        if (gap == 1) s -= 2;
        if (gap == -1) s -= 8;
      }
      return s;
    }

    final sorted = [...candidates]..sort((a, b) => a.day.compareTo(b.day));
    for (var n = math.min(count, sorted.length); n >= 1; n--) {
      List<ComposerDay>? best;
      var bestScore = double.negativeInfinity;
      void search(int from, List<ComposerDay> chosen, double score) {
        if (chosen.length == n) {
          if (score > bestScore) {
            bestScore = score;
            best = [...chosen];
          }
          return;
        }
        for (var k = from; k < sorted.length; k++) {
          final d = sorted[k];
          if (chosen.isNotEmpty &&
              chosen.last.day.daysUntil(d.day) < minHardGapDays) {
            continue;
          }
          var add = dayScore(d);
          if (chosen.isNotEmpty) {
            final gap = chosen.last.day.daysUntil(d.day);
            add += gap <= 4 ? 3 : 1; // gleichmäßig verteilt
          }
          search(k + 1, [...chosen, d], score + add);
        }
      }

      search(0, const [], 0);
      if (best != null) return best!;
    }
    return const [];
  }

  static double _hardSpecificity(SlotSport s) => switch (s) {
    SlotSport.snow => 4,
    SlotSport.rollerSki => 3.5,
    SlotSport.running => 2.5, // bergauf, als Skigang möglich
    SlotSport.ercolina => 2,
    SlotSport.cycling => 1.5,
  };

  int _hardMinutes(
    ComposerDay d,
    SlotKind kind,
    int budget, {
    bool taper = false,
  }) {
    if (taper) return _round15(math.min(d.availableMinutes, 60));
    if (d.snow &&
        d.availableMinutes >= snowMinimumMinutes &&
        budget >= snowMinimumMinutes - 15) {
      return snowMinimumMinutes;
    }
    final target = kind == SlotKind.threshold ? 75 : 65;
    return _round15(
      math.min(
        d.availableMinutes,
        math.max(minHardMinutes, math.min(target, budget)),
      ),
    );
  }

  /// Die Sportart eines Platzes nach Spezifität; an lockeren Tagen mit
  /// Abwechslung ([used]: bisherige lockere Tage je Sportart).
  SlotSport? _sportFor(
    SlotKind kind,
    ComposerDay d,
    int minutes,
    Map<SlotSport, int> used, {
    bool runningOk = true,
  }) {
    var options = d.sports.where((s) {
      if (s == SlotSport.snow) return minutes >= snowMinimumMinutes;
      // Doppelstock allein trägt keine langen Einheiten; lange Läufe nur,
      // wenn nichts anderes geht (Laufumfang steigt wie ein Laufprogramm).
      if (s == SlotSport.ercolina) return minutes <= 75;
      if (s == SlotSport.running && !kind.isHard) return minutes <= 75;
      return true;
    }).toList();
    if (!runningOk && options.any((s) => s != SlotSport.running)) {
      options = [
        for (final s in options)
          if (s != SlotSport.running) s,
      ];
    }
    if (options.isEmpty) return d.sports.isEmpty ? null : d.sports.first;
    double score(SlotSport s) {
      final base = switch (kind) {
        SlotKind.long => switch (s) {
          SlotSport.snow => 5.0,
          SlotSport.rollerSki => 4.0,
          SlotSport.cycling => 2.5,
          SlotSport.running => 2.0,
          SlotSport.ercolina => 0.0,
        },
        SlotKind.threshold || SlotKind.vo2max => _hardSpecificity(s),
        _ => switch (s) {
          SlotSport.snow => 5.0,
          SlotSport.rollerSki => 4.0,
          SlotSport.ercolina => 3.2,
          SlotSport.running => 2.6,
          SlotSport.cycling => 2.4,
        },
      };
      return base - 1.1 * (used[s] ?? 0);
    }

    options.sort((a, b) => score(b).compareTo(score(a)));
    return options.first;
  }

  /// Verteilt [budget] auf [days] nach verfügbarer Zeit: jeder Tag
  /// mindestens [minEasyMinutes] (oder seine ganze Zeit), höchstens seine
  /// Zeit, gerundet auf 15 min.
  Map<CalendarDay, int> _distribute(
    List<ComposerDay> days,
    int budget,
    int minEasy, {
    bool snowBump = true,
  }) {
    final out = <CalendarDay, int>{};
    if (days.isEmpty || budget <= 0) return out;
    var open = [...days];
    var left = budget.toDouble();
    final fixed = <CalendarDay, double>{};
    // Wasserfüllung: Tage, die ihre Zeit erreichen, sind voll; der Rest
    // teilt nach Zeit.
    for (var guard = 0; guard < 10 && open.isNotEmpty; guard++) {
      final total = open.fold(0, (a, d) => a + d.availableMinutes);
      final capped = <ComposerDay>[];
      for (final d in open) {
        final share = left * d.availableMinutes / total;
        if (share >= d.availableMinutes) capped.add(d);
      }
      if (capped.isEmpty) {
        for (final d in open) {
          fixed[d.day] = left * d.availableMinutes / total;
        }
        break;
      }
      for (final d in capped) {
        fixed[d.day] = d.availableMinutes.toDouble();
        left -= d.availableMinutes;
        open.remove(d);
      }
    }
    int floorOf(ComposerDay d) => _floor(d, minEasy);

    for (final d in days) {
      var m = fixed[d.day] ?? 0;
      m = math.max(m, floorOf(d).toDouble());
      if (snowBump &&
          d.snow &&
          d.availableMinutes >= snowMinimumMinutes &&
          m >= snowMinimumMinutes - 25) {
        m = math.max(m, snowMinimumMinutes.toDouble());
      }
      out[d.day] = math.min(
        math.min(_round15(m.round()), d.availableMinutes),
        snowBump
            ? d.availableMinutes
            : math.max(taperEasyMaxMinutes, floorOf(d)),
      );
    }
    // Die Untergrenzen dürfen das Budget nicht sprengen: zuerst kürzen die
    // längsten Tage bis zu ihrer Untergrenze.
    var excess = out.values.fold(0, (a, b) => a + b) - budget;
    if (excess > 15) {
      final order = [...days]
        ..sort((a, b) => out[b.day]!.compareTo(out[a.day]!));
      for (final d in order) {
        if (excess <= 15) break;
        final m = out[d.day]!;
        final snowDay = snowBump && d.snow && m >= snowMinimumMinutes;
        final floor = math.max(floorOf(d), snowDay ? snowMinimumMinutes : 0);
        final cut = math.min(excess, m - floor) ~/ 15 * 15;
        if (cut > 0) {
          out[d.day] = m - cut;
          excess -= cut;
        }
      }
    }
    return out;
  }

  /// Kürzeste sinnvolle lockere Einheit an [d]: ein Tag nur mit Schnee
  /// braucht die Schnee-Mindestdauer, sonst ist er nicht trainierbar
  /// (XC-SKI-90).
  int _floor(ComposerDay d, int minEasy) =>
      math.min(_snowOnly(d) ? snowMinimumMinutes : minEasy, d.availableMinutes);

  static bool _snowOnly(ComposerDay d) =>
      d.snow && d.sports.every((x) => x == SlotSport.snow);

  static String _word(int n) => switch (n) {
    4 => 'vier',
    5 => 'fünf',
    6 => 'sechs',
    7 => 'sieben',
    _ => '$n',
  };

  static int _round15(int m) => m < 30 ? m : (m / 15).round() * 15;

  static int _weekday(CalendarDay d) =>
      DateTime(d.year, d.month, d.day).weekday;
}
