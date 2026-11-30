/// Einstellungen › Trainingsgeräte (XC-GERAET-1): Ercolina, Rollski und
/// Rad-Rolle für die ganze Woche, mit dem, was der Plan diese Woche daraus
/// macht.
///
/// Jan, 30.11.2026: «warum keine Ercolina-Einheiten? wo sind die mir zur
/// Verfügung stehenden Trainingsgeräte?» – die Geräte standen nur als
/// Sportart je Wochentag, und eine frische Installation vergaß sie.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/canonical_today.dart';
import 'package:xc_coach/app/training_equipment.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'settings_kit.dart';

const _weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

/// «Ercolina · Rad-Rolle» für die Einstellungsübersicht.
String equipmentSummary(CoachStore s, String athlete) {
  final has = s.equipment(athlete);
  if (has.isEmpty) return 'Keine Geräte – Laufen, Rad und Ski';
  return [
    for (final e in Equipment.values)
      if (has.contains(e)) e.label,
  ].join(' · ');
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
      title: 'Trainingsgeräte',
      intro:
          'Was du zum Trainieren hast. Ein Gerät gilt für jeden '
          'Trainingstag deiner Woche; der Coach plant es ein, wo es passt. Rad '
          'draußen und Rad-Rolle wählst du je Tag in der Trainingswoche.',
      children: [
        XcSection(
          footer:
              'Ohne eigene Angabe zählt deine Historie: Wer in den letzten '
              '${Equipment.evidenceDays} Tagen auf einem Gerät trainiert hat, '
              'hat es. Laufen, Rad draußen, Rad-Rolle und Ski stehen in der '
              'Trainingswoche je Wochentag.',
          children: [
            for (final e in Equipment.values)
              XcSwitchRow(
                key: ValueKey('equipment-${e.key}'),
                title: e.label,
                subtitle: [
                  e.purpose,
                  if (settings.explicit[e] == null && (sessions[e] ?? 0) > 0)
                    'Aus deiner Historie: an ${sessions[e]} Tagen genutzt '
                        '(letzte ${Equipment.evidenceDays} Tage).',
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
        if (has.contains(Equipment.ercolina)) _ercolinaDose(),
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
      title: 'Ercolina-Dauer',
      footer: own == null
          ? 'Der Coach bestimmt: ${coach.reason} Kannst du mehr, stell es '
                'hier ein; Intervalle zählen nur ihre Belastung, Ein- und '
                'Ausrollen nicht.'
          : 'Deine Angabe gilt. Aus deiner Historie empfiehlt der Coach '
                '${coach.ceilingMinutes} min. Achte auf saubere Technik; '
                'brennen Arme oder Schultern früh, geh einen Schritt zurück.',
      children: [
        XcStepperRow(
          valueKey: 'ercolina-minutes',
          title: own == null ? 'Coach bestimmt' : 'Deine Ercolina-Dauer',
          subtitle: 'Längste Ercolina-Einheit im Plan',
          value: '$value min',
          onMinus: value <= 20 ? null : () => set(value - 5),
          onPlus: value >= 120 ? null : () => set(value + 5),
        ),
        if (own != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: TextButton(
              key: const ValueKey('ercolina-minutes-coach'),
              onPressed: () => set(null),
              child: const Text('Wieder der Coach'),
            ),
          ),
      ],
    );
  }

  String _notPlanned(Equipment e) => switch (e) {
    Equipment.ercolina =>
      'Diese Woche nicht im Plan: Die Ercolina kommt ein- bis dreimal pro '
          'Woche, je nachdem wie oft du sie zuletzt gefahren bist und wie oft '
          'du auf Schnee bist, ab drei Trainingstagen und nicht im Taper.',
    Equipment.rollerSki =>
      'Diese Woche nicht im Plan: Schnee geht vor, und Rollski steht dort, '
          'wo die Zeit für eine spezifische Einheit reicht.',
  };
}
