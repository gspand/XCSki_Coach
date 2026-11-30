/// XC-MODELL-1 · Das Intensitätsmodell: wie sich die Trainingszeit auf die
/// drei Zonen verteilt (unter LT1 · zwischen den Schwellen · über LT2) und
/// welche Qualitätseinheiten die Woche dafür trägt.
///
/// Der Coach schlägt ein Modell je Athlet vor, aus dessen Daten: Renndauer,
/// Wochenumfang, Trainingstagen und Erholung nach harten Tagen. Der Athlet
/// kann ein anderes wählen (Coach empfiehlt, Athlet entscheidet).
///
/// Evidenz:
/// - Weltklasse-Langläufer trainieren nach Zeit etwa 88–91 % unter LT1,
///   3–7 % dazwischen, 4–6 % über LT2, bei 750–950 h im Jahr (Tønnessen et
///   al. 2014, PLoS One; Sandbakk & Holmberg 2017, IJSPP). Nach Einheiten
///   gezählt ist das pyramidal: mehr Schwellen- als Intervalleinheiten
///   (Seiler & Kjerland 2006). Weltklasse-Langstreckenläufer (Ski
///   Classics) planen 88,7/6,4/4,8 % nach Einheitsziel, mittlere Intensität
///   ein- bis zweimal pro Woche als 4–6 × 8–15 min oder 45–75 min am Stück,
///   lange Einheiten progressiv (Torvik, Solli & Sandbakk 2021, Front.
///   Sports Act. Living; Fragebogen, nur Männer, Doppelstock-Rennen).
/// - Polarisiert ist im Mittel nicht besser als pyramidal; bei Trainierten
///   ein kleiner Vorteil für VO₂max in kurzen Studien (Rosenblat et al.
///   2019, Metaanalyse; Stöggl & Sperlich 2014).
/// - Ein Rennen über zwei Stunden läuft zwischen den Schwellen: Tempo in
///   dieser Zone ist renn­spezifisch (Sandbakk & Holmberg 2017).
/// - Die Prozentwerte sind Richtwerte aus dem Aufbau der Woche, keine
///   Studienwerte; die Rampe zum Rennen ist Trainingspraxis.
library;

import 'dart:math' as math;

import '../domain/training_plan.dart';
import '../intelligence/planning/week_composer.dart' show SlotKind;

/// Was der Athlet unter Einstellungen › Intensitätsmodell wählt.
enum IntensityChoice {
  coach('Empfehlung des Coaches'),
  pyramidal('Pyramidal'),
  polarised('Polarisiert');

  const IntensityChoice(this.label);
  final String label;

  static IntensityChoice parse(String? v) => IntensityChoice.values.firstWhere(
    (c) => c.name == v,
    orElse: () => IntensityChoice.coach,
  );
}

/// Das Modell, nach dem der Planer die Qualitätseinheiten legt.
enum IntensityKind {
  /// Viel Zeit unter LT1, eine feste Mitte (Schwelle, Renntempo, Tempo in
  /// der langen Einheit), ein kleiner, zum Rennen wachsender Anteil über
  /// LT2.
  pyramidal('Pyramidal'),

  /// Viel Zeit unter LT1, wenig dazwischen, zwei harte Intervalltage.
  polarised('Polarisiert'),

  /// Wenige Trainingstage: gezählt werden Einheiten, nicht Minuten – eine
  /// Qualitätseinheit pro Woche im Wechsel, dazu die lange.
  sessions('Nach Einheiten');

  const IntensityKind(this.label);
  final String label;
}

/// Ein Abschnitt der Rampe bis zum Rennen.
class IntensityStep {
  const IntensityStep({
    required this.title,
    required this.from,
    required this.to,
    required this.low,
    required this.mid,
    required this.high,
    required this.week,
  });

  final String title;
  final CalendarDay from;
  final CalendarDay? to;

  /// Richtwert in Prozent der Trainingszeit.
  final int low, mid, high;

  /// Wie die Woche das erreicht.
  final String week;

  String get split => '$low/$mid/$high %';
}

