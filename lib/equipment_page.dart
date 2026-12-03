/// Einstellungen › Sportarten & Geräte (XC-GERAET-1, XC-EINST-1): Ercolina
/// und Rollski für die ganze Woche, Rad (Rolle oder draußen), klassisch und
/// harte Einheiten zu Fuß – alles, womit trainiert wird, an einem Ort, mit
/// dem, was der Plan diese Woche daraus macht.
///
/// Jan, 30.11.2026: «warum keine Ercolina-Einheiten? wo sind die mir zur
/// Verfügung stehenden Trainingsgeräte?» – die Geräte standen nur als
/// Sportart je Wochentag, und eine frische Installation vergaß sie.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/training_equipment.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';

import 'coach_store.dart';
import 'settings_kit.dart';
import 'training_week_page.dart';
import 'xc_design.dart';

const _weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

/// XC-ROLLE-1: wie Rad in die Woche kommt.
enum _Bike { off, trainer, outdoor }

/// «Ercolina · Rollski · Rolle» für die Einstellungsübersicht: Geräte, Rad
/// und, wenn abgeschaltet, harte Einheiten zu Fuß.
String equipmentSummary(CoachStore s, String athlete) {
  final has = s.equipment(athlete);
  final days = athleteAvailability(s, athlete).days.where((d) => !d.restDay);
  bool any(TrainingModality t) => days.any((d) => d.modalities.contains(t));
  final parts = [
    for (final e in Equipment.values)
      if (has.contains(e)) e.label,
    if (any(TrainingModality.bikeIndoor)) 'Rolle',
    if (any(TrainingModality.bikeOutdoor)) 'Rad draußen',
    if (s.classicPreferred(athlete)) 'viel klassisch',
    if (!s.hardOnFoot(athlete)) 'hart nicht zu Fuß',
  ];
  return parts.isEmpty ? 'Kein Gerät, kein Rad' : parts.join(' · ');
}

/// Wo [e] in [days] vorkommt: «Mo 45 min, Do 30 min als Zweiteinheit».
String? equipmentInPlan(Equipment e, List<CoachDay> days) {
  String day(CalendarDay d) =>
      _weekdays[DateTime(d.year, d.month, d.day).weekday - 1];
  final uses = [
    for (final d in days) ...[
      if (d.minutes > 0 &&
          e.modalities.contains(d.prescription?.modality) &&
          d.doneMinutes == null)
        '${day(d.day)} ${d.minutes} min',
      if (d.secondMinutes > 0 &&
          e.modalities.contains(d.second?.prescription?.modality))
        '${day(d.day)} ${d.secondMinutes} min als Zweiteinheit',
    ],
  ];
  return uses.isEmpty ? null : uses.join(', ');
}

class EquipmentPage extends StatefulWidget {
  const EquipmentPage({
    super.key,
    required this.store,
    required this.athlete,
    this.now,
  });

  final CoachStore store;
  final String athlete;
  final DateTime? now;

  @override
  State<EquipmentPage> createState() => _EquipmentPageState();
}

class _EquipmentPageState extends State<EquipmentPage> {
  CoachStore get s => widget.store;
  String get id => widget.athlete;

