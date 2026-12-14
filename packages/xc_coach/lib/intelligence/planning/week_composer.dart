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

import '../../domain/plan_span.dart';
import '../../domain/training_plan.dart';
import '../workout_selection/workout_family.dart';
import 'week_quality.dart';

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
    this.kind,
    this.sport,
    this.chargeShare = false,
  });

  /// XC-KRANK-1: der Tag nimmt mindestens den Anteil eines Trainingstags
  /// der Woche mit, auch wenn er kürzer ist (Krankheit, Wiedereinstieg):
  /// Die übrigen Tage holen die ausgefallenen Minuten nicht nach.
  final bool chargeShare;

  final int minutes;
  final bool intense;
  final String reason;

  /// XC-URLAUB-1: die Art des Platzes, wenn sie feststeht (ein Tag eines
  /// Urlaubsblocks); null: aus [minutes] und [intense].
  final SlotKind? kind;
  final SlotSport? sport;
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
    this.secondMinutes = 0,
    this.noSportMinutes = 0,
    this.recovered = false,
    this.hrvHold = false,
    this.readyReason,
    this.span,
    this.blockedReason,
    this.doseCaps = const {},
    this.restNeed,
  });

  final CalendarDay day;

  /// XC-RUHE-2: der Morgen verlangt einen zusätzlichen Ruhetag; der Satz
  /// sagt warum ([RestNeed.reason]). null: kein zusätzlicher Bedarf.
  final String? restNeed;

  /// XC-DOSIS-PLAN: die Dosis jeder Sportart an diesem Tag (aus der
  /// Historie, ohne eigenen Wochenumfang). Die Tageseinheit hält sie ein
  /// (ModalityDoseModel); plant der Wochenplan länger, zählt der
  /// Saisonbogen Minuten, die der Tag nicht zeigt. Leer: keine Grenze.
  final Map<SlotSport, int> doseCaps;

  /// XC-FOLGE-1: der Tag fällt aus, weil gestern dieselbe Belastung war und
  /// der Tag keine andere Sportart hat; der Satz sagt warum.
  final String? blockedReason;

  /// Der Tag ohne [remove]; bleibt keine Sportart, ein Ruhetag mit [why].
  ComposerDay _without(Set<SlotSport> remove, String why) {
    final left = sports.difference(remove);
    return ComposerDay(
      day: day,
      availableMinutes: left.isEmpty ? 0 : availableMinutes,
      sports: left,
      fixedRest: fixedRest,
      locked: locked,
      exception: exception,
      secondMinutes: left.isEmpty ? 0 : secondMinutes,
      noSportMinutes: noSportMinutes,
      recovered: recovered,
      hrvHold: hrvHold,
      readyReason: readyReason,
      span: span,
      blockedReason: left.isEmpty ? why : blockedReason,
      doseCaps: doseCaps,
      restNeed: restNeed,
    );
  }

  /// XC-URLAUB-1: der eingetragene Zeitraum (Urlaub, Trainingslager,
  /// Reise), zu dem der Tag gehört; der Planer plant ihn als Block.
  final PlanSpan? span;

  ComposerDay _lock(LockedDay locked) => ComposerDay(
    day: day,
    availableMinutes: availableMinutes,
    sports: sports,
    fixedRest: false,
    locked: locked,
    exception: exception,
    secondMinutes: secondMinutes,
    noSportMinutes: noSportMinutes,
    recovered: recovered,
    hrvHold: hrvHold,
    readyReason: readyReason,
    span: span,
    blockedReason: blockedReason,
    doseCaps: doseCaps,
    restNeed: restNeed,
  );

  /// XC-ERHOLUNG-3: heute früh gemessen erholt (HRV der Nacht und ihr
  /// Trend, Ruhepuls und Schlaf im eigenen Normalbereich). Dann gilt für
  /// diesen Tag der Standardabstand ([WeekComposer.standardHardGapDays]),
  /// nicht der persönliche längere Abstand der Vorschau.
  final bool recovered;

  /// XC-HRV-1: this morning's HRV (night or seven-day mean) is below the
  /// athlete's normal range: no hard session today.
  final bool hrvHold;

  /// XC-HRV-1: the sentence why this morning releases the hard session
  /// (signal and values); null: the standard sentence.
  final String? readyReason;

  /// XC-GATE-1: eingetragene Zeit, die keine Sportart füllen kann (nur Ski
  /// und unter 90 min); [availableMinutes] ist dann 0.
  final int noSportMinutes;

  /// XC-DOPPEL-1: das zweite Zeitfenster des Tages (Früh, Mittag, Abend)
  /// aus der Trainingswoche; 0: kein zweites Fenster.
  final int secondMinutes;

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
    this.missedHard = false,
    this.sports = const {},
  });
  final CalendarDay day;
  final int minutes;
  final bool intense;

  /// XC-FOLGE-1: die Sportarten des Tages – trainiert, oder ohne
  /// aufgezeichnete Einheit die, die der Plan an dem Tag gezeigt hat (die
  /// Uhr- oder Gerätedaten kommen oft erst später an).
  final Set<SlotSport> sports;

  /// XC-HART-1: this calendar week's plan showed a hard session here and
  /// it was not trained. It counts toward the week's hard sessions (a
  /// missed key session is dropped, not stacked onto the next days), but
  /// not for the spacing: no hard work happened.
  final bool missedHard;

  /// Davon gelaufen (XC-UMFANG-LAUF).
  final int runningMinutes;
}

/// XC-HART-2 · Wie viele harte Einheiten eine Woche vorsah, wie viele
/// schon vorbei sind (gemacht oder vorgeschlagen), wie viele der Planer noch
/// legt, und warum weniger, wenn weniger.
class HardTrace {
  const HardTrace({
    required this.monday,
    required this.wanted,
    required this.done,
    required this.placed,
    this.reason,
  });
  final CalendarDay monday;
  final int wanted, done, placed;

  /// «Kleinumfang», «Abstand», «Zeit», «Häufigkeit», «Budget», «Serie».
  final String? reason;

  int get missing => math.max(0, wanted - done - placed);
}

/// Die Vorgabe einer Kalenderwoche aus dem Saisonmodell.
class WeekPrescription {
  const WeekPrescription({
    required this.minutes,
    this.hard = const [SlotKind.threshold, SlotKind.vo2max],
    this.longMinutes = 0,
    this.label = '',
    this.taper = false,
    this.deload = false,
    this.rehearsal = false,
    this.longMax,
    this.limit = '',
    this.midFirst = false,
  });

  /// XC-TEMPO-4: time between the thresholds matters more than VO₂max this
  /// week (pyramidal model, more than three weeks to the race). A VO₂max
  /// session that would sit right before the long session becomes a
  /// threshold session: the long session after it cannot carry its tempo
  /// part, and the week would miss its middle zone.
  final bool midFirst;

  /// XC-TAPER-2: upper limit of the long session that no later pass (own
  /// volume, regain) may lift; null: none.
  final int? longMax;

  /// Entlastungswoche: der Umfang sinkt, die eine harte Einheit bleibt
  /// (XC-HART-3).
  final bool deload;

  /// XC-GENERALPROBE-1: die lange Einheit dieser Woche ist die Generalprobe
  /// für das Hauptrennen.
  final bool rehearsal;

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
    this.secondMinutes = 0,
    this.secondSport,
    this.secondNote = '',
    this.guarded = false,
  });

  final CalendarDay day;
  final SlotKind kind;

  /// XC-FOLGE-1: Ruhetag, weil eine Schutzregel die Sportarten des Tages
  /// pausiert (gestern dieselbe Sportart, Laufgrenze) und keine andere
  /// eingetragen ist – die Verfügbarkeit formt ihn, nicht der Planer.
  final bool guarded;

  /// Minuten der Haupteinheit; die Zweiteinheit steht in [secondMinutes].
  final int minutes;

  /// XC-DOPPEL-1: lockere Zweiteinheit im zweiten Zeitfenster; 0: keine.
  final int secondMinutes;
  final SlotSport? secondSport;

  /// Warum ein zweites Fenster an diesem Tag nicht genutzt wird.
  final String secondNote;

  /// Haupt- und Zweiteinheit.
  int get totalMinutes => minutes + secondMinutes;

  DaySlot copyWith({
    int? minutes,
    SlotSport? sport,
    int? secondMinutes,
    SlotSport? secondSport,
    String? secondNote,
    String? reason,
  }) => DaySlot(
    day: day,
    kind: kind,
    minutes: minutes ?? this.minutes,
    sport: sport ?? this.sport,
    reason: reason ?? this.reason,
    locked: locked,
    secondMinutes: secondMinutes ?? this.secondMinutes,
    secondSport: secondMinutes == 0 ? null : secondSport ?? this.secondSport,
    secondNote: secondNote ?? this.secondNote,
    guarded: guarded,
  );

  /// Bevorzugte Sportart; null bei Ruhe oder festem Tag.
  final SlotSport? sport;

  /// Warum dieser Platz, in einem Satz für den Athleten.
  final String reason;

  /// Der Tag stand schon fest (Rennen, eigene Einheit, trainiert).
  final bool locked;

  bool get isTraining => minutes > 0;

  @override
  String toString() =>
      '${day.key} ${kind.name}${sport == null ? '' : '/${sport!.name}'} $minutes'
      '${secondMinutes == 0 ? '' : ' + ${secondSport?.name} $secondMinutes'}';
}

class WeekComposer {
  /// Longest hard day: intervals plus a longer easy part around them.
  static const maxHardSlotMinutes = 120;

  /// XC-UMFANG-4: the athlete set his own weekly volume and switched the
  /// Steigerungsgrenze off – minutes the easy days cannot carry go to the
  /// long session and the hard days instead of being dropped.
  final bool fillWeek;

  /// XC-ERCOLINA-1: longest Ercolina session the athlete's dose allows
  /// (ModalityDoseModel: longest observed plus one catalogue step).
  final int ercolinaMaxMinutes;

  /// XC-ERCOLINA-3: Ercolina sessions a week – the athlete's own frequency
  /// (training blocks in 28 days / 4, one or two). The second one comes
  /// only as a programme after a main session, so no minutes are lost.
  final int ercolinaPerWeek;

  /// XC-ERCOLINA-3: why the Ercolina session has its length – the dose
  /// model's step (30, 35, 40 … min) in one sentence, shown with the day.
  final String? ercolinaDoseReason;

  /// XC-ERCOLINA-3: the main part of a day with an Ercolina programme
  /// directly after it – one day in two parts, not a short session on its
  /// own (Trainingspraxis).
  static const combinedMainMinutes = 30;

  /// XC-WOCHE-11: an easy day carries at most the mean session of a
  /// six-day week, between 90 and 135 min (below a very long session), before extra minutes lengthen
  /// single days. World-class XC skiers train 10–14 sessions a week; volume
  /// rises through frequency and mid-length sessions, with one long session
  /// (Sandbakk & Holmberg 2017, doi:10.1123/ijspp.2016-0749; Solli et al.
  /// 2017, doi:10.3389/fphys.2017.01069). The exact cap is Trainingspraxis.
  /// A day beside the long session stays at most [neighbourShare] of it.
  /// XC-TAPER-2: when the race-duration cap holds the long session down,
  /// the day beside may reach it (below a very long session), so an own
  /// volume still finds room.
  static int _besideLongLimit(int longMinutes, WeekPrescription p) {
    final share = (longMinutes * neighbourShare).round();
    final cap = p.longMax;
    return cap != null && longMinutes >= cap
        ? math.max(share, longMinutes)
        : share;
  }

  static int mediumSessionCap(int weekMinutes) =>
      (((weekMinutes / 6) / 15).round() * 15).clamp(
        90,
        WeekQuality.veryLongMinutes - 15,
      );

  /// Longest easy session of a sport: Ercolina by the athlete's dose, an
  /// easy run at most 75 min (bones and tendons, Nielsen et al. 2014).
  static int sportCap(SlotSport? sport, [int ercolina = 75]) => switch (sport) {
    SlotSport.ercolina => ercolina,
    SlotSport.running => 75,
    _ => 1 << 20,
  };

  /// [sportCap] and the dose of [sport] on [d] (XC-DOSIS-PLAN).
  int _capOn(ComposerDay? d, SlotSport? sport) => math.min(
    sportCap(sport, ercolinaMaxMinutes),
    d?.doseCaps[sport] ?? 1 << 20,
  );

  /// XC-WOCHE-11: a day beside the long session is at most this share of
  /// it (Trainingspraxis: no two very long days in a row).
  static const neighbourShare = 0.6;

  /// XC-DOPPEL-1: a second session is easy and at most this long.
  static const maxSecondMinutes = 60;
  static const minSecondMinutes = 20;

  /// XC-ERCOLINA-1: the shortest Ercolina programme (E1 Technik).
  static const minErcolinaMinutes = 25;

  /// XC-ERCOLINA-2: the easy Ercolina programmes the device knows (SD card):
  /// Technik 20 and 25 min, E4 55 min, E6 75 min. The Ercolina runs fixed
  /// programmes, so an easy Ercolina day has one of these lengths; a 45-min
  /// Ercolina day became the 25-min technique unit and lost 20 minutes.
  ///
  /// XC-ERCOLINA-3: plus the free easy double-poling steps 30 to 50 min
  /// (fam_ercolina_dp_easy), which need no programme.
  static final List<int> ercolinaEasyMinutes = {
    for (final v in WorkoutFamily.ercolinaVariantsOfTypes(const {
      'TECH',
      'LONG',
      'BASE',
    }))
      v.totalDurationMinutes,
    for (final f in WorkoutFamily.standardFamilies)
      if (f.id == 'fam_ercolina_dp_easy')
        for (final v in f.allowedVariants) v.totalDurationMinutes,
  }.toList()..sort();

  /// XC-LAUFHART-1: the Ercolina VO₂max programmes (E5 35 min, E10 62 min).
  /// A VO₂max day goes to the Ercolina only when one of them fills it
  /// (at most 15 min short): a 60-min day became the 35-min programme and
  /// lost 25 minutes; the Rolle or the snow carry it instead.
  static final List<int> ercolinaVo2Minutes = [
    for (final v in WorkoutFamily.ercolinaVariantsOfTypes(const {'VO2'}))
      v.totalDurationMinutes,
  ];

  /// XC-FOLGE-1: the Ercolina programmes for a threshold day (E2 Kraft-
  /// ausdauer 40 min, E14 60 min, E9 95 min …). Below the shortest one no
  /// threshold session fitted the dose: with a 30-min dose the plan showed
  /// a threshold day and the day became easy double-poling.
  /// XC-SCHWELLE-2: below E2 the threshold scaled to the dose (25–35 min).
  static final List<int> ercolinaThresholdMinutes = [
    for (final v in [
      ...WorkoutFamily.ercolinaScaledThresholdVariants(),
      ...WorkoutFamily.ercolinaVariantsOfTypes(const {
        'EB',
        'TEMPO',
        'THRESHOLD',
        'OVERUNDER',
        'PROGRESSION',
      }),
    ])
      v.totalDurationMinutes,
  ];

  bool _ercolinaThresholdFits(int minutes) => ercolinaThresholdMinutes.any(
    (m) => m <= minutes && m <= ercolinaMaxMinutes,
  );

  bool _ercolinaVo2Fits(int minutes) => ercolinaVo2Minutes.any(
    (m) => m <= minutes && m >= minutes - 15 && m <= ercolinaMaxMinutes,
  );

  /// The longest easy Ercolina programme up to [minutes] and the dose.
  int? _ercolinaUpTo(int minutes) => ercolinaEasyMinutes
      .where((m) => m <= minutes && m <= math.min(75, ercolinaMaxMinutes))
      .lastOrNull;

  /// An easy Ercolina programme that fills [minutes] (at most 10 min short).
  int? _ercolinaFit(int minutes) => switch (_ercolinaUpTo(minutes)) {
    final m? when m >= minutes - 10 => m,
    _ => null,
  };