class IntensityModel {
  const IntensityModel({
    required this.kind,
    required this.choice,
    required this.recommended,
    required this.reason,
    required this.steps,
    required this.stopRule,
    this.cost,
    this.weeklyMinutes = 600,
    this.trainingDays = 6,
    this.custom,
  });

  /// Wochenumfang und Trainingstage, aus denen die Richtwerte folgen.
  final int weeklyMinutes;
  final int trainingDays;

  /// Die eigene Verteilung (Mitte, oben in %), innerhalb von [bounds];
  /// null: die Rampe des Modells.
  final ({int mid, int high})? custom;

  final IntensityKind kind;
  final IntensityChoice choice;

  /// Was der Coach empfiehlt (auch wenn der Athlet anders wählt).
  final IntensityKind recommended;

  /// «Wir machen das so, weil …»
  final String reason;
  final List<IntensityStep> steps;
  final String stopRule;

  /// Was die eigene Wahl gegenüber der Empfehlung kostet; null: keine
  /// eigene Wahl oder dieselbe.
  final String? cost;

  /// Typische Minuten je Qualitätseinheit (Arbeit ohne Pausen).
  static const thresholdMinutes = 30;
  static const tempoMinutes = 40;
  static const intervalMinutes = 16;

  /// XC-MODELL-2 · Leitplanken der eigenen Verteilung: über LT2 je nach
  /// Wochenumfang höchstens 8 % (bis 5 h) bis 5 % (ab 10 h), mindestens 1 %;
  /// unter LT1 nie weniger als 75 %. Weltklasse: 4–6 % über LT2, 3–7 %
  /// dazwischen (Tønnessen et al. 2014); die Grenzen sind Trainingspraxis.
  static ({int highMin, int highMax, int midMin, int midMax}) bounds(
    int weeklyMinutes,
  ) {
    final f = ((weeklyMinutes - 300) / 300).clamp(0.0, 1.0);
    final highMax = (8 - 3 * f).round();
    return (highMin: 1, highMax: highMax, midMin: 3, midMax: 25 - highMax);
  }

  /// Hält [mid]/[high] in den [bounds] des Wochenumfangs.
  static ({int mid, int high}) clampSplit(int mid, int high, int weekly) {
    final b = bounds(weekly);
    final h = high.clamp(b.highMin, b.highMax);
    final m = mid.clamp(b.midMin, math.min(b.midMax, 25 - h)).toInt();
    return (mid: m, high: h);
  }

  /// Der Richtwert (Mitte, oben in %) der Woche ab [monday]: die eigene
  /// Verteilung, sonst die Stufe der Rampe. Im Taper gilt immer die Rampe.
  ({int mid, int high}) targetOn(CalendarDay monday) {
    final step = stepOn(monday.addDays(3));
    if (custom != null && step?.title != 'Taper') {
      return clampSplit(custom!.mid, custom!.high, weeklyMinutes);
    }
    return (mid: step?.mid ?? 10, high: step?.high ?? 2);
  }

  /// Höchstens so viele Qualitätseinheiten pro Woche: bei wenigen
  /// Trainingstagen eine, sonst zwei (Abstand zwischen harten Tagen).
  int get maxQuality => kind == IntensityKind.sessions ? 1 : 2;

