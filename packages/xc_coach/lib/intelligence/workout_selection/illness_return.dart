/// XC-KRANK-1 · Krank und der Weg zurück ins Training.
///
/// Der Athlet trägt mit einem Tipp ein, dass er krank ist, und beantwortet
/// eine Frage: Fieber, Gliederschmerzen oder Beschwerden unterhalb des
/// Halses (Husten, Brust, Magen-Darm)? Daraus wird eine Krankheitsepisode
/// ([IllnessEpisode]) mit Anfang und, sobald er «Wieder gesund» tippt, Ende.
///
/// Während der Krankheit:
/// - Mit Fieber oder Beschwerden unterhalb des Halses («systemisch») kein
///   Training. Bei Fieber nicht zu trainieren ist Konsens (Schwellnus et
///   al. 2016, IOC-Konsens Belastung und Krankheit,
///   doi:10.1136/bjsports-2016-096572).
/// - Nur oberhalb des Halses (Schnupfen, Halskratzen): höchstens locker,
///   Zone 1, höchstens [aboveNeckMaxMinutes] min und höchstens die Hälfte
///   der Tageszeit, keine harte und keine lange Einheit. Das ist der
///   «Neck-Check» (Eichner 1993, Trainingspraxis und Expertenkonsens, nicht
///   durch Studien belegt).
///
/// Danach ein stufenweiser Wiedereinstieg (Elliott et al. 2020, graduated
/// return to play, doi:10.1136/bjsports-2020-102637, als Orientierung; die
/// Tageszahlen sind Trainingspraxis):
/// - Tag 1–2 ohne Beschwerden: nur locker, Zone 1, höchstens die Hälfte der
///   üblichen Tageszeit.
/// - Ab Tag 3: wieder normale lockere Umfänge, noch keine harte und keine
///   lange Einheit.
/// - Die erste harte Einheit erst nach mindestens so vielen Tagen ohne
///   Beschwerden, wie die Krankheit gedauert hat (mindestens 2, höchstens
///   7; nur oberhalb des Halses mindestens 1), frühestens an Tag 3, und
///   nur, wenn die Morgenwerte sie nicht zurückhalten ([HardDayReadiness]).
///
/// Ein Krankheitstag und die Tage des Wiedereinstiegs nehmen ihren Anteil
/// der Woche mit: Die übrigen Tage holen die ausgefallenen Minuten nicht
/// nach. Die Woche nach einer längeren Krankheit (ab [longerDays] Tagen)
/// plant höchstens den Wochenschnitt vor der Krankheit.
///
/// Der Coach empfiehlt, der Athlet entscheidet: Eine gewählte Sportart
/// («Alternatives Training») und «Diese Einheit machen» gelten weiter, und
/// die Episode lässt sich löschen.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import 'dart:convert';
import 'dart:math' as math;

import '../../domain/training_plan.dart';

/// Eine Krankheit: von [from] bis [to] (letzter kranker Tag; null: noch
/// krank). [systemic]: Fieber, Gliederschmerzen oder Beschwerden unterhalb
/// des Halses.
class IllnessEpisode {
  const IllnessEpisode({
    required this.id,
    required this.from,
    this.to,
    required this.systemic,
  });

  final String id;
  final CalendarDay from;
  final CalendarDay? to;
  final bool systemic;

  bool get open => to == null;

  /// Der letzte kranke Tag, wie der Plan ihn sieht: eine offene Episode
  /// dauert mindestens bis [today] (danach zählt jeder Tag als erster Tag
  /// ohne Beschwerden, bis «Wieder gesund» es bestätigt).
  CalendarDay endFor(CalendarDay today) =>
      to ?? (today.isBefore(from) ? from : today);

  /// Krankheitstage bis [endFor].
  int daysFor(CalendarDay today) => from.daysUntil(endFor(today)) + 1;

  IllnessEpisode copyWith({CalendarDay? to, bool clearTo = false}) =>
      IllnessEpisode(
        id: id,
        from: from,
        to: clearTo ? null : (to ?? this.to),
        systemic: systemic,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'from': from.key,
    if (to != null) 'to': to!.key,
    'sys': systemic,
  };