  const WeekComposer({
    this.minEasyMinutes = 45,
    this.minHardGapDays = 3,
    this.maxStreak = 6,
    this.minHardMinutes = 60,
    this.fillWeek = false,
    this.ercolinaMaxMinutes = 75,
    this.ercolinaPerWeek = 1,
    this.ercolinaDoseReason,
    this.snowMinimumMinutes = 90,
    this.lowFrequencyDays = 4,
    this.lowVolumeMinutes = 240,
    this.runningFactor,
    this.runningFloorMinutes = 90,
    this.hardOnFoot = true,
  });

  /// XC-LAUFHART-1: false – the athlete wants no hard sessions on foot at
  /// all (Einstellungen › Intensitätsmodell); true – [hardRunningOk]
  /// decides from the running of the weeks before.
  final bool hardOnFoot;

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

  /// XC-SAISON-1 · Die längste lockere Einheit im Taper wächst mit dem
  /// Taper-Umfang: ein Siebtel der Woche, 45–120 min. Mit festen 60 min
  /// legte der Planer in der ersten Taperwoche eines 12-h-Athleten 270
  /// statt 431 min (−58 % statt −45 %): der Taper folgte der Kappung, nicht
  /// der Vorgabe (Bosquet et al. 2007: −41 bis −60 %).
  ///
  /// Ein Sechstel, nicht ein Siebtel: Die Woche hat mindestens einen
  /// Ruhetag. Mit einem Siebtel trugen sechs Tage höchstens 6 × 60 min, und
  /// Jans Taperwoche (Build 66, Vorgabe 445 min) lag bei 345 min.
  static int taperEasyCap(int weekMinutes) =>
      _round15((weekMinutes / 6).round()).clamp(45, 120);

  /// Unter diesem Wochenumfang eine harte Einheit, keine eigene lange.
  final int lowVolumeMinutes;

  /// Bis zu so vielen Trainingstagen pro Woche gibt es eine harte Einheit.
  final int lowFrequencyDays;

  /// Keine lockere Einheit unter dieser Dauer (Trainingspraxis: kürzere
  /// Einheiten bringen kaum aeroben Reiz und zerstückeln die Woche).
  final int minEasyMinutes;

  /// Abstand zwischen harten Tagen in Tagen: 3 = zwei lockere Tage
  /// dazwischen (Walther et al. 2025: 3,6 Tage in der Vorbereitung).
  /// Ein größerer Wert ist die Planungsannahme für die Vorschau; ein Tag,
  /// der heute früh gemessen erholt ist ([ComposerDay.recovered]), braucht
  /// nur [standardHardGapDays] (XC-ERHOLUNG-3).
  final int minHardGapDays;

  /// Der Standardabstand: zwei lockere Tage zwischen harten Tagen.
  static const standardHardGapDays = 3;

  /// XC-ERHOLUNG-3: der Abstand, den [d] braucht.
  int gapFor(ComposerDay d) => d.recovered
      ? math.min(minHardGapDays, releasedHardGapDays)
      : minHardGapDays;

  /// XC-HRV-1: a day the morning's HRV releases needs one easy day since
  /// the last hard one, not the planned spacing. HRV-guided training puts
  /// the hard session on the day the HRV is in its normal range (Kiviniemi
  /// et al. 2007; Vesterinen et al. 2016; Javaloyes et al. 2019); at least
  /// one easy day between hard ones is Trainingspraxis.
  static const releasedHardGapDays = 2;

  /// Start of the sentence a long session after a hard day carries.
  static const longAfterHardMarker = 'Sie folgt auf den harten Tag';

  /// Höchstens so viele Trainingstage in Folge (XC-WOCHE-1).
  final int maxStreak;

  /// Kürzeste Dauer eines harten Tages: Einlaufen, Intervalle, Auslaufen.
  final int minHardMinutes;

  /// XC-SKI-90: Auf Schnee mindestens so lange, weil sich die Anfahrt lohnen
  /// muss.
  final int snowMinimumMinutes;