  @override
  Widget build(BuildContext context) {
    final has = s.equipment(id);
    final settings = s.equipmentSettings(id);
    final sessions = s.equipmentSessions(id, now: widget.now);
    final week = s.today.week(id, now: widget.now, days: 7);
    return XcSettingsPage(
      title: 'Sportarten & Geräte',
      intro:
          'Womit du trainieren kannst. Welche Sportart an welchem Tag geht, '
          'stellst du je Tag in der Trainingswoche ein.',
      children: [
        XcSection(
          title: 'Geräte',
          footer:
              'Ohne deine Angabe zählt die Historie: Was du in den letzten '
              '${Equipment.evidenceDays} Tagen genutzt hast, hast du.',
          children: [
            for (final e in Equipment.values)
              XcSwitchRow(
                key: ValueKey('equipment-${e.key}'),
                title: e.label,
                subtitle: [
                  e.purpose,
                  if (settings.explicit[e] == null && (sessions[e] ?? 0) > 0)
                    'Aus deiner Historie: an ${sessions[e]} Tagen genutzt.',
                ].join(' '),
                effect: !has.contains(e)
                    ? null
                    : switch (equipmentInPlan(e, week)) {
                        final uses? => 'Diese Woche im Plan: $uses',
                        null => _notPlanned(e),
                      },
                value: has.contains(e),
                onChanged: (on) {
                  s.setEquipment(id, e, on);
                  setState(() {});
                },
              ),
          ],
        ),
        // XC-SCHWELLE-1: without a lactate device the threshold test is the
        // 30-minute field test.
        XcSection(
          title: 'Diagnostik',
          footer:
              'Ohne deine Angabe zählt die Historie: eine Laktatprobe in den '
              'letzten ${Equipment.evidenceDays} Tagen.',
          children: [
            XcSwitchRow(
              key: const ValueKey('lactate-device'),
              title: 'Laktatmessgerät vorhanden',
              subtitle:
                  'Mit Gerät plant der Coach einen Stufentest mit Laktat; '
                  'ohne einen 30-Minuten-Schwellentest, der die Schwelle aus '
                  'dem Puls schätzt.',
              effect: s.lactateDevice(id, now: widget.now)
                  ? null
                  : 'Aus: Schwellentest ohne Laktat.',
              value: s.lactateDevice(id, now: widget.now),
              onChanged: (on) {
                s.setLactateDevice(id, on);
                setState(() {});
              },
            ),
          ],
        ),
        if (has.contains(Equipment.ercolina)) ...[_ercolinaDose(), _diagonal()],
        _snowMinimum(),
        _bikeSection(),
        XcSection(
          title: 'Technik und Belastung',
          children: [
            XcSwitchRow(
              key: const ValueKey('classic-preferred'),
              title: 'Viel klassisch laufen',
              subtitle: 'An Schneetagen öfter Klassisch als Skating.',
              value: s.classicPreferred(id),
              onChanged: (v) {
                s.setClassicPreferred(id, v);
                setState(() {});
              },
            ),
            // XC-LAUFHART-1: welche Sportart harte Einheiten trägt, gehört
            // zu den Sportarten, nicht zum Intensitätsmodell.
            XcSwitchRow(
              key: const ValueKey('model-hard-on-foot'),
              title: 'Harte Einheiten zu Fuß',
              subtitle:
                  'Skigang, Sprunggang und Lauf-Intervalle erst, wenn du drei '
                  'Wochen lang zweimal pro Woche 30 min gelaufen bist – '
                  'Sehnen passen sich langsamer an als das Herz (Nielsen et '
                  'al. 2014).',
              effect: s.hardOnFoot(id)
                  ? null
                  : 'Aus: harte Einheiten nur auf Ski, Rollski, Ercolina '
                        'oder Rad.',
              value: s.hardOnFoot(id),
              onChanged: (on) {
                s.setHardOnFoot(id, on);
                setState(() {});
              },
            ),
          ],
        ),
      ],
    );
  }

