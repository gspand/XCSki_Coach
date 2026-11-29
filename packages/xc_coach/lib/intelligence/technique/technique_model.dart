/// Technikmodell je Athlet: Skating und Klassisch mit Subtechniken sowie
/// disziplinübergreifende Fertigkeiten.
///
/// Fachliche Einordnung:
/// - Die Subtechniken folgen der international gebräuchlichen Einteilung
///   (Skating G2–G5, Klassisch Diagonalschritt, Doppelstock, Doppelstock mit
///   Abstoß, Grätenschritt), vgl. Sandbakk & Holmberg 2017,
///   https://doi.org/10.1123/ijspp.2016-0749.
/// - Eine 1–5-Bewertung ist eine ordinale Einschätzung, keine Messung der
///   Bewegungsökonomie. Selbsteinschätzungen gelten als schwache Evidenz,
///   Trainer- oder Videobewertungen als mittlere, Messdaten als starke.
///   Diese Abstufung ist eine Produktannahme.
/// - Aus einer Technikbewertung wird kein Zeitgewinn berechnet.
library;

import 'dart:math' as math;

import '../../database/giulia_database.dart';

enum TechniqueDiscipline { skating, classic, general }

enum TechniqueSkill {
  skateG2(
    'skate_g2',
    'Skating asymmetrisch 2:1 (G2), steile Anstiege',
    TechniqueDiscipline.skating,
  ),
  skateG3(
    'skate_g3',
    'Skating 1:1 (G3), Tempo und leichte Anstiege',
    TechniqueDiscipline.skating,
  ),
  skateG4(
    'skate_g4',
    'Skating symmetrisch 2:1 (G4), Flachstücke',
    TechniqueDiscipline.skating,
  ),
  skateG5(
    'skate_g5',
    'Skating ohne Stockeinsatz (G5), schnelle Passagen',
    TechniqueDiscipline.skating,
  ),
  classicDiagonal(
    'classic_diagonal',
    'Diagonalschritt',
    TechniqueDiscipline.classic,
  ),
  classicDoublePoling(
    'classic_double_poling',
    'Doppelstockschub',
    TechniqueDiscipline.classic,
  ),
  classicKickDoublePoling(
    'classic_kick_double_poling',
    'Doppelstock mit Zwischenschritt',
    TechniqueDiscipline.classic,
  ),
  classicHerringbone(
    'classic_herringbone',
    'Grätenschritt',
    TechniqueDiscipline.classic,
  ),
  downhill('downhill', 'Abfahrten', TechniqueDiscipline.general),
  turns('turns', 'Kurven und Richtungswechsel', TechniqueDiscipline.general),
  polePlant(
    'pole_plant',
    'Stockeinsatz und Kraftübertragung',
    TechniqueDiscipline.general,
  ),
  balance(
    'balance',
    'Gleichgewicht und Gleitphase',
    TechniqueDiscipline.general,
  ),
  transitions(
    'transitions',
    'Technikwechsel im Gelände',
    TechniqueDiscipline.general,
  ),
  underFatigue(
    'under_fatigue',
    'Technik unter Ermüdung',
    TechniqueDiscipline.general,
  );

  const TechniqueSkill(this.key, this.label, this.discipline);
  final String key;
  final String label;
  final TechniqueDiscipline discipline;

  static TechniqueSkill? byKey(String key) {
    for (final s in values) {
      if (s.key == key) return s;
    }
    return null;
  }
}

enum TechniqueSource {
  self('self', 'Selbsteinschätzung', 1),
  coach('coach', 'Trainerbewertung', 2),
  video('video', 'Videoanalyse', 2),
  measurement('measurement', 'Messdaten', 3);

  const TechniqueSource(this.key, this.label, this.strength);
  final String key;
  final String label;

  /// Evidenzstärke; höhere Werte verdrängen schwächere Quellen.
  final int strength;

  static TechniqueSource byKey(String key) =>
      values.firstWhere((s) => s.key == key, orElse: () => self);
}

class TechniqueAssessment {
  const TechniqueAssessment({
    required this.id,
    required this.athleteId,
    required this.skill,
    required this.rating,
    required this.source,
    required this.assessedAt,
    this.note,
  }) : assert(rating >= 1 && rating <= 5);

  final String id;
  final String athleteId;
  final TechniqueSkill skill;

  /// 1 = große Schwäche, 3 = solide, 5 = sehr gut.
  final int rating;
  final TechniqueSource source;
  final DateTime assessedAt;
  final String? note;
}

enum TechniqueEvidence { unknown, weak, moderate, strong }

class TechniqueSkillState {
  const TechniqueSkillState({
    required this.skill,
    this.rating,
    this.source,
    this.assessedAt,
    this.ageDays,
  });

  final TechniqueSkill skill;
  final int? rating;
  final TechniqueSource? source;
  final DateTime? assessedAt;
  final int? ageDays;