  /// XC-SKI-MIN: harte Einheiten auf Schnee dauern mindestens 90 min
  /// (Intervalle mit ruhigem Ausgleiten, Stufentest), auch wenn der Athlet
  /// lockere Skieinheiten kürzer plant.
  int get snowHardMinutes => math.max(90, snowMinimumMinutes);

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
    void Function(HardTrace trace)? onHard,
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
    final missedHard = <CalendarDay>{
      for (final p in past)
        if (p.missedHard) p.day,
    };
    // XC-FOLGE-1: welche Sportarten an einem Tag waren (echt, gezeigt oder
    // geplant), damit derselbe Reiz nicht zweimal hintereinander kommt.
    final sportsOn = <CalendarDay, Set<SlotSport>>{
      for (final p in past)
        if (p.sports.isNotEmpty) p.day: p.sports,
    };
    // Vor dem ersten bekannten Tag ist nichts bekannt – kein Ruhetag.
    final historyStart = past.isEmpty
        ? days.first.day
        : past.map((p) => p.day).reduce((a, b) => a.isBefore(b) ? a : b);
    bool restBefore(CalendarDay d) =>
        !d.isBefore(historyStart) && (minutes[d] ?? 0) < 20;
    final result = <DaySlot>[];
    final spanSlots = <CalendarDay, DaySlot>{};
    var i = 0;
    while (i < days.length) {
      final monday = days[i].day.weekStart;
      final week = <ComposerDay>[];
      while (i < days.length && days[i].day.weekStart == monday) {
        week.add(days[i]);
        i++;
      }
      var p = prescriptionOf(monday, Map.unmodifiable(minutes));
      // XC-URLAUB-1: ein Zeitraum wird als Ganzes geplant, sobald sein
      // erster Tag an der Reihe ist – auch über die Wochengrenze. Seine Tage
      // stehen danach fest wie ein Rennen; die Woche plant um sie herum.
      for (final d in week) {
        final s = d.span;
        if (s == null || d.locked != null || spanSlots.containsKey(d.day)) {
          continue;
        }
        spanSlots.addAll(
          _planSpan(
            s,
            [
              for (final x in days)
                if (x.span?.id == s.id && x.locked == null) x,
            ],
            p,
            minutes,
            intense,
          ),
        );
        // Nach einem Trainingsblock zwei lockere Tage (Trainingspraxis): der
        // letzte Tag zählt für den Abstand wie ein harter Tag. Nach einer
        // Pause ist der Athlet ausgeruht; die Steigerungsgrenze hält den
        // Umfang der Woche danach.
        if (s.kind == SpanKind.block && s.days >= 3) intense.add(s.to);
      }
      for (var k = 0; k < week.length; k++) {
        if (spanSlots[week[k].day] case final slot?) {
          week[k] = week[k]._lock(
            LockedDay(
              minutes: slot.minutes,
              intense: slot.kind.isHard,
              reason: slot.reason,
              kind: slot.kind,
              sport: slot.sport,
            ),
          );
        }
      }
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
          deload: p.deload,
          rehearsal: p.rehearsal,
          longMax: p.longMax,
          limit: p.limit,
        );
      }
      // XC-URLAUB-1: Tage eines Zeitraums tragen ihre eigenen Minuten; die
      // übrigen Tage nur ihren Anteil der Woche – eine Pause schiebt ihren
      // Umfang nicht auf die Tage davor, ein Trainingsblock nimmt ihnen
      // nichts weg.
      final inSpan = [
        for (final d in week)
          if (spanSlots.containsKey(d.day)) spanSlots[d.day]!,
      ];
      if (inSpan.isNotEmpty) {
        final shownDays = monday.daysUntil(week.last.day) + 1;
        final rest = (shownDays - inSpan.length) / shownDays;
        final spanHard = inSpan.where((x) => x.kind.isHard).length;
        p = WeekPrescription(
          minutes:
              (p.minutes * rest).round() +
              inSpan.fold(0, (a, x) => a + x.minutes),
          hard: p.hard
              .take(
                math.min(
                  p.hard.length,
                  spanHard + (p.hard.length * rest).round(),
                ),
              )
              .toList(),
          longMinutes: p.longMinutes,
          label: p.label,
          taper: p.taper,
          deload: p.deload,
          rehearsal: p.rehearsal,
          longMax: p.longMax,
          limit: p.limit,
          midFirst: p.midFirst,
        );
      }
      // XC-FOLGE-1: der erste Plantag nach einem echten Tag mit derselben
      // Belastung bekommt eine andere Sportart, sonst Ruhe – vor dem
      // Verteilen, damit sein Umfang an die anderen Tage geht.
      final regularRunner = hardRunningOk(running, monday);
      for (var k = 0; k < week.length; k++) {
        final d = week[k];
        if (d.locked != null) continue;
        final before = sportsOn[d.day.addDays(-1)];
        if (before == null) continue;
        final remove = _repeatAvoid(before, regularRunner);
        // Ercolina twice in a row only where the day has nothing else.
        if (d.sports.difference(remove).isEmpty &&
            d.sports.contains(SlotSport.ercolina)) {
          remove.remove(SlotSport.ercolina);
        }
        if (remove.intersection(d.sports).isEmpty) continue;
        week[k] = d._without(
          remove,
          _repeatReason(before.intersection(remove), restDay: true),
        );
      }
      HardTrace? trace;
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
      final budgetLeft =
          p.minutes -
          [
            for (var d = monday; d.isBefore(week.first.day); d = d.addDays(1))
              minutes[d] ?? 0,
          ].fold<int>(0, (a, b) => a + b);
      final beforeSports = sportsOn[week.first.day.addDays(-1)] ?? const {};
      final sequenced = _sequence(
        week,
        _finalGuards(
          week,
          _ercolinaPrograms(
            week,
            _composeWeek(
              week,
              p,
              minutes,
              intense,
              restBefore,
              runLeft,
              missedHard,
              onHard == null ? null : (t) => trace = t,
              hardOnFoot && hardRunningOk(running, monday),
            ),
          ),
          taper: p.taper,
          pastMinutes: (d) => minutes[d] ?? 0,
          budget: budgetLeft,
          before: beforeSports,
        ),
        before: beforeSports,
        regularRunner: regularRunner,
        runLeft: runLeft,
      );
      // XC-FOLGE-1: an Ercolina the sequence moved off a day after an
      // Ercolina day comes back on a day with no Ercolina beside it.
      final slots = _finalGuards(
        week,
        sequenced,
        taper: p.taper,
        pastMinutes: (d) => minutes[d] ?? 0,
        budget: budgetLeft,
        before: beforeSports,
      );
      // A hard day the sequence had to rest (yesterday the same sport, no
      // other sport that carries it) is a hard session fewer – with reason.
      if (trace case final t?) {
        final placed = slots.where((s) => s.kind.isHard && !s.locked).length;
        onHard!(
          placed >= t.placed
              ? t
              : HardTrace(
                  monday: t.monday,
                  wanted: t.wanted,
                  done: t.done,
                  placed: placed,
                  reason: t.reason ?? 'Sportarten',
                ),
        );
      }
      for (final s in slots) {
        sportsOn[s.day] = {
          if (s.minutes > 0 && s.sport != null) s.sport!,
          if (s.secondMinutes > 0 && s.secondSport != null) s.secondSport!,
        };
      }
      // Diagnose für das Release-Gate auf echten Daten (keine
      // Gesundheitswerte): Eingaben und Ergebnis je Woche, für den
      // 14-Tage-Plan und den Saisonbogen.
      if (const bool.fromEnvironment('XC_COMPOSER_PRINT')) {
        String k(CalendarDay d) => d.key.substring(5);
        // ignore: avoid_print
        print(
          'composer ${monday.key} p=${p.minutes}/'
          '${p.hard.map((h) => h.name).join(',')}/long${p.longMinutes}'
          '${p.taper ? '/taper' : ''}${p.deload ? '/deload' : ''}'
          '${p.rehearsal ? '/rehearsal' : ''} days=${[for (final d in week) '${k(d.day)}:${d.availableMinutes}${d.fixedRest ? 'R' : ''}${d.locked != null ? 'L${d.locked!.minutes}${d.locked!.intense ? 'i' : ''}' : ''}${d.exception ? 'X' : ''}{${d.sports.map((x) => x.name).join(',')}}'].join(' ')}'
          ' intense=${[for (final d in intense)
            if (!d.isBefore(monday.addDays(-7)) && d.isBefore(monday.addDays(7))) k(d)].join(',')}'
          ' -> ${[for (final s in slots) '${k(s.day)}:${s.kind.name}${s.minutes}${s.sport?.name ?? ''}'].join(' ')}',
        );
      }
      for (final s in slots) {
        minutes[s.day] = s.totalMinutes;
        final run =
            (s.sport == SlotSport.running ? s.minutes : 0) +
            (s.secondSport == SlotSport.running ? s.secondMinutes : 0);
        if (run > 0) running[s.day] = run;
        // XC-GENERALPROBE-1: the rehearsal (long with race-pace blocks)
        // keeps the next hard day at a distance like a hard day.
        if (s.kind.isHard ||
            (s.locked && _lockedIntense(week, s.day)) ||
            (p.rehearsal && s.kind == SlotKind.long)) {
          intense.add(s.day);
        }
      }
      result.addAll(slots);
    }
    return result;
  }

  /// XC-FOLGE-1 · Was nach einem Tag mit [before] nicht direkt folgt:
  /// - Ercolina nach Ercolina: derselbe Doppelstock belastet Arme,
  ///   Schultern und Rumpf zweimal hintereinander; ein Tag dazwischen
  ///   (Trainingspraxis). Jan, 1.12.2026: «gestern Ercolina und heute soll
  ///   ich schon wieder Ercolina trainieren».
  /// - Laufen nach Laufen, solange der Athlet nicht regelmäßig läuft
  ///   ([hardRunningOk]: in jeder der letzten drei Wochen an zwei Tagen):
  ///   Knochen und Sehnen passen sich langsamer an als Herz und Kreislauf
  ///   (Nielsen et al. 2014); der Tag dazwischen ist Trainingspraxis.
  /// Ski und Rollski dürfen folgen: Skifahren an Folgetagen ist der Sport.
  static Set<SlotSport> _repeatAvoid(
    Set<SlotSport> before,
    bool regularRunner,
  ) => {
    if (before.contains(SlotSport.ercolina)) SlotSport.ercolina,
    if (before.contains(SlotSport.running) && !regularRunner) SlotSport.running,
  };

  /// Ein Satz, warum der Tag nicht wieder [sports] hat.
  static String _repeatReason(Set<SlotSport> sports, {bool restDay = false}) {
    final parts = [
      if (sports.contains(SlotSport.running))
        'Gestern Laufen: Solange du nicht regelmäßig läufst, folgt kein '
            'zweiter Lauftag direkt darauf – Knochen und Sehnen brauchen den '
            'Tag dazwischen (Nielsen et al. 2014; Abstand: Trainingspraxis).',
      if (sports.contains(SlotSport.ercolina))
        'Gestern Ercolina: Arme, Schultern und Rumpf bekommen einen Tag Pause '
            'vom Doppelstock (Trainingspraxis).',
    ];
    return [
      ...parts,
      if (restDay)
        'Heute ist keine andere Sportart eingetragen, deshalb Ruhetag. Mit '
            'Rad, Rollski oder Ercolina in der Trainingswoche plant der Coach '
            'hier eine andere Einheit.',
    ].join(' ');
  }

  /// XC-FOLGE-1 · Der letzte Schritt jeder Woche, nach allen Pässen, die
  /// Sportarten setzen: kein Ercolina- und (ohne Laufbasis) kein Lauftag
  /// direkt nach demselben Reiz – Haupt- oder Zweiteinheit, echt oder
  /// geplant. Die Einheit bekommt eine andere Sportart des Tages, sonst wird
  /// der Tag Ruhetag; nur die einzige Ercolina der Woche bleibt, wenn der
  /// Tag nichts anderes hat. Dazu hält die Laufgrenze ([runLeft]) auch an
  /// Tagen, an denen nur Laufen eingetragen ist: vorher lief der Tag dann
  /// trotzdem voll (Karina, 1.12.2026: 60 min Laufen am Tag nach 60 min
  /// Laufen, ohne Laufpraxis).
  List<DaySlot> _sequence(
    List<ComposerDay> week,
    List<DaySlot> slots, {
    required Set<SlotSport> before,
    required bool regularRunner,
    int? runLeft,
  }) {
    final out = [...slots]..sort((a, b) => a.day.compareTo(b.day));
    var prev = before;
    var runs = runLeft;
    int ercolinaCount() => out.fold(
      0,
      (n, s) =>
          n +
          (s.minutes > 0 && s.sport == SlotSport.ercolina ? 1 : 0) +
          (s.secondMinutes > 0 && s.secondSport == SlotSport.ercolina ? 1 : 0),
    );
    for (var k = 0; k < out.length; k++) {
      var s = out[k];
      final d = week.where((w) => w.day == s.day).firstOrNull;
      final avoid = _repeatAvoid(prev, regularRunner);
      // XC-SKI-MIN: a pass that shortened a ski day below the athlete's
      // shortest session on snow (deload, budget) gives it to another
      // sport of the day.
      if (d != null &&
          !s.locked &&
          s.minutes > 0 &&
          s.sport == SlotSport.snow &&
          s.minutes < snowMinimumMinutes) {
        // A double day whose two sessions together reach the minimum
        // becomes one ski session: the most specific training of the day.
        final whole = s.minutes + s.secondMinutes;
        if (s.secondMinutes > 0 &&
            whole >= snowMinimumMinutes &&
            whole <= d.availableMinutes) {
          s = DaySlot(
            day: s.day,
            kind: s.kind,
            minutes: whole,
            sport: SlotSport.snow,
            reason: s.reason,
          );
        }
      }
      if (d != null &&
          !s.locked &&
          s.minutes > 0 &&
          s.sport == SlotSport.snow &&
          s.minutes < snowMinimumMinutes) {
        final other = _sportFor(
          SlotKind.easy,
          ComposerDay(
            day: d.day,
            availableMinutes: d.availableMinutes,
            sports: {...d.sports}
              ..remove(SlotSport.snow)
              ..removeAll({
                if (s.secondMinutes > 0 && s.secondSport != null)
                  s.secondSport!,
              }),
          ),
          s.minutes,
          const {},
          runningOk: runs == null || s.minutes <= runs + 15,
        );
        if (other != null && other != SlotSport.snow) {
          s = DaySlot(
            day: s.day,
            kind: s.kind.isHard ? s.kind : SlotKind.easy,
            minutes: other == SlotSport.ercolina
                ? (_ercolinaUpTo(s.minutes) ?? s.minutes)
                : s.minutes,
            sport: other,
            reason: s.reason,
            secondMinutes: s.secondMinutes,
            secondSport: s.secondSport,
            secondNote: s.secondNote,
          );
        } else {
          s = DaySlot(
            day: s.day,
            kind: SlotKind.rest,
            minutes: 0,
            reason:
                'Auf Schnee mindestens $snowMinimumMinutes min; so viel '
                'trägt die Woche heute nicht.',
          );
        }
      }
      if (d != null && !s.locked && s.minutes > 0) {
        if (avoid.contains(s.sport) &&
            !(s.sport == SlotSport.ercolina &&
                d.sports.difference(avoid).isEmpty)) {
          final other = d.sports.difference(avoid);
          final alt = other.isEmpty
              ? null
              : _sportFor(
                  s.kind,
                  ComposerDay(
                    day: d.day,
                    availableMinutes: d.availableMinutes,
                    sports: other,
                  ),
                  s.minutes,
                  const {},
                  runningOk:
                      (runs == null || s.minutes <= runs + 15) &&
                      (!s.kind.isHard || (hardOnFoot && regularRunner)),
                );
          if (alt != null &&
              other.contains(alt) &&
              (alt != SlotSport.snow ||
                  s.minutes >=
                      (s.kind.isHard ? snowHardMinutes : snowMinimumMinutes))) {
            s = DaySlot(
              day: s.day,
              kind: s.kind,
              minutes: alt == SlotSport.ercolina && !s.kind.isHard
                  ? math.min(s.minutes, _ercolinaUpTo(s.minutes) ?? s.minutes)
                  : s.minutes,
              sport: alt,
              reason:
                  '${_repeatReason(prev.intersection(avoid))} '
                  '${s.reason}',
              secondMinutes: s.secondMinutes,
              secondSport: s.secondSport,
              secondNote: s.secondNote,
            );
          } else {
            final moved = s.kind.isHard ? null : _relocate(week, out, k, s);
            if (moved != null) out[moved.$1] = moved.$2;
            s = DaySlot(
              day: s.day,
              kind: SlotKind.rest,
              minutes: 0,
              guarded: true,
              reason: moved != null
                  ? '${_repeatReason(prev.intersection(avoid))} Die Einheit '
                        'steht deshalb am ${_weekdayShort(moved.$2.day)}.'
                  : _repeatReason(prev.intersection(avoid), restDay: true),
            );
          }
        }
        // The running limit also on days that have nothing but running.
        if (s.sport == SlotSport.running &&
            runs != null &&
            s.minutes > runs + 15) {
          final m = (runs + 15) ~/ 15 * 15;
          s = m >= 30
              ? DaySlot(
                  day: s.day,
                  kind: s.kind.isHard ? SlotKind.easy : s.kind,
                  minutes: math.min(m, s.minutes),
                  sport: s.sport,
                  reason: s.reason,
                  secondMinutes: s.secondMinutes,
                  secondSport: s.secondSport,
                  secondNote: s.secondNote,
                )
              : DaySlot(
                  day: s.day,
                  kind: SlotKind.rest,
                  minutes: 0,
                  guarded: true,
                  reason:
                      'Mehr Laufen wäre diese Woche ein zu großer Sprung: '
                      'Laufen steigt höchstens um '
                      '${((runningFactor ?? 1.3) * 100 - 100).round()} % pro '
                      'Woche (Nielsen et al. 2014). Mit Rad, Rollski oder '
                      'Ercolina in der Trainingswoche plant der Coach hier '
                      'eine andere Einheit.',
                );
        }
      }
      // A second session in yesterday's sport takes another easy sport of
      // the day (Rad), else it goes. The week's
      // only Ercolina stays.
      if (!s.locked &&
          s.secondMinutes > 0 &&
          avoid.contains(s.secondSport) &&
          !(s.secondSport == SlotSport.ercolina && ercolinaCount() <= 1)) {
        final sports = d?.sports ?? const <SlotSport>{};
        final e = _ercolinaUpTo(s.secondMinutes);
        s =
            sports.contains(SlotSport.cycling) &&
                !avoid.contains(SlotSport.cycling) &&
                s.sport != SlotSport.cycling
            ? s.copyWith(secondSport: SlotSport.cycling)
            : sports.contains(SlotSport.ercolina) &&
                  !prev.contains(SlotSport.ercolina) &&
                  s.sport != SlotSport.ercolina &&
                  e != null &&
                  e >= s.secondMinutes - 10
            ? s.copyWith(secondMinutes: e, secondSport: SlotSport.ercolina)
            : s.copyWith(secondMinutes: 0);
      }
      if (s.sport == SlotSport.running && runs != null) runs -= s.minutes;
      if (s.secondSport == SlotSport.running && runs != null) {
        runs -= s.secondMinutes;
      }
      out[k] = s;
      prev = {
        if (s.minutes > 0 && s.sport != null) s.sport!,
        if (s.secondMinutes > 0 && s.secondSport != null) s.secondSport!,
      };
    }
    return out;
  }

  /// XC-FOLGE-1 · Die Einheit von [out]\[[k]\], die dort nicht bleiben kann,
  /// auf einen späteren Ruhetag derselben Woche, der ihre Sportart und Zeit
  /// hat und neben dem dieselbe Sportart nicht liegt – bevorzugt zwischen
  /// zwei Ruhetagen. So bleibt der Umfang, und die Woche bekommt keine
  /// Ruhetage am Stück. null: kein solcher Tag.
  (int, DaySlot)? _relocate(
    List<ComposerDay> week,
    List<DaySlot> out,
    int k,
    DaySlot s,
  ) {
    final sport = s.sport;
    if (sport == null) return null;
    bool has(int j) =>
        j >= 0 &&
        j < out.length &&
        j != k &&
        ((out[j].minutes > 0 && out[j].sport == sport) ||
            (out[j].secondMinutes > 0 && out[j].secondSport == sport));
    bool rest(int j) =>
        j < 0 || j >= out.length || j == k || out[j].minutes == 0;
    (int, DaySlot)? best;
    var bestScore = -1;
    for (var j = k + 2; j < out.length; j++) {
      final o = out[j];
      if (o.minutes > 0 || o.locked) continue;
      final d = week.where((w) => w.day == o.day).firstOrNull;
      if (d == null ||
          d.fixedRest ||
          d.blockedReason != null ||
          !d.sports.contains(sport)) {
        continue;
      }
      final m = _round15(math.min(s.minutes, d.availableMinutes));
      if (m < 30 || has(j - 1) || has(j + 1)) continue;
      final score = (rest(j - 1) ? 2 : 0) + (rest(j + 1) ? 2 : 0) - j ~/ 7;
      if (score > bestScore) {
        bestScore = score;
        best = (
          j,
          DaySlot(
            day: o.day,
            kind: s.kind == SlotKind.long ? SlotKind.long : SlotKind.easy,
            minutes: m,
            sport: sport,
            reason: s.reason,
          ),
        );
      }
    }
    return best;
  }

  static String _weekdayShort(CalendarDay d) => const [
    'Montag',
    'Dienstag',
    'Mittwoch',
    'Donnerstag',
    'Freitag',
    'Samstag',
    'Sonntag',
  ][DateTime(d.year, d.month, d.day).weekday - 1];

  /// XC-ERCOLINA-2: an easy Ercolina session has the length of a device
  /// programme. The passes after the sport choice change minutes; a slot
  /// that no programme fills gets the next sport of the day, else the
  /// longest programme that fits. Before, a 45-min Ercolina day became the
  /// 25-min technique unit (Release-Gate, 30.11.2026).
  List<DaySlot> _ercolinaPrograms(List<ComposerDay> week, List<DaySlot> slots) {
    final used = <SlotSport, int>{
      for (final s in slots)
        if (s.sport != null && s.kind == SlotKind.easy) s.sport!: 1,
    };
    bool fits(DaySlot s) =>
        s.sport == SlotSport.ercolina &&
        (s.kind.isHard || _ercolinaFit(s.minutes) != null);
    var kept =
        slots.any(fits) ||
        slots.any((s) => s.secondSport == SlotSport.ercolina);
    final out = <DaySlot>[];
    for (final s in slots) {
      final x = _ercolinaProgram(week, s, used, last: !kept);
      if (x.sport == SlotSport.ercolina && x.minutes > 0) kept = true;
      out.add(x);
    }
    return out;
  }

  /// XC-GATE-2: the promises the athlete was given hold in the finished
  /// week, after every pass that moves minutes. Two checks run last (the
  /// long days first, so that their cut never takes the Ercolina away):
  ///
  /// 1. No two very long days in a row (Jan rejected it, 29.11.2026): beside
  ///    a day of at least [WeekQuality.veryLongMinutes], the other day gets
  ///    at most 15 min below it – first its second session, then its main
  ///    session. The minutes go to easy days with room, else they are lost
  ///    rather than stacked (Trainingspraxis).
  /// 2. Ercolina in every normal week where the device is there
  ///    (XC-ERCOLINA-1): if no pass left one, the easy day that loses the
  ///    fewest minutes carries a device programme – as a short second
  ///    session after a main session of at least [minEasyMinutes], else as
  ///    the day's session. The release gate on Jan's real history found
  ///    seven weeks without Ercolina: the dose (below a full easy session)
  ///    and the 60-min weekdays left no day to split, and the long days had
  ///    no room for the rest (30.11.2026).
  List<DaySlot> _finalGuards(
    List<ComposerDay> week,
    List<DaySlot> slots, {
    required bool taper,
    int? budget,
    int Function(CalendarDay)? pastMinutes,
    Set<SlotSport> before = const {},
  }) {
    final out = [...slots]..sort((a, b) => a.day.compareTo(b.day));
    const top = WeekQuality.veryLongMinutes - 15;
    var lost = 0;
    ComposerDay? dayOf(CalendarDay d) =>
        week.where((w) => w.day == d).firstOrNull;
    // A ride needs its shortest library unit (45 min): below it the day
    // became a second Ercolina session (XC-ERCOLINA-4).
    int combinedFloorOf(DaySlot s, ComposerDay d) => s.sport == SlotSport.snow
        ? snowMinimumMinutes
        // XC-ROLLE-2: a Rollski session below 45 min is not worth the
        // set-up; the Ercolina second session turned it into Ercolina twice.
        : s.sport == SlotSport.cycling || s.sport == SlotSport.rollerSki
        ? math.min(45, d.availableMinutes)
        : math.min(combinedMainMinutes, d.availableMinutes);

    // 0. XC-DOSIS-PLAN: no session above the dose of its sport. The day
    // shows the dose (DailyDecisionEngine), so the plan counts it too;
    // the minutes above it go to other days below (step 4). Before, the
    // season arc counted 120 min skating where the day showed 90.
    for (var k = 0; k < out.length; k++) {
      final s = out[k];
      // Never below the floor of the kind: a plan slot keeps a session
      // worth the trip (snow) or its effect (45 min easy, a hard day); a
      // shorter dose shows on the day, with its reason.
      final floor = s.kind.isHard
          ? minHardMinutes
          : s.sport == SlotSport.snow
          ? snowMinimumMinutes
          : minEasyMinutes;
      final dose = dayOf(s.day)?.doseCaps[s.sport];
      if (dose == null || s.locked) continue;
      final cap = math.max(dose, floor);
      if (s.minutes <= cap) continue;
      out[k] = s.copyWith(minutes: cap);
      lost += s.minutes - cap;
    }

    // 1. No two very long days in a row.
    for (var i = 1; i < out.length; i++) {
      final a = out[i - 1];
      final b = out[i];
      if (a.day.addDays(1) != b.day ||
          a.totalMinutes < WeekQuality.veryLongMinutes ||
          b.totalMinutes < WeekQuality.veryLongMinutes) {
        continue;
      }
      final order = a.kind == SlotKind.long
          ? [i, i - 1]
          : b.kind == SlotKind.long
          ? [i - 1, i]
          : a.totalMinutes <= b.totalMinutes
          ? [i - 1, i]
          : [i, i - 1];
      for (final k in order) {
        final s = out[k];
        if (s.locked || s.kind == SlotKind.long) continue;
        out[k] = _shortenTo(s, top);
        lost += s.totalMinutes - out[k].totalMinutes;
        break;
      }
    }

    // 2. Ercolina in every normal week.
    bool isErcolina(DaySlot s) =>
        (s.sport == SlotSport.ercolina && s.minutes > 0) ||
        (s.secondSport == SlotSport.ercolina && s.secondMinutes > 0);
    final wanted = ercolinaWantedOf(
      ercolinaPerWeek,
      out.where((s) => s.totalMinutes > 0).length,
      snowDays: out
          .where((s) => s.sport == SlotSport.snow && s.minutes > 0)
          .length,
    );
    while (!taper &&
        out.where(isErcolina).length < wanted &&
        out.where((s) => s.totalMinutes > 0).length >=
            ercolinaMinTrainingDays) {
      // The first Ercolina of the week may take a whole day; more come only
      // as a programme after the main session, so the week keeps its
      // minutes (XC-ERCOLINA-3).
      final first = !out.any(isErcolina);
      final cap = math.min(75, ercolinaMaxMinutes);
      ({int k, DaySlot slot, int lost})? best;
      for (var k = 0; k < out.length; k++) {
        final s = out[k];
        final d = dayOf(s.day);
        // XC-FOLGE-1: never beside another Ercolina day.
        final beside =
            (k == 0
                ? before.contains(SlotSport.ercolina) &&
                      out[k].day == week.first.day
                : out[k - 1].day.addDays(1) == s.day &&
                      isErcolina(out[k - 1])) ||
            (k + 1 < out.length &&
                out[k + 1].day.addDays(-1) == s.day &&
                isErcolina(out[k + 1]));
        if (d == null ||
            s.kind != SlotKind.easy ||
            s.locked ||
            s.minutes == 0 ||
            isErcolina(s) ||
            beside ||
            !d.sports.contains(SlotSport.ercolina)) {
          continue;
        }
        // A further Ercolina takes a whole easy day only when a programme
        // fills it (XC-FOLGE-1: the one beside an Ercolina day moved here).
        final whole = first
            ? _ercolinaUpTo(math.min(s.minutes, cap))
            : _ercolinaFit(math.min(s.minutes, cap));
        final options = <DaySlot>[
          if (whole case final m?)
            DaySlot(
              day: s.day,
              kind: SlotKind.easy,
              minutes: m,
              sport: SlotSport.ercolina,
              reason: ercolinaReason,
              secondMinutes: s.secondMinutes,
              secondSport: s.secondSport,
              secondNote: s.secondNote,
            ),
          // A short programme directly after the main session: one day in
          // two parts, the day's minutes stay (60 = 35 run + 25 Ercolina).
          // The main part keeps at least [combinedMainMinutes] (snow its
          // 90 min).
          if (s.secondMinutes == 0)
            for (final m in ercolinaEasyMinutes)
              if (m <= math.min(cap, maxSecondMinutes) &&
                  s.minutes - m >= combinedFloorOf(s, d))
                s.copyWith(
                  minutes: s.minutes - m,
                  secondMinutes: m,
                  secondSport: SlotSport.ercolina,
                ),
        ];
        // Whole quarter hours go back to the week below; what is left over
        // is lost, so that decides first.
        // On a tie the longer Ercolina part wins: easy double poling
        // (30 min) carries more upper-body endurance than technique (20).
        int score(int l) => (l % 15) * 1000 + l;
        int ercolinaOf(DaySlot o) =>
            o.sport == SlotSport.ercolina ? o.minutes : o.secondMinutes;
        for (final o in options) {
          final l = s.totalMinutes - o.totalMinutes;
          if (best == null ||
              score(l) < score(best.lost) ||
              (score(l) == score(best.lost) &&
                  ercolinaOf(o) > ercolinaOf(best.slot))) {
            best = (k: k, slot: o, lost: l);
          }
        }
      }
      // A week of three training days has no minutes to spare: the
      // Ercolina comes only when it costs at most a quarter hour, which
      // goes back to the other days (XC-ROLLE-1).
      final few =
          out.where((s) => s.totalMinutes > 0).length <
          ercolinaMinTrainingDays + 1;
      if (best == null ||
          (!first && best.lost > 10) ||
          (few && best.lost > 15)) {
        break;
      }
      out[best.k] = best.slot;
      lost += best.lost;
    }

    // The minutes either guard took go to easy days with room, then to the
    // hard days, in quarter hours: the week's volume stays where it can.
    // Beside a very long day a day stays at most [neighbourShare] of it and
    // below a very long session itself (as [WeekQuality] checks).
    int besideLimit(CalendarDay d) {
      var r = 1 << 20;
      for (final o in out) {
        if (o.day.daysUntil(d).abs() == 1 &&
            o.totalMinutes >= WeekQuality.veryLongMinutes) {
          r = math.min(r, (o.totalMinutes * neighbourShare).round());
        }
      }
      return r;
    }

    for (final hard in [false, true]) {
      for (var k = 0; k < out.length && lost >= 15; k++) {
        final s = out[k];
        final d = dayOf(s.day);
        if (d == null ||
            s.kind.isHard != hard ||
            (!hard && s.kind != SlotKind.easy) ||
            s.locked ||
            s.minutes == 0 ||
            (!hard && s.sport == SlotSport.ercolina)) {
          continue;
        }
        // A programme after the main session shares the day's window when
        // the day has no second window of its own.
        final window =
            d.availableMinutes - (d.secondMinutes > 0 ? 0 : s.secondMinutes);
        final limit = math.min(
          hard
              ? math.min(
                  math.min(window, maxHardSlotMinutes),
                  d.doseCaps[s.sport] ?? 1 << 20,
                )
              : math.min(math.min(window, top), _capOn(d, s.sport)),
          math.min(top, besideLimit(s.day)) - s.secondMinutes,
        );
        final m = math.min(limit, s.minutes + lost) ~/ 15 * 15;
        if (m - s.minutes < 15) continue;
        lost -= m - s.minutes;
        out[k] = s.copyWith(minutes: m);
      }
    }
    return _restPairs(
      out,
      dayOf,
      taper: taper,
      budget: budget,
      pastMinutes: pastMinutes,
    );
  }

  /// Mac-Gate Build 70 (Jan frisch installiert, 30.11.2026): a deload week
  /// came out as rest, rest, Ercolina 50, rest, rest, 37 min under its
  /// budget. Two rest days in a row while the budget still holds a short
  /// session break the week rule «Ruhetage nicht am Stück» (WeekQuality 4):
  /// one of them gets a short easy session from the room left, at least
  /// 30 min, at most [minEasyMinutes]. Trainingspraxis; frequency keeps the
  /// adaptation (Mujika & Padilla 2000).
  List<DaySlot> _restPairs(
    List<DaySlot> out,
    ComposerDay? Function(CalendarDay) dayOf, {
    required bool taper,
    int? budget,
    int Function(CalendarDay)? pastMinutes,
  }) {
    if (budget == null || taper) return out;
    bool trainable(DaySlot s) {
      final d = dayOf(s.day);
      // XC-FOLGE-1: a rest a protective rule set stays rest.
      return d != null &&
          !s.locked &&
          !s.guarded &&
          !d.fixedRest &&
          !_snowOnly(d) &&
          d.availableMinutes >= 30;
    }

    // Training days in a row through [day] if it trained: never more than
    // [maxStreak], across the week boundary.
    bool streakOk(CalendarDay day) {
      bool trains(CalendarDay d) {
        final s = out.where((x) => x.day == d).firstOrNull;
        if (s != null) return s.totalMinutes >= 20;
        return (pastMinutes?.call(d) ?? 0) >= 20;
      }

      var run = 1;
      for (
        var d = day.addDays(-1);
        trains(d) && run <= maxStreak;
        d = d.addDays(-1)
      ) {
        run++;
      }
      for (
        var d = day.addDays(1);
        trains(d) && run <= maxStreak;
        d = d.addDays(1)
      ) {
        run++;
      }
      return run <= maxStreak;
    }

    for (var guard = 0; guard < 3; guard++) {
      final room = budget - out.fold(0, (a, s) => a + s.totalMinutes);
      if (room < 30) break;
      int? at;
      for (var k = 1; k < out.length && at == null; k++) {
        final a = out[k - 1];
        final b = out[k];
        if (a.totalMinutes > 0 ||
            b.totalMinutes > 0 ||
            a.day.addDays(1) != b.day) {
          continue;
        }
        // Only a pair the availability does not force (WeekQuality 4).
        if (!trainable(a) || !trainable(b)) continue;
        for (final c in [k, k - 1]) {
          if (!streakOk(out[c].day)) continue;
          at = c;
          break;
        }
      }
      if (at == null) break;
      final d = dayOf(out[at].day)!;
      final m = math.max(
        30,
        math.min(math.min(room, d.availableMinutes), minEasyMinutes) ~/ 15 * 15,
      );
      out[at] = DaySlot(
        day: d.day,
        kind: SlotKind.easy,
        minutes: m,
        sport: _sportFor(SlotKind.easy, d, m, const {}),
        reason:
            'Kurze lockere Einheit statt zwei Ruhetagen am Stück: Die Woche '
            'hat dafür noch Zeit, und Regelmäßigkeit hält die Anpassung.',
      );
    }
    return out;
  }

  /// [s] shortened to [top] minutes: first the second session, then the
  /// main session down to an easy session (snow 90 min, an Ercolina
  /// programme).
  DaySlot _shortenTo(DaySlot s, int top) {
    var over = s.totalMinutes - top;
    var second = s.secondMinutes;
    // An Ercolina programme after the main session stays: it is often the
    // week's only one. Then the main session gives the minutes first.
    if (s.secondSport == SlotSport.ercolina && !s.kind.isHard) {
      final floor = s.sport == SlotSport.snow
          ? snowMinimumMinutes
          : minEasyMinutes;
      final main = math.max(floor, (s.minutes - over) ~/ 15 * 15);
      if (main < s.minutes) {
        over -= s.minutes - main;
        s = s.copyWith(minutes: main);
      }
    }
    if (over > 0 && second > 0) {
      second -= over;
      if (s.secondSport == SlotSport.ercolina) {
        second = _ercolinaUpTo(second) ?? 0;
      }
      if (second < minSecondMinutes) second = 0;
      over -= s.secondMinutes - second;
    }
    var main = s.minutes;
    if (over > 0) {
      final floor = s.kind.isHard
          ? minHardMinutes
          : s.sport == SlotSport.snow
          ? snowMinimumMinutes
          : minEasyMinutes;
      if (s.sport == SlotSport.ercolina && !s.kind.isHard) {
        final m = _ercolinaUpTo(math.max(floor, main - over));
        if (m != null && m < main) main = m;
      } else if (main > floor) {
        main = math.max(floor, (main - over) ~/ 15 * 15);
      }
    }
    return s.copyWith(minutes: main, secondMinutes: second);
  }

  DaySlot _ercolinaProgram(
    List<ComposerDay> week,
    DaySlot s,
    Map<SlotSport, int> used, {
    bool last = false,
  }) {
    var out = s;
    final d = week.where((w) => w.day == s.day).firstOrNull;
    // Over the dose, a programme up to 10 min shorter fills the day: the
    // day takes its length. Before, a 45-min day stayed 45 min
    // with a dose of 35 (Build 66, Jan's Mac: «Doppelstock locker 45 min»
    // every Wednesday while the dose said 35).
    final fit = _ercolinaFit(s.minutes);
    if (s.sport == SlotSport.ercolina &&
        !s.kind.isHard &&
        !s.locked &&
        fit != null &&
        s.minutes > math.min(75, ercolinaMaxMinutes)) {
      out = out.copyWith(minutes: fit);
    }
    if (d != null &&
        s.sport == SlotSport.ercolina &&
        !s.kind.isHard &&
        !s.locked &&
        s.minutes > 0 &&
        _ercolinaFit(s.minutes) == null) {
      // The next programme up, when the day has the time (45 → E4 55).
      final up = ercolinaEasyMinutes
          .where(
            (m) =>
                m > s.minutes &&
                m <= s.minutes + 15 &&
                m <= d.availableMinutes &&
                m <= math.min(75, ercolinaMaxMinutes),
          )
          .firstOrNull;
      final down = _ercolinaUpTo(s.minutes);
      if (up != null) {
        out = out.copyWith(minutes: up);
      } else if (last && down != null) {
        // The week's only Ercolina keeps its place as the longest
        // programme that fits; the rest of the day is not planned.
        out = out.copyWith(minutes: down);
      } else if (_sportFor(
            s.kind,
            ComposerDay(
              day: d.day,
              availableMinutes: d.availableMinutes,
              sports: {...d.sports}..remove(SlotSport.ercolina),
            ),
            s.minutes,
            used,
          )
          case final other?
          when other != SlotSport.snow || s.minutes >= snowMinimumMinutes) {
        out = out.copyWith(sport: other);
      } else if (down != null) {
        out = out.copyWith(minutes: down);
      }
    }
    if (out.secondSport == SlotSport.ercolina &&
        _ercolinaFit(out.secondMinutes) == null) {
      out = out.copyWith(secondMinutes: _ercolinaUpTo(out.secondMinutes) ?? 0);
    }
    return out;
  }

  static bool _lockedIntense(List<ComposerDay> week, CalendarDay day) =>
      week.firstWhere((d) => d.day == day).locked?.intense ?? false;

  List<DaySlot> _composeWeek(
    List<ComposerDay> week,
    WeekPrescription p,
    Map<CalendarDay, int> minutes,
    Set<CalendarDay> intense,
    bool Function(CalendarDay) restBefore,
    int? runLeft, [
    Set<CalendarDay> missedHard = const {},
    void Function(HardTrace trace)? onHard,
    bool hardRunningOk = true,
  ]) {
    String? hardReason;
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
        runningOk:
            (runLeft == null || m <= runLeft! + 15) &&
            (!kind.isHard || hardRunningOk),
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
      if (intense.contains(d) || missedHard.contains(d)) hardDone++;
      if (p.longMinutes > 0 &&
          m >= math.max(90, (p.longMinutes * .8).round())) {
        longDone = true;
      }
    }
    // Der Anteil eines Trainingstags dieser Kalenderwoche.
    int dayShare() {
      var trainable = 0;
      for (var k = 0; k < 7; k++) {
        final x = monday.addDays(k);
        if (x.isBefore(first)) {
          if (!restBefore(x)) trainable++;
        } else {
          final c = week.where((w) => w.day == x).firstOrNull;
          if (c != null &&
              !c.fixedRest &&
              (c.availableMinutes >= 30 || (c.locked?.chargeShare ?? false))) {
            trainable++;
          }
        }
      }
      return (p.minutes / math.max(1, trainable)).round();
    }

    final slots = <CalendarDay, DaySlot>{};
    for (final d in week) {
      final locked = d.locked;
      if (locked != null) {
        slots[d.day] = DaySlot(
          day: d.day,
          kind:
              locked.kind ??
              (locked.minutes == 0
                  ? SlotKind.rest
                  : locked.intense
                  ? SlotKind.threshold
                  : SlotKind.easy),
          minutes: locked.minutes,
          sport: locked.sport,
          reason: locked.reason,
          locked: true,
        );
        spent += locked.chargeShare
            ? math.max(locked.minutes, dayShare())
            : locked.minutes;
        if (locked.intense) hardDone++;
        if (p.longMinutes > 0 &&
            (locked.minutes >= 120 || locked.kind == SlotKind.long)) {
          longDone = true;
        }
      } else if (d.restNeed case final why?) {
        // XC-RUHE-2: ein zusätzlicher Ruhetag nimmt seinen Anteil der Woche
        // mit; die übrigen Tage bekommen ihn nicht obendrauf, sonst käme
        // die Last, die der Körper heute nicht verträgt, morgen.
        slots[d.day] = DaySlot(
          day: d.day,
          kind: SlotKind.rest,
          minutes: 0,
          guarded: true,
          reason: why,
        );
        spent += dayShare();
      } else if (d.fixedRest || d.availableMinutes < 30) {
        slots[d.day] = DaySlot(
          day: d.day,
          kind: SlotKind.rest,
          minutes: 0,
          guarded: !d.fixedRest && d.blockedReason != null,
          reason: d.fixedRest
              ? 'In deiner Verfügbarkeit ist dieser Wochentag als Ruhetag '
                    'festgelegt.'
              : d.blockedReason ?? 'Heute ist keine Trainingszeit eingetragen.',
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
        intense.contains(d) ||
        (slots[d]?.kind.isHard ?? false) ||
        // XC-GENERALPROBE-1: the rehearsal keeps hard days at a distance.
        (p.rehearsal && slots[d]?.kind == SlotKind.long);

    // 2. Lange Einheit.
    ComposerDay? longDay;
    var longMinutes = 0;
    if (p.longMinutes >= 90 && !lowVolume && !longDone && free.isNotEmpty) {
      // In der Entlastungswoche geht die eine harte Einheit vor: nimmt die
      // lange Einheit den letzten Tag mit Zeit für sie, fällt die lange –
      // nicht der Reiz (XC-HART-3).
      final hardCapable = free
          .where((d) => d.availableMinutes >= minHardMinutes)
          .length;
      final candidates = free
          .where(
            (d) =>
                d.availableMinutes >= 90 &&
                (!p.deload ||
                    hardCapable - 1 >= hardWanted.length ||
                    d.availableMinutes < minHardMinutes),
          )
          .toList();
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
        final cap = math.min(
          math.max(90, (p.minutes / 3).round()),
          p.longMax ?? 1 << 30,
        );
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
        reason: p.rehearsal
            ? 'Generalprobe drei Wochen vor dem Rennen: lange Einheit mit '
                  'Blöcken im Renntempo, Material und Verpflegung wie im '
                  'Rennen.'
            : 'Lange Einheit der Woche auf dem Tag mit der meisten Zeit'
                  '${longDay.snow ? ' und Schnee' : ''}: Grundlage und '
                  'Ermüdungsresistenz für die zweite Rennhälfte.',
      );
      budget -= longMinutes;
    }

    // 3. Harte Einheiten mit größtem Abstand.
    final hardCandidates = [
      for (final d in free)
        if (!slots.containsKey(d.day) &&
            !d.hrvHold &&
            d.availableMinutes >= minHardMinutes &&
            _gapOk(d, isIntense) &&
            // XC-FOLGE-1: a day with nothing but running carries a hard
            // session only for a regular runner (XC-LAUFHART-1); before,
            // the guard gave way when running was the day's only sport.
            d.sports.any(
              (x) => switch (x) {
                SlotSport.running => hardRunningOk,
                SlotSport.snow => d.availableMinutes >= snowHardMinutes,
                // A hard Ercolina session needs a programme within the dose.
                SlotSport.ercolina =>
                  _ercolinaThresholdFits(d.availableMinutes) ||
                      ercolinaVo2Minutes.any(
                        (m) =>
                            m <= d.availableMinutes && m <= ercolinaMaxMinutes,
                      ),
                _ => true,
              },
            ))
          d,
    ];
    // A long day before this one: this week's long slot or a long real or
    // planned day of the week before.
    bool longOn(CalendarDay d) {
      final s = slots[d];
      if (s != null) return s.kind == SlotKind.long || s.minutes >= 150;
      return (minutes[d] ?? 0) >= 150;
    }

    if (lowVolume && p.hard.length > 1 && hardDone < 1) {
      hardReason = 'Kleinumfang';
    }
    final chosenHard = _pickHard(
      hardCandidates,
      hardWanted.length,
      longDay?.day,
      isIntense,
      lowVolume: lowVolume,
      longOn: longOn,
    );
    final hardKinds = [...hardWanted];
    // XC-WOCHE-11: frequency before duration, but snow before another
    // sport. Only when 90-min snow hard days would leave at most
    // [lowFrequencyDays] training days are the hard sessions shorter on
    // another sport: at 300 min a week, two snow hard days and a long one
    // left three training days and two pairs of rest days.
    final open = free.where((d) => !slots.containsKey(d.day)).length;
    // Training days of the week: the days already past count too. Before,
    // a Thursday saw only Thursday to Sunday and dropped the second hard
    // session of a week with six training days (XC-HART-2).
    var pastTraining = 0;
    for (var d = monday; d.isBefore(first); d = d.addDays(1)) {
      if ((minutes[d] ?? 0) >= 20) pastTraining++;
    }
    final already =
        pastTraining + slots.values.where((s) => s.minutes > 0).length;
    int daysWith(int hard, int perHard) =>
        already +
        hard +
        math.max(
          0,
          math.min(
            open - hard,
            math.max(0, budget - hard * perHard) ~/ minEasy,
          ),
        );
    final n = chosenHard.length;
    final tight =
        daysWith(n, snowMinimumMinutes) <= lowFrequencyDays &&
        daysWith(n, 70) > daysWith(n, snowMinimumMinutes);
    // XC-WOCHE-9 decided up front: would the second hard session leave at
    // most [lowFrequencyDays] training days, there is one – and its minutes
    // become easy days instead of being demoted afterwards.
    if (chosenHard.length < hardWanted.length) {
      // Too few candidates: by the time available, or by the spacing to
      // hard days (real, proposed or planned).
      final timeOk = free
          .where(
            (d) =>
                !slots.containsKey(d.day) &&
                d.availableMinutes >= minHardMinutes,
          )
          .length;
      final sportOk = free
          .where(
            (d) =>
                !slots.containsKey(d.day) &&
                d.availableMinutes >= minHardMinutes &&
                (hardCandidates.contains(d) || !_gapOk(d, isIntense)),
          )
          .length;
      hardReason ??= timeOk < hardWanted.length
          ? 'Zeit'
          : sportOk < hardWanted.length
          ? 'Sportarten'
          : 'Abstand';
    }
    var hardDays = chosenHard;
    if (n > 1 &&
        daysWith(n, tight ? 70 : snowMinimumMinutes) <= lowFrequencyDays) {
      hardDays = hardDays.take(1).toList();
      hardReason ??= 'Häufigkeit';
    }
    // XC-GENERALPROBE-1: the rehearsal is the one intense session of a
    // week with few training days (XC-WOCHE-9).
    if (p.rehearsal &&
        longDay != null &&
        hardDays.isNotEmpty &&
        (lowVolume ||
            daysWith(hardDays.length, tight ? 70 : snowMinimumMinutes) <=
                lowFrequencyDays)) {
      hardDays = const [];
      hardReason ??= 'Häufigkeit';
    }
    // XC-ERCOLINA-4: the second hard session of a week without snow or
    // roller skis may go on the Ercolina: double-poling intervals are the
    // most ski-specific hard work at home, and the week keeps one systemic
    // key session (running) next to it (Holmberg et al. 2005; Sandbakk &
    // Holmberg 2017). Trainingspraxis.
    final hardUsed = <SlotSport, int>{};
    for (final d in hardDays) {
      // Ist der Wochenumfang aufgebraucht, entfällt der zweite Reiz.
      // In der Entlastungswoche bleibt die eine harte Einheit, auch wenn
      // lockere Tage das Budget schon verbraucht haben: Intensität halten,
      // Umfang senken (Hickson et al. 1985; Mujika & Padilla 2003). Die
      // lockeren Tage danach geben die Minuten ab (XC-HART-3).
      if (budget < minHardMinutes - 15 && !p.deload) {
        hardReason ??= 'Budget';
        break;
      }
      var kind = hardKinds.removeAt(0);
      final m = _hardMinutes(
        d,
        kind,
        budget,
        taper: p.taper,
        noSnow: tight && d.sports.any((x) => x != SlotSport.snow),
      );
      var minutesHard = m;
      SlotSport? sport;
      final em = math.min(m, ercolinaMaxMinutes);
      if (hardUsed.isNotEmpty &&
          !hardUsed.containsKey(SlotSport.ercolina) &&
          !p.taper &&
          em >= minErcolinaHardMinutes(kind) &&
          !d.sports.any(
            (x) => x == SlotSport.snow || x == SlotSport.rollerSki,
          ) &&
          _sportFor(kind, d, em, hardUsed) == SlotSport.ercolina) {
        sport = SlotSport.ercolina;
        minutesHard = em;
      }
      sport ??= pick(kind, d, m, const {});
      // XC-FOLGE-1: a hard Ercolina session fits the dose as a whole. Above
      // it: another sport of the day, else the session is cut to the dose.
      // XC-SCHWELLE-2: a threshold day stays a threshold day – the engine
      // scales the threshold to the dose. Before, the day turned into
      // VO₂max and a block «Schwelle entwickeln» held none (audit
      // 01.12.2026, an athlete with 35 min Ercolina).
      if (sport == SlotSport.ercolina && minutesHard > ercolinaMaxMinutes) {
        final other = d.sports.length > 1
            ? pick(
                kind,
                ComposerDay(
                  day: d.day,
                  availableMinutes: d.availableMinutes,
                  sports: {...d.sports}..remove(SlotSport.ercolina),
                ),
                m,
                const {},
              )
            : null;
        if (other != null && other != SlotSport.ercolina) {
          sport = other;
        } else {
          minutesHard = ercolinaMaxMinutes;
        }
      }
      if (sport != null) hardUsed[sport] = (hardUsed[sport] ?? 0) + 1;
      final ercolinaHard = sport == SlotSport.ercolina;
      slots[d.day] = DaySlot(
        day: d.day,
        kind: kind,
        minutes: minutesHard,
        sport: sport,
        reason: ercolinaHard
            ? (kind == SlotKind.threshold
                  ? 'Zweite Schlüsseleinheit der Woche an der Schwelle, im '
                        'Doppelstock auf der Ercolina: Ohne Schnee und Rollski '
                        'ist das die skispezifischste harte Arbeit; das '
                        'Renntempo im Flachen hängt an der Doppelstockleistung '
                        '(Holmberg et al. 2005).'
                  : 'Zweite Schlüsseleinheit der Woche im VO₂max-Bereich, im '
                        'Doppelstock auf der Ercolina: skispezifisch ohne '
                        'Schnee (Holmberg et al. 2005).')
            : kind == SlotKind.threshold
            ? 'Schlüsseleinheit der Woche an der Schwelle (LT2): sie hebt das '
                  'Tempo, das du über die Renndistanz halten kannst.'
            : 'Schlüsseleinheit der Woche im VO₂max-Bereich: sie hebt die '
                  'aerobe Obergrenze.',
      );
      budget -= minutesHard;
    }

    // XC-GENERALPROBE-1: after a race-like effort the hard days start
    // later; when that puts one directly before the long day, the long
    // session moves to a free day that is not after a hard one and offers
    // its sport (the rule «lang-nach-hart», week_quality).
    if (longDay != null && isIntense(longDay.day.addDays(-1))) {
      final long = slots[longDay.day]!;
      final moved =
          free
              .where(
                (d) =>
                    !slots.containsKey(d.day) &&
                    d.availableMinutes >= long.minutes &&
                    !isIntense(d.day.addDays(-1)) &&
                    (long.sport == null || d.sports.contains(long.sport)),
              )
              .toList()
            ..sort((a, b) => b.day.compareTo(a.day));
      if (moved.isNotEmpty) {
        final to = moved.first;
        slots.remove(longDay.day);
        slots[to.day] = DaySlot(
          day: to.day,
          kind: SlotKind.long,
          minutes: long.minutes,
          sport: long.sport,
          reason: long.reason,
        );
        longDay = to;
      }
    }

    // XC-TEMPO-3: still a hard day right before the long one (no other day
    // could take the long session): the hard session moves to an earlier
    // free day with its time and sport, at the usual distance to the other
    // hard days. The long session then has fresh legs and can carry its
    // tempo part; without it the week misses its time between the
    // thresholds (Jan's week of 7.12.2026: 91/6/3 against 86/12/2).
    if (longDay != null) {
      final before = longDay.day.addDays(-1);
      final hard = slots[before];
      if (hard != null &&
          hard.kind.isHard &&
          !hard.locked &&
          !intense.contains(before)) {
        slots.remove(before);
        final to =
            free
                .where(
                  (d) =>
                      !slots.containsKey(d.day) &&
                      d.day != before &&
                      d.day.isBefore(before) &&
                      d.day.daysUntil(longDay!.day) != -1 &&
                      d.availableMinutes >= hard.minutes &&
                      (hard.sport == null || d.sports.contains(hard.sport)) &&
                      !d.hrvHold &&
                      _gapOk(d, isIntense),
                )
                .toList()
              ..sort((a, b) => b.day.compareTo(a.day));
        final target = to.firstOrNull?.day ?? before;
        // XC-HRV-1: a free day held by this morning's values is not a
        // place for the hard session, and the long day says so.
        final held = free
            .where(
              (d) =>
                  d.hrvHold &&
                  d.day.isBefore(before) &&
                  d.availableMinutes >= hard.minutes &&
                  (hard.sport == null || d.sports.contains(hard.sport)),
            )
            .firstOrNull;
        slots[target] = DaySlot(
          day: target,
          kind: hard.kind,
          minutes: hard.minutes,
          sport: hard.sport,
          reason: hard.reason,
        );
        // No other day takes it: the long session follows the hard day and
        // says why (real-data audit 01.12.2026: 240 min the day after the
        // threshold, every second week, without a word). Calm, no tempo
        // part – the tempo needs fresh legs (Trainingspraxis).
        final long = slots[longDay.day];
        if (target == before && long != null && long.kind == SlotKind.long) {
          final why = held != null
              ? 'weil deine Morgenwerte die harte Einheit heute zurückhalten '
                    'und kein anderer Tag davor sie mit '
                    '${gapFor(longDay) - 1} lockeren Tagen Abstand zur '
                    'letzten aufnimmt'
              : 'weil kein anderer Tag der Woche Zeit und Sportart für die '
                    'harte Einheit hat, mit ${gapFor(longDay) - 1} lockeren '
                    'Tagen Abstand zur letzten';
          slots[longDay.day] = long.copyWith(
            reason:
                '${long.reason} $longAfterHardMarker, $why. Darum ganz '
                'locker, ohne Tempoteil.'
                '${held != null ? '' : ' Mehr Zeit an einem Wochentag in der '
                          'Trainingswoche gibt der harten Einheit einen '
                          'anderen Platz.'}',
          );
        }
      }
    }

    // XC-TEMPO-4: a VO₂max session still right before the long session
    // becomes a threshold session (see [WeekPrescription.midFirst]).
    if (p.midFirst && longDay != null) {
      final before = longDay.day.addDays(-1);
      final h = slots[before];
      if (h != null && h.kind == SlotKind.vo2max && !h.locked) {
        // XC-FRISCH-1: the week keeps its VO₂max session when another hard
        // day holds a threshold – the two swap kinds instead of the week
        // losing its only time above LT2 (real gate 14.12.2026: a
        // competition-specific week with two threshold days, 0 % high).
        final other = [
          for (final e in slots.entries)
            if (e.key != before &&
                e.key.weekStart == before.weekStart &&
                e.value.kind == SlotKind.threshold &&
                !e.value.locked)
              e.key,
        ].firstOrNull;
        if (other != null) {
          final t = slots[other]!;
          slots[other] = DaySlot(
            day: other,
            kind: SlotKind.vo2max,
            minutes: t.minutes,
            sport: t.sport,
            reason:
                'VO₂max an diesem Tag: Der Tag vor der langen Einheit trägt '
                'die Schwelle, damit die lange Einheit ihr Tempo tragen kann. '
                'So bleibt die Woche bei ihrer Verteilung mit einem kleinen '
                'Anteil über der Schwelle (Seiler 2010).',
          );
        }
        slots[before] = DaySlot(
          day: before,
          kind: SlotKind.threshold,
          minutes: h.minutes,
          sport: h.sport,
          reason:
              'Schwelle statt VO₂max: Die lange Einheit folgt am nächsten '
              'Tag und kann nach harten Intervallen kein Tempo tragen. Für '
              'ein langes Rennen zählt die Zeit zwischen den Schwellen mehr '
              '(Sandbakk & Holmberg 2017); die kurzen harten Intervalle '
              '${other == null ? 'kommen in einer Woche mit anderem Abstand '
                        'und in den letzten drei Wochen vor dem Rennen.' : 'kommen am ${other.day}.${other.month}.'}',
        );
      }
    }

    // XC-ERHOLUNG-3: a hard day released by this morning's recovery data
    // says so in one sentence.
    for (final d in free) {
      final s = slots[d.day];
      if (!d.recovered || s == null || !s.kind.isHard || s.locked) continue;
      final last = [
        for (var k = 1; k < minHardGapDays; k++)
          if (isIntense(d.day.addDays(-k))) k,
      ];
      if (last.isEmpty) continue;
      slots[d.day] = DaySlot(
        day: d.day,
        kind: s.kind,
        minutes: s.minutes,
        sport: s.sport,
        reason: '${releasedReason(last.first - 1, d.readyReason)} ${s.reason}',
      );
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
    // XC-SKI-MIN: also when every candidate trains – four ski days of at
    // least 60 min held 240 min of a 161-min taper rest.
    if (easy.length > easyDays ||
        easy.fold(0, (a, d) => a + _floor(d, minEasy)) > budget + 15) {
      List<ComposerDay> choose(int n) => _bestTrainingDays(
        easy,
        n,
        monday,
        (d) {
          if (d.isBefore(first)) return restBefore(d);
          final slot = slots[d];
          return slot != null && slot.minutes == 0;
        },
        (d) => slots[d.addDays(1)],
        longOn,
      );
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
    final mediumCap = p.taper ? null : mediumSessionCap(p.minutes);
    final share = _distribute(
      easy,
      budget,
      minEasy,
      snowBump: !p.taper,
      cap: mediumCap,
      taperCap: taperEasyCap(p.minutes),
    );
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

    // XC-DOPPEL-1: second sessions in the athlete's second time window.
    final seconds = _seconds(week, slots, p, left, runLeft, (l, r) {
      left = l;
      runLeft = r;
    });
    // XC-ERCOLINA-1: one Ercolina session a week where the device is there.
    left = _ercolinaWeek(week, slots, seconds, left, minEasy, taper: p.taper);
    // A programme directly after the main session shares the day's window
    // when the day has no second window: growing the main session must
    // leave it room (Jan's Friday on a new phone: 120 min bike + 30 min
    // Ercolina in a 120-min window).
    int windowOf(ComposerDay d) =>
        d.availableMinutes -
        (d.secondMinutes > 0 ? 0 : (seconds[d.day]?.minutes ?? 0));

    if (fillWeek && left >= 15 && !p.taper) {
      ComposerDay? dayOf(CalendarDay d) =>
          week.where((w) => w.day == d).firstOrNull;
      void grow(DaySlot s, int limit) {
        // Whole quarter hours, never above the day's limit.
        final m = math.min(limit, s.minutes + left) ~/ 15 * 15;
        final add = m - s.minutes;
        if (add < 15) return;
        slots[s.day] = s.copyWith(minutes: m);
        left -= add;
      }

      if (longDay != null) {
        final s = slots[longDay.day]!;
        grow(
          s,
          math.min(
            windowOf(longDay),
            math.min(
              math.max(90, (p.minutes / 3).round()),
              p.longMax ?? 1 << 30,
            ),
          ),
        );
      }
      for (final d in hardDays) {
        final s = slots[d.day];
        final day = dayOf(d.day);
        if (s == null || !s.kind.isHard || day == null || left < 15) continue;
        grow(s, math.min(windowOf(day), maxHardSlotMinutes));
      }
    }

    // XC-WOCHE-11: frequency before duration. Minutes the medium sessions
    // cannot carry lengthen single days only now, in this order:
    // 1. easy days away from the long session, below a very long session;
    // 2. hard days, a longer easy part around the intervals;
    // 3. the neighbours of the long day, at most [neighbourShare] of it;
    // What still does not fit stays out of the week instead of a second
    // very long day; [WeekQuality] tells the athlete and names the levers
    // (more time on the short days, a second time window).
    // Ercolina and easy runs keep their own limits.
    if (mediumCap != null && left >= 15) {
      final longMinutes = longDay == null
          ? 0
          : slots[longDay.day]?.minutes ?? 0;
      bool besideLong(CalendarDay d) =>
          longDay != null && d.daysUntil(longDay.day).abs() == 1;
      final belowLong = WeekQuality.veryLongMinutes - 15;
      void grow(ComposerDay d, int limit) {
        final s = slots[d.day];
        if (s == null || s.minutes == 0 || left < 15) return;
        final cap = math.min(limit, _capOn(d, s.sport));
        final m = math.min(cap, s.minutes + left) ~/ 15 * 15;
        if (m - s.minutes < 15) return;
        left -= m - s.minutes;
        slots[d.day] = s.copyWith(minutes: m);
      }

      final byDay = [...easy]..sort((a, b) => a.day.compareTo(b.day));
      for (final d in byDay) {
        if (!besideLong(d.day)) {
          grow(d, math.min(windowOf(d), belowLong));
        }
      }
      for (final d in hardDays) {
        if (slots[d.day]?.kind.isHard ?? false) {
          grow(d, math.min(windowOf(d), maxHardSlotMinutes));
        }
      }
      // The long session, at most a third of the week and 30 min above the
      // longest session of the last eight weeks (Trainingspraxis: the long
      // session grows in steps, like the weekly volume).
      if (longDay != null && slots[longDay.day]?.kind == SlotKind.long) {
        var longest = 0;
        for (var k = 1; k <= 56; k++) {
          longest = math.max(longest, minutes[monday.addDays(-k)] ?? 0);
        }
        grow(
          longDay,
          math.min(
            windowOf(longDay),
            math.min(
              math.min(
                math.max(90, (p.minutes / 3).round()),
                p.longMax ?? 1 << 30,
              ),
              math.max(slots[longDay.day]!.minutes, longest + 30),
            ),
          ),
        );
      }
      final longNow = longDay == null
          ? longMinutes
          : slots[longDay.day]?.minutes ?? longMinutes;
      for (final d in byDay) {
        if (besideLong(d.day)) {
          grow(
            d,
            math.min(
              windowOf(d),
              math.min(
                belowLong,
                math.max(mediumCap, _besideLongLimit(longNow, p)),
              ),
            ),
          );
        }
      }
    }

    var out = [for (final d in week) slots[d.day]!];
    final placed = out.fold(0, (a, s) => a + s.minutes);
    int hardIn(List<DaySlot> l) => l.where((s) => s.kind.isHard).length;
    String? laterReason;
    void after(String reason, List<DaySlot> before, List<DaySlot> now) {
      if (hardIn(now) < hardIn(before)) laterReason ??= reason;
    }

    var prev = out;
    out = _breakStreaks(out, minutes, first);
    out = _moveRestBeside(
      prev,
      out,
      week,
      minutes,
      first,
      pick,
      (d) => seconds[d]?.minutes ?? 0,
    );
    after('Serie', prev, out);
    prev = out;
    out = _breakRestRuns(
      out,
      week,
      restBefore,
      monday,
      first,
      lowVolume ? 30 : minEasy,
      pick,
    );
    after('Ruhetag gegen Ruhetage am Stück', prev, out);
    prev = out;
    out = _lowFrequency(out, minutes, intense, monday, first);
    after('Häufigkeit der Woche', prev, out);
    out = _regain(out, week, placed, longDay, p, mediumCap);
    if (onHard != null) {
      final wanted = p.hard.length;
      final placed = out.where((s) => s.kind.isHard && !s.locked).length;
      onHard(
        HardTrace(
          monday: monday,
          wanted: wanted,
          done: hardDone,
          placed: placed,
          reason: hardDone + placed >= wanted
              ? null
              : hardReason ?? laterReason ?? 'Abstand',
        ),
      );
    }
    // The second session stays only where the main day is still easy:
    // the later passes can turn a day into rest or a short break session.
    return [
      for (final s in out)
        if (seconds[s.day] case final second?)
          s.kind == SlotKind.easy && s.minutes > 0
              ? s.copyWith(
                  secondMinutes: second.minutes,
                  secondSport: second.sport,
                )
              : s.copyWith(secondNote: _secondNote(s))
        else if ((week
                    .where((w) => w.day == s.day)
                    .firstOrNull
                    ?.secondMinutes ??
                0) >=
            minSecondMinutes)
          s.copyWith(secondNote: _secondNote(s, taper: p.taper))
        else
          s,
    ];
  }

  /// Why a second time window stays empty, in one sentence.
  static String _secondNote(DaySlot s, {bool taper = false}) => taper
      ? 'Keine Zweiteinheit im Taper: Der Umfang sinkt, damit du frisch an '
            'den Start gehst.'
      : s.kind.isHard
      ? 'Keine Zweiteinheit am Schlüsseltag: Die Intervalle brauchen frische '
            'Beine, die Erholung danach zählt mit.'
      : s.kind == SlotKind.long
      ? 'Keine Zweiteinheit am Tag der langen Einheit: Sie ist der Reiz des '
            'Tages.'
      : s.minutes == 0
      ? 'Ruhetag: Anpassung entsteht in der Erholung, auch ohne Zweiteinheit.'
      : s.locked
      ? 'Der Tag steht schon fest.'
      : 'Das Wochenbudget ist mit den Haupteinheiten erreicht.';

  /// XC-DOPPEL-1 · Doppeltage. An lockeren Tagen mit einem zweiten
  /// Zeitfenster plant der Coach eine lockere Zweiteinheit (Zone 1, höchstens
  /// [maxSecondMinutes] min). Sie gehört zum Wochenbudget: zuerst nimmt sie
  /// Minuten, die die lockeren Tage nicht tragen; reicht das nicht, wird die
  /// Haupteinheit desselben Tages kürzer (bis zu ihrer Mindestdauer) – der
  /// Umfang des Tages wird geteilt, nicht verdoppelt. Nicht an harten Tagen,
  /// nicht am Tag der langen Einheit und nicht im Taper. Sportart: einmal pro
  /// Woche Ercolina, wenn vorhanden, sonst Laufen (innerhalb der Laufgrenze),
  /// Rad, Ercolina, Rollski.
  Map<CalendarDay, ({int minutes, SlotSport sport})> _seconds(
    List<ComposerDay> week,
    Map<CalendarDay, DaySlot> slots,
    WeekPrescription p,
    int left,
    int? runLeft,
    void Function(int left, int? runLeft) done,
  ) {
    final out = <CalendarDay, ({int minutes, SlotSport sport})>{};
    if (p.taper) return out;
    var ercolina = slots.values.any((s) => s.sport == SlotSport.ercolina);
    for (final d in [...week]..sort((a, b) => a.day.compareTo(b.day))) {
      if (d.secondMinutes < minSecondMinutes || d.locked != null) continue;
      final s = slots[d.day];
      if (s == null || s.kind != SlotKind.easy || s.minutes == 0) continue;
      var want = math.min(d.secondMinutes, maxSecondMinutes);
      final erc = _ercolinaFit(want);
      final sports = d.sports;
      SlotSport? sport;
      if (!ercolina && sports.contains(SlotSport.ercolina) && erc != null) {
        sport = SlotSport.ercolina;
      } else if (s.sport != SlotSport.running &&
          sports.contains(SlotSport.running) &&
          (runLeft == null || want <= runLeft)) {
        sport = SlotSport.running;
      } else if (sports.contains(SlotSport.cycling)) {
        sport = SlotSport.cycling;
      } else if (sports.contains(SlotSport.ercolina) && erc != null) {
        sport = SlotSport.ercolina;
      } else if (sports.contains(SlotSport.rollerSki)) {
        sport = SlotSport.rollerSki;
      } else if (sports.contains(SlotSport.running) &&
          (runLeft == null || want + s.minutes <= runLeft)) {
        sport = SlotSport.running;
      }
      if (sport == null) continue;
      if (sport == SlotSport.ercolina) want = erc!;
      // Budget: open minutes first, then the main session of the day.
      var main = s.minutes;
      if (left < want) {
        final floor = _floor(d, minEasyMinutes);
        final cut = ((want - left) / 15).ceil() * 15;
        if (main - cut < floor) continue;
        main -= cut;
        left = left + cut - want;
      } else {
        left -= want;
      }
      if (sport == SlotSport.running && runLeft != null) runLeft -= want;
      if (sport == SlotSport.ercolina) ercolina = true;
      slots[d.day] = s.copyWith(minutes: main);
      out[d.day] = (minutes: want, sport: sport);
    }
    done(left, runLeft);
    return out;
  }

  /// XC-ERCOLINA-1 · Eine Doppelstockeinheit pro Woche auf der Ercolina,
  /// wenn das Gerät an einem lockeren Tag verfügbar ist und keine
  /// Zweiteinheit sie schon trägt. Die Oberkörper-Ausdauer bestimmt die
  /// Doppelstockleistung und damit das Renntempo im Flachen (Holmberg et
  /// al. 2005, Med Sci Sports Exerc 37(5); Østerås et al. 2016, J Strength
  /// Cond Res 30(9)); gezieltes
  /// Oberkörpertraining verbessert sie (Nilsson et al. 2004,
  /// Eur J Appl Physiol 92). Einmal pro Woche ist Trainingspraxis.
  /// Gewählt wird der kürzeste lockere Tag mit Ercolina; seine Dauer folgt
  /// der Ercolina-Dosis ([ercolinaMaxMinutes]), die übrigen Minuten gehen an
  /// die anderen lockeren Tage. Gibt die Woche das nicht her (mehr als
  /// 30 min fielen weg), bleibt sie wie sie ist.
  /// XC-ROLLE-1: a week with an Ercolina gets it from three training days
  /// on. Before it took four, and the entry weeks of a phone without
  /// history (three days of 45 min) never had one – Jan switched the device
  /// on and saw nothing (30.11.2026). Trainingspraxis.
  static const ercolinaMinTrainingDays = 3;

  /// Ercolina sessions a week asks for: the athlete's own frequency (one to
  /// three), but one in a week of three or four training days, so that the ski or
  /// running sessions are not crowded out (XC-ROLLE-1, Karina's 3-day
  /// build weeks in the gate on 30.11.2026). Trainingspraxis.
  ///
  /// XC-ERCOLINA-4: snow decides too. With two or more snow sessions the
  /// week is ski-specific already and has one Ercolina less; without
  /// snow the Ercolina is the most specific device there is
  /// (Jan, 30.11.2026: «wir haben jetzt eines der besten Trainingsgeräte
  /// für Langlauf, dann sollen wir das auch nutzen»). Trainingspraxis.
  static int ercolinaWantedOf(
    int perWeek,
    int trainingDays, {
    int snowDays = 0,
  }) {
    // XC-SKI-MIN: three training days, at least two of them on snow – the
    // skiing carries the week; it is the most specific training
    // (Sandbakk & Holmberg 2017). Trainingspraxis.
    if (trainingDays <= ercolinaMinTrainingDays && snowDays >= 2) return 0;
    if (trainingDays <= ercolinaMinTrainingDays + 1) return 1;
    final own = perWeek.clamp(1, maxErcolinaPerWeek);
    return snowDays >= 2 ? math.max(1, own - 1) : own;
  }

  /// The shortest Ercolina hard programme of [kind]: E14 progressive 60 min
  /// for the threshold, E5 VO₂max 35 min.
  static int minErcolinaHardMinutes(SlotKind kind) =>
      kind == SlotKind.threshold ? 60 : 35;

  /// At most this many Ercolina sessions a week (XC-ERCOLINA-4).
  static const maxErcolinaPerWeek = 3;

  int _ercolinaWeek(
    List<ComposerDay> week,
    Map<CalendarDay, DaySlot> slots,
    Map<CalendarDay, ({int minutes, SlotSport sport})> seconds,
    int left,
    int minEasy, {
    bool taper = false,
  }) {
    bool has(SlotSport? s) => s == SlotSport.ercolina;
    if (taper) return left;
    // An easy Ercolina slot no device programme fills does not count: the
    // programme pass gives it another sport (XC-ERCOLINA-2).
    if (slots.values.any(
          (s) =>
              has(s.sport) &&
              (s.kind.isHard || _ercolinaFit(s.minutes) != null),
        ) ||
        seconds.values.any((s) => has(s.sport))) {
      return left;
    }
    ComposerDay? dayOf(CalendarDay d) =>
        week.where((w) => w.day == d).firstOrNull;
    final easy = [
      for (final s in slots.values)
        if (s.kind == SlotKind.easy &&
            !s.locked &&
            s.minutes > 0 &&
            (dayOf(s.day)?.sports.contains(SlotSport.ercolina) ?? false))
          s,
    ];
    final trainingDays = slots.values.where((s) => s.minutes > 0).length;
    if (easy.isEmpty || trainingDays < ercolinaMinTrainingDays) return left;
    final cap = math.min(75, ercolinaMaxMinutes);
    if (cap < minErcolinaMinutes) return left;
    easy.sort((a, b) {
      final byMinutes = a.minutes.compareTo(b.minutes);
      return byMinutes != 0 ? byMinutes : a.day.compareTo(b.day);
    });
    // A dose below a full easy session: Ercolina as a short second session
    // of the shortest easy day, whose main session gets shorter by as much
    // – the day's volume stays, the upper body gets its stimulus.
    if (cap < minEasy) {
      for (final s in easy) {
        if (seconds.containsKey(s.day)) continue;
        final d = dayOf(s.day)!;
        final dose = _ercolinaUpTo(cap);
        if (dose == null) break;
        final m = (dose / 15).ceil() * 15;
        final main = s.minutes - m;
        if (main < _floor(d, minEasy)) continue;
        slots[s.day] = s.copyWith(minutes: main);
        seconds[s.day] = (minutes: dose, sport: SlotSport.ercolina);
        return left + m - dose;
      }
      // No day long enough to split: the shortest easy day becomes the
      // Ercolina session at its dose; the rest goes back to the week. Before,
      // the week then had no Ercolina at all (Jan, 30.11.2026). Only when
      // the other easy days hold the rest: the week's volume goes first.
    }
    final whole = cap >= minEasy;
    final pick = easy.first;
    final m = _ercolinaUpTo(math.min(pick.minutes, cap));
    if (m == null) return left;
    final rest = pick.minutes - m;
    // The minutes Ercolina does not carry go back to the week; the other
    // easy days need room for them.
    var room = 0;
    for (final s in slots.values) {
      if (s.kind != SlotKind.easy || s.locked || s.minutes == 0) continue;
      if (s.day == pick.day) continue;
      room += (dayOf(s.day)?.availableMinutes ?? 0) - s.minutes;
    }
    if (whole ? rest - room > 30 && !fillWeek : rest > room) return left;
    // Three training days have no minutes to spare (XC-ROLLE-1).
    if (trainingDays <= ercolinaMinTrainingDays && rest > room) return left;
    slots[pick.day] = DaySlot(
      day: pick.day,
      kind: SlotKind.easy,
      minutes: m,
      sport: SlotSport.ercolina,
      reason: ercolinaReason,
    );
    return left + rest;
  }

  static const _ercolinaReason =
      'Doppelstock auf der Ercolina: Die Ausdauer des Oberkörpers trägt '
      'das Renntempo im Flachen (Holmberg et al. 2005). Doppelstock- und '
      'Oberkörpertraining verbessern sie (Nilsson et al. 2004; Østerås '
      'et al. 2002); zur Ercolina selbst gibt es keine Studie, die '
      'Wirkung ist von diesen Ergometerstudien übertragen. Ein- bis '
      'zweimal pro Woche, nach deiner eigenen Häufigkeit: Trainingspraxis.';

  /// [_ercolinaReason] plus the dose step behind today's length.
  String get ercolinaReason => ercolinaDoseReason == null
      ? _ercolinaReason
      : '$_ercolinaReason Dauer: $ercolinaDoseReason';

  /// Die [count] Trainingstage aus [easy], die die Ruhetage der Woche am
  /// besten verteilen. [restBefore] sagt für Tage außerhalb von [easy], ob
  /// sie frei sind (echte Tage, feste Ruhetage, schon gesetzte Plätze).
  List<ComposerDay> _bestTrainingDays(
    List<ComposerDay> easy,
    int count,
    CalendarDay monday,
    bool Function(CalendarDay) restOutside,
    DaySlot? Function(CalendarDay) next,
    bool Function(CalendarDay) longOn,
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
          // XC-WOCHE-11: at high volume the rest day follows the long
          // session (Trainingspraxis; the longest load gets the longest
          // recovery).
          if (longOn(d.day.addDays(-1))) score += 6;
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
  /// XC-SAISON-1 · Minutes a rest day of the streak or frequency rules took
  /// go to the week's other easy days, within the same limits as the
  /// distribution (medium cap, very-long threshold, sport limits, the long
  /// day's neighbours). Before, they were lost: a 420-min week came out at
  /// 375 because the streak rule turned a 45-min Tuesday into rest.
  List<DaySlot> _regain(
    List<DaySlot> out,
    List<ComposerDay> week,
    int placed,
    ComposerDay? longDay,
    WeekPrescription p,
    int? mediumCap,
  ) {
    var lost = placed - out.fold(0, (a, s) => a + s.minutes);
    // The taper keeps what the rest days took: less is the point there.
    if (lost < 15 || p.taper) return out;
    final list = [...out];
    final longMinutes = longDay == null
        ? 0
        : list.firstWhere((s) => s.day == longDay.day).minutes;
    final cap = mediumCap ?? taperEasyCap(p.minutes);
    final order = [
      for (var k = 0; k < list.length; k++)
        if (list[k].kind == SlotKind.easy &&
            list[k].minutes > 0 &&
            !list[k].locked)
          k,
    ]..sort((a, b) => list[a].minutes.compareTo(list[b].minutes));
    for (final k in order) {
      if (lost < 15) break;
      final s = list[k];
      final d = week.firstWhere((w) => w.day == s.day);
      final beside = longDay != null && s.day.daysUntil(longDay.day).abs() == 1;
      var limit = math.min(
        math.min(d.availableMinutes, cap),
        math.min(WeekQuality.veryLongMinutes - 15, _capOn(d, s.sport)),
      );
      if (beside) {
        limit = math.min(
          limit,
          math.max(mediumCap ?? 0, _besideLongLimit(longMinutes, p)),
        );
      }
      final m = math.min(limit, s.minutes + lost) ~/ 15 * 15;
      if (m - s.minutes < 15) continue;
      lost -= m - s.minutes;
      list[k] = s.copyWith(minutes: m);
    }
    // XC-WOCHE-13: what the easy days cannot carry goes, as in XC-WOCHE-11,
    // to the hard days (a longer easy part around the intervals) and then
    // to the long session, at most a third of the week.
    void grow(int k, int limit) {
      final s = list[k];
      final m = math.min(limit, s.minutes + lost) ~/ 15 * 15;
      if (m - s.minutes < 15) return;
      lost -= m - s.minutes;
      list[k] = s.copyWith(minutes: m);
    }

    for (var k = 0; k < list.length && lost >= 15; k++) {
      final s = list[k];
      if (!s.kind.isHard || s.locked) continue;
      final d = week.firstWhere((w) => w.day == s.day);
      grow(k, math.min(d.availableMinutes, maxHardSlotMinutes));
    }
    if (longDay != null && lost >= 15) {
      final k = list.indexWhere((s) => s.day == longDay.day);
      if (k >= 0 && list[k].kind == SlotKind.long) {
        grow(
          k,
          math.min(
            longDay.availableMinutes,
            math.min(
              math.max(90, (p.minutes / 3).round()),
              p.longMax ?? 1 << 30,
            ),
          ),
        );
      }
    }
    return list;
  }

  /// XC-WOCHE-13 · Macht die Serienregel einen Tag zum Ruhetag, wird ein
  /// schon geplanter Ruhetag wieder Trainingstag und übernimmt die Minuten –
  /// zuerst der Nachbar, sonst ein anderer der Woche. Der Serien-Ruhetag ist
  /// dann der Ruhetag der Woche. Vorher wählte der Planer den
  /// Ruhetag der Woche, bevor die Serienregel den Tag davor zum Ruhetag
  /// machte: nach fünf echten Trainingstagen und einem harten Montag waren
  /// Dienstag und Mittwoch frei (Echtdaten-Replay Build 62, viermal in
  /// 64 Wochen). Hält die neue Woche die Serienregel nicht, bleibt es wie
  /// vorher.
  List<DaySlot> _moveRestBeside(
    List<DaySlot> before,
    List<DaySlot> now,
    List<ComposerDay> week,
    Map<CalendarDay, int> minutes,
    CalendarDay first,
    SlotSport? Function(SlotKind, ComposerDay, int, Map<SlotSport, int>) pick,
    int Function(CalendarDay) secondOn,
  ) {
    var list = [...now];
    for (var j = 0; j < list.length; j++) {
      final removed = before[j];
      if (removed.minutes < 20 || list[j].minutes > 0) continue;
      // The neighbours first, then the other rest days of the week: the
      // streak rest is the week's rest day now.
      final order = [
        for (var k = 0; k < list.length; k++)
          if (k != j) k,
      ]..sort((a, b) => (a - j).abs().compareTo((b - j).abs()));
      for (final k in order) {
        final rest = list[k];
        final day = week.where((w) => w.day == rest.day).firstOrNull;
        if (rest.minutes > 0 ||
            rest.locked ||
            before[k].minutes > 0 ||
            day == null ||
            day.fixedRest ||
            day.availableMinutes < 30) {
          continue;
        }
        // The day's second session goes with it: it is dropped where the
        // main day becomes rest.
        final want = removed.minutes + secondOn(removed.day);
        final kind = removed.kind == SlotKind.long
            ? SlotKind.long
            : SlotKind.easy;
        final sport = day.sports.contains(removed.sport)
            ? removed.sport
            : pick(kind, day, math.min(want, day.availableMinutes), const {});
        final m =
            math.min(
              want,
              math.min(
                day.availableMinutes,
                kind == SlotKind.easy
                    ? math.min(
                        _capOn(day, sport),
                        WeekQuality.veryLongMinutes - 15,
                      )
                    : 1 << 20,
              ),
            ) ~/
            15 *
            15;
        if (m < 30) continue;
        final trial = [...list];
        trial[k] = DaySlot(
          day: rest.day,
          kind: kind,
          minutes: m,
          sport: sport,
          reason: kind == SlotKind.long
              ? removed.reason
              : 'Lockerer Tag: trägt den Umfang des Tags, der nach der '
                    'Serie Ruhetag wurde; so bleibt es bei einem Ruhetag.',
        );
        if (_breakStreaks(trial, minutes, first).every(
          (s) => trial.any((t) => t.day == s.day && t.minutes == s.minutes),
        )) {
          list = trial;
          break;
        }
      }
    }
    return list;
  }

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

  bool _gapOk(ComposerDay d, bool Function(CalendarDay) isIntense) {
    final day = d.day;
    for (var k = 1; k < gapFor(d); k++) {
      if (isIntense(day.addDays(-k)) || isIntense(day.addDays(k))) {
        return false;
      }
    }
    return true;
  }

  /// XC-ERHOLUNG-3 · Warum heute hart, obwohl die Vorschau noch einen
  /// lockeren Tag mehr vorsah.
  static const releasedPrefix = 'Heute freigegeben:';
  static String releasedReason(int easyDays, [String? why]) =>
      '$releasedPrefix Nach ${easyDays == 1 ? 'einem lockeren Tag' : '$easyDays lockeren Tagen'}: '
      '${why ?? 'HRV der Nacht und ihr 7-Tage-Schnitt, Ruhepuls und Schlaf '
              'liegen in deinem Normalbereich, darum kommt die harte Einheit '
              'schon heute (HRV-gesteuertes Training: Kiviniemi et al. 2007, '
              'Vesterinen et al. 2016, Javaloyes et al. 2019).'}';

  /// Die beste Kombination aus [count] harten Tagen.
  List<ComposerDay> _pickHard(
    List<ComposerDay> candidates,
    int count,
    CalendarDay? longDay,
    bool Function(CalendarDay) isIntense, {
    bool lowVolume = false,
    bool Function(CalendarDay)? longOn,
  }) {
    if (count <= 0 || candidates.isEmpty) return const [];
    double dayScore(ComposerDay d) {
      // XC-SKI-MIN: snow carries a hard day only from 90 min.
      final best = d.sports
          .where(
            (x) => x != SlotSport.snow || d.availableMinutes >= snowHardMinutes,
          )
          .map(_hardSpecificity)
          .fold(0.0, math.max);
      var s = best * 10 + math.min(d.availableMinutes, 120) / 12;
      // XC-HRV-1: the morning's HRV says ready – the hard session comes
      // today rather than on a day whose HRV nobody knows yet, unless a
      // clearly more specific sport waits (Trainingspraxis).
      if (d.recovered) s += 10;
      // Bei kleinem Umfang kostet ein harter Schneetag 90 min (XC-SKI-90);
      // der Schneetag bleibt dann der lockeren Skieinheit.
      if (lowVolume && d.snow && d.availableMinutes >= snowHardMinutes) {
        s -= 25;
      }
      if (longDay != null) {
        final gap = d.day.daysUntil(longDay);
        // Nach der langen Einheit sind die Speicher leer: kein harter Tag
        // direkt danach, wenn es anders geht; davor ist es vertretbar.
        // XC-WOCHE-11: the long session comes on fresh legs, not the day
        // after the intervals – unless no other day fits.
        if (gap == 1) s -= 6;
        if (gap == -1) s -= 8;
      }
      if ((longDay == null || d.day.daysUntil(longDay) != -1) &&
          (longOn?.call(d.day.addDays(-1)) ?? false)) {
        s -= 8;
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
              chosen.last.day.daysUntil(d.day) <
                  math.max(gapFor(chosen.last), gapFor(d))) {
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

  /// XC-LAUFHART-1 · Harte Einheiten zu Fuß (Skigang, Sprunggang bergauf,
  /// Lauf-Intervalle) erst, wenn Laufen wieder regelmäßig ist: in jeder der
  /// [hardRunningWeeks] Wochen davor an mindestens [hardRunningMinDays]
  /// Tagen mindestens [hardRunningMinMinutes] min gelaufen. Bis dahin
  /// tragen Ski, Rollski, Ercolina oder Rolle die harten Reize. Laufen
  /// belastet Knochen, Sehnen und Muskeln stoßartig; sie passen sich
  /// langsamer an als das Herz-Kreislauf-System (Nielsen et al. 2014; die
  /// Schwelle ist Trainingspraxis).
  static const hardRunningWeeks = 3;
  static const hardRunningMinDays = 2;
  static const hardRunningMinMinutes = 30;

  static bool hardRunningOk(Map<CalendarDay, int> running, CalendarDay monday) {
    for (var w = 0; w < hardRunningWeeks; w++) {
      var days = 0;
      for (var k = 1; k <= 7; k++) {
        final d = monday.addDays(-7 * w - k);
        if ((running[d] ?? 0) >= hardRunningMinMinutes) days++;
      }
      if (days < hardRunningMinDays) return false;
    }
    return true;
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
    bool noSnow = false,
  }) {
    if (taper) return _round15(math.min(d.availableMinutes, 60));
    // XC-SKI-MIN: a hard day on snow keeps 90 min (intervals with a calm
    // cool-down, the step test); the athlete's shorter minimum is for easy
    // ski sessions.
    if (!noSnow &&
        d.snow &&
        d.availableMinutes >= snowHardMinutes &&
        budget >= snowHardMinutes - 15) {
      return snowHardMinutes;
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
      if (s == SlotSport.snow) {
        return minutes >= (kind.isHard ? snowHardMinutes : snowMinimumMinutes);
      }
      // Doppelstock allein trägt keine langen Einheiten; lange Läufe nur,
      // wenn nichts anderes geht (Laufumfang steigt wie ein Laufprogramm).
      // Ercolina only up to its dose: above it the day's unit was cut to
      // the dose and the rest of the day was lost (60 → 25 min).
      // An easy Ercolina day has the length of a device programme.
      // XC-FOLGE-1: a hard Ercolina session fits the dose as a whole, warm-up
      // and cool-down included – the athlete reads the dose as the length
      // of the session (Jan, 1.12.2026: «als Grenze 50 min und heute sagt er
      // 1 h»).
      if (s == SlotSport.ercolina) {
        if (kind == SlotKind.vo2max) return _ercolinaVo2Fits(minutes);
        return kind.isHard
            ? minutes <= ercolinaMaxMinutes && _ercolinaThresholdFits(minutes)
            : _ercolinaFit(minutes) != null;
      }
      if (s == SlotSport.running && !kind.isHard) return minutes <= 75;
      return true;
    }).toList();
    if (!runningOk && options.any((s) => s != SlotSport.running)) {
      options = [
        for (final s in options)
          if (s != SlotSport.running) s,
      ];
    }
    // No sport fits the minutes: the Ercolina (its programme pass finds the
    // nearest device programme), else the first sport of the day.
    if (options.isEmpty) {
      if (d.sports.contains(SlotSport.ercolina)) return SlotSport.ercolina;
      return d.sports.isEmpty ? null : d.sports.first;
    }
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
    int? cap,
    int taperCap = taperEasyMaxMinutes,
  }) {
    final out = <CalendarDay, int>{};
    if (days.isEmpty || budget <= 0) return out;
    // Taper: the cap rises in quarter hours (up to 120 min) until the days
    // can hold the taper volume. Short weekdays (60 min) left the weekend
    // at the average cap, and Jan's taper week (Build 66) planned 345 of
    // 445 min: −58 % instead of the intended −45 % (Bosquet et al. 2007).
    if (cap == null && !snowBump) {
      int holds(int c) =>
          days.fold(0, (a, d) => a + math.min(d.availableMinutes, c));
      while (taperCap < 120 && holds(taperCap) < budget) {
        taperCap += 15;
      }
    }
    // XC-WOCHE-11: equal shares, not shares by available time. Before, a
    // day with 300 min got three times the share of a day with 90 min, and
    // the weekend carried two thirds of the week (Jan, 29.11.2026). Each
    // day takes at most its time and the medium-session cap [cap]. Without
    // a cap (taper) shares still follow the available time: short sessions
    // where time is short keep the taper volume down.
    // In the taper the easy cap is part of the room, so minutes a capped
    // day cannot take go to the other days instead of being lost.
    int room(ComposerDay d) => math.min(
      d.availableMinutes,
      cap ?? (snowBump ? d.availableMinutes : taperCap),
    );
    var open = [...days];
    var left = budget.toDouble();
    final fixed = <CalendarDay, double>{};
    for (var guard = 0; guard < 10 && open.isNotEmpty; guard++) {
      final total = open.fold(0, (a, d) => a + d.availableMinutes);
      double shareOf(ComposerDay d) =>
          // Taper: equal shares up to the cap above (water level), so the
          // weekdays keep their sessions and the weekend does not carry
          // the week.
          cap == null && snowBump
          ? left * d.availableMinutes / total
          : left / open.length;
      final capped = [
        for (final d in open)
          if (shareOf(d) >= room(d)) d,
      ];
      if (capped.isEmpty) {
        for (final d in open) {
          fixed[d.day] = shareOf(d);
        }
        break;
      }
      for (final d in capped) {
        fixed[d.day] = room(d).toDouble();
        left -= room(d);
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
        math.min(
          // Taper: never above the share – rounding up added volume.
          snowBump ? _round15(m.round()) : math.max(m ~/ 15 * 15, floorOf(d)),
          math.max(room(d), floorOf(d)),
        ),
        snowBump ? d.availableMinutes : math.max(taperCap, floorOf(d)),
      );
    }
    // Taper: the shares are rounded down to quarter hours; what that cut
    // goes back in quarter hours to the days with the most time, so equal
    // shares of 44 min do not become 30 min each.
    if (!snowBump) {
      var rest = budget - out.values.fold(0, (a, b) => a + b);
      final order = [...days]
        ..sort((a, b) => b.availableMinutes.compareTo(a.availableMinutes));
      for (var changed = true; changed && rest >= 8;) {
        changed = false;
        for (final d in order) {
          if (rest < 8) break;
          final m = out[d.day]!;
          if (m + 15 <= math.min(room(d), taperCap)) {
            out[d.day] = m + 15;
            rest -= 15;
            changed = true;
          }
        }
      }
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
        // A snow day that only the snow bump made 90 min long is cut too:
        // it becomes a shorter session on another sport (XC-WOCHE-12,
        // never above the weekly volume).
        final floor = floorOf(d);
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

  /// XC-URLAUB-1: ein Trainingsblock darf je Tag höchstens so viel mal
  /// den eigenen Tagesschnitt der letzten vier Wochen tragen. Über dem
  /// 1,5-Fachen der chronischen Belastung steigt das Verletzungsrisiko
  /// deutlich (Gabbett 2016, doi:10.1136/bjsports-2015-095788). Der Athlet
  /// kann die Grenze für den Block ausschalten ([PlanSpan.full]).
  static const spanSpikeFactor = 1.5;

  /// XC-URLAUB-1: die kürzeste harte Einheit der Bibliothek auf Rad und
  /// Rolle (Einlaufen, Intervalle, Auslaufen); darunter bleibt ein Tag
  /// beim Form halten locker.
  static const spanHardMinutes = 55;

  /// XC-URLAUB-1: nach so vielen Belastungstagen ein Erholungstag im Block
  /// (Trainingspraxis, 3:1).
  static const spanLoadDays = 3;

  /// XC-URLAUB-1 · Plant einen Zeitraum als Block: [days] sind seine Tage
  /// im Planhorizont, [p] die Vorgabe der Woche, in der er beginnt.
  ///
  /// - Pause: kein Training. Kurze Pausen unter etwa drei Wochen kosten
  ///   wenig Ausdauer (Mujika & Padilla 2000,
  ///   doi:10.2165/00007256-200030020-00002).
  /// - Form halten: kurze Einheiten, die Intensität bleibt. Bei gleicher
  ///   Intensität hält ein um ein bis zwei Drittel kürzeres Training die
  ///   VO₂max über Wochen (Hickson et al. 1985,
  ///   doi:10.1152/jappl.1985.58.2.492).
  /// - Trainingsblock: der Umfang kommt über viele lockere Stunden, hart
  ///   höchstens so oft wie in einer normalen Woche (Sandbakk & Holmberg
  ///   2017, doi:10.1123/ijspp.2016-0749), mit mindestens zwei lockeren
  ///   Tagen dazwischen; nach drei Belastungstagen ein Erholungstag und
  ///   kein harter Tag am Anreisetag (Trainingspraxis).
  Map<CalendarDay, DaySlot> _planSpan(
    PlanSpan s,
    List<ComposerDay> days,
    WeekPrescription p,
    Map<CalendarDay, int> minutes,
    Set<CalendarDay> intense,
  ) {
    final out = <CalendarDay, DaySlot>{};
    if (days.isEmpty) return out;
    String dm(CalendarDay d) => '${d.day}.${d.month}.';
    final name = s.note.isEmpty ? 'Urlaub' : s.note;
    String head(CalendarDay d) =>
        '$name ${dm(s.from)}–${dm(s.to)} (${s.kind.label}), Tag '
        '${s.dayIndex(d) + 1} von ${s.days}';
    if (s.kind == SpanKind.pause) {
      for (final d in days) {
        out[d.day] = DaySlot(
          day: d.day,
          kind: SlotKind.rest,
          minutes: 0,
          locked: true,
          reason:
              '${head(d.day)}: kein Training. Eine Pause bis etwa drei '
              'Wochen kostet wenig Ausdauer (Mujika & Padilla 2000); die '
              'Woche danach steigt nur so weit, wie die Steigerungsgrenze '
              'erlaubt.',
        );
      }
      return out;
    }
    final maintain = s.kind == SpanKind.maintain;
    // Harte Tage: höchstens so viele wie die Woche vorsieht, je sieben Tage;
    // in einer Einstiegswoche (keine harten) keine.
    final perWeek = maintain ? math.min(2, p.hard.length) : p.hard.length;
    final hardWanted = days.length < 3 || perWeek == 0
        ? 0
        : math.max(1, (perWeek * days.length / 7).round());
    final gap = minHardGapDays;
    final placedHard = <CalendarDay>{};
    // Mindestens [gap] Tage Abstand und höchstens zwei harte Tage in
    // sieben (wie die Tagesengine, _spacingBlock).
    bool gapOk(CalendarDay d) {
      var inWeek = 0;
      for (var j = 1; j < 7; j++) {
        final x = d.addDays(-j);
        final hard = intense.contains(x) || placedHard.contains(x);
        if (hard && j < gap) return false;
        if (hard) inWeek++;
      }
      return inWeek < 2;
    }

    // Tage in Folge vor dem Zeitraum, für die Serie (XC-WOCHE-1).
    var streak = 0;
    for (
      var d = days.first.day.addDays(-1);
      (minutes[d] ?? 0) >= 20 && streak < 60;
      d = d.addDays(-1)
    ) {
      streak++;
    }
    final used = <SlotSport, int>{};
    SlotSport? sport(SlotKind kind, ComposerDay d, int m) {
      final x = _sportFor(kind, d, m, used);
      if (x != null) used[x] = (used[x] ?? 0) + 1;
      return x;
    }

    if (maintain) {
      // Nicht mehr als ein normaler Trainingstag der Woche.
      final dayCap = math.max(30, _round15((p.minutes / 6).round()));
      for (final d in days) {
        var m = math.min(d.availableMinutes, dayCap);
        if (m < 20 || streak >= maxStreak) {
          streak = 0;
          out[d.day] = DaySlot(
            day: d.day,
            kind: SlotKind.rest,
            minutes: 0,
            locked: true,
            reason: m < 20
                ? '${head(d.day)}: keine Zeit eingetragen.'
                : '${head(d.day)}: Ruhetag nach ${_word(maxStreak)} '
                      'Trainingstagen am Stück.',
          );
          continue;
        }
        streak++;
        final k = s.dayIndex(d.day);
        // Die Intensität bleibt: ein harter Tag darf die kürzeste harte
        // Einheit tragen, auch über dem normalen Trainingstag.
        final hard =
            placedHard.length < hardWanted &&
            k >= 1 &&
            d.availableMinutes >= spanHardMinutes &&
            gapOk(d.day);
        if (hard) {
          placedHard.add(d.day);
          m = math.max(m, spanHardMinutes);
        }
        final kind = hard
            ? p.hard[(placedHard.length - 1) % p.hard.length]
            : SlotKind.easy;
        out[d.day] = DaySlot(
          day: d.day,
          kind: kind,
          minutes: m,
          sport: sport(kind, d, m),
          locked: true,
          reason: hard
              ? '${head(d.day)}: kurz und intensiv. Wer weniger Zeit hat, '
                    'hält die Form, wenn die Intensität bleibt (Hickson et '
                    'al. 1985).'
              : d.availableMinutes < spanHardMinutes && perWeek > 0
              ? '${head(d.day)}: kurz und locker. Eine harte Einheit braucht '
                    'mit Einlaufen und Auslaufen etwa $spanHardMinutes min.'
              : '${head(d.day)}: kurz und locker, so viel Zeit wie du hast.',
        );
      }
      return out;
    }

    // Trainingsblock. Rollen je Tag aus dem Tag im Zeitraum, damit der
    // Rhythmus stabil bleibt, wenn der Horizont weiterwandert.
    bool recoveryDay(CalendarDay d) =>
        s.days > spanLoadDays && (s.dayIndex(d) + 1) % (spanLoadDays + 1) == 0;
    final load = [
      for (final d in days)
        if (d.availableMinutes >= 30 && !recoveryDay(d.day)) d,
    ];
    // Harte Tage: nicht am Anreisetag, mit Abstand, auf Tagen mit Zeit.
    for (final d in load) {
      if (placedHard.length >= hardWanted) break;
      if (s.dayIndex(d.day) == 0 && s.days > 1) continue;
      if (d.availableMinutes < minHardMinutes || !gapOk(d.day)) continue;
      placedHard.add(d.day);
    }
    // Lange Einheiten: eine je sieben Tage, Schnee zuerst, gern vor dem
    // Erholungstag.
    final longWanted = math.max(1, (days.length / 7).round());
    final longs = <CalendarDay>{};
    final longOptions =
        [
          for (final d in load)
            if (!placedHard.contains(d.day) && d.availableMinutes >= 90) d,
        ]..sort((a, b) {
          double score(ComposerDay d) =>
              d.availableMinutes +
              (d.snow ? 600 : 0) +
              (recoveryDay(d.day.addDays(1)) ? 60 : 0);
          final c = score(b).compareTo(score(a));
          return c != 0 ? c : a.day.compareTo(b.day);
        });
    for (final d in longOptions) {
      if (longs.length >= longWanted) break;
      if (longs.any((l) => l.daysUntil(d.day).abs() < 3)) continue;
      longs.add(d.day);
    }
    final plan = <CalendarDay, (SlotKind, int)>{};
    for (final d in days) {
      final a = d.availableMinutes;
      if (a < 30) {
        plan[d.day] = (SlotKind.rest, 0);
      } else if (recoveryDay(d.day)) {
        final m = math.min(a, math.max(45, _round15((a * .5).round())));
        plan[d.day] = (SlotKind.easy, m);
      } else if (placedHard.contains(d.day)) {
        plan[d.day] = (
          p.hard[placedHard.toList().indexOf(d.day) % p.hard.length],
          math.min(a, maxHardSlotMinutes),
        );
      } else if (longs.contains(d.day)) {
        plan[d.day] = (SlotKind.long, math.min(a, p.longMax ?? a));
      } else {
        plan[d.day] = (SlotKind.easy, a);
      }
    }
    // Grenze: höchstens das 1,5-Fache des eigenen Tagesschnitts (Taper und
    // Entlastung: das Einfache), außer der Athlet will die ganze Zeit.
    var capped = false;
    if (!s.full) {
      var known = 0;
      var sum = 0;
      for (var j = 1; j <= 28; j++) {
        final m = minutes[days.first.day.addDays(-j)];
        if (m != null) {
          known++;
          sum += m;
        }
      }
      final chronic = known >= 14 ? sum / 28 : 0.0;
      final base = math.max(chronic, p.minutes / 7);
      final factor = p.taper || p.deload ? 1.0 : spanSpikeFactor;
      final cap = (factor * base * days.length).round();
      final total = plan.values.fold(0, (a, x) => a + x.$2);
      if (total > cap) {
        final fixed = [
          for (final e in plan.entries)
            if (e.value.$1.isHard || recoveryDay(e.key)) e.value.$2,
        ].fold(0, (a, b) => a + b);
        final free = total - fixed;
        final f = free <= 0 ? 1.0 : math.max(0.0, (cap - fixed) / free);
        for (final d in days) {
          final (kind, m) = plan[d.day]!;
          if (m == 0 || kind.isHard || recoveryDay(d.day)) continue;
          final floor = math.min(m, minEasyMinutes);
          final next = math.max(floor, _round15((m * f).round()));
          if (next < m) {
            plan[d.day] = (kind, next);
            capped = true;
          }
        }
      }
    }
    for (final d in days) {
      final (kind, m) = plan[d.day]!;
      final why = switch (kind) {
        SlotKind.rest => 'keine Zeit eingetragen.',
        SlotKind.long =>
          'die lange Einheit des Blocks'
              '${recoveryDay(d.day.addDays(1)) ? ', danach ein Erholungstag' : ''}.',
        SlotKind.threshold || SlotKind.vo2max =>
          'harte Einheit, ausgeruht im Block; bis zur nächsten mindestens '
              'zwei lockere Tage (Walther et al. 2025).',
        _ when recoveryDay(d.day) =>
          'Erholungstag: nach drei Belastungstagen kurz und locker, damit '
              'der Körper die Belastung aufnimmt (Trainingspraxis, 3:1).',
        _ =>
          'lockere Grundlage. Im Block wächst der Umfang über viele lockere '
              'Stunden, hart bleibt es bei den Einheiten einer normalen Woche '
              '(Sandbakk & Holmberg 2017).',
      };
      final cut =
          capped &&
          m < d.availableMinutes &&
          !recoveryDay(d.day) &&
          (kind == SlotKind.easy || kind == SlotKind.long);
      out[d.day] = DaySlot(
        day: d.day,
        kind: kind,
        minutes: m,
        sport: kind == SlotKind.rest ? null : sport(kind, d, m),
        locked: true,
        reason:
            '${head(d.day)}: $why'
            '${cut ? ' Gekürzt: Der Block bleibt beim 1,5-Fachen deines '
                      'Tagesschnitts der letzten vier Wochen (Gabbett 2016). '
                      'Die ganze Zeit: im Urlaub «Ohne Begrenzung» wählen.' : ''}',
      );
    }
    return out;
  }

  static int _round15(int m) => m < 30 ? m : (m / 15).round() * 15;

  static int _weekday(CalendarDay d) =>
      DateTime(d.year, d.month, d.day).weekday;
}
