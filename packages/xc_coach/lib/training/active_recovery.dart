/// Aktive Regeneration: Dehnen, Blackroll und Stabi als eigene Einheiten.
///
/// Eine Regenerationseinheit ist keine Ausdauereinheit. Sie setzt keinen
/// Trainingsreiz für die Tagesentscheidung, zählt nicht in die Belastung und
/// verdrängt nie die Einheit, die der Coach für heute vorsieht. Im Plan liegt
/// sie als eigene [PlannedWorkout] mit einer der drei Sportarten aus
/// [RecoveryKind] und verweist über `blueprintId` auf eine Einheit dieses
/// Katalogs.
///
/// Die Übungen sind bewusst einfach und ohne Geräte ausser Matte, Blackroll
/// und Gymnastikband ausführbar. Dosierungen folgen gängigen Empfehlungen:
/// statisches Dehnen 30–45 s je Position und nicht vor intensiven Einheiten,
/// Faszienrolle 45–90 s je Region langsam, Stabilität in 2–3 Sätzen.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import '../domain/training_plan.dart';

/// Die drei Arten aktiver Regeneration.
enum RecoveryKind {
  stretching('stretching', 'Dehnen'),
  foamRolling('foam_rolling', 'Blackroll'),
  stability('stability', 'Stabi');

  const RecoveryKind(this.sportKey, this.label);

  /// Speicherschlüssel in `planned_workout.sport`.
  final String sportKey;
  final String label;

  static RecoveryKind? ofSport(String? sport) {
    final key = (sport ?? '').trim().toLowerCase();
    for (final kind in values) {
      if (kind.sportKey == key) return kind;
    }
    return null;
  }
}

/// Ob eine geplante Einheit aktive Regeneration ist und damit nie die
/// Trainingseinheit des Tages.
bool isActiveRecoverySport(String? sport) =>
    RecoveryKind.ofSport(sport) != null;

extension ActiveRecoveryWorkout on PlannedWorkout {
  RecoveryKind? get recoveryKind => RecoveryKind.ofSport(sport);
  bool get isActiveRecovery => recoveryKind != null;

  /// Die Einheit des Katalogs, auf die die geplante Einheit verweist.
  RecoverySession? get recoverySession => recoverySessionById(blueprintId);
}

/// Eine Übung mit Dosierung und kurzer Anleitung.
class RecoveryExercise {
  const RecoveryExercise({
    required this.id,
    required this.name,
    required this.focus,
    required this.instructions,
    this.sets = 1,
    this.holdSeconds,
    this.reps,
    this.perSide = false,
    this.restSeconds = 15,
    this.secondsPerRep = 3,
  }) : assert(
         (holdSeconds == null) != (reps == null),
         'Entweder Haltedauer oder Wiederholungen.',
       );

  final String id;
  final String name;

  /// Was die Übung anspricht, z. B. «Waden, Achillessehne».
  final String focus;

  /// Ausführung in ein bis drei Sätzen.
  final String instructions;
  final int sets;

  /// Halte- bzw. Rolldauer je Satz (und je Seite).
  final int? holdSeconds;

  /// Wiederholungen je Satz (und je Seite).
  final int? reps;
  final bool perSide;

  /// Pause zwischen den Sätzen.
  final int restSeconds;

  /// Für die Zeitschätzung von Wiederholungen.
  final int secondsPerRep;

  static const transitionSeconds = 20;

  /// Die Dosierung zum Anzeigen, z. B. «2 × 40 s je Seite».
  String get dose {
    final amount = holdSeconds != null ? '$holdSeconds s' : '$reps Wdh.';
    final side = perSide ? ' je Seite' : '';
    return sets > 1 ? '$sets × $amount$side' : '$amount$side';
  }

  /// Geschätzte Dauer inklusive Seitenwechsel, Satzpausen und Umbau.
  int get estimatedSeconds {
    final work = holdSeconds ?? reps! * secondsPerRep;
    final sides = perSide ? 2 : 1;
    return sets * work * sides + (sets - 1) * restSeconds + transitionSeconds;
  }
}

/// Eine vollständige Regenerationseinheit.
class RecoverySession {
  const RecoverySession({
    required this.id,
    required this.kind,
    required this.name,
    required this.purpose,
    required this.guidance,
    required this.exercises,
    this.short = false,
  });

  final String id;
  final RecoveryKind kind;
  final String name;

