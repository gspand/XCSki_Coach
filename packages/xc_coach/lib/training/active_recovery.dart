/// Aktive Regeneration: Stabi und Mobilisation als eigene Einheiten.
///
/// Eine solche Einheit setzt keinen Ausdauerreiz für die Tagesentscheidung,
/// zählt nicht in die Belastung und verdrängt nie die Einheit, die der Coach
/// für heute vorsieht. Im Plan liegt sie als eigene [PlannedWorkout] mit
/// einer der Sportarten aus [RecoveryKind] und verweist über `blueprintId`
/// auf eine Einheit dieses Katalogs.
///
/// ## Was die Evidenz trägt (Stand 29.11.2026, nur Abstracts gelesen)
///
/// Belege stehen im Forschungsregister `docs/evidence` (Quellen RG01–RG09,
/// XC14). Keine Aussage ist für individuelle Trainingsentscheidungen
/// freigegeben.
///
/// * **Stabi**: Krafttraining senkt das Verletzungsrisiko deutlich (RG02,
///   RG03, sportartübergreifend). Im Langlauf zeigte eine Studie mit
///   Elite-Junioren keinen Unterschied zwischen statischem und dynamischem
///   Rumpftraining (15 min, 3× pro Woche, 9 Wochen); einen Leistungseffekt
///   gegenüber keinem Rumpftraining hat sie nicht geprüft (RG01). Daher
///   beide Varianten, Dosis wie in RG01. Beide enthalten eine Übung für den
///   unteren Rücken: Hoher Umfang erhöht bei Langläufern das Risiko für
///   Kreuzschmerz (RG08), Training senkt es allgemein (RG09).
/// * **Mobilisation** (Blackroll und Dehnen): Dehnen beugt Verletzungen
///   nicht vor (RG02) und beschleunigt die Erholung nach Belastung nicht
///   (RG07). Regelmässiges Rollen verbessert die Beweglichkeit über Wochen
///   (RG05), Rollen nach Belastung senkt den wahrgenommenen Muskelschmerz
///   etwas (RG04). Dehnen und Krafttraining verbessern die Beweglichkeit
///   ähnlich (RG06). Die Einheit verspricht deshalb nur Beweglichkeit und
///   Wohlbefinden, keine schnellere Erholung und keinen Verletzungsschutz.
///
/// Langlaufspezifische Studien zur Auswahl einzelner Übungen liegen im
/// Register nicht vor. Die Übungen sind gängige Varianten für die Muskeln,
/// die Doppelstock, Abstoss und Gleitphase belasten.
///
/// Reines Dart, ohne Datenbank und ohne Oberfläche.
library;

import '../domain/training_plan.dart';

/// Die Arten der Einheiten neben dem Ausdauertraining: Stabi,
/// Mobilisation und Maximalkraft. Alle drei verdrängen nie die
/// Ausdauereinheit des Tages und zählen nicht in die Ausdauerbelastung.
enum RecoveryKind {
  stability('stability', 'Stabi'),
  mobility('mobility', 'Mobilisation'),
  strength('strength', 'Kraft');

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
    required this.evidence,
    required this.evidenceClaimIds,
  });

  final String id;
  final RecoveryKind kind;
  final String name;

  /// Wofür die Einheit da ist, in einem Satz.
  final String purpose;

  /// Wann und wie sie gemacht wird.
  final String guidance;
  final List<RecoveryExercise> exercises;

  /// Was die Forschung zu dieser Einheit sagt und was nicht, in Klartext.
  final String evidence;

  /// Belege im Forschungsregister (`docs/evidence/claims.json`).
  final List<String> evidenceClaimIds;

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

/// Die Einheiten einer Art.
List<RecoverySession> recoverySessionsOf(RecoveryKind kind) => [
  for (final session in activeRecoveryCatalogue)
    if (session.kind == kind) session,
];

// --- Blackroll -------------------------------------------------------------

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

// --- Dehnen ---------------------------------------------------------------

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
  holdSeconds: 30,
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
  holdSeconds: 30,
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
  holdSeconds: 30,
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