  /// XC-MODELL-2 · Die Qualitätseinheiten einer normalen Woche. Ihre Zahl
  /// ist fest ([maxQuality]: zwei, bei höchstens drei Tagen eine; Seiler &
  /// Kjerland 2006, Tønnessen et al. 2014: Ausdauer-Spitzensportler setzen
  /// gut zwei harte Einheiten pro Woche); der Richtwert bestimmt ihre
  /// Mischung: die Minuten über LT2 ([intervalMinutes] je Intervalltag)
  /// sagen, wie oft VO₂max kommt – ein Bruchteil im Wechsel der Wochen –,
  /// die übrigen Plätze sind Schwelle. Was die Mitte darüber hinaus
  /// verlangt, trägt die lange Einheit als Tempoteil ([wantsTempo]).
  List<SlotKind> hardKinds(CalendarDay monday, int weekMinutes) {
    final t = targetOn(monday);
    final even = monday.daysUntil(const CalendarDay(2026, 1, 5)) ~/ 7 % 2 == 0;
    final int vo2;
    if (kind == IntensityKind.sessions) {
      // Eine Einheit pro Woche: im Wechsel Schwelle und Intervalle, je
      // mehr oben, desto öfter Intervalle.
      vo2 = t.high <= 0
          ? 0
          : t.high >= t.mid
          ? 1
          : (even ? 1 : 0);
    } else {
      final w = math.max(120, weekMinutes);
      final perWeek = w * t.high / 100 / intervalMinutes;
      var n = perWeek.floor();
      final rest = perWeek - n;
      if (rest >= .75 || (rest >= .3 && even)) n++;
      // Unter dem Richtwert «oben» bleibt mindestens jede zweite Woche ein
      // Intervalltag, solange oben überhaupt etwas vorgesehen ist.
      if (n == 0 && t.high > 0 && even) n = 1;
      // Pyramidal keeps one session between the thresholds every week
      // (threshold or race pace); polarised may take both as intervals.
      vo2 = n.clamp(
        0,
        kind == IntensityKind.pyramidal ? maxQuality - 1 : maxQuality,
      );
    }
    return [
      for (var i = 0; i < maxQuality - vo2; i++) SlotKind.threshold,
      for (var i = 0; i < vo2; i++) SlotKind.vo2max,
    ];
  }

  /// Ob die lange Einheit der Woche einen Tempoteil trägt: wenn die Mitte
  /// des Richtwerts mehr verlangt, als die Schwellen-Einheiten tragen.
  bool wantsTempo(CalendarDay monday, int weekMinutes) {
    final t = targetOn(monday);
    final thresholds = hardKinds(
      monday,
      weekMinutes,
    ).where((k) => k == SlotKind.threshold).length;
    return math.max(120, weekMinutes) * t.mid / 100 -
            thresholds * thresholdMinutes >=
        20;
  }

  /// Die Stufe, in der [day] liegt.
  IntensityStep? stepOn(CalendarDay day) {
    for (final s in steps) {
      if (day.isBefore(s.from)) continue;
      if (s.to == null || !s.to!.isBefore(day)) return s;
    }
    return steps.isEmpty ? null : steps.last;
  }

  /// Welches Modell der Coach empfiehlt, mit Begründung.
  static ({IntensityKind kind, String reason}) recommend({
    required int? raceMinutes,
    required int weeklyMinutes,
    required int trainingDays,
    required bool slowRecovery,
  }) {
    final h = (weeklyMinutes / 60).toStringAsFixed(1).replaceAll('.', ',');
    final recovery = slowRecovery
        ? ' Deine Erholungswerte brauchen nach harten Tagen länger: zwischen '
              'zwei harten Tagen liegen bei dir drei lockere.'
        : '';
    if (trainingDays <= 3) {
      return (
        kind: IntensityKind.sessions,
        reason:
            'Wir planen nach Einheiten, weil du an $trainingDays Tagen '
            'trainierst: Mit so wenigen Tagen sagt ein Prozentwert der Zeit '
            'wenig. Pro Woche eine Qualitätseinheit, im Wechsel Schwelle und '
            'kurze harte Intervalle, dazu die lange Einheit; alles andere '
            'locker. So bleibt nach jeder harten Einheit Erholung bis zur '
            'nächsten.$recovery',
      );
    }
    if (raceMinutes != null && raceMinutes < 75) {
      return (
        kind: IntensityKind.polarised,
        reason:
            'Wir trainieren polarisiert, weil dein Rennen mit etwa '
            '$raceMinutes min kurz ist: Es läuft zu großen Teilen über der '
            'zweiten Schwelle, also zählen harte Intervalle mehr als Tempo '
            'dazwischen (Stöggl & Sperlich 2014; Rosenblat et al. 2019: '
            'im Mittel kein klarer Vorteil eines Modells).$recovery',
      );
    }
    final race = raceMinutes == null
        ? 'Ohne Rennen mit Zielzeit'
        : 'Deine Zielzeit verlangt etwa ${raceMinutes ~/ 60}:'
              '${(raceMinutes % 60).toString().padLeft(2, '0')} h im Rennen, '
              'zum größten Teil zwischen den Schwellen';
    return (
      kind: IntensityKind.pyramidal,
      reason:
          'Wir trainieren pyramidal. $race; dieses Tempo üben Schwelle, '
          'Renntempo und Tempo in der langen Einheit. Spitzen-Langläufer '
          'trainieren nach Einheiten pyramidal, nach Zeit 88–91 % unter der '
          'ersten Schwelle (Tønnessen et al. 2014; Seiler & Kjerland 2006). '
          'Mit $h h pro Woche hält eine feste Mitte und ein kleiner, zum '
          'Rennen wachsender Anteil über der zweiten Schwelle die Belastung '
          'tragbar.$recovery',
    );
  }

