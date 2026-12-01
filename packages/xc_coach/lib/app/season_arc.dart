/// XC-SAISON-1 · Der Saisonbogen: vom Ziel über Phasen und Blöcke zur
/// Woche.
///
/// Der Bogen ist kein zweiter Planer. Er schreibt die Wochenvorgabe des
/// Saisonmodells ([CanonicalTodayService.weekPrescription]) bis zum Rennen
/// fort – dieselbe Steigerungsgrenze, dieselbe Entlastungswoche, derselbe
/// Taper, derselbe Intensitätsfokus – und baut jede Woche mit demselben
/// [WeekComposer]. So begründet sich jede Woche aus dem Bogen: «diese Woche
/// dient X im Block Y auf dem Weg zu Z». Was die nächsten 14 Tage planen,
/// steht im Plan; was danach kommt, ist die Prognose bei unveränderten
/// Einstellungen und plangemäßem Training. Rückmeldung (Training, HRV,
/// Laktat, Tests) ändert den Ist-Stand und damit den ganzen Bogen beim
/// nächsten Rechnen.
///
/// Blöcke (Mesozyklen): Aufbauwochen bis einschließlich der Entlastungswoche
/// (3:1, Issurin 2010), ein Phasenwechsel beginnt einen neuen Block; Taper
/// und Rennen sind ein eigener Block (Bosquet et al. 2007).
library;

import '../domain/training_plan.dart';
import '../intelligence/planning/week_composer.dart';
import '../intelligence/planning/week_quality.dart';

/// Schwerpunkt eines Blocks.
enum BlockFocus {
  threshold(
    'Schwelle entwickeln',
    'Jede harte Einheit an der Schwelle, bis zu zwei pro Woche, so oft dein '
        'Abstand zwischen harten Tagen es zulässt: Die Schwelle (LT2) '
        'bestimmt das Tempo, das du über die Renndistanz hältst. Gewählt, '
        'weil in den letzten Wochen kaum Schwellenarbeit war.',
  ),
  base(
    'Grundlage und Schwelle',
    'Umfang aufbauen, dazu eine Schwellen- und eine VO₂max-Einheit pro '
        'Woche (polarisiert, Seiler 2010).',
  ),
  specific(
    'Wettkampfspezifisch',
    'Jede Woche Arbeit zwischen den Schwellen (Schwelle oder Renntempo, '
        'Tempoteil in der langen Einheit), dazu zum Rennen hin mehr kurze '
        'harte Intervalle und die Generalprobe: Ein langes Rennen läuft '
        'zwischen den Schwellen (Sandbakk & Holmberg 2017).',
  ),
  deload(
    'Entlastung',
    'Weniger Umfang, die Intensität bleibt kurz: In der Entlastung wird die '
        'Arbeit der Aufbauwochen zu Form (3:1, Issurin 2010).',
  ),
  taper(
    'Taper und Rennen',
    'Umfang −45 %, Intensität bleibt: Frische für den Start (Bosquet et '
        'al. 2007).',
  ),
  entry(
    'Einstieg',
    'Erst Grundlage: Harte Reize kommen, sobald eigene Einheiten die '
        'Belastbarkeit zeigen.',
  ),
  open('Ohne Wettkampfziel', 'Umfang und Intensität nach deiner Woche.');

  const BlockFocus(this.title, this.purpose);
  final String title;
  final String purpose;
}

/// Eine Kalenderwoche im Bogen.
class SeasonWeek {
  const SeasonWeek({
    required this.monday,
    required this.prescription,
    required this.focus,
    required this.phase,
    required this.quality,
    this.planned = false,
    this.plannedMinutes = 0,
    this.slots = const [],
    this.hard,
  });

  final CalendarDay monday;
  final WeekPrescription prescription;
  final BlockFocus focus;

  /// «Grundlage und Aufbau», «Wettkampfspezifische Phase», «Tapering» …
  final String phase;

  /// Die Bauregel-Prüfung der Woche (XC-WOCHE-12).
  final WeekQuality quality;

  /// Liegt im gespeicherten 14-Tage-Plan (sonst Prognose).
  final bool planned;

  /// Minuten, die der Planer in die Woche legt (Haupt- und Zweiteinheiten).
  final int plannedMinutes;

