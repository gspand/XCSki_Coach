/// Technikfokus-Einheiten für Skating und Klassisch.
///
/// Eine Technikeinheit ist eine ruhige Ausdauereinheit auf Ski oder Skiroller,
/// deren Hauptteil aus Technikübungen besteht. Sie ersetzt keine
/// Intensitätseinheit und kostet wenig Erholung.
///
/// ## Was die Evidenz trägt (Register `docs/evidence`, nur Abstracts)
///
/// * Längere Zyklen und mehr Vortrieb pro Zyklus gehen mit besserer Ökonomie
///   und höherem Leistungsniveau einher (XC15, Korrelationen). Daher der
///   Fokus «Zykluslänge» bei ruhigem Tempo.
/// * Die Wahl der Teiltechnik hängt von Steigung und Tempo ab (XC16,
///   Klassisch, Labor). Daher eigene Übungen zum Technikwechsel im Gelände.
/// * Video- und Trainerfeedback verbesserte die hohe Geschwindigkeit
///   innerhalb der Gruppen, der Gruppenvergleich blieb unsicher (XC17).
///   Geländespezifisches Video- und Sensorfeedback verbesserte die Zeit im
///   geübten Abschnitt (XC18). Daher in jeder Einheit ein Videoblock.
/// * In einer zweistündigen ruhigen Skating-Einheit änderten sich
///   Zykluslänge und -frequenz bei trainierten Langläuferinnen nicht (TE01).
///   Technikarbeit passt deshalb in ruhige Einheiten.
///
/// **Nicht belegt:** Einzelne Übungen wie Skaten ohne Stöcke oder
/// einbeiniges Gleiten sind übliche Trainingspraxis, aber im Register nicht
/// gegeneinander oder gegen normales Laufen verglichen. Dass Technik am
/// Saisonanfang mehr Gewicht bekommt, ist ebenfalls Praxis, keine Studie.
/// Jede Übung trägt deshalb [TechniqueDrill.basis].
library;

import '../workout_engine/workout_engine.dart';
import '../workout_engine/workout_library.dart';

enum TechniqueStyle {
  skating('Skating'),
  classic('Klassisch');

  const TechniqueStyle(this.label);
  final String label;
}

/// Worauf sich eine Übung stützt.
enum DrillBasis {
  /// Der Fokus der Übung folgt einem Befund im Register.
  study('Fokus aus Studien abgeleitet'),

  /// Übliche Trainingspraxis, nicht in Studien verglichen.
  practice('Trainingspraxis, nicht in Studien verglichen');

  const DrillBasis(this.label);
  final String label;
}

class TechniqueDrill {
  const TechniqueDrill({
    required this.id,
    required this.name,
    required this.minutes,
    required this.cue,
    required this.instructions,
    required this.basis,
    this.claimIds = const [],
  });

  final String id;
  final String name;
  final int minutes;

  /// Der eine Gedanke, auf den es ankommt.
  final String cue;
  final String instructions;
  final DrillBasis basis;
  final List<String> claimIds;
}

class TechniqueSession {
  const TechniqueSession({
    required this.id,
    required this.style,
    required this.name,
    required this.purpose,
    required this.guidance,
    required this.drills,
    required this.evidence,
    required this.evidenceClaimIds,
    this.earlySeason = false,
  });

  static const warmupMinutes = 15;
  static const cooldownMinutes = 10;

  /// Jede Einheit auf Schnee dauert mindestens 90 min, weil die Anfahrt zur
  /// Loipe sich sonst nicht lohnt (XC-SKI-90, docs/COACH_RULES.md). Nach den
  /// Übungen folgt deshalb ein ruhiger Block, in dem die Übungen ins normale
  /// Laufen übertragen werden.
  static const totalMinutes = 90;

  final String id;
  final TechniqueStyle style;
  final String name;
  final String purpose;
  final String guidance;
  final List<TechniqueDrill> drills;
  final String evidence;
  final List<String> evidenceClaimIds;

  /// Grundmuster für den Saisonanfang.
  final bool earlySeason;

