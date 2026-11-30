/// Skispezifische Familien ohne Schnee und für die Rennvorbereitung
/// (Konzept, Abschnitt 4): Rollski in beiden Techniken, Skigang mit
/// Stöcken bergauf und Renntempo-Blöcke.
///
/// Warum: Leistung im Langlauf hängt an der Arbeit in der Renntechnik –
/// Ganzkörper, Doppelstock, Gleiten (Sandbakk & Holmberg 2017,
/// doi:10.1123/ijspp.2016-0749). Ohne Schnee sind Rollski und Skigang die
/// spezifischsten Formen; Laufen und Rad tragen Herz-Kreislauf, aber kaum
/// Oberkörper und Technik. Dauern, Pausen und Gelände sind Trainingspraxis.
library;

import '../../domain/xc_modality.dart';
import '../load/stimulus_models.dart';
import '../training_need/need_types.dart';
import 'workout_family.dart';
import 'workout_prescription.dart';

/// Sicherheit auf Rollski: in jede Beschreibung, weil Rollski keine
/// Bremse haben.
const rollerSkiSafety =
    'Helm und Handschuhe; Strecke ohne steile Abfahrten und mit wenig '
    'Verkehr wählen – Rollski haben keine Bremse.';

List<WorkoutFamily> rollerSkiFamilies() => [
  for (final classic in [false, true]) ..._rollerSki(classic),
];