  bool get isKnown => rating != null;

  /// Ältere Einschätzungen (> 365 Tage) zählen eine Stufe schwächer.
  TechniqueEvidence get evidence {
    final s = source;
    if (s == null) return TechniqueEvidence.unknown;
    var level = math.min(3, s.strength);
    if ((ageDays ?? 0) > 365) level = math.max(1, level - 1);
    return TechniqueEvidence.values[level];
  }

  Map<String, dynamic> toJson() => {
    'skill': skill.key,
    'label': skill.label,
    if (rating != null) 'rating': rating,
    if (source != null) 'source': source!.key,
    if (assessedAt != null) 'assessedAt': assessedAt!.toIso8601String(),
    if (ageDays != null) 'ageDays': ageDays,
    'evidence': evidence.name,
  };
}

/// Für das Ziel relevante Technik mit schwacher Bewertung.
class TechniqueWeakness {
  const TechniqueWeakness({required this.state, required this.relevance});
  final TechniqueSkillState state;

  /// 2 = zentral für die Zieldisziplin, 1 = unterstützend.
  final int relevance;
}

class TechniqueProfile {
  const TechniqueProfile({this.skills = const {}});

  final Map<TechniqueSkill, TechniqueSkillState> skills;

  static const weakRating = 2;

  /// Je Fertigkeit gilt die stärkste Quelle; bei gleicher Stärke die jüngste.
  factory TechniqueProfile.from(
    Iterable<TechniqueAssessment> assessments, {
    required DateTime asOf,
  }) {
    final best = <TechniqueSkill, TechniqueAssessment>{};
    for (final a in assessments) {
      if (a.assessedAt.isAfter(asOf)) continue;
      final current = best[a.skill];
      if (current == null ||
          a.source.strength > current.source.strength ||
          (a.source.strength == current.source.strength &&
              a.assessedAt.isAfter(current.assessedAt))) {
        best[a.skill] = a;
      }
    }
    return TechniqueProfile(
      skills: {
        for (final skill in TechniqueSkill.values)
          skill: switch (best[skill]) {
            null => TechniqueSkillState(skill: skill),
            final a => TechniqueSkillState(
              skill: skill,
              rating: a.rating,
              source: a.source,
              assessedAt: a.assessedAt,
              ageDays: asOf.difference(a.assessedAt).inDays,
            ),
          },
      },
    );
  }

  bool get isEmpty => skills.values.every((s) => !s.isKnown);

  /// Relevanz einer Fertigkeit für die Zieldisziplin (0 = nicht relevant).
  static int relevanceFor(TechniqueSkill skill, TechniqueDiscipline goal) {
    if (skill.discipline == TechniqueDiscipline.general) {
      return skill == TechniqueSkill.transitions ? 1 : 2;
    }
    if (skill.discipline != goal) return 0;
    return switch (skill) {
      TechniqueSkill.skateG5 || TechniqueSkill.classicHerringbone => 1,
      _ => 2,
    };
  }

  List<TechniqueSkillState> relevantStates(TechniqueDiscipline goal) => [
    for (final skill in TechniqueSkill.values)
      if (relevanceFor(skill, goal) > 0)
        skills[skill] ?? TechniqueSkillState(skill: skill),
  ];

  List<TechniqueSkillState> unknownRelevant(TechniqueDiscipline goal) => [
    for (final s in relevantStates(goal))
      if (!s.isKnown) s,
  ];

  /// Relevante Fertigkeiten mit Bewertung ≤ [weakRating], zentral zuerst.
  List<TechniqueWeakness> weaknessesFor(TechniqueDiscipline goal) {
    final out = <TechniqueWeakness>[
      for (final s in relevantStates(goal))
        if (s.rating != null && s.rating! <= weakRating)
          TechniqueWeakness(state: s, relevance: relevanceFor(s.skill, goal)),
    ];
    out.sort((a, b) {
      final r = b.relevance.compareTo(a.relevance);
      if (r != 0) return r;
      return a.state.rating!.compareTo(b.state.rating!);
    });
    return out;
  }

  Map<String, dynamic> toJson() => {
    for (final s in skills.values)
      if (s.isKnown) s.skill.key: s.toJson(),
  };
}

/// Append-only Speicher der Technikbewertungen (Tabelle `technique_assessment`).
class TechniqueAssessmentRepository {
  TechniqueAssessmentRepository(this.db);
  final GiuliaDatabase db;

