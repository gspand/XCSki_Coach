/// XC-MODELL-1/2 · Intensitätsmodell: was der Coach vorschlägt und warum,
/// die Rampe zum Rennen, die Stopp-Regel, die eigene Wahl und die eigene
/// Verteilung in Leitplanken; dazu, was der Plan der nächsten Wochen
/// tatsächlich vorsieht.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/app/intensity_model.dart';
import 'package:xc_coach/app/planned_zones.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

/// «Pyramidal · diese Woche 86/12/2 %» für die Einstellungen.
String intensityModelSummary(CoachStore s, String athlete, CalendarDay today) {
  final m = s.today.intensityModel(athlete);
  final t = m.targetOn(today.weekStart);
  return '${m.kind.label}${m.custom != null ? ' (eigene Verteilung)' : ''} · '
      'Richtwert ${100 - t.mid - t.high}/${t.mid}/${t.high} %';
}

class IntensityModelPage extends StatefulWidget {
  const IntensityModelPage({
    super.key,
    required this.store,
    required this.athlete,
    this.today,
  });

  final CoachStore store;
  final String athlete;
  final CalendarDay? today;

  @override
  State<IntensityModelPage> createState() => _IntensityModelPageState();
}

class _IntensityModelPageState extends State<IntensityModelPage> {
  CoachStore get s => widget.store;
  String get id => widget.athlete;
  CalendarDay get today => widget.today ?? CalendarDay.ofLocal(DateTime.now());

  String _date(CalendarDay d) => '${d.day}.${d.month}.';

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final m = s.today.intensityModel(id);
    final choice = s.intensityChoice(id);
    final b = IntensityModel.bounds(m.weeklyMinutes);
    final now = m.targetOn(today.weekStart);
    final week = s.today.week(id, days: 14);
    // The volume the plan actually lays out in normal weeks (not the
    // budget): mean of the next build weeks of the season arc.
    final arc = s.today.seasonArc(id);
    final normal = [
      for (final w in arc.weeks)
        if (!w.prescription.deload &&
            !w.prescription.taper &&
            !w.monday.isBefore(today.weekStart) &&
            w.plannedMinutes > 0)
          w.plannedMinutes,
    ].take(4).toList();
    final plannedWeekly = normal.isEmpty
        ? m.weeklyMinutes
        : normal.reduce((a, b) => a + b) ~/ normal.length;
    final planned = <CalendarDay, ZoneMinutes>{};
    for (final d in week) {
      planned.update(
        d.day.weekStart,
        (z) => z + ZoneMinutes.ofDay(d),
        ifAbsent: () => ZoneMinutes.ofDay(d),
      );
    }
    void split(int mid, int high) {
      s.setIntensitySplit(
        id,
        IntensityModel.clampSplit(mid, high, m.weeklyMinutes),
      );
      setState(() {});
    }