  /// Wofür die Einheit da ist, in einem Satz.
  final String purpose;

  /// Wann und wie sie gemacht wird.
  final String guidance;
  final List<RecoveryExercise> exercises;

  /// Kurzform, die neben einer Trainingseinheit Platz hat.
  final bool short;

  int get durationSeconds =>
      exercises.fold(0, (sum, exercise) => sum + exercise.estimatedSeconds);

  /// Auf volle Minuten gerundet, mindestens eine.
  int get minutes {
    final value = (durationSeconds / 60).round();
    return value < 1 ? 1 : value;
  }

  /// Eine Zeile je Übung, damit der Plan die Struktur behält.
  List<PlannedStep> get plannedSteps => [
    for (final exercise in exercises)
      PlannedStep(
        kind: 'exercise',
        seconds: exercise.estimatedSeconds,
        intensity: 'recovery',
      ),
  ];
}

RecoverySession? recoverySessionById(String? id) => id == null
    ? null
    : activeRecoveryCatalogue.where((session) => session.id == id).firstOrNull;

/// Die Einheiten einer Art, kurze zuerst.
List<RecoverySession> recoverySessionsOf(RecoveryKind kind) => [
  for (final session in activeRecoveryCatalogue)
    if (session.kind == kind && session.short) session,
  for (final session in activeRecoveryCatalogue)
    if (session.kind == kind && !session.short) session,
];

// --- Dehnen -----------------------------------------------------------------

const _calfWall = RecoveryExercise(
  id: 'stretch-calf',
  name: 'Wadendehnung an der Wand',
  focus: 'Waden, Achillessehne',
  instructions:
      'Hände an die Wand, ein Bein weit nach hinten. Hintere Ferse bleibt am '
      'Boden, Knie gestreckt. Hüfte langsam Richtung Wand schieben.',
  sets: 2,
  holdSeconds: 30,
  perSide: true,
);

const _hipFlexor = RecoveryExercise(
  id: 'stretch-hip-flexor',
  name: 'Hüftbeuger im Kniestand',
  focus: 'Hüftbeuger, vordere Leiste',
  instructions:
      'Halber Kniestand, hinteres Knie auf weicher Unterlage. Po anspannen, '
      'Becken aufrichten und die Hüfte nach vorn schieben, bis es vorn an der '
      'Leiste zieht. Kein Hohlkreuz.',
  sets: 2,
  holdSeconds: 40,
  perSide: true,
);

const _hamstring = RecoveryExercise(
  id: 'stretch-hamstring',
  name: 'Hintere Oberschenkel mit Band',
  focus: 'Hintere Oberschenkel, Wade',
  instructions:
      'Rückenlage, Band oder Handtuch um den Fuss. Bein gestreckt anheben, bis '
      'es deutlich zieht. Das andere Bein bleibt lang am Boden.',
  sets: 2,
  holdSeconds: 40,
  perSide: true,
);

const _glute = RecoveryExercise(
  id: 'stretch-glute',
  name: 'Gesäss in Rückenlage («Vierer»)',
  focus: 'Gesäss, Piriformis',
  instructions:
      'Rückenlage, einen Knöchel auf das andere Knie legen. Das untere Bein '
      'mit beiden Händen zur Brust ziehen, Kopf bleibt am Boden.',
  sets: 2,
  holdSeconds: 40,
  perSide: true,
);

const _latTriceps = RecoveryExercise(
  id: 'stretch-lat',
  name: 'Latissimus und Trizeps am Türrahmen',
  focus: 'Breiter Rückenmuskel, Trizeps (Doppelstock)',
  instructions:
      'Seitlich zum Türrahmen, Arm über Kopf, Hand oben am Rahmen. Hüfte zur '
      'Seite schieben und den Oberkörper vom Rahmen weg neigen.',
  sets: 2,
  holdSeconds: 30,
  perSide: true,
);

const _chest = RecoveryExercise(
  id: 'stretch-chest',
  name: 'Brust und vordere Schulter',
  focus: 'Brustmuskel, vordere Schulter',
  instructions:
      'Unterarm in Schulterhöhe an Türrahmen oder Wand, Ellbogen 90°. '
      'Oberkörper langsam wegdrehen, Schulter bleibt tief.',
  sets: 2,
  holdSeconds: 30,
  perSide: true,
);