  static IllnessEpisode? fromJson(Map<String, dynamic> j) {
    CalendarDay? day(Object? k) {
      try {
        return k is String ? CalendarDay.parse(k) : null;
      } on FormatException {
        return null;
      }
    }

    final from = day(j['from']);
    final to = day(j['to']);
    if (from == null || (to != null && to.isBefore(from))) return null;
    return IllnessEpisode(
      id: j['id'] as String? ?? from.key,
      from: from,
      to: to,
      systemic: j['sys'] as bool? ?? true,
    );
  }

  static String encodeAll(List<IllnessEpisode> list) =>
      jsonEncode([for (final e in list) e.toJson()]);

  static List<IllnessEpisode> decodeAll(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      return [
        for (final j in (jsonDecode(raw) as List).cast<Map<String, dynamic>>())
          ?fromJson(j),
      ]..sort((a, b) => a.from.compareTo(b.from));
    } on Object {
      return const [];
    }
  }
}

/// Wo ein Tag in Krankheit und Wiedereinstieg steht.
enum IllnessStage {
  /// Krank mit Fieber oder Beschwerden unterhalb des Halses: kein Training.
  sickSystemic,

  /// Krank nur oberhalb des Halses: höchstens kurz und locker.
  sickAboveNeck,

  /// Tag 1–2 ohne Beschwerden: locker, höchstens die halbe Tageszeit.
  returnShort,

  /// Ab Tag 3: normale lockere Umfänge, noch nicht hart.
  returnEasy,
}

/// Was die Krankheit an einem Tag erlaubt.
class IllnessDay {
  const IllnessDay({
    required this.stage,
    required this.maxMinutes,
    required this.reason,
    required this.episode,
    required this.symptomFreeDay,
    required this.hardFromDay,
  });

  final IllnessStage stage;

  /// Höchstens so viele Minuten; 0: kein Training.
  final int maxMinutes;

  /// Der Satz, den der Tag zeigt; beginnt mit [IllnessReturn.sickPrefix]
  /// oder [IllnessReturn.returnPrefix].
  final String reason;
  final IllnessEpisode episode;

  /// Der wievielte Tag ohne Beschwerden (1 = erster); 0 während der
  /// Krankheit.
  final int symptomFreeDay;

  /// Ab diesem Tag ohne Beschwerden ist eine harte Einheit wieder möglich.
  final int hardFromDay;

  /// Kein Training. An keinem Tag der Krankheit oder des
  /// Wiedereinstiegs gibt es eine harte oder lange Einheit.
  bool get rest => maxMinutes == 0;
}

class IllnessReturn {
  const IllnessReturn._();

  /// Beginn des Satzes an einem Krankheitstag.
  static const sickPrefix = 'Krank:';

  /// Beginn des Satzes an einem Tag des Wiedereinstiegs.
  static const returnPrefix = 'Wiedereinstieg nach Krankheit:';

  static bool isIllnessReason(String reason) =>
      reason.startsWith(sickPrefix) || reason.startsWith(returnPrefix);

  /// Nur oberhalb des Halses: höchstens so lang (Trainingspraxis).
  static const aboveNeckMaxMinutes = 45;

  /// Kürzer lohnt keine Einheit: dann Ruhetag (Trainingspraxis).
  static const minMinutes = 20;

  /// Ab so vielen Krankheitstagen gilt eine Krankheit als länger: Die Woche
  /// danach plant höchstens den Wochenschnitt vor der Krankheit.
  static const longerDays = 3;

  /// Tage ohne Beschwerden vor der ersten harten Einheit: so viele, wie die
  /// Krankheit gedauert hat, mindestens 2 (nur oberhalb des Halses 1),
  /// höchstens 7; frühestens an Tag 3, weil Tag 1–2 kurz und locker sind.
  static int hardFromDay(int sickDays, {required bool systemic}) =>
      math.max(3, sickDays.clamp(systemic ? 2 : 1, 7) + 1);

  /// Die Episode, die für [day] gilt: die jüngste, die an oder vor [day]
  /// begann.
  static IllnessEpisode? episodeFor(
    CalendarDay day,
    List<IllnessEpisode> episodes,
  ) {
    IllnessEpisode? out;
    for (final e in episodes) {
      if (day.isBefore(e.from)) continue;
      if (out == null || !e.from.isBefore(out.from)) out = e;
    }
    return out;
  }