const _catCow = RecoveryExercise(
  id: 'mob-cat-cow',
  name: 'Katze-Kuh im Vierfüsslerstand',
  focus: 'Unterer Rücken, Lendenwirbelsäule',
  instructions:
      'Vierfüsslerstand, Hände unter den Schultern, Knie unter der Hüfte. '
      'Ausatmen und den Rücken langsam rund machen, einatmen und ihn sanft '
      'durchhängen lassen. Nur im schmerzfreien Bereich bewegen.',
  sets: 2,
  reps: 8,
  restSeconds: 10,
);

const _kneesToChest = RecoveryExercise(
  id: 'stretch-knees-chest',
  name: 'Knie zur Brust in Rückenlage',
  focus: 'Unterer Rücken, Gesäss',
  instructions:
      'Rückenlage, beide Knie mit den Händen zur Brust ziehen, bis der untere '
      'Rücken sanft gedehnt wird. Schultern und Kopf bleiben am Boden.',
  sets: 2,
  holdSeconds: 30,
);

// --- Stabi ----------------------------------------------------------------

const _plank = RecoveryExercise(
  id: 'stab-plank',
  name: 'Unterarmstütz',
  focus: 'Gerade Bauchmuskeln, Rumpfspannung',
  instructions:
      'Ellbogen unter den Schultern, Körper eine Linie von Kopf bis Ferse. '
      'Po leicht anspannen, Bauchnabel einziehen, ruhig weiteratmen.',
  sets: 3,
  holdSeconds: 30,
  restSeconds: 20,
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

const _proneHold = RecoveryExercise(
  id: 'stab-prone-hold',
  name: 'Rückenstrecker halten in Bauchlage',
  focus: 'Unterer Rücken, Gesäss (Abstoss und Doppelstock)',
  instructions:
      'Bauchlage, Arme neben dem Körper, Blick zum Boden. Brust und Beine '
      'wenige Zentimeter anheben, Po anspannen, nicht ins Hohlkreuz '
      'überstrecken. Ruhig weiteratmen.',
  sets: 3,
  holdSeconds: 20,
  restSeconds: 20,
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
  holdSeconds: 20,
  restSeconds: 20,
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
  restSeconds: 20,
);

const _skaterHold = RecoveryExercise(
  id: 'stab-skater-hold',
  name: 'Skating-Einbeinstand',
  focus: 'Hüft- und Kniestabilität in der Gleitphase',
  instructions:
      'Einbeinig in Skating-Position: Knie leicht gebeugt über dem Fuss, '
      'Oberkörper vorgeneigt, Gewicht auf der ganzen Fusssohle. Hüfte bleibt '
      'waagrecht. Schwerer: Augen schliessen oder auf weicher Unterlage.',
  sets: 2,
  holdSeconds: 30,
  perSide: true,
  restSeconds: 15,
);

const _deadBug = RecoveryExercise(
  id: 'stab-dead-bug',
  name: 'Dead Bug',
  focus: 'Tiefe Bauchmuskeln, Koordination',
  instructions:
      'Rückenlage, Arme senkrecht, Knie 90° über der Hüfte. Unteren Rücken '
      'fest in den Boden drücken. Gegengleich einen Arm und ein Bein langsam '
      'strecken und zurückholen.',
  sets: 2,
  reps: 8,
  perSide: true,
  restSeconds: 20,
  secondsPerRep: 4,
);

const _birdDog = RecoveryExercise(
  id: 'stab-bird-dog',
  name: 'Vierfüsslerstand diagonal («Bird Dog»)',
  focus: 'Rückenstrecker, Gesäss, Rumpfstabilität',
  instructions:
      'Vierfüsslerstand, Rücken neutral. Gegengleich Arm und Bein lang '
      'strecken, 3 s halten, Becken bleibt waagrecht.',
  sets: 2,
  reps: 6,
  perSide: true,
  restSeconds: 20,
  secondsPerRep: 5,
);

const _singleLegBridge = RecoveryExercise(
  id: 'stab-single-leg-bridge',
  name: 'Beckenheben einbeinig',
  focus: 'Gesäss, hintere Oberschenkel',
  instructions:
      'Rückenlage, ein Fuss aufgestellt, das andere Bein gestreckt. Becken '
      'über die Ferse anheben, oben 2 s halten, Becken nicht absacken lassen.',
  sets: 2,
  reps: 10,
  perSide: true,
  restSeconds: 20,
);

const _pallof = RecoveryExercise(
  id: 'stab-pallof',
  name: 'Pallof Press mit Band',
  focus: 'Antirotation, Rumpf unter Last',
  instructions:
      'Band seitlich auf Brusthöhe befestigt, Griff vor der Brust. Arme '
      'langsam nach vorn strecken, ohne dass der Oberkörper mitdreht, 2 s '
      'halten, zurück.',
  sets: 2,
  reps: 10,
  perSide: true,
  restSeconds: 20,
);

const _singleLegRdl = RecoveryExercise(
  id: 'stab-single-leg-rdl',
  name: 'Einbeiniges Kreuzheben',
  focus: 'Gesäss, hintere Kette, Gleichgewicht',
  instructions:
      'Einbeinstand, Standknie leicht gebeugt. Oberkörper mit geradem Rücken '
      'nach vorn neigen, das freie Bein lang nach hinten, bis beide fast '
      'waagrecht sind. Langsam zurück. Optional leichte Hantel.',
  sets: 2,
  reps: 8,
  perSide: true,
  restSeconds: 20,
  secondsPerRep: 4,
);

const _backExtension = RecoveryExercise(
  id: 'stab-back-extension',
  name: 'Rückenstrecker in Bauchlage',
  focus: 'Unterer Rücken, Rückenstrecker, hintere Schulter',
  instructions:
      'Bauchlage, Stirn über dem Boden, Arme in U-Halte. Brust und Arme '
      'leicht anheben, Schulterblätter nach hinten unten ziehen, 2 s halten.',
  sets: 2,
  reps: 12,
  restSeconds: 20,
);

// --- Stabi Ganzkörper ------------------------------------------------------
//
// Elf Übungen am Boden, eine Serie etwa 15 min. Dosis am unteren Ende
// von 30–40 s bzw. 10–15 Wdh.

const _gkCrunch = RecoveryExercise(
  id: 'stab-gk-crunch',
  name: 'Bauch gerade: Aufrollen',
  focus: 'Gerade Bauchmuskeln',
  instructions:
      'Rückenlage, Beine 90° angewinkelt. Oberkörper aufrollen, bis die '
      'Brustwirbelsäule abhebt, Spannung kurz halten, langsam ablegen. Die '
      'Arme führen, den Kopf nicht hochreissen.',
  holdSeconds: 30,
);

const _gkOblique = RecoveryExercise(
  id: 'stab-gk-oblique',
  name: 'Bauch schräg: seitlich aufrollen',
  focus: 'Schräge Bauchmuskeln',
  instructions:
      'Rückenlage, ein Bein aufgestellt, den anderen Fuss aufs Knie legen. '
      'Oberkörper schräg aufrollen, ein Arm zieht seitlich am Körper vorbei, '
      'der andere schiebt zwischen den Beinen zur selben Seite.',
  holdSeconds: 30,
  perSide: true,
);

const _gkReverseCrunch = RecoveryExercise(
  id: 'stab-gk-reverse-crunch',
  name: 'Bauch tief: Beine zur Decke schieben',
  focus: 'Tiefe Bauchmuskeln',
  instructions:
      'Rückenlage, Beine fast gestreckt anheben. Becken und unteren Rücken '
      'abheben und die Beine Richtung Decke schieben, dann das Becken '
      'langsam und kontrolliert senken. Variante: Füsse oben nach links bzw. '
      'rechts drehen.',
  holdSeconds: 30,
);

const _gkSidePlankDip = RecoveryExercise(
  id: 'stab-gk-side-plank-dip',
  name: 'Rumpfheben seitlich',
  focus: 'Seitliche Rumpfmuskeln',
  instructions:
      'Seitlicher Unterarmstütz, Füsse bis Kopf eine Linie. Becken senken, '
      'ohne den Boden zu berühren, und wieder heben.',
  holdSeconds: 30,
  perSide: true,
);

const _gkBridge = RecoveryExercise(
  id: 'stab-gk-bridge',
  name: 'Beckenheben in der Schulterbrücke',
  focus: 'Gesäss, Hüftstrecker',
  instructions:
      'Schulterbrücke, ein Fuss auf der Ferse, Knie 90°, das andere Bein '
      'gestreckt. Becken senken und heben, Oberkörper, Hüfte und Bein bleiben '
      'eine Linie. Nicht bis zum Krampf gehen.',
  reps: 12,
  perSide: true,
);

const _gkBackRaise = RecoveryExercise(
  id: 'stab-gk-back-raise',
  name: 'Rückenheben',
  focus: 'Rückenstrecker, oberer Rücken, Schulterblätter',
  instructions:
      'Bauchlage, Beine bleiben am Boden. Den ganzen Oberkörper wenige '
      'Zentimeter abheben, 5 s halten, nur etwas ablegen. Kopf in '
      'Verlängerung der Wirbelsäule, nicht ins Hohlkreuz reissen.',
  reps: 10,
  secondsPerRep: 7,
);

const _gkBackRotation = RecoveryExercise(
  id: 'stab-gk-back-rotation',
  name: 'Rückenheben mit Rotation',
  focus: 'Unterer Rücken, Rotatoren der Wirbelsäule',
  instructions:
      'Bauchlage, Hände locker im Nacken. Oberkörper und Kopf gerade '
      'abheben, zur Seite drehen, zurückdrehen und ablegen. Seiten '
      'abwechseln.',
  holdSeconds: 40,
);

const _gkSwimmer = RecoveryExercise(
  id: 'stab-gk-swimmer',
  name: 'Schwimmer',
  focus: 'Unterer Rücken, gesamte Rumpfstrecker',
  instructions:
      'Bauchlage, Arme und Beine gestreckt abheben, Kopf in Verlängerung der '
      'Wirbelsäule. Unter Spannung Arme und Beine gegengleich zügig auf und '
      'ab bewegen.',
  holdSeconds: 30,
);

const _gkDiagonal = RecoveryExercise(
  id: 'stab-gk-diagonal',
  name: 'Diagonale Koordination im Vierfüsslerstand',
  focus: 'Rumpfstrecker, Koordination',
  instructions:
      'Vierfüsslerstand, rechten Arm und linkes Bein abheben. Knie und '
      'Ellbogen unter dem Körper zusammenführen (Rücken rund), dann Arm und '
      'Bein lang strecken. Kopf in Verlängerung der Wirbelsäule.',
  reps: 20,
  perSide: true,
  secondsPerRep: 2,
);

const _gkReverseTable = RecoveryExercise(
  id: 'stab-gk-reverse-table',
  name: 'Vierfüssler rücklings',
  focus: 'Beckenstabilisation, Gesäss',
  instructions:
      'Rücklings auf Händen und Füssen, Schulter, Oberkörper, Becken und '
      'Oberschenkel eine Linie. Etwa alle 10 s ein Bein für 3–5 s '
      'ausstrecken und halten, dann wieder abstellen.',
  holdSeconds: 60,
);

const _gkPlank = RecoveryExercise(
  id: 'stab-gk-plank',
  name: 'Ganzkörperstabilisation',
  focus: 'Gesamte Rumpfmuskulatur',
  instructions:
      'Unterarmstütz, Kopf, Oberkörper, Becken und Beine eine Linie. '
      'Position ruhig halten und weiteratmen.',
  holdSeconds: 60,
);

const _stabilityEvidence =
    'Krafttraining senkt in Metaanalysen das Verletzungsrisiko deutlich '
    '(RR 0,32–0,34). Im Langlauf unterschieden sich statisches und '
    'dynamisches Rumpftraining (15 min, 3× pro Woche, 9 Wochen) bei '
    'Elite-Junioren nicht in der Laufökonomie; ob Rumpftraining selbst die '
    'Leistung verbessert, wurde nicht gegen eine Gruppe ohne Rumpftraining '
    'geprüft. Bei ehemaligen Langläufern erhöhten hoher Trainingsumfang und '
    'frühere Episoden das Risiko für Kreuzschmerz; regelmässiges Training '
    'senkte in Studien mit Erwachsenen das Risiko einer Kreuzschmerz-Episode '
    '(RR 0,55–0,65). Die Übungsauswahl ist nicht langlaufspezifisch untersucht.';

// --- Maximalkraft ----------------------------------------------------------
//
// Schwere Grundübungen wie in den Langlaufstudien (XC10, XC12): Beine
// (Halbkniebeuge), Zug (Latzug, Doppelstockzug), Trizeps, hintere Kette.
// Schwer heißt: ein Gewicht, das 6–7 Wiederholungen zulässt, davon 5
// sauber (1–2 Wiederholungen Reserve).

const _strWarmup = RecoveryExercise(
  id: 'str-warmup',
  name: 'Einwärmen',
  focus: 'Kreislauf, Gelenke',
  instructions:
      '8 min locker auf Rad, Rudergerät oder Ercolina, dazu je 10 '
      'Kniebeugen und Armkreisen ohne Gewicht. Vor jeder Hauptübung zwei '
      'Aufwärmsätze mit leichtem Gewicht (10 und 5 Wdh.).',
  holdSeconds: 600,
);

const _halfSquat = RecoveryExercise(
  id: 'str-half-squat',
  name: 'Halbkniebeuge mit Langhantel',
  focus: 'Oberschenkel, Gesäss: Abstoss im Skating und Diagonalschritt',
  instructions:
      'Hantel auf dem oberen Rücken, Füsse hüftbreit. Kontrolliert bis etwa '
      '90° Kniewinkel beugen, Rücken gerade, Knie über den Zehen. Aufwärts '
      'zügig und kraftvoll strecken. Gewicht: 5 Wdh. sauber, 1–2 wären noch '
      'gegangen.',
  sets: 4,
  reps: 5,
  restSeconds: 180,
  secondsPerRep: 4,
);

const _latPulldown = RecoveryExercise(
  id: 'str-lat-pulldown',
  name: 'Latzug zur Brust',
  focus: 'Breiter Rückenmuskel: Stockschub im Doppelstock',
  instructions:
      'Griff etwas breiter als schulterbreit. Stange zügig zur oberen Brust '
      'ziehen, Schulterblätter nach hinten unten, langsam zurück. Kein '
      'Schwung aus dem Oberkörper. Alternative: Klimmzug.',
  sets: 4,
  reps: 5,
  restSeconds: 180,
  secondsPerRep: 4,
);

const _romanianDeadlift = RecoveryExercise(
  id: 'str-romanian-deadlift',
  name: 'Rumänisches Kreuzheben',
  focus: 'Unterer Rücken, hintere Oberschenkel, Gesäss',
  instructions:
      'Hantel vor den Oberschenkeln, Knie leicht gebeugt. Mit geradem Rücken '
      'die Hüfte nach hinten schieben, Hantel nah an den Beinen bis unter die '
      'Knie, dann die Hüfte nach vorn strecken. Rücken bleibt die ganze Zeit '
      'gerade.',
  sets: 3,
  reps: 6,
  restSeconds: 150,
  secondsPerRep: 4,
);

const _doublePoleCable = RecoveryExercise(
  id: 'str-double-pole-cable',
  name: 'Doppelstockzug am Kabelzug',
  focus: 'Rumpfbeuger, Latissimus, Trizeps im Bewegungsmuster des Doppelstocks',
  instructions:
      'Vor dem hohen Kabelzug stehen, je Hand ein Griff. Wie beim Doppelstock: '
      'Rumpf beugt aktiv mit, Arme drücken bis hinter die Hüfte, dann ruhig '
      'zurück in die hohe Position. Alternativ Ercolina mit hohem Widerstand '
      'oder ein starkes Band.',
  sets: 3,
  reps: 6,
  restSeconds: 150,
  secondsPerRep: 4,
);

const _tricepsPress = RecoveryExercise(
  id: 'str-triceps-press',
  name: 'Trizepsdrücken am Kabelzug',
  focus: 'Trizeps: Druckphase des Stockeinsatzes',
  instructions:
      'Ellbogen eng am Körper, Unterarme von waagrecht nach unten strecken, '
      'unten kurz halten, langsam zurück. Alternative: Dips am Barren.',
  sets: 3,
  reps: 6,
  restSeconds: 120,
  secondsPerRep: 4,
);

const _strengthEvidence =
    'Krafttraining verbessert bei Langläufern die Maximalkraft; für die '
    'skispezifische Leistung lag der mittlere Effekt bei 0,56, mit '
    'uneinheitlichen Einzelstudien (Übersichtsarbeit, nur zwei Studien hoher '
    'Qualität). Bei Elite-Langläufern stieg das Einermaximum im Zug um 19 %, '
    'in der Halbkniebeuge um 12 %, der Doppelstocktest profitierte stärker '
    'als das Rollski-Zeitfahren. Nach langer Vorbelastung hielten Langläufer '
    'mit Krafttraining im Doppelstock länger durch. Bei Juniorinnen änderte '
    'reines Oberkörper-Krafttraining die Doppelstockleistung nicht. '
    'Weltklasse-Langläufer verwenden rund 6 % der Jahreszeit auf Kraft und '
    'legen sie selten auf denselben Tag wie hochintensive Ausdauer. Häufigkeit '
    'nach Phase und Übungsauswahl: Trainingspraxis.';

/// Die Einheiten. Neue kommen hierher, geprüft – nicht in den Planer.
const List<RecoverySession> activeRecoveryCatalogue = [
  RecoverySession(
    id: 'recovery-stability-static',
    kind: RecoveryKind.stability,
    name: 'Stabi statisch',
    purpose:
        'Halteübungen für Rumpf, unteren Rücken, Hüfte und Adduktoren als Teil des '
        'Krafttrainings, vor allem zur Verletzungsvorbeugung.',
    guidance:
        'Etwa 15 Minuten, nicht am Tag einer intensiven Einheit. Saubere '
        'Position vor Dauer: Wenn die Haltung zerfällt, den Satz beenden.',
    evidence: _stabilityEvidence,
    evidenceClaimIds: [
      'C-RG01',
      'C-RG02',
      'C-RG03',
      'C-RG08',
      'C-RG09',
      'C-XC14',
    ],
    exercises: [
      _plank,
      _sidePlank,
      _proneHold,
      _hollowHold,
      _copenhagen,
      _skaterHold,
    ],
  ),
  RecoverySession(
    id: 'recovery-stability-dynamic',
    kind: RecoveryKind.stability,
    name: 'Stabi dynamisch',
    purpose:
        'Bewegte Übungen für Rumpf, unteren Rücken, Gesäss und hintere Kette als Teil des '
        'Krafttrainings, vor allem zur Verletzungsvorbeugung.',
    guidance:
        'Etwa 15 Minuten, nicht am Tag einer intensiven Einheit. Langsam '
        'und kontrolliert, Becken und Knie bleiben stabil.',
    evidence: _stabilityEvidence,
    evidenceClaimIds: [
      'C-RG01',
      'C-RG02',
      'C-RG03',
      'C-RG08',
      'C-RG09',
      'C-XC14',
    ],
    exercises: [
      _deadBug,
      _birdDog,
      _singleLegBridge,
      _pallof,
      _singleLegRdl,
      _backExtension,
    ],
  ),
  RecoverySession(
    id: 'recovery-stability-full',
    kind: RecoveryKind.stability,
    name: 'Stabi Ganzkörper',
    purpose:
        'Ganzkörperprogramm am Boden: Bauch, '
        'seitlicher Rumpf, unterer Rücken und Becken in elf Übungen.',
    guidance:
        'Eine Serie, etwa 15 Minuten, nicht am Tag einer intensiven Einheit. '
        'Ruhig und exakt ausführen, weiteratmen. In den Pausen kannst du '
        'Übungen der Mobilisation einbauen.',
    evidence: _stabilityEvidence,
    evidenceClaimIds: [
      'C-RG01',
      'C-RG02',
      'C-RG03',
      'C-RG08',
      'C-RG09',
      'C-XC14',
    ],
    exercises: [
      _gkCrunch,
      _gkOblique,
      _gkReverseCrunch,
      _gkSidePlankDip,
      _gkBridge,
      _gkBackRaise,
      _gkBackRotation,
      _gkSwimmer,
      _gkDiagonal,
      _gkReverseTable,
      _gkPlank,
    ],
  ),
  RecoverySession(
    id: 'recovery-strength',
    kind: RecoveryKind.strength,
    name: 'Maximalkraft',
    purpose:
        'Schwere Grundübungen für Abstoss und Stockschub, mit Rumpfblock. '
        'Ziel ist mehr Kraft je Schub, ohne Muskelmasse aufzubauen.',
    guidance:
        'Etwa 50 Minuten im Kraftraum, an einem lockeren Tag, nicht am Tag '
        'einer intensiven Einheit und möglichst nicht am Tag davor. Ersetzt '
        'an diesem Tag die Stabi. Wer neu beginnt: zwei Wochen mit einem '
        'Gewicht für 10 saubere Wiederholungen die Technik lernen, erst '
        'dann schwer. Steigern: wenn alle Sätze mit 2 Wdh. Reserve gehen, '
        'beim nächsten Mal 2,5–5 kg mehr. Bei Schmerz im Rücken oder in '
        'den Knien die Übung beenden.',
    evidence: _strengthEvidence,
    evidenceClaimIds: [
      'C-XC09',
      'C-XC10',
      'C-XC11',
      'C-XC12',
      'C-XC14',
      'C-RG03',
    ],
    exercises: [
      _strWarmup,
      _halfSquat,
      _latPulldown,
      _romanianDeadlift,
      _doublePoleCable,
      _tricepsPress,
      _pallof,
      _sidePlank,
    ],
  ),
  RecoverySession(
    id: 'recovery-mobility',
    kind: RecoveryKind.mobility,
    name: 'Mobilisation',
    purpose:
        'Blackroll und Dehnen für Beweglichkeit und Wohlbefinden. Keine '
        'schnellere Erholung und kein Verletzungsschutz.',
    guidance:
        'Erst rollen, dann dehnen. Langsam rollen, Druck höchstens '
        'mittelstark, Knochen, Gelenke und den unteren Rücken auslassen; '
        'den unteren Rücken mobilisieren und dehnen statt rollen. '
        'Dehnpositionen 30 s halten, Zug deutlich, aber nie schmerzhaft. '
        'Beweglichkeit verbessert sich erst bei regelmässiger Anwendung über '
        'mehr als vier Wochen. Nicht auf offenen Wunden, Brüchen oder '
        'entzündetem Gewebe rollen.',
    evidence:
        'Regelmässiges Rollen über Wochen verbesserte die Beweglichkeit '
        '(ES 0,82), Rollen nach Belastung senkte den wahrgenommenen '
        'Muskelschmerz leicht (g = 0,47). Dehnen nach Belastung '
        'beschleunigte die Erholung von Kraft und Muskelkater nicht und '
        'beugte Verletzungen nicht vor. Dehnen und Krafttraining verbessern '
        'die Beweglichkeit ähnlich. Keine der Studien betraf Langläufer.',
    evidenceClaimIds: ['C-RG04', 'C-RG05', 'C-RG06', 'C-RG07', 'C-RG02'],
    exercises: [
      _rollCalf,
      _rollQuad,
      _rollGlute,
      _rollThoracic,
      _rollLat,
      _calfWall,
      _hipFlexor,
      _hamstring,
      _glute,
      _latTriceps,
      _catCow,
      _kneesToChest,
    ],
  ),
];