const _quad = RecoveryExercise(
  id: 'stretch-quad',
  name: 'Vordere Oberschenkel in Seitlage',
  focus: 'Quadrizeps, Hüftbeuger',
  instructions:
      'Seitlage, oberen Fuss greifen und die Ferse zum Po ziehen. Knie zeigt '
      'nach unten, Becken leicht nach vorn schieben.',
  sets: 2,
  holdSeconds: 40,
  perSide: true,
);

const _adductor = RecoveryExercise(
  id: 'stretch-adductor',
  name: 'Adduktoren im seitlichen Ausfallschritt',
  focus: 'Innenseite Oberschenkel (Skating-Abstoss)',
  instructions:
      'Breiter Stand, Gewicht auf ein gebeugtes Bein verlagern, das andere '
      'bleibt gestreckt, Fusssohlen am Boden. Rücken gerade.',
  sets: 2,
  holdSeconds: 40,
  perSide: true,
);

const _soleus = RecoveryExercise(
  id: 'stretch-soleus',
  name: 'Tiefe Wade mit gebeugtem Knie',
  focus: 'Schollenmuskel, Achillessehne',
  instructions:
      'Wie die Wadendehnung, aber das hintere Knie leicht beugen. Ferse '
      'bleibt am Boden. Zieht tiefer, näher an der Ferse.',
  sets: 2,
  holdSeconds: 30,
  perSide: true,
);

const _openBook = RecoveryExercise(
  id: 'mobility-open-book',
  name: 'Brustwirbelsäule öffnen («Open Book»)',
  focus: 'Rotation der Brustwirbelsäule',
  instructions:
      'Seitlage, Knie 90° angewinkelt, Arme gestreckt vor der Brust. Oberen '
      'Arm in einem Bogen zur anderen Seite öffnen, Blick folgt der Hand, '
      'Knie bleiben zusammen. 2 s offen halten.',
  sets: 2,
  reps: 8,
  perSide: true,
);

const _childSide = RecoveryExercise(
  id: 'stretch-child-side',
  name: 'Kindhaltung mit Seitneigung',
  focus: 'Unterer und breiter Rücken',
  instructions:
      'Fersensitz, Arme weit nach vorn auf den Boden. Beide Hände zu einer '
      'Seite wandern lassen, bis die gegenüberliegende Flanke zieht.',
  sets: 2,
  holdSeconds: 30,
  perSide: true,
);

const _ankleMobility = RecoveryExercise(
  id: 'mobility-ankle',
  name: 'Sprunggelenk: Knie zur Wand',
  focus: 'Beweglichkeit Sprunggelenk (Vorlage)',
  instructions:
      'Halber Kniestand vor der Wand. Knie über den Fuss nach vorn zur Wand '
      'führen, Ferse bleibt am Boden. Langsam vor und zurück.',
  sets: 2,
  reps: 10,
  perSide: true,
  secondsPerRep: 2,
);

// --- Blackroll --------------------------------------------------------------

const _rollCalf = RecoveryExercise(
  id: 'roll-calf',
  name: 'Waden rollen',
  focus: 'Waden',
  instructions:
      'Rolle unter der Wade, Hände hinter dem Körper stützen. Langsam von der '
      'Achillessehne bis unter das Knie rollen, etwa 2–3 cm pro Sekunde. '
      'Druckpunkte kurz halten. Für mehr Druck das andere Bein darüberlegen.',
  holdSeconds: 60,
  perSide: true,
);

const _rollQuad = RecoveryExercise(
  id: 'roll-quad',
  name: 'Vordere Oberschenkel rollen',
  focus: 'Quadrizeps',
  instructions:
      'Unterarmstütz, Rolle unter den Oberschenkeln. Vom Knie bis zur Hüfte '
      'rollen, Bauch fest, kein Hohlkreuz. Einbeinig für mehr Druck.',
  holdSeconds: 60,
  perSide: true,
);

const _rollLateral = RecoveryExercise(
  id: 'roll-lateral-thigh',
  name: 'Oberschenkel aussen rollen',
  focus: 'Aussenseite Oberschenkel',
  instructions:
      'Seitlage auf der Rolle, oberes Bein vorn aufgestellt zum Dosieren. '
      'Langsam zwischen Hüfte und Knie rollen. Sanft: Hier ist es oft '
      'empfindlich.',
  holdSeconds: 45,
  perSide: true,
);