List<WorkoutFamily> _rollerSki(bool classic) {
  final modality = classic
      ? XcModality.rollerSkiClassic
      : XcModality.rollerSkiSkating;
  final tech = classic ? 'Klassisch' : 'Skating';
  final key = classic ? 'classic' : 'skate';
  final technique = classic
      ? 'Diagonalschritt am Anstieg, Doppelstock im Flachen'
      : 'eins-eins am Anstieg, eins-zwei (Führarm) im Flachen';
  return [
    WorkoutFamily(
      id: 'fam_roller_${key}_base',
      name: 'Rollski $tech Grundlage',
      type: WorkoutFamilyType.easyBase,
      modality: modality,
      primaryStimulus: StimulusType.aerobicBase,
      primaryNeed: TrainingNeedType.aerobicBase,
      minDurationMinutes: 45,
      maxDurationMinutes: 90,
      recoveryCost: RecoveryCost.moderate,
      affectedSystems: {
        TrainedSystem.systemic,
        TrainedSystem.lowerBody,
        TrainedSystem.upperBody,
      },
      secondaryStimuli: [StimulusType.technique],
      description:
          'Ruhige Grundlage in der Renntechnik ohne Schnee: trainiert Herz, '
          'Beine und Oberkörper zusammen.',
      allowedVariants: [
        for (final m in [45, 60, 75, 90])
          WorkoutVariant(
            id: '${m}m',
            name: 'Rollski $tech Grundlage ($m min)',
            totalDurationMinutes: m,
            warmupMinutes: 10,
            workMinutes: m - 15,
            cooldownMinutes: 5,
            structureDescription:
                '10 min ganz locker einrollen, dabei Technik sortieren '
                '($technique). ${m - 15} min gleichmäßig in Zone 1–2: du '
                'kannst in ganzen Sätzen sprechen; an Anstiegen kürzere '
                'Schritte statt mehr Druck. 5 min locker ausrollen.'
                '${m >= 75 ? ' Ab 60 min trinken.' : ''} $rollerSkiSafety',
            terrainGuidance:
                'Flach bis leicht wellig auf glattem Asphalt (Radweg, '
                'Rollskibahn).',
          ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_roller_${key}_long',
      name: 'Rollski $tech lang',
      type: WorkoutFamilyType.longEndurance,
      modality: modality,
      primaryStimulus: StimulusType.fatigueResistance,
      primaryNeed: TrainingNeedType.longEndurance,
      minDurationMinutes: 105,
      maxDurationMinutes: 150,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {
        TrainedSystem.systemic,
        TrainedSystem.lowerBody,
        TrainedSystem.upperBody,
      },
      secondaryStimuli: [StimulusType.aerobicBase, StimulusType.technique],
      description:
          'Lange Einheit in der Renntechnik: Ermüdungsresistenz für die '
          'zweite Rennhälfte, Verpflegung üben.',
      allowedVariants: [
        for (final m in [105, 120, 150])
          WorkoutVariant(
            id: '${m}m',
            name: 'Rollski $tech lang ($m min)',
            totalDurationMinutes: m,
            warmupMinutes: 10,
            workMinutes: m - 20,
            cooldownMinutes: 10,
            structureDescription:
                '10 min locker einrollen. ${m - 20} min ruhig in Zone 1, '
                'alle 20–30 min trinken oder essen wie im Rennen; die letzte '
                'halbe Stunde bewusst sauber in der Technik bleiben. 10 min '
                'locker ausrollen. $rollerSkiSafety',
            regressionVariant: m > 105 ? '${m - 15} min' : null,
            progressionVariant: m < 150 ? '${m + 15} min' : null,
            terrainGuidance:
                'Rundkurs, damit Trinken und Essen erreichbar sind; wellig, '
                'keine steilen Abfahrten.',
          ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_roller_${key}_thresh',
      name: 'Rollski $tech Schwelle',
      type: WorkoutFamilyType.thresholdIntervals,
      modality: modality,
      primaryStimulus: StimulusType.threshold,
      primaryNeed: TrainingNeedType.threshold,
      minDurationMinutes: 60,
      maxDurationMinutes: 75,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {
        TrainedSystem.systemic,
        TrainedSystem.lowerBody,
        TrainedSystem.upperBody,
      },
      secondaryStimuli: [StimulusType.technique],
      isLowerBodyDominant: !classic,
      description:
          'Schwellenintervalle in der Renntechnik: heben das Tempo, das du '
          'über die Renndistanz halten kannst.',
      allowedVariants: [
        WorkoutVariant(
          id: '4x8',
          name: 'Rollski $tech Schwelle (4 × 8 min)',
          totalDurationMinutes: 65,
          warmupMinutes: 15,
          workMinutes: 41,
          cooldownMinutes: 9,
          structureDescription:
              '15 min einrollen in Zone 1–2 mit drei Steigerungen über 20 s. '
              'Dann 4 × 8 min an der Schwelle (Zone 3, «kontrolliert hart»: '
              'nur kurze Sätze möglich, der letzte Block so schnell wie der '
              'erste), dazwischen je 3 min ganz locker rollen. 9 min locker '
              'ausrollen. $rollerSkiSafety',
          progressionVariant: '3 × 12 min',
          regressionVariant: '4 × 6 min',
          terrainGuidance:
              'Langer, gleichmäßiger leichter Anstieg (2–4 %) oder welliger '
              'Rundkurs; bergab locker zurück.',
        ),
        WorkoutVariant(
          id: '3x12',
          name: 'Rollski $tech Schwelle (3 × 12 min)',
          totalDurationMinutes: 75,
          warmupMinutes: 15,
          workMinutes: 42,
          cooldownMinutes: 18,
          structureDescription:
              '15 min einrollen in Zone 1–2 mit drei Steigerungen über 20 s. '
              'Dann 3 × 12 min an der Schwelle (Zone 3, gleichmäßig, nur '
              'kurze Sätze möglich), dazwischen je 3 min ganz locker rollen. '
              '18 min locker ausrollen in Zone 1. $rollerSkiSafety',
          progressionVariant: '3 × 15 min',
          regressionVariant: '4 × 8 min',
          terrainGuidance:
              'Langer, gleichmäßiger leichter Anstieg (2–4 %) oder welliger '
              'Rundkurs.',
        ),
      ],
    ),
    WorkoutFamily(
      id: 'fam_roller_${key}_vo2',
      name: 'Rollski $tech VO₂max',
      type: WorkoutFamilyType.vo2maxIntervals,
      modality: modality,
      primaryStimulus: StimulusType.vo2max,
      primaryNeed: TrainingNeedType.vo2max,
      minDurationMinutes: 60,
      maxDurationMinutes: 65,
      recoveryCost: RecoveryCost.high,
      affectedSystems: {
        TrainedSystem.systemic,
        TrainedSystem.lowerBody,
        TrainedSystem.upperBody,
      },
      secondaryStimuli: [StimulusType.technique],
      description:
          'Bergauf-Intervalle in der Renntechnik: hebt die aerobe Obergrenze '
          'mit der Muskulatur, die im Rennen arbeitet.',
      allowedVariants: [
        WorkoutVariant(
          id: '5x4',
          name: 'Rollski $tech VO₂max (5 × 4 min bergauf)',
          totalDurationMinutes: 60,
          warmupMinutes: 20,
          workMinutes: 32,
          cooldownMinutes: 8,
          structureDescription:
              '20 min einrollen in Zone 1–2, darin drei Steigerungen über '
              '20 s. Dann 5 × 4 min bergauf sehr hart (Zone 4: sprechen geht '
              'nicht mehr, aber das Tempo bleibt über alle fünf gleich), '
              'dazwischen je 4 min locker bergab oder flach zurück. 8 min '
              'locker ausrollen. $rollerSkiSafety',
          progressionVariant: '6 × 4 min',
          regressionVariant: '4 × 4 min',
          terrainGuidance:
              'Gleichmäßiger Anstieg 4–7 %, 4 min am Stück; Rückweg ohne '
              'steile Abfahrt (lieber auf einer Wendeschleife zurück).',
        ),
      ],
    ),
  ];
}

/// Skigang mit Stöcken bergauf (Imitation): der spezifischste Reiz zu Fuß.
/// Arme und Rumpf arbeiten mit, die Belastung liegt nahe an der des
/// Diagonalschritts (Trainingspraxis im Spitzenlanglauf; Sandbakk &
/// Holmberg 2017).
WorkoutFamily skiWalkThresholdFamily() => WorkoutFamily(
  id: 'fam_run_skiwalk_thresh',
  name: 'Skigang Schwelle bergauf',
  type: WorkoutFamilyType.thresholdIntervals,
  modality: XcModality.running,
  primaryStimulus: StimulusType.threshold,
  primaryNeed: TrainingNeedType.threshold,
  minDurationMinutes: 50,
  maxDurationMinutes: 65,
  recoveryCost: RecoveryCost.moderate,
  affectedSystems: {
    TrainedSystem.systemic,
    TrainedSystem.lowerBody,
    TrainedSystem.upperBody,
  },
  secondaryStimuli: [StimulusType.technique],
  description:
      'Schwellenintervalle im Skigang mit Stöcken am Berg – Ganzkörper wie '
      'beim Diagonalschritt, schonender als Laufen bergab.',
  allowedVariants: [
    WorkoutVariant(
      id: '4x6',
      name: 'Skigang Schwelle bergauf (4 × 6 min)',
      totalDurationMinutes: 50,
      warmupMinutes: 12,
      workMinutes: 30,
      cooldownMinutes: 8,
      structureDescription:
          'Ziel: Schwellenleistung mit der Arbeit des Diagonalschritts. '
          '12 min locker einlaufen oder zügig gehen. Dann 4 × 6 min bergauf '
          'im Skigang an der Schwelle (Zone 3, «kontrolliert hart», nur '
          'kurze Sätze möglich): Stöcke diagonal wie beim Diagonalschritt '
          'einsetzen, aktiv vom Fuß abdrücken, an steilen Stücken in '
          'Sprüngen (Sprunggang). Dazwischen je 2 min locker bergab gehen. '
          '8 min locker auslaufen. Stöcke: Classic-Stöcke oder '
          'Nordic-Walking-Stöcke mit Gummipuffer auf Asphalt.',
      progressionVariant: '5 × 6 min',
      regressionVariant: '3 × 6 min',
      terrainGuidance:
          'Anstieg 8–15 % auf Waldweg oder Wiese, 6 min am Stück; bergab '
          'gehen, nicht laufen. Kein Anstieg in der Nähe: Lauf-Schwelle '
          'wählen.',
    ),
    WorkoutVariant(
      id: '5x6',
      name: 'Skigang Schwelle bergauf (5 × 6 min)',
      totalDurationMinutes: 60,
      warmupMinutes: 15,
      workMinutes: 38,
      cooldownMinutes: 7,
      structureDescription:
          '15 min locker einlaufen oder zügig gehen. Dann 5 × 6 min bergauf '
          'im Skigang an der Schwelle (Zone 3, «kontrolliert hart»): '
          'Stöcke wie beim Diagonalschritt diagonal einsetzen, aktiv vom '
          'Fuß abdrücken, bei steilen Stücken in Sprüngen (Sprunggang). '
          'Dazwischen je 2 min locker bergab gehen. 7 min locker auslaufen. '
          'Stöcke: Langlauf-Classic-Stöcke oder Nordic-Walking-Stöcke mit '
          'Gummipuffer auf Asphalt.',
      progressionVariant: '6 × 6 min',
      regressionVariant: '4 × 6 min',
      terrainGuidance:
          'Anstieg 8–15 % auf Waldweg oder Wiese, 6 min am Stück; bergab '
          'gehen, nicht laufen.',
    ),
  ],
);

/// XC-SPEZ-1: VO2max zu Fuß als Imitation – Sprunggang und Skigang mit
/// Stöcken bergauf. Große Muskelmasse mit Armen und Rumpf, nah am
/// Diagonalschritt; in der veröffentlichten norwegischen Praxis ein fester
/// Teil der harten Einheiten ohne Schnee (Sandbakk & Holmberg 2017,
/// doi:10.1123/ijspp.2016-0749; Solli, Tønnessen & Sandbakk 2017, Front
/// Physiol 8:1069). Dauern und Pausen: Trainingspraxis.
WorkoutFamily skiWalkVo2Family() => WorkoutFamily(
  id: 'fam_run_skiwalk_vo2',
  name: 'Skigang VO₂max bergauf',
  type: WorkoutFamilyType.vo2maxIntervals,
  modality: XcModality.running,
  primaryStimulus: StimulusType.vo2max,
  primaryNeed: TrainingNeedType.vo2max,
  minDurationMinutes: 45,
  maxDurationMinutes: 60,
  recoveryCost: RecoveryCost.high,
  affectedSystems: {
    TrainedSystem.systemic,
    TrainedSystem.lowerBody,
    TrainedSystem.upperBody,
  },
  secondaryStimuli: [StimulusType.technique],
  description:
      'Bergauf-Intervalle im Sprung- und Skigang mit Stöcken: der '
      'spezifischste VO₂max-Reiz zu Fuß.',
  allowedVariants: [
    for (final (n, total, cool) in [(4, 45, 5), (5, 55, 8)])
      WorkoutVariant(
        id: '${n}x4',
        name: 'Skigang VO₂max bergauf ($n × 4 min)',
        totalDurationMinutes: total,
        warmupMinutes: 15,
        workMinutes: n * 4 + (n - 1) * 3,
        cooldownMinutes: cool,
        structureDescription:
            'Ziel: die aerobe Obergrenze heben, mit Armen und Rumpf wie im '
            'Diagonalschritt. 15 min locker einlaufen mit drei Steigerungen '
            'über 20 s. Dann $n × 4 min bergauf sehr hart (Zone 4: sprechen '
            'geht nicht mehr, das Tempo bleibt über alle $n gleich) im '
            'Sprunggang – kräftiger Absprung, langer Schritt, Stöcke '
            'diagonal mit vollem Armzug – oder im zügigen Skigang, wo es '
            'zum Springen zu flach ist. Dazwischen je 3 min locker bergab '
            'gehen. $cool min locker auslaufen. Stöcke: Classic-Stöcke oder '
            'Nordic-Walking-Stöcke mit Gummipuffer auf Asphalt.',
        progressionVariant: n == 4 ? '5 × 4 min' : '6 × 4 min',
        regressionVariant: n == 4 ? '4 × 3 min' : '4 × 4 min',
        terrainGuidance:
            'Anstieg 8–15 %, 4 min am Stück; bergab gehen, nicht laufen. '
            'Kein Anstieg in der Nähe: Lauf-Bergintervalle wählen.',
      ),
  ],
);

/// Renntempo: Blöcke im geplanten Wettkampftempo in der Renntechnik
/// (wettkampfspezifische Phase). Ein 50-km-Rennen läuft zwischen erster
/// und zweiter Schwelle; Renntempo üben heißt dieses Tempo, Technik und
/// Verpflegung unter Belastung zu verbinden (Trainingspraxis; Spezifität
/// nach Sandbakk & Holmberg 2017).
List<WorkoutFamily> racePaceFamilies() => [
  _racePace(XcModality.skiSkating, 'Skating', snow: true),
  _racePace(XcModality.skiClassic, 'Klassisch', snow: true),
  _racePace(XcModality.rollerSkiSkating, 'Rollski Skating', snow: false),
  _racePace(XcModality.rollerSkiClassic, 'Rollski Klassisch', snow: false),
];

WorkoutFamily _racePace(
  XcModality modality,
  String label, {
  required bool snow,
}) {
  final total = snow ? 90 : 75;
  final warm = snow ? 20 : 15;
  final cool = total - warm - 3 * 15 - 2 * 4;
  return WorkoutFamily(
    id: 'fam_racepace_${modality.key}',
    name: '$label Renntempo',
    type: WorkoutFamilyType.thresholdIntervals,
    modality: modality,
    primaryStimulus: StimulusType.raceSpecific,
    primaryNeed: TrainingNeedType.threshold,
    minDurationMinutes: total,
    maxDurationMinutes: total,
    recoveryCost: RecoveryCost.high,
    affectedSystems: {
      TrainedSystem.systemic,
      TrainedSystem.lowerBody,
      TrainedSystem.upperBody,
    },
    secondaryStimuli: [StimulusType.threshold, StimulusType.technique],
    description:
        'Blöcke im geplanten Renntempo: Tempo, Technik und Verpflegung '
        'unter Wettkampfbelastung.',
    allowedVariants: [
      WorkoutVariant(
        id: '3x15',
        name: '$label Renntempo (3 × 15 min)',
        totalDurationMinutes: total,
        warmupMinutes: warm,
        workMinutes: 3 * 15 + 2 * 4,
        cooldownMinutes: cool,
        structureDescription:
            '$warm min einlaufen in Zone 1–2 mit zwei Steigerungen. Dann '
            '3 × 15 min im geplanten Renntempo (untere Zone 3, «zügig, aber '
            'stundenlang haltbar»: zwischen erster und zweiter Schwelle, '
            'sprechen in kurzen Sätzen), dazwischen je 4 min locker. In '
            'jedem Block einmal trinken wie im Rennen. $cool min locker '
            'auslaufen.${snow ? '' : ' $rollerSkiSafety'}',
        progressionVariant: '2 × 25 min',
        regressionVariant: '3 × 10 min',
        terrainGuidance:
            'Gelände wie im Rennen (wellig); an Anstiegen das Tempo halten, '
            'nicht überziehen.',
      ),
    ],
  );
}

/// XC-RENNTECHNIK-1 · VO₂max im Diagonalschritt auf Schnee: ohne sie lief
/// jeder VO₂max-Tag auf Schnee Skating, auch vor einem klassischen Rennen.
WorkoutFamily classicVo2Family() => WorkoutFamily(
  id: 'fam_classic_vo2',
  name: 'Klassisch VO₂max bergauf',
  type: WorkoutFamilyType.vo2maxIntervals,
  modality: XcModality.skiClassic,
  primaryStimulus: StimulusType.vo2max,
  primaryNeed: TrainingNeedType.vo2max,
  minDurationMinutes: 90,
  maxDurationMinutes: 100,
  recoveryCost: RecoveryCost.high,
  affectedSystems: {
    TrainedSystem.systemic,
    TrainedSystem.lowerBody,
    TrainedSystem.upperBody,
  },
  secondaryStimuli: [StimulusType.technique],
  description:
      'Bergauf-Intervalle im Diagonalschritt: die größte Muskelmasse im '
      'klassischen Stil, nahe an der höchsten Sauerstoffaufnahme '
      '(Sandbakk & Holmberg 2017).',
  allowedVariants: [
    for (final n in const [4, 5])
      WorkoutVariant(
        id: '${n}x4',
        name: 'Klassisch VO₂max ($n × 4 min bergauf)',
        totalDurationMinutes: n == 4 ? 90 : 100,
        warmupMinutes: 25,
        workMinutes: n * 4 + (n - 1) * 3,
        cooldownMinutes: (n == 4 ? 90 : 100) - 25 - n * 4 - (n - 1) * 3,
        structureDescription:
            '25 min einlaufen in Zone 1–2, darin drei Steigerungen über 20 s. '
            'Dann $n × 4 min bergauf im Diagonalschritt sehr hart (Zone 4: '
            'sprechen geht nicht mehr, das Tempo bleibt über alle $n gleich), '
            'dazwischen je 3 min locker zurück. '
            '${(n == 4 ? 90 : 100) - 25 - n * 4 - (n - 1) * 3} min ruhig in '
            'Zone 1–2 auslaufen.',
        progressionVariant: n == 4 ? '5 × 4 min' : '6 × 4 min',
        regressionVariant: n == 4 ? '4 × 3 min' : '4 × 4 min',
        terrainGuidance:
            'Gleichmäßiger Anstieg 5–9 %, auf dem man diagonal läuft, nicht '
            'grätscht; gut gespurt.',
      ),
  ],
);

/// XC-SCHAERFE-1 · Kurze Intervalle (30/15) für die letzten fünf Wochen vor
/// dem Rennen, in der Sportart des Tages. 3 Serien × 13 × (30 s sehr hart /
/// 15 s locker), 3 min zwischen den Serien: gleich viel oder mehr VO₂max-
/// und Leistungsgewinn als 4 × 5 min bei gleichem Aufwand (Rønnestad et al.
/// 2015, 2020, bei Radfahrern). Die Übertragung auf Skilanglauf und die
/// Lage vor dem Rennen sind Trainingspraxis.
List<WorkoutFamily> sharpeningFamilies() => [
  _sharpening(XcModality.skiSkating, 'Skating', snow: true),
  _sharpening(XcModality.skiClassic, 'Klassisch', snow: true),
  _sharpening(XcModality.rollerSkiSkating, 'Rollski Skating', snow: false),
  _sharpening(XcModality.rollerSkiClassic, 'Rollski Klassisch', snow: false),
];

WorkoutFamily _sharpening(
  XcModality modality,
  String label, {
  required bool snow,
}) {
  final total = snow ? 90 : 60;
  final warm = snow ? 20 : 15;
  const work = 35;
  final cool = total - warm - work;
  final classic =
      modality == XcModality.skiClassic ||
      modality == XcModality.rollerSkiClassic;
  return WorkoutFamily(
    id: 'fam_${modality.key}_vo2short',
    name: '$label kurze Intervalle 30/15',
    type: WorkoutFamilyType.vo2maxIntervals,
    modality: modality,
    primaryStimulus: StimulusType.vo2max,
    primaryNeed: TrainingNeedType.vo2max,
    minDurationMinutes: total,
    maxDurationMinutes: total,
    recoveryCost: RecoveryCost.high,
    affectedSystems: {
      TrainedSystem.systemic,
      TrainedSystem.lowerBody,
      TrainedSystem.upperBody,
    },
    secondaryStimuli: [StimulusType.technique],
    description:
        'Kurze Intervalle vor dem Rennen: viel Zeit nahe der höchsten '
        'Sauerstoffaufnahme bei hohem Tempo, mit weniger Ermüdung als lange '
        'Intervalle.',
    allowedVariants: [
      WorkoutVariant(
        id: '3x13',
        name: '$label kurze Intervalle (3 × 13 × 30/15 s)',
        totalDurationMinutes: total,
        warmupMinutes: warm,
        workMinutes: work,
        cooldownMinutes: cool,
        structureDescription:
            '$warm min einlaufen in Zone 1–2, darin drei Steigerungen über '
            '20 s. Dann 3 Serien zu je 13 × (30 s sehr hart / 15 s locker), '
            'zwischen den Serien 3 min locker. Die 30 s sind das schnellste '
            'Tempo, das sich über alle 13 gleich halten lässt – kein Sprint, '
            'gegen Ende jeder Serie atmet man sehr schwer. '
            '${classic ? 'Im Diagonalschritt, an steileren Stellen auch Doppelstock mit Zwischenschritt. ' : 'Im 1:1 (Eins-eins), an steileren Stellen 2:1. '}'
            '$cool min locker auslaufen.${snow ? '' : ' $rollerSkiSafety'}',
        progressionVariant: '3 × 15 × 30/15 s',
        regressionVariant: '2 × 13 × 30/15 s',
        terrainGuidance:
            'Leichter, gleichmäßiger Anstieg 2–5 % oder flache Runde mit '
            'wenig Abfahrt, damit die 15 s Pause wirklich locker sind.',
      ),
    ],
  );
}