  int get drillMinutes => drills.fold(0, (sum, d) => sum + d.minutes);
  int get minutes => totalMinutes;

  /// Ruhiges Laufen nach den Übungen, in dem sie ins Gleiten übertragen
  /// werden.
  int get transferMinutes =>
      totalMinutes - warmupMinutes - drillMinutes - cooldownMinutes;

  String get structureDescription =>
      '$warmupMinutes min locker einlaufen, '
      '${drills.map((d) => '${d.minutes} min ${d.name}').join(', ')}, '
      '$transferMinutes min ruhig laufen und die Übungen übertragen, '
      '$cooldownMinutes min auslaufen. Alles ruhig (Z1–Z2).';

  /// Die ausführbare Einheit: jede Übung ein Technikschritt mit Hinweis.
  WorkoutBlueprint get blueprint => WorkoutBlueprint(
    id: id,
    name: name,
    category: WorkoutCategory.technique,
    purpose: purpose,
    steps: [
      const BlueprintStep(
        kind: WorkoutStepKind.warmup,
        intensity: Intensity.base,
        seconds: warmupMinutes * 60,
      ),
      for (final drill in drills)
        BlueprintStep(
          kind: WorkoutStepKind.technique,
          intensity: Intensity.technique,
          seconds: drill.minutes * 60,
          note: '${drill.name}: ${drill.cue}',
        ),
      BlueprintStep(
        kind: WorkoutStepKind.work,
        intensity: Intensity.base,
        seconds: transferMinutes * 60,
        note: 'Ruhig laufen und die Übungen ins normale Gleiten übertragen.',
      ),
      const BlueprintStep(
        kind: WorkoutStepKind.cooldown,
        intensity: Intensity.recovery,
        seconds: cooldownMinutes * 60,
      ),
    ],
  );
}

TechniqueSession? techniqueSessionById(String? id) =>
    id == null ? null : techniqueCatalogue.where((s) => s.id == id).firstOrNull;

List<TechniqueSession> techniqueSessionsOf(TechniqueStyle style) => [
  for (final s in techniqueCatalogue)
    if (s.style == style) s,
];

const _video = 'Video';

TechniqueDrill _videoDrill(String id, String what) => TechniqueDrill(
  id: id,
  name: '$_video: $what',
  minutes: 6,
  cue: 'Eine Sache prüfen, nicht alles.',
  instructions:
      'Handy auf Hüfthöhe seitlich bzw. von hinten aufstellen oder filmen '
      'lassen. Zwei bis drei Durchgänge à 20–30 s, dazwischen ansehen und '
      'genau einen Punkt verbessern.',
  basis: DrillBasis.study,
  claimIds: const ['C-XC17', 'C-XC18'],
);

const _evidenceCommon =
    'Längere Zyklen gehen mit besserer Ökonomie einher (Korrelation). Video- '
    'und Trainerfeedback verbesserte in zwei Langlaufstudien die '
    'Geschwindigkeit bzw. die Zeit im geübten Abschnitt; ein gesicherter '
    'Vorteil über ein ganzes Rennen ist nicht gezeigt. Die einzelnen '
    'Übungen sind Trainingspraxis und nicht in Studien verglichen.';