const _rollAdductor = RecoveryExercise(
  id: 'roll-adductor',
  name: 'Adduktoren rollen',
  focus: 'Innenseite Oberschenkel',
  instructions:
      'Bauchlage im Unterarmstütz, ein Bein seitlich angewinkelt, Rolle unter '
      'der Innenseite des Oberschenkels. Vom Knie Richtung Leiste rollen.',
  holdSeconds: 60,
  perSide: true,
);

const _rollGlute = RecoveryExercise(
  id: 'roll-glute',
  name: 'Gesäss rollen',
  focus: 'Gesässmuskulatur',
  instructions:
      'Auf die Rolle setzen, einen Knöchel aufs andere Knie legen und zur '
      'Seite des angehobenen Beins kippen. Kleine Bewegungen.',
  holdSeconds: 60,
  perSide: true,
);

const _rollHamstring = RecoveryExercise(
  id: 'roll-hamstring',
  name: 'Hintere Oberschenkel rollen',
  focus: 'Hintere Oberschenkel',
  instructions:
      'Sitz, Rolle unter den Oberschenkeln, Hände hinter dem Körper. Gesäss '
      'anheben und vom Knie bis unter den Po rollen.',
  holdSeconds: 60,
  perSide: true,
);

const _rollThoracic = RecoveryExercise(
  id: 'roll-thoracic',
  name: 'Brustwirbelsäule rollen',
  focus: 'Oberer Rücken',
  instructions:
      'Rückenlage, Rolle quer unter dem oberen Rücken, Hände stützen den Kopf. '
      'Zwischen Schulterblättern und unterem Rippenrand rollen und über der '
      'Rolle leicht nach hinten strecken. Nie den unteren Rücken rollen.',
  holdSeconds: 90,
);

const _rollLat = RecoveryExercise(
  id: 'roll-lat',
  name: 'Latissimus rollen',
  focus: 'Breiter Rückenmuskel (Doppelstock)',
  instructions:
      'Seitlage, unterer Arm gestreckt über Kopf, Rolle unter der Achsel. '
      'Langsam Richtung Rippen rollen und den Oberkörper leicht vor und '
      'zurück drehen.',
  holdSeconds: 60,
  perSide: true,
);

// --- Stabi ------------------------------------------------------------------

const _plank = RecoveryExercise(
  id: 'stab-plank',
  name: 'Unterarmstütz',
  focus: 'Gerade Bauchmuskeln, Rumpfspannung',
  instructions:
      'Ellbogen unter den Schultern, Körper eine Linie von Kopf bis Ferse. '
      'Po leicht anspannen, Bauchnabel einziehen, ruhig weiteratmen.',
  sets: 3,
  holdSeconds: 40,
  restSeconds: 30,
);

const _sidePlank = RecoveryExercise(
  id: 'stab-side-plank',
  name: 'Seitstütz',
  focus: 'Seitliche Rumpfmuskeln, Hüfte',
  instructions:
      'Ellbogen unter der Schulter, Füsse übereinander. Becken anheben, bis '
      'der Körper eine Linie bildet. Hüfte nicht nach hinten kippen lassen.',
  sets: 3,
  holdSeconds: 30,
  perSide: true,
  restSeconds: 20,
);

const _deadBug = RecoveryExercise(
  id: 'stab-dead-bug',
  name: 'Dead Bug',
  focus: 'Tiefe Bauchmuskeln, Koordination',
  instructions:
      'Rückenlage, Arme senkrecht, Knie 90° über der Hüfte. Unteren Rücken '
      'fest in den Boden drücken. Gegengleich einen Arm und ein Bein langsam '
      'strecken und zurückholen.',
  sets: 3,
  reps: 8,
  perSide: true,
  restSeconds: 30,
  secondsPerRep: 4,
);

const _birdDog = RecoveryExercise(
  id: 'stab-bird-dog',
  name: 'Vierfüsslerstand diagonal («Bird Dog»)',
  focus: 'Rückenstrecker, Gesäss, Rumpfstabilität',
  instructions:
      'Vierfüsslerstand, Rücken neutral. Gegengleich Arm und Bein lang '
      'strecken, 3 s halten, Becken bleibt waagrecht.',
  sets: 3,
  reps: 8,
  perSide: true,
  restSeconds: 30,
  secondsPerRep: 5,
);