  void add(TechniqueAssessment a, {required int nowUtcUs}) {
    db.raw.execute(
      '''INSERT INTO technique_assessment(
           id, athlete_id, skill, rating, source, assessed_at_utc_us, note,
           created_at_utc_us)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        a.id,
        a.athleteId,
        a.skill.key,
        a.rating,
        a.source.key,
        a.assessedAt.toUtc().microsecondsSinceEpoch,
        a.note,
        nowUtcUs,
      ],
    );
  }

  List<TechniqueAssessment> of(String athleteId) {
    final rows = db.raw.select(
      '''SELECT id, athlete_id, skill, rating, source, assessed_at_utc_us, note
           FROM technique_assessment WHERE athlete_id = ?
          ORDER BY assessed_at_utc_us''',
      [athleteId],
    );
    final out = <TechniqueAssessment>[];
    for (final r in rows) {
      final skill = TechniqueSkill.byKey(r['skill'] as String);
      if (skill == null) continue;
      out.add(
        TechniqueAssessment(
          id: r['id'] as String,
          athleteId: r['athlete_id'] as String,
          skill: skill,
          rating: r['rating'] as int,
          source: TechniqueSource.byKey(r['source'] as String),
          assessedAt: DateTime.fromMicrosecondsSinceEpoch(
            r['assessed_at_utc_us'] as int,
            isUtc: true,
          ),
          note: r['note'] as String?,
        ),
      );
    }
    return out;
  }
}

/// Technischer Fokus und eine Übung je Fertigkeit. Trainerheuristik aus der
/// gängigen Langlaufmethodik, keine aus Studien abgeleitete Dosierung.
const Map<TechniqueSkill, ({String focus, String drill})> techniqueCues = {
  TechniqueSkill.skateG2: (
    focus:
        'Gleichzeitiger Stockeinsatz mit dem Führungsbein, Hüfte über dem Gleitski',
    drill: '6 × 1 min Anstieg im G2, Seitenwechsel nach jeder Wiederholung',
  ),
  TechniqueSkill.skateG3: (
    focus:
        'Rhythmus: auf jeden Beinabstoß ein Doppelstockschub, volle Gewichtsverlagerung',
    drill: '8 × 30 s G3 leicht ansteigend, dazwischen 60 s locker gleiten',
  ),
  TechniqueSkill.skateG4: (
    focus:
        'Lange Gleitphase, Stockschub nur auf jeden zweiten Abstoß, ruhiger Oberkörper',
    drill: '6 × 2 min G4 im Flachen mit Zählen der Gleitphasen',
  ),
  TechniqueSkill.skateG5: (
    focus: 'Armschwung und Abstoß ohne Stöcke, Knie- und Fußgelenk vorgebeugt',
    drill: '6 × 200 m Skating ohne Stöcke im Flachen',
  ),
  TechniqueSkill.classicDiagonal: (
    focus: 'Abstoß aus dem Fußballen, Hüfte nach vorn, Arm-Bein-Koordination',
    drill: '6 × 1 min Diagonalschritt ohne Stöcke leicht ansteigend',
  ),
  TechniqueSkill.classicDoublePoling: (
    focus:
        'Hoher Stockeinsatz, Rumpfbeugung statt Armzug, schnelle Rückführung',
    drill: '8 × 45 s Doppelstock mit Fokus auf Rumpfeinsatz (auch Ercolina)',
  ),
  TechniqueSkill.classicKickDoublePoling: (
    focus: 'Kurzer Beinabstoß synchron zum Stockeinsatz',
    drill: '6 × 1 min Doppelstock mit Zwischenschritt, Beinwechsel bewusst',
  ),
  TechniqueSkill.classicHerringbone: (
    focus: 'Weite V-Stellung, Kanten aktiv, kurze schnelle Schritte',
    drill: '6 × 20 s Grätenschritt am steilen Hang',
  ),
  TechniqueSkill.downhill: (
    focus: 'Tiefe, stabile Hockposition, Gewicht mittig, Blick voraus',
    drill: '6 Abfahrten in Hockposition, zunehmend schneller',
  ),
  TechniqueSkill.turns: (
    focus: 'Umsteigeschritte in Kurven, Kantengriff und Tempo mitnehmen',
    drill: 'Slalom aus 8 Toren mit Umsteigeschritten, 4 Durchgänge',
  ),
  TechniqueSkill.polePlant: (
    focus: 'Stockeinsatz neben dem Fuß, Druck früh und über den ganzen Zug',
    drill:
        '6 × 1 min Doppelstock mit gezähltem Zugrhythmus (Ercolina oder Schnee)',
  ),
  TechniqueSkill.balance: (
    focus: 'Einbeiniges Gleiten mit vollständigem Gewichtstransfer',
    drill: '6 × 100 m Gleiten auf einem Ski, Seitenwechsel',
  ),
  TechniqueSkill.transitions: (
    focus: 'Frühzeitiger Technikwechsel vor dem Geländewechsel',
    drill: 'Wellige Runde mit bewusstem Wechsel G2/G3/G4 an Markierungen',
  ),
  TechniqueSkill.underFatigue: (
    focus: 'Technikmerkmale am Ende langer Einheiten bewusst halten',
    drill: 'Letzte 15 min einer langen Einheit mit 3 × 2 min Technikfokus',
  ),
};