    return XcSettingsPage(
      title: 'Intensitätsmodell',
      intro:
          'Wie sich deine Trainingszeit auf drei Bereiche verteilt: unter der '
          'ersten Schwelle (LT1), zwischen den Schwellen und über der zweiten '
          '(LT2). Der Coach schlägt das Modell aus deinen Daten vor, du '
          'entscheidest.',
      children: [
        XcSection(
          title: 'So machen wir es',
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.s),
              child: Text(
                m.reason,
                key: const ValueKey('model-reason'),
                style: XcType.body(c),
              ),
            ),
            if (m.cost != null)
              XcNote(m.cost!, warn: true, icon: Icons.info_outline),
          ],
        ),
        XcSection(
          title: 'Modell',
          children: [
            Wrap(
              spacing: Gap.s,
              children: [
                for (final ch in IntensityChoice.values)
                  ChoiceChip(
                    key: ValueKey('model-${ch.name}'),
                    label: Text(
                      ch == IntensityChoice.coach
                          ? 'Empfehlung (${m.recommended.label})'
                          : ch.label,
                    ),
                    selected: choice == ch,
                    onSelected: (_) {
                      s.setIntensityChoice(id, ch);
                      setState(() {});
                    },
                  ),
              ],
            ),
          ],
        ),
        XcSection(
          title: 'Rampe bis zum Rennen',
          footer:
              'Richtwerte für deine Wochen mit geplant etwa '
              '${(plannedWeekly / 60).toStringAsFixed(1).replaceAll('.', ',')} '
              'h, Anteil der Zeit unter LT1 / zwischen / über LT2. Mit weniger '
              'Stunden trägt die Woche etwas mehr Intensität. Die Rampe ist '
              'Trainingspraxis.',
          children: [
            for (final st in m.steps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${st.title} · ${_date(st.from)}'
                      '${st.to == null ? '' : '–${_date(st.to!)}'} · '
                      '${st.split}',
                      style: XcType.label(c),
                    ),
                    Text(st.week, style: XcType.small(c)),
                  ],
                ),
              ),
          ],
        ),
        XcSection(
          title: 'Eigene Verteilung',
          footer:
              'Du kannst die Verteilung in Leitplanken verschieben: über LT2 '
              '${b.highMin}–${b.highMax} % (je mehr Umfang, desto weniger), '
              'zwischen den Schwellen ${b.midMin}–${b.midMax} %, unter LT1 '
              'nie weniger als 75 %. Darüber hinaus bietet die App nichts an: '
              'Jede Minute über LT2 braucht Erholung, und der Taper bleibt, '
              'wie er ist. Weltklasse-Langläufer liegen bei 4–6 % über LT2 '
              'und 3–7 % dazwischen (Tønnessen et al. 2014).',
          children: [
            XcSwitchRow(
              key: const ValueKey('model-custom'),
              title: 'Eigene Verteilung',
              subtitle: m.custom == null
                  ? 'Aus: es gilt die Rampe des Modells.'
                  : 'An: ${100 - now.mid - now.high}/${now.mid}/${now.high} %.',
              value: m.custom != null,
              onChanged: (on) {
                s.setIntensitySplit(
                  id,
                  on ? (mid: now.mid, high: now.high) : null,
                );
                setState(() {});
              },
            ),
            if (m.custom != null) ...[
              XcStepperRow(
                valueKey: 'model-mid',
                title: 'Zwischen den Schwellen',
                value: '${now.mid} %',
                onMinus: now.mid <= b.midMin
                    ? null
                    : () => split(now.mid - 1, now.high),
                onPlus: now.mid >= b.midMax
                    ? null
                    : () => split(now.mid + 1, now.high),
              ),
              XcStepperRow(
                valueKey: 'model-high',
                title: 'Über LT2',
                value: '${now.high} %',
                onMinus: now.high <= b.highMin
                    ? null
                    : () => split(now.mid, now.high - 1),
                onPlus: now.high >= b.highMax
                    ? null
                    : () => split(now.mid, now.high + 1),
              ),
            ],
          ],
        ),
        XcSection(
          title: 'Geplant in den nächsten zwei Wochen',
          footer:
              'Geschätzt aus dem Aufbau der Einheiten. Deine Uhr misst die '
              'Herzfrequenz: Sie steigt in kurzen Intervallen verzögert (oben '
              'weniger), und lockeres Training im Gelände geht bergauf oft '
              'über LT1 (Mitte mehr).',
          children: [
            for (final e in planned.entries)
              if (e.value.total > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: Gap.xs),
                  child: Text(
                    'Woche ab ${_date(e.key)}: ${e.value.label} geplant, '
                    'Richtwert ${() {
                      final t = m.targetOn(e.key);
                      return '${100 - t.mid - t.high}/${t.mid}/${t.high} %';
                    }()}',
                    key: ValueKey('model-week-${e.key.key}'),
                    style: XcType.body(c),
                  ),
                ),
          ],
        ),
        XcSection(
          title: 'Harte Einheiten zu Fuß',
          footer:
              'Laufen belastet Knochen, Sehnen und Muskeln stoßartig; sie '
              'passen sich langsamer an als Herz und Kreislauf (Nielsen et '
              'al. 2014). Skigang, Sprunggang und Lauf-Intervalle plant der '
              'Coach erst, wenn du in jeder der drei Wochen davor an '
              'mindestens zwei Tagen 30 min oder mehr gelaufen bist. Bis '
              'dahin tragen Ski, Rollski, Ercolina oder Rolle die harten '
              'Einheiten. Die Schwelle ist Trainingspraxis.',
          children: [
            XcSwitchRow(
              key: const ValueKey('model-hard-on-foot'),
              title: 'Harte Einheiten zu Fuß erlauben',
              subtitle: s.hardOnFoot(id)
                  ? 'An: wenn dein Laufen der letzten Wochen es trägt.'
                  : 'Aus: harte Einheiten nur auf Ski, Rollski, Ercolina '
                        'oder Rolle.',
              value: s.hardOnFoot(id),
              onChanged: (on) {
                s.setHardOnFoot(id, on);
                setState(() {});
              },
            ),
          ],
        ),
        XcSection(
          title: 'Wann der Coach bremst',
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Gap.s),
              child: Text(m.stopRule, style: XcType.small(c)),
            ),
          ],
        ),
      ],
    );
  }
}