const _singleLegBridge = RecoveryExercise(
  id: 'stab-single-leg-bridge',
  name: 'Beckenheben einbeinig',
  focus: 'Gesäss, hintere Oberschenkel',
  instructions:
      'Rückenlage, ein Fuss aufgestellt, das andere Bein gestreckt. Becken '
      'über die Ferse anheben, oben 2 s halten, Becken nicht absacken lassen.',
  sets: 3,
  reps: 10,
  perSide: true,
  restSeconds: 30,
);

const _backExtension = RecoveryExercise(
  id: 'stab-back-extension',
  name: 'Rückenstrecker in Bauchlage',
  focus: 'Rückenstrecker, hintere Schulter',
  instructions:
      'Bauchlage, Stirn über dem Boden, Arme in U-Halte. Brust und Arme '
      'leicht anheben, Schulterblätter nach hinten unten ziehen, 2 s halten.',
  sets: 3,
  reps: 12,
  restSeconds: 30,
);

const _skaterHold = RecoveryExercise(
  id: 'stab-skater-hold',
  name: 'Skating-Einbeinstand',
  focus: 'Hüft- und Kniestabilität in der Gleitphase',
  instructions:
      'Einbeinig in Skating-Position: Knie leicht gebeugt über dem Fuss, '
      'Oberkörper vorgeneigt, Gewicht auf der ganzen Fusssohle. Hüfte bleibt '
      'waagrecht. Schwerer: Augen schliessen oder auf weicher Unterlage.',
  sets: 3,
  holdSeconds: 30,
  perSide: true,
  restSeconds: 20,
);

const _skaterHops = RecoveryExercise(
  id: 'stab-skater-hops',
  name: 'Seitliche Skating-Sprünge',
  focus: 'Abstoss und stabile Landung',
  instructions:
      'Seitlich von einem Bein aufs andere springen, wie ein Skating-Schritt. '
      'Jede Landung 2 s ruhig halten, Knie bleibt über dem Fuss. Kontrolle '
      'vor Weite.',
  sets: 3,
  reps: 8,
  perSide: true,
  restSeconds: 45,
);

const _copenhagen = RecoveryExercise(
  id: 'stab-copenhagen',
  name: 'Copenhagen-Seitstütz (Knie)',
  focus: 'Adduktoren, seitlicher Rumpf',
  instructions:
      'Seitstütz, das obere Knie liegt auf einer Bank oder einem Stuhl, das '
      'untere Bein hängt frei. Becken anheben und halten. Schwerer: oberer '
      'Fuss statt Knie auflegen.',
  sets: 3,
  holdSeconds: 20,
  perSide: true,
  restSeconds: 30,
);

const _pallof = RecoveryExercise(
  id: 'stab-pallof',
  name: 'Pallof Press mit Band',
  focus: 'Antirotation, Rumpf unter Last',
  instructions:
      'Band seitlich auf Brusthöhe befestigt, Griff vor der Brust. Arme '
      'langsam nach vorn strecken, ohne dass der Oberkörper mitdreht, 2 s '
      'halten, zurück.',
  sets: 3,
  reps: 10,
  perSide: true,
  restSeconds: 30,
);

const _singleLegRdl = RecoveryExercise(
  id: 'stab-single-leg-rdl',
  name: 'Einbeiniges Kreuzheben',
  focus: 'Gesäss, hintere Kette, Gleichgewicht',
  instructions:
      'Einbeinstand, Standknie leicht gebeugt. Oberkörper mit geradem Rücken '
      'nach vorn neigen, das freie Bein lang nach hinten, bis beide fast '
      'waagrecht sind. Langsam zurück. Optional leichte Hantel.',
  sets: 3,
  reps: 8,
  perSide: true,
  restSeconds: 30,
  secondsPerRep: 4,
);

const _hollowHold = RecoveryExercise(
  id: 'stab-hollow-hold',
  name: 'Hohlkörperhalte',
  focus: 'Bauchmuskeln (Doppelstock-Rumpfbeuge)',
  instructions:
      'Rückenlage, unteren Rücken in den Boden drücken. Schultern und '
      'gestreckte Beine leicht anheben, Arme lang neben dem Kopf. Leichter: '
      'Knie anwinkeln, Arme neben dem Körper.',
  sets: 3,
  holdSeconds: 30,
  restSeconds: 30,
);