/// Die Einheiten. Neue kommen hierher, geprüft – nicht in den Planer.
final List<TechniqueSession> techniqueCatalogue = [
  TechniqueSession(
    id: 'technique-skating-glide',
    style: TechniqueStyle.skating,
    name: 'Skating Technik: Gleiten und Gewichtsverlagerung',
    earlySeason: true,
    purpose:
        'Grundmuster für die Saison: ganzer Gewichtstransfer auf den '
        'Gleitski und lange Gleitphasen.',
    guidance:
        'Flaches, gut präpariertes Gelände. Ruhiges Tempo, Qualität vor '
        'Umfang. Am Saisonanfang bevorzugt.',
    evidence: _evidenceCommon,
    evidenceClaimIds: const ['C-XC15', 'C-XC17', 'C-XC18', 'C-TE01'],
    drills: [
      const TechniqueDrill(
        id: 'skate-no-poles',
        name: 'Skaten ohne Stöcke',
        minutes: 8,
        cue: 'Nase, Knie und Fuss über dem Gleitski.',
        instructions:
            'Stöcke weglegen, Arme locker mitschwingen. Erst ganz aufs neue '
            'Bein verlagern, dann abstossen. Jede Gleitphase bis zum '
            'Stillstand der Bewegung ausfahren.',
        basis: DrillBasis.practice,
      ),
      const TechniqueDrill(
        id: 'skate-single-leg',
        name: 'Einbeiniges Gleiten (Roller)',
        minutes: 6,
        cue: 'Ruhige Hüfte, flacher Ski.',
        instructions:
            'Mit einem Bein abstossen, auf dem anderen möglichst lange '
            'gleiten, ohne Stöcke. Nach je 30 s die Seite wechseln.',
        basis: DrillBasis.practice,
      ),
      const TechniqueDrill(
        id: 'skate-cycle-length',
        name: '1:1 mit Fokus Zykluslänge',
        minutes: 8,
        cue: 'Gleiches Tempo, weniger Schritte.',
        instructions:
            'Eine 100-m-Strecke im 1:1 laufen und die Schritte zählen. '
            'Wiederholen und bei gleichem Tempo zwei bis drei Schritte '
            'weniger brauchen.',
        basis: DrillBasis.study,
        claimIds: ['C-XC15'],
      ),
      _videoDrill('skate-video-glide', '1:1 von hinten'),
    ],
  ),
  TechniqueSession(
    id: 'technique-skating-gears',
    style: TechniqueStyle.skating,
    name: 'Skating Technik: Gänge und Gelände',
    purpose:
        'Die passende Teiltechnik für Steigung und Tempo finden und '
        'flüssig wechseln.',
    guidance:
        'Welliges Gelände mit flachen Stücken, kurzen Anstiegen und einer '
        'Kurve. Ruhiges Tempo, auch am Anstieg.',
    evidence: _evidenceCommon,
    evidenceClaimIds: const ['C-XC15', 'C-XC17', 'C-XC18', 'C-TE01'],
    drills: [
      const TechniqueDrill(
        id: 'skate-gear-changes',
        name: 'Gangwechsel im welligen Gelände',
        minutes: 10,
        cue: 'Wechseln, bevor das Tempo fällt.',
        instructions:
            'Im Flachen 1:1, am Anstieg früh auf 2:1, oben wieder 1:1. '
            'Den Wechsel bewusst setzen und ohne Rhythmusbruch laufen.',
        basis: DrillBasis.practice,
      ),
      const TechniqueDrill(
        id: 'skate-corner',
        name: 'Kurven mit Schlittschuhschritt',
        minutes: 6,
        cue: 'Kurz und schnell treten, Blick in die Kurve.',
        instructions:
            'Eine Kurve mehrmals mit kurzen, schnellen Schritten '
            'durchlaufen, dabei Geschwindigkeit halten statt bremsen.',
        basis: DrillBasis.practice,
      ),
      const TechniqueDrill(
        id: 'skate-section',
        name: 'Abschnittsfokus',
        minutes: 8,
        cue: 'Ein Abschnitt, ein Plan.',
        instructions:
            'Einen kurzen Abschnitt (z. B. Kuppe mit Abfahrt) wählen, eine '
            'Technik und Linie festlegen und mehrmals gleich ausführen.',
        basis: DrillBasis.study,
        claimIds: ['C-XC18'],
      ),
      _videoDrill('skate-video-gears', 'Wechsel am Anstieg'),
    ],
  ),
  TechniqueSession(
    id: 'technique-classic-kick',
    style: TechniqueStyle.classic,
    name: 'Klassisch Technik: Abstoss und Gleiten',
    earlySeason: true,
    purpose:
        'Grundmuster für die Saison: kräftiger Abstoss und Gleiten auf '
        'einem Ski im Diagonalschritt.',
    guidance:
        'Gespurte Loipe mit flachen Stücken und leichtem Anstieg. Gut '
        'haftendes Steigwachs. Am Saisonanfang bevorzugt.',
    evidence: _evidenceCommon,
    evidenceClaimIds: const ['C-XC15', 'C-XC17', 'C-TE01'],
    drills: [
      const TechniqueDrill(
        id: 'classic-no-poles',
        name: 'Diagonal ohne Stöcke',
        minutes: 8,
        cue: 'Hüfte nach vorn, Gewicht ganz auf den Gleitski.',
        instructions:
            'Stöcke weglegen, Arme wie beim Gehen mitschwingen. Kurz und '
            'kräftig abstossen, dann auf dem anderen Ski gleiten.',
        basis: DrillBasis.practice,
      ),
      const TechniqueDrill(
        id: 'classic-scooter',
        name: 'Rollern auf einem Ski',
        minutes: 6,
        cue: 'Abstoss über den ganzen Fuss.',
        instructions:
            'Einen Ski abschnallen bzw. nur ein Bein nutzen und mit dem '
            'freien Bein immer wieder abstossen. Nach je 30 s wechseln.',
        basis: DrillBasis.practice,
      ),
      const TechniqueDrill(
        id: 'classic-cycle-length',
        name: 'Diagonal am Anstieg mit Fokus Zykluslänge',
        minutes: 8,
        cue: 'Gleiches Tempo, weniger Schritte.',
        instructions:
            'Am leichten Anstieg Schritte über eine feste Strecke zählen '
            'und bei gleichem Tempo mit weniger, längeren Schritten laufen.',
        basis: DrillBasis.study,
        claimIds: ['C-XC15'],
      ),
      _videoDrill('classic-video-kick', 'Diagonal von der Seite'),
    ],
  ),
  TechniqueSession(
    id: 'technique-classic-choice',
    style: TechniqueStyle.classic,
    name: 'Klassisch Technik: Doppelstock und Technikwahl',
    purpose:
        'Doppelstock mit Rumpfeinsatz und die Wahl der Teiltechnik nach '
        'Steigung.',
    guidance:
        'Strecke mit flachen Stücken und Anstiegen unterschiedlicher '
        'Steilheit. Ruhiges Tempo.',
    evidence: _evidenceCommon,
    evidenceClaimIds: const ['C-XC15', 'C-XC16', 'C-XC17', 'C-TE01'],
    drills: [
      const TechniqueDrill(
        id: 'classic-double-pole',
        name: 'Doppelstock mit Rumpfeinsatz',
        minutes: 8,
        cue: 'Hoch beginnen, Körpergewicht auf die Stöcke.',
        instructions:
            'Aus hoher Position mit leicht gebeugten Armen einstechen und '
            'den Oberkörper aktiv auf die Stöcke fallen lassen. Ruhig '
            'zurück in die hohe Position.',
        basis: DrillBasis.practice,
      ),
      const TechniqueDrill(
        id: 'classic-kick-double-pole',
        name: 'Doppelstockschub mit Beinabstoss',
        minutes: 6,
        cue: 'Abstoss und Stockeinsatz in einem Takt.',
        instructions:
            'Abwechselnd mit linkem und rechtem Bein abstossen, dabei die '
            'Stöcke nach vorn bringen und gemeinsam einsetzen.',
        basis: DrillBasis.practice,
      ),
      const TechniqueDrill(
        id: 'classic-technique-choice',
        name: 'Technikwahl nach Steigung',
        minutes: 10,
        cue: 'Flach Doppelstock, steiler Diagonal.',
        instructions:
            'Im Flachen Doppelstock, bei zunehmender Steigung Schub, am '
            'steileren Anstieg Diagonal. Den Wechselpunkt bei gleichem '
            'ruhigen Tempo suchen.',
        basis: DrillBasis.study,
        claimIds: ['C-XC16'],
      ),
      _videoDrill('classic-video-choice', 'Doppelstock von der Seite'),
    ],
  ),
];