  /// XC-ROLLE-1/2 (Jan, 30.11.2026: «immer Rad im Plan, aber das ist ja
  /// eigentlich Rad-Rolle»): Rad draußen und Rad-Rolle sind Sportarten des
  /// Wochentags. Diese Wahl setzt sie an allen Trainingstagen auf einmal;
  /// einen einzelnen Tag ändert man in der Trainingswoche.
  Widget _bikeSection() {
    final availability = athleteAvailability(s, id);
    final training = [
      for (final d in availability.days)
        if (!d.restDay) d,
    ];
    List<String> on(TrainingModality t) => [
      for (final d in training)
        if (d.modalities.contains(t)) _weekdays[d.weekday - 1],
    ];
    final outdoor = on(TrainingModality.bikeOutdoor);
    final trainer = on(TrainingModality.bikeIndoor);
    final bike = outdoor.isEmpty && trainer.isEmpty
        ? _Bike.off
        : trainer.isEmpty && outdoor.length == training.length
        ? _Bike.outdoor
        : outdoor.isEmpty && trainer.length == training.length
        ? _Bike.trainer
        : null;
    void set(_Bike b) {
      saveAvailability(s, id, [
        for (final d in availability.days)
          d.restDay
              ? d
              : d.copyWith(
                  modalities: {...d.modalities}
                    ..remove(TrainingModality.bikeOutdoor)
                    ..remove(TrainingModality.bikeIndoor)
                    ..addAll(switch (b) {
                      _Bike.off => const <TrainingModality>{},
                      _Bike.trainer => {TrainingModality.bikeIndoor},
                      _Bike.outdoor => {TrainingModality.bikeOutdoor},
                    }),
                ),
      ]);
      setState(() {});
    }

    return XcSection(
      title: 'Rad',
      footer: switch (bike) {
        _Bike.off => 'Kein Rad im Plan, außer als letzte Wahl.',
        _Bike.trainer =>
          'Im Plan steht «Rolle», höchstens 90 min (änderbar unter Eigene '
              'Regeln).',
        _Bike.outdoor => 'Im Plan steht «Rad».',
        null =>
          'Je Tag gewählt: ${[if (trainer.isNotEmpty) 'Rolle ${trainer.join(', ')}', if (outdoor.isNotEmpty) 'draußen ${outdoor.join(', ')}'].join('; ')}.',
      },
      children: [
        Padding(
          padding: const EdgeInsets.all(Gap.m),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<_Bike>(
              key: const ValueKey('bike-mode'),
              showSelectedIcon: false,
              emptySelectionAllowed: true,
              segments: const [
                ButtonSegment(value: _Bike.off, label: Text('Kein Rad')),
                ButtonSegment(value: _Bike.trainer, label: Text('Rolle')),
                ButtonSegment(value: _Bike.outdoor, label: Text('Draußen')),
              ],
              selected: {?bike},
              onSelectionChanged: (v) {
                if (v.isNotEmpty) set(v.first);
              },
            ),
          ),
        ),
      ],
    );
  }

  /// XC-ERCOLINA-4: how long an Ercolina session may be. The coach
  /// recommends from the history; the athlete decides («ich kann mehr»).
  Widget _ercolinaDose() {
    final own = s.ercolinaMinutes(id);
    final coach = s.today.ercolinaRecommendationFor(id, now: widget.now);
    final value = own ?? coach.ceilingMinutes;
    void set(int? m) {
      s.setErcolinaMinutes(id, m);
      setState(() {});
    }

    return XcSection(
      title: 'Ercolina',
      footer: own == null
          ? coach.reason
          : 'Brennen Arme oder Schultern früh, geh einen Schritt zurück.',
      children: [
        XcStepperRow(
          valueKey: 'ercolina-minutes',
          title: 'Längste Einheit',
          subtitle: own == null
              ? 'Empfehlung des Coachs. Mit − oder + gilt dein Wert.'
              : 'Dein Wert. Der Coach empfiehlt ${coach.ceilingMinutes} min.',
          value: '$value min',
          onMinus: value <= 20 ? null : () => set(value - 5),
          onPlus: value >= 120 ? null : () => set(value + 5),
        ),
        if (own != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.xs),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('ercolina-minutes-coach'),
                onPressed: () => set(null),
                icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                label: Text(
                  'Wieder die Empfehlung (${coach.ceilingMinutes} min)',
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// XC-SEITE-1: what the strokes say about the two sides and how long a
  /// diagonal block is. The coach recommends, the athlete decides.
  Widget _diagonal() {
    final own = s.diagonalMinutes(id);
    final coach = s.today.diagonalProgression(id);
    final value = coach.blockMinutes;
    void set(int? m) {
      s.setDiagonalMinutes(id, m);
      setState(() {});
    }

    return XcSection(
      title: 'Diagonal-Armzug',
      footer:
          '${s.today.sideFinding(id).text} Keine Diagnose. Für den '
          'Diagonalzug gibt es keine belegten Normwerte; der Coach vergleicht '
          'dich mit dir selbst (Parkinson et al. 2021). Erst längere Blöcke, '
          'dann mehr Widerstand: Trainingspraxis.',
      children: [
        XcSwitchRow(
          key: const ValueKey('weak-side'),
          title: 'Schwächere Seite gezielt üben',
          subtitle:
              'Zeigt sich wiederholt ein Seitenunterschied, ist die erste '
              'lockere Ercolina-Einheit jeder Woche ein Diagonal-Armzug.',
          value: s.weakSide(id),
          onChanged: (on) {
            s.setWeakSide(id, on);
            setState(() {});
          },
        ),
        XcStepperRow(
          valueKey: 'diagonal-minutes',
          title: 'Länge eines Blocks',
          subtitle: own == null
              ? coach.reason
              : 'Dein Wert, höchstens so lang wie der Hauptteil der '
                    'Einheit. Der Coach empfiehlt '
                    '${coach.coachBlockMinutes} min.',
          value: '$value min',
          onMinus: value <= 2 ? null : () => set(value - 1),
          onPlus: value >= 20 ? null : () => set(value + 1),
        ),
        if (own != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.xs),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('diagonal-minutes-coach'),
                onPressed: () => set(null),
                icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                label: Text(
                  'Wieder die Empfehlung (${coach.coachBlockMinutes} min)',
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// XC-SKI-MIN: how long a session on snow is at least – as far as the
  /// trail is. The coach recommends from the ski history.
  Widget _snowMinimum() {
    final own = s.snowMinutes(id);
    final coach = s.today.snowMinimumRecommendation(id);
    final value = own ?? coach.minutes;
    void set(int? m) {
      s.setSnowMinutes(id, m);
      setState(() {});
    }

    return XcSection(
      title: 'Ski auf Schnee',
      footer: own == null
          ? coach.reason
          : 'Tage mit weniger Zeit bekommen eine andere Sportart.',
      children: [
        XcStepperRow(
          valueKey: 'snow-minutes',
          title: 'Kürzeste Skieinheit',
          subtitle: own == null
              ? 'Empfehlung des Coachs. Weit zur Loipe? Mit + mehr.'
              : 'Dein Wert. Der Coach empfiehlt ${coach.minutes} min.',
          value: '$value min',
          onMinus: value <= 45 ? null : () => set(value - 15),
          onPlus: value >= 150 ? null : () => set(value + 15),
        ),
        if (own != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(Gap.s, 0, Gap.s, Gap.xs),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey('snow-minutes-coach'),
                onPressed: () => set(null),
                icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                label: Text('Wieder die Empfehlung (${coach.minutes} min)'),
              ),
            ),
          ),
      ],
    );
  }

  String _notPlanned(Equipment e) => switch (e) {
    Equipment.ercolina =>
      'Diese Woche nicht im Plan (ab drei Trainingstagen, nicht im Taper).',
    Equipment.rollerSki => 'Diese Woche nicht im Plan: Schnee geht vor.',
  };
}