  /// Was die Krankheit an [day] erlaubt; null: keine Einschränkung.
  /// [today]: heute (eine offene Episode reicht bis heute).
  /// [dayMinutes]: die Zeit, die der Tag laut Trainingswoche hat.
  /// [usualMinutes]: die übliche Zeit eines Trainingstags vor der
  /// Krankheit; null oder 0: [dayMinutes].
  static IllnessDay? on(
    CalendarDay day,
    List<IllnessEpisode> episodes, {
    required CalendarDay today,
    required int dayMinutes,
    int? usualMinutes,
  }) {
    final e = episodeFor(day, episodes);
    if (e == null) return null;
    final end = e.endFor(today);
    final sickDays = e.daysFor(today);
    final hardFrom = hardFromDay(sickDays, systemic: e.systemic);
    String dm(CalendarDay d) => '${d.day}.${d.month}.';
    final usual = usualMinutes == null || usualMinutes <= 0
        ? dayMinutes
        : math.min(dayMinutes, usualMinutes);
    int fit(int m) => m < minMinutes ? 0 : m;
    if (!end.isBefore(day)) {
      if (e.systemic) {
        return IllnessDay(
          stage: IllnessStage.sickSystemic,
          maxMinutes: 0,
          episode: e,
          symptomFreeDay: 0,
          hardFromDay: hardFrom,
          reason:
              '$sickPrefix Du bist seit ${dm(e.from)} krank, mit Fieber, '
              'Gliederschmerzen oder Beschwerden unterhalb des Halses. Heute '
              'kein Training: Mit Fieber oder einem Infekt im Körper schadet '
              'Belastung mehr, als sie bringt, und kann das Herz gefährden. '
              'Wenn es dir besser geht, tippe auf «Wieder gesund»; dann steigt '
              'der Plan behutsam wieder ein (IOC-Konsens: Schwellnus et al. '
              '2016).',
        );
      }
      final cap = fit(math.min(aboveNeckMaxMinutes, (dayMinutes * .5).floor()));
      return IllnessDay(
        stage: IllnessStage.sickAboveNeck,
        maxMinutes: cap,
        episode: e,
        symptomFreeDay: 0,
        hardFromDay: hardFrom,
        reason: cap == 0
            ? '$sickPrefix Du bist seit ${dm(e.from)} verkühlt, nur oberhalb '
                  'des Halses. Heute reicht die Zeit für keine kurze lockere '
                  'Einheit, darum Ruhetag (Neck-Check: Eichner 1993, '
                  'Trainingspraxis).'
            : '$sickPrefix Du bist seit ${dm(e.from)} verkühlt, nur oberhalb '
                  'des Halses (Schnupfen, Halskratzen). Dann geht höchstens '
                  'kurz und locker: Zone 1, höchstens $cap min, keine harte '
                  'und keine lange Einheit. Fühlst du dich dabei schlechter, '
                  'hör auf (Neck-Check: Eichner 1993, Trainingspraxis; '
                  'IOC-Konsens: Schwellnus et al. 2016).',
      );
    }
    final k = end.daysUntil(day);
    final hardFromLast = hardFrom - 1;
    if (k > hardFromLast) return null;
    final howLong = sickDays == 1 ? 'einen Tag' : '$sickDays Tage';
    if (k <= 2) {
      final cap = fit((usual * .5).floor());
      return IllnessDay(
        stage: IllnessStage.returnShort,
        maxMinutes: cap,
        episode: e,
        symptomFreeDay: k,
        hardFromDay: hardFrom,
        reason:
            '$returnPrefix Tag $k ohne Beschwerden. Die ersten zwei Tage nur '
            'locker in Zone 1 und höchstens die Hälfte deiner üblichen Zeit'
            '${cap == 0 ? ', heute reicht das für keine Einheit' : ' ($cap min)'}. '
            'So merkst du ohne Risiko, ob der Körper wieder belastbar ist '
            '(stufenweiser Wiedereinstieg: Elliott et al. 2020; Tageszahlen '
            'Trainingspraxis).',
      );
    }
    return IllnessDay(
      stage: IllnessStage.returnEasy,
      maxMinutes: usual,
      episode: e,
      symptomFreeDay: k,
      hardFromDay: hardFrom,
      reason:
          '$returnPrefix Tag $k ohne Beschwerden. Wieder normale lockere '
          'Umfänge, aber noch keine harte und keine lange Einheit: Du warst '
          '$howLong krank, die erste harte Einheit kommt frühestens an Tag '
          '$hardFrom ohne Beschwerden und nur, wenn deine Morgenwerte '
          'passen (stufenweiser Wiedereinstieg: Elliott et al. 2020; '
          'Tageszahlen Trainingspraxis).',
    );
  }