  /// Das Modell für [choice] mit der Rampe bis [raceDay].
  static IntensityModel build({
    required IntensityChoice choice,
    required CalendarDay today,
    required CalendarDay? raceDay,
    required int? raceMinutes,
    required int weeklyMinutes,
    required int trainingDays,
    required bool slowRecovery,
    ({int mid, int high})? custom,
  }) {
    final rec = recommend(
      raceMinutes: raceMinutes,
      weeklyMinutes: weeklyMinutes,
      trainingDays: trainingDays,
      slowRecovery: slowRecovery,
    );
    final kind = switch (choice) {
      IntensityChoice.coach => rec.kind,
      IntensityChoice.pyramidal => IntensityKind.pyramidal,
      IntensityChoice.polarised => IntensityKind.polarised,
    };
    // Richtwerte in Prozent der Wochenzeit. Mit weniger Umfang trägt die
    // Woche relativ mehr Intensität (+3 Punkte Mitte, +1 oben bis 5 h,
    // ab 10 h nichts), oben immer in den Leitplanken ([bounds]).
    final f = ((weeklyMinutes - 300) / 300).clamp(0.0, 1.0);
    final midUp = (3 * (1 - f)).round(), highUp = (1 - f).round();
    final highMax = bounds(weeklyMinutes).highMax;
    IntensityStep step(
      String title,
      CalendarDay from,
      CalendarDay? to, {
      required int mid,
      required int high,
      required String text,
    }) {
      final hi = high.clamp(0, highMax);
      return IntensityStep(
        title: title,
        from: from,
        to: to,
        low: 100 - mid - hi,
        mid: mid,
        high: hi,
        week: text,
      );
    }

    final steps = <IntensityStep>[];
    final race = raceDay;
    final taperFrom = race?.addDays(-10);
    final late = race?.addDays(-21);
    final middle = race?.addDays(-42);
    switch (kind) {
      case IntensityKind.pyramidal:
        if (race == null || today.isBefore(middle!)) {
          steps.add(
            step(
              'Aufbau',
              today,
              middle?.addDays(-1),
              mid: 12 + midUp,
              high: 2 + highUp,
              text:
                  'Eine Schwelleneinheit, eine zweite Einheit zwischen den '
                  'Schwellen (Renntempo oder Schwelle) und die lange Einheit '
                  'mit Tempoteil, wenn kein harter Tag daneben liegt; über '
                  'LT2 nur kurz am Ende der Schwellen-Wiederholungen.',
            ),
          );
        }
        if (race != null) {
          if (today.isBefore(late!)) {
            steps.add(
              step(
                'Zum Rennen hin',
                today.isBefore(middle!) ? middle : today,
                late.addDays(-1),
                mid: 12 + midUp,
                high: 3 + highUp,
                text:
                    'Jede zweite Woche ersetzen kurze harte Intervalle eine '
                    'Schwelleneinheit; die andere bleibt.',
              ),
            );
          }
          if (today.isBefore(taperFrom!)) {
            steps.add(
              step(
                'Wettkampfnah',
                today.isBefore(late) ? late : today,
                taperFrom.addDays(-1),
                mid: 12 + midUp,
                high: 4 + highUp,
                text:
                    'Jede Woche eine Schwelle oder Renntempo und kurze harte '
                    'Intervalle (30/15); die Generalprobe zählt als harte '
                    'Einheit.',
              ),
            );
          }
          steps.add(
            step(
              'Taper',
              today.isBefore(taperFrom) ? taperFrom : today,
              race,
              mid: 10,
              high: 4,
              text:
                  'Umfang rund −45 %, die Intensität bleibt kurz: eine kurze '
                  'harte Einheit, kurze Tempoteile (Bosquet et al. 2007).',
            ),
          );
        }
      case IntensityKind.polarised:
        steps.add(
          step(
            'Ganze Saison',
            today,
            taperFrom?.addDays(-1),
            mid: 3,
            high: highMax,
            text:
                'Zwei Tage mit harten Intervallen über LT2, kaum Zeit '
                'dazwischen; in den letzten acht Wochen eine der beiden als '
                'Renntempo.',
          ),
        );
        if (race != null && taperFrom != null) {
          steps.add(
            step(
              'Taper',
              today.isBefore(taperFrom) ? taperFrom : today,
              race,
              mid: 3,
              high: 4,
              text: 'Umfang rund −45 %, eine kurze harte Einheit.',
            ),
          );
        }
      case IntensityKind.sessions:
        steps.add(
          step(
            'Ganze Saison',
            today,
            race,
            mid: 12 + midUp,
            high: 4 + highUp,
            text:
                'Eine Qualitätseinheit pro Woche, im Wechsel Schwelle und '
                'kurze harte Intervalle; dazu die lange Einheit, alles andere '
                'locker.',
          ),
        );
    }
    String? cost;
    if (choice != IntensityChoice.coach && kind != rec.kind) {
      cost = switch (kind) {
        IntensityKind.polarised =>
          'Deine Wahl statt der Empfehlung (${rec.kind.label}): mehr Zeit '
              'über der zweiten Schwelle, zwei harte Intervalltage pro Woche. '
              'Jeder harte Tag braucht Erholung, bevor der nächste kommt'
              '${slowRecovery ? ' – bei dir etwa drei Tage' : ''}; dafür '
              'weniger Tempo im Renntempo-Bereich.',
        IntensityKind.pyramidal =>
          'Deine Wahl statt der Empfehlung (${rec.kind.label}): mehr Zeit '
              'zwischen den Schwellen und eine zweite Qualitätseinheit pro '
              'Woche${trainingDays <= 3 ? ' – bei $trainingDays '
                        'Trainingstagen bleibt dann wenig lockere Zeit zum '
                        'Erholen' : ''}.',
        IntensityKind.sessions => null,
      };
    }
    return IntensityModel(
      kind: kind,
      choice: choice,
      recommended: rec.kind,
      reason: choice == IntensityChoice.coach || kind == rec.kind
          ? rec.reason
          : 'Du hast ${kind.label.toLowerCase()} gewählt. Empfehlung des '
                'Coaches: ${rec.kind.label}. ${rec.reason}',
      steps: steps,
      stopRule: stopRuleText,
      cost: cost,
      weeklyMinutes: weeklyMinutes,
      trainingDays: trainingDays,
      custom: custom == null
          ? null
          : clampSplit(custom.mid, custom.high, weeklyMinutes),
    );
  }

  /// Die Stopp-Regel: was die Erholungswerte am Morgen aus einem harten
  /// Tag machen. Sie beschreibt XC-ERHOLUNG-2 und XC-REAKTION-1, keine
  /// zweite Logik.
  static const stopRuleText =
      'Wann der Coach eine harte Einheit locker macht: Liegt dein '
      'HRV-Sieben-Tage-Schnitt unter deiner Normalspanne (Basis minus eine '
      'halbe Standardabweichung, Vesterinen et al. 2016; Javaloyes et al. '
      '2019) oder dein Ruhepuls 5 Schläge oder mehr über deinem Mittel, wird '
      'die harte Einheit des Tages locker; bei 8 Schlägen oder deutlich '
      'niedriger HRV nur noch locker und kurz. Erholst du dich nach harten '
      'Tagen langsam, liegen drei statt zwei lockere Tage dazwischen. Bei '
      'Fieber oder Beschwerden unterhalb des Halses: kein Training, bis du '
      '24 Stunden beschwerdefrei bist, dann zwei lockere Tage '
      '(Trainingspraxis). Wird das Tempo in einer Intervalleinheit von '
      'Wiederholung zu Wiederholung langsamer, die Intervalle beenden und '
      'locker zu Ende fahren.';
}