  /// Die Tage der Woche, wie der Planer sie baut.
  final List<DaySlot> slots;

  /// Wie viele harte Einheiten der Planer legte und warum weniger
  /// (XC-HART-2): «Abstand», «Häufigkeit», «Zeit», «Budget» …
  final HardTrace? hard;

  int get minutes => prescription.minutes;
  int get hardCount => prescription.hard.length;
}

/// Ein Block (Mesozyklus) aus aufeinanderfolgenden Wochen.
class SeasonBlock {
  SeasonBlock(this.index, this.focus, this.phase);

  final int index;
  final BlockFocus focus;
  final String phase;
  final List<SeasonWeek> weeks = [];

  CalendarDay get start => weeks.first.monday;
  CalendarDay get end => weeks.last.monday.addDays(6);

  /// Der Schwerpunkt der Aufbauwochen (die Entlastung beendet den Block).
  String get title => focus.title;
}

/// Der Bogen vom aktuellen Montag bis zur Rennwoche.
class SeasonArc {
  const SeasonArc({
    required this.weeks,
    required this.blocks,
    this.goalName,
    this.raceDay,
  });

  final List<SeasonWeek> weeks;
  final List<SeasonBlock> blocks;
  final String? goalName;
  final CalendarDay? raceDay;

  static const empty = SeasonArc(weeks: [], blocks: []);

  SeasonBlock? blockOf(CalendarDay day) {
    final monday = day.weekStart;
    for (final b in blocks) {
      if (b.weeks.any((w) => w.monday == monday)) return b;
    }
    return null;
  }

  SeasonWeek? weekOf(CalendarDay day) =>
      weeks.where((w) => w.monday == day.weekStart).firstOrNull;

  /// Mittlere Qualitätszahl der Wochen (XC-WOCHE-12).
  double get meanQuality => weeks.isEmpty
      ? 100
      : weeks.fold(0, (a, w) => a + w.quality.score) / weeks.length;

  /// «Woche 2 von 4 im Block «Schwelle entwickeln» · 9 Wochen bis
  /// Steiralauf»: wozu die Woche von [day] dient.
  /// [short]: ohne den Zweck des Blocks (für die Wochenkarte).
  String? purposeOf(CalendarDay day, {bool short = false}) {
    final block = blockOf(day);
    final week = weekOf(day);
    if (block == null || week == null) return null;
    final n = block.weeks.indexOf(week) + 1;
    final toRace = raceDay == null
        ? null
        : (week.monday.daysUntil(raceDay!) / 7).ceil();
    final aim = toRace == null || goalName == null
        ? ''
        : toRace <= 0
        ? ' · Rennwoche: $goalName'
        : ' · noch $toRace ${toRace == 1 ? 'Woche' : 'Wochen'} bis $goalName';
    final what = week.focus == BlockFocus.deload
        ? 'Entlastungswoche'
        : 'Woche $n von ${block.weeks.length}';
    final line = '$what im Block «${block.title}»$aim';
    return short ? line : '$line. ${week.focus.purpose}';
  }

  /// Teilt [weeks] in Blöcke: eine Entlastung schließt den Block, ein
  /// Wechsel von Phase oder Schwerpunkt beginnt einen neuen.
  static List<SeasonBlock> blocksOf(List<SeasonWeek> weeks) {
    final out = <SeasonBlock>[];
    SeasonBlock? current;
    var closed = true;
    for (final w in weeks) {
      final deload = w.focus == BlockFocus.deload;
      final startsNew =
          current == null ||
          closed ||
          (!deload && (w.focus != current.focus || w.phase != current.phase));
      if (startsNew) {
        current = SeasonBlock(out.length, w.focus, w.phase);
        out.add(current);
      }
      current.weeks.add(w);
      closed = deload;
    }
    // A block that starts with its deload week takes the focus of the week
    // before it, so the title says what it recovers from.
    for (final b in out) {
      if (b.focus == BlockFocus.deload && b.index > 0) {
        final prev = out[b.index - 1];
        final merged = SeasonBlock(b.index, prev.focus, prev.phase);
        merged.weeks.addAll(b.weeks);
        out[b.index] = merged;
      }
    }
    return out;
  }
}