/// Die Einheiten. Neue kommen hierher, geprüft – nicht in den Planer.
const List<RecoverySession> activeRecoveryCatalogue = [
  RecoverySession(
    id: 'recovery-stretch-short',
    kind: RecoveryKind.stretching,
    name: 'Dehnen nach dem Training',
    purpose:
        'Die im Langlauf am stärksten beanspruchten Muskeln nach der Einheit '
        'locker dehnen.',
    guidance:
        'Direkt nach dem Training, solange die Muskulatur warm ist. Ruhig '
        'atmen, Zug deutlich, aber nie schmerzhaft. Nicht vor intensiven '
        'Einheiten oder Wettkämpfen statisch dehnen.',
    short: true,
    exercises: [_calfWall, _hipFlexor, _hamstring, _glute, _latTriceps, _chest],
  ),
  RecoverySession(
    id: 'recovery-stretch-long',
    kind: RecoveryKind.stretching,
    name: 'Mobilität und Dehnen',
    purpose:
        'Beweglichkeit von Sprunggelenk, Hüfte und Brustwirbelsäule erhalten, '
        'die für Vorlage, Abstoss und Doppelstock gebraucht wird.',
    guidance:
        'Am Ruhetag oder abends an einem lockeren Tag. Mobilisationen '
        'langsam und kontrolliert, Dehnpositionen 30–40 s halten.',
    exercises: [
      _ankleMobility,
      _calfWall,
      _soleus,
      _hipFlexor,
      _quad,
      _adductor,
      _hamstring,
      _glute,
      _openBook,
      _childSide,
      _latTriceps,
    ],
  ),
  RecoverySession(
    id: 'recovery-roll-short',
    kind: RecoveryKind.foamRolling,
    name: 'Blackroll kurz',
    purpose: 'Beine und Rücken nach dem Training kurz lockern.',
    guidance:
        'Nach der Einheit oder abends. Langsam rollen, Druck bis höchstens '
        'mittelstark (etwa 6 von 10). Knochen, Gelenke und den unteren Rücken '
        'auslassen.',
    short: true,
    exercises: [_rollCalf, _rollQuad, _rollGlute, _rollThoracic, _rollLat],
  ),
  RecoverySession(
    id: 'recovery-roll-long',
    kind: RecoveryKind.foamRolling,
    name: 'Blackroll Ganzkörper',
    purpose:
        'Nach harten oder langen Tagen die Beine, das Gesäss und den '
        'Oberkörper ausführlich lockern.',
    guidance:
        'Am Tag nach einer harten oder langen Einheit oder am Ruhetag. Je '
        'Region langsam rollen und auf Druckpunkten 10–20 s verweilen. Nicht '
        'auf frischen Verletzungen oder Prellungen rollen.',
    exercises: [
      _rollCalf,
      _rollQuad,
      _rollLateral,
      _rollAdductor,
      _rollGlute,
      _rollHamstring,
      _rollThoracic,
      _rollLat,
    ],
  ),
  RecoverySession(
    id: 'recovery-stability-core',
    kind: RecoveryKind.stability,
    name: 'Stabi Rumpf',
    purpose:
        'Rumpf- und Hüftstabilität als Grundlage für Kraftübertragung im '
        'Doppelstock und eine ruhige Hüfte im Skating.',
    guidance:
        'Als Zirkel oder Satz für Satz. Saubere Ausführung vor Dauer: Wenn '
        'die Position zerfällt, den Satz beenden. Nicht direkt vor einer '
        'intensiven Einheit.',
    exercises: [
      _plank,
      _sidePlank,
      _deadBug,
      _birdDog,
      _singleLegBridge,
      _backExtension,
    ],
  ),
  RecoverySession(
    id: 'recovery-stability-xc',
    kind: RecoveryKind.stability,
    name: 'Stabi Langlauf',
    purpose:
        'Einbeinige Stabilität, Adduktoren und Antirotation, wie sie die '
        'Gleitphase im Skating und der Abstoss im Klassisch verlangen.',
    guidance:
        'An einem lockeren Tag oder nach einer ruhigen Grundlage. Kontrolle '
        'vor Tempo, Knie stets über dem Fuss. Sprünge weglassen, wenn die '
        'Beine vom Vortag schwer sind.',
    exercises: [
      _skaterHold,
      _skaterHops,
      _singleLegRdl,
      _copenhagen,
      _pallof,
      _hollowHold,
      _sidePlank,
    ],
  ),
];