  /// Überschrift eines eingetragenen Termins, den die Krankheit trifft.
  static const appointmentTitle =
      'Krank – Empfehlung: absagen oder verschieben';

  /// XC-KRANK-1 · Selbst eingetragene Rennen und feste Einheiten sagt der
  /// Coach nicht von sich aus ab: Er empfiehlt, der Athlet entscheidet.
  /// Die Begründung der Empfehlung für einen Termin an [day]; null: keine.
  ///
  /// - Krank mit Fieber, Gliederschmerzen oder Beschwerden unterhalb des
  ///   Halses: jeder Termin.
  /// - Krank nur oberhalb des Halses: Rennen, harte Einheiten und Einheiten
  ///   über [aboveNeckMaxMinutes] min.
  /// - Wiedereinstieg vor der ersten erlaubten harten Einheit: Rennen und
  ///   harte Einheiten.
  ///
  /// [race]: ein Rennen; [hard]: eine harte Einheit; [minutes]: ihre Dauer.
  static String? appointmentAdvice(
    CalendarDay day,
    List<IllnessEpisode> episodes, {
    required CalendarDay today,
    required int minutes,
    bool hard = false,
    bool race = false,
  }) {
    final ill = on(day, episodes, today: today, dayMinutes: minutes);
    if (ill == null) return null;
    final what = race ? 'ein Rennen' : (hard ? 'eine harte Einheit' : null);
    switch (ill.stage) {
      case IllnessStage.sickSystemic:
        return 'Du bist krank, mit Fieber, Gliederschmerzen oder Beschwerden '
            'unterhalb des Halses. Dann kein Training und bei Fieber kein '
            'Wettkampf: Belastung schadet mehr, als sie bringt, und kann das '
            'Herz gefährden (IOC-Konsens: Schwellnus et al. 2016).';
      case IllnessStage.sickAboveNeck:
        if (what == null && minutes <= aboveNeckMaxMinutes) return null;
        return 'Du bist verkühlt, nur oberhalb des Halses. Dann geht '
            'höchstens kurz und locker, höchstens $aboveNeckMaxMinutes min, '
            '${what == null ? 'diese Einheit dauert $minutes min' : 'nicht $what'} '
            '(Neck-Check: Eichner 1993, Trainingspraxis; IOC-Konsens: '
            'Schwellnus et al. 2016).';
      case IllnessStage.returnShort:
      case IllnessStage.returnEasy:
        if (what == null) return null;
        return 'Wiedereinstieg nach Krankheit: Tag ${ill.symptomFreeDay} ohne '
            'Beschwerden, die erste harte Einheit erst an Tag '
            '${ill.hardFromDay}. Für $what ist es noch zu früh '
            '(IOC-Konsens: Schwellnus et al. 2016; stufenweiser '
            'Wiedereinstieg: Elliott et al. 2020).';
    }
  }

  /// Die Episode einer längeren Krankheit ([longerDays]), deren Ende in
  /// den sieben Tagen vor [monday] oder in der Woche ab [monday] liegt;
  /// null: keine. Diese Woche holt nichts nach.
  static IllnessEpisode? longerBefore(
    CalendarDay monday,
    List<IllnessEpisode> episodes, {
    required CalendarDay today,
  }) {
    for (final e in episodes.reversed) {
      if (e.daysFor(today) < longerDays) continue;
      final end = e.endFor(today);
      if (!end.isBefore(monday.addDays(-7)) &&
          end.isBefore(monday.addDays(7))) {
        return e;
      }
    }
    return null;
  }
}
