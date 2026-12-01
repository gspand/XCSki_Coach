/// XC-MODELL-1/2 · Intensitätsmodell: was der Coach vorschlägt und warum,
/// die Rampe zum Rennen, die Stopp-Regel, die eigene Wahl und die eigene
/// Verteilung in Leitplanken; dazu, was der Plan der nächsten Wochen
/// tatsächlich vorsieht.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:xc_coach/app/intensity_model.dart';
import 'package:xc_coach/app/planned_zones.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

/// «Pyramidal (Empfehlung) · diese Woche Zone 1/2/3: 83/14/3 %».
String intensityModelSummary(CoachStore s, String athlete, CalendarDay today) {
  final m = s.today.intensityModel(athlete);
  final t = m.targetOn(today.weekStart);
  return [
    '${m.kind.label}'
        '${s.intensityChoice(athlete) == IntensityChoice.coach ? ' (Empfehlung)' : ''}',
    if (m.custom != null) 'eigene Verteilung',
    'diese Woche ${_split(t.mid, t.high)}',
  ].join(' · ');
}

/// Eine Verteilung in den drei Zonen, wie die Einheit sie nennt.
String _split(int mid, int high) =>
    'Zone 1/2/3: ${100 - mid - high}/$mid/$high %';

/// Eine Zeile «Titel … Wert» mit kleinem Text darunter.
class _Line extends StatelessWidget {
  const _Line(this.title, this.value, {super.key, this.note});
  final String title, value;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, 10, Gap.m, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: XcType.body(c).copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: Gap.s),
              Text(value, style: XcType.number(c).copyWith(fontSize: 15)),
            ],
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(note!, style: XcType.small(c)),
            ),
        ],
      ),
    );
  }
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
  CalendarDay get today => widget.today ?? CalendarDay.ofLocal(clock.now());

  String _date(CalendarDay d) => '${d.day}.${d.month}.';

  @override
  Widget build(BuildContext context) {
    final m = s.today.intensityModel(id);
    final choice = s.intensityChoice(id);
    final b = IntensityModel.bounds(m.weeklyMinutes);
    final now = m.targetOn(today.weekStart);
    final week = s.today.week(id, days: 14);
    final measured = s.today.measuredIntensity(id, today);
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

    void choose(IntensityChoice ch) {
      s.setIntensityChoice(id, ch);
      setState(() {});
    }

    String subtitle(IntensityKind k) => switch (k) {
      IntensityKind.pyramidal =>
        'Viel Zone 1, mehr Zone 2 als Zone 3: Schwelle und Renntempo.',
      IntensityKind.polarised =>
        'Viel Zone 1, kaum Zone 2, zwei harte Intervalltage.',
      IntensityKind.sessions =>
        'Wenige Tage: eine harte Einheit pro Woche, dazu die lange.',
    };

    return XcSettingsPage(
      title: 'Intensitätsmodell',
      intro:
          'Wie sich deine Zeit auf drei Pulszonen verteilt: Zone 1 unter der '
          'ersten Schwelle (LT1), Zone 2 dazwischen, Zone 3 über der zweiten '
          '(LT2) – dieselben Zonen wie in jeder Einheit.',
      children: [
        XcSection(
          title: 'Modell',
          children: [
            XcChoiceRow(
              key: const ValueKey('model-coach'),
              title: 'Empfehlung des Coachs',
              subtitle:
                  'Zurzeit ${m.recommended.label.toLowerCase()}. Passt sich '
                  'deinen Daten an.',
              selected: choice == IntensityChoice.coach,
              onTap: () => choose(IntensityChoice.coach),
            ),
            XcChoiceRow(
              key: const ValueKey('model-pyramidal'),
              title: 'Pyramidal',
              subtitle: subtitle(IntensityKind.pyramidal),
              badge: m.recommended == IntensityKind.pyramidal
                  ? 'empfohlen'
                  : null,
              selected: choice == IntensityChoice.pyramidal,
              onTap: () => choose(IntensityChoice.pyramidal),
            ),
            XcChoiceRow(
              key: const ValueKey('model-polarised'),
              title: 'Polarisiert',
              subtitle: subtitle(IntensityKind.polarised),
              badge: m.recommended == IntensityKind.polarised
                  ? 'empfohlen'
                  : null,
              selected: choice == IntensityChoice.polarised,
              onTap: () => choose(IntensityChoice.polarised),
            ),
          ],
        ),
        XcSection(
          title: 'Warum',
          children: [
            XcText(
              m.reason,
              small: true,
              textKey: const ValueKey('model-reason'),
            ),
            if (m.cost != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.m),
                child: XcNote(m.cost!, warn: true, icon: Icons.info_outline),
              ),
          ],
        ),
        XcSection(
          title: 'Rampe bis zum Rennen',
          footer:
              'Richtwerte für Wochen mit geplant etwa '
              '${hoursText(plannedWeekly)} (Trainingspraxis). Mit weniger '
              'Stunden trägt die Woche etwas mehr Intensität.',
          children: [
            for (final st in m.steps)
              _Line(
                '${st.title} · ${_date(st.from)}'
                    '${st.to == null ? '' : '–${_date(st.to!)}'}',
                '${100 - st.mid - st.high}/${st.mid}/${st.high} %',
                note: st.week,
              ),
          ],
        ),
        XcSection(
          title: 'Eigene Verteilung',
          footer:
              'Möglich: Zone 3 ${b.highMin}–${b.highMax} %, Zone 2 '
              '${b.midMin}–${b.midMax} %, Zone 1 mindestens 75 %. '
              'Weltklasse-Langläufer: 4–6 % Zone 3, 3–7 % Zone 2 '
              '(Tønnessen et al. 2014). Der Taper bleibt, wie er ist.',
          children: [
            XcSwitchRow(
              key: const ValueKey('model-custom'),
              title: 'Eigene Verteilung',
              subtitle: m.custom == null
                  ? 'Aus: es gilt die Rampe.'
                  : 'An: ${_split(now.mid, now.high)}.',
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
                title: 'Zone 2',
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
                title: 'Zone 3',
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
          title: 'Gemessen, letzte vier Wochen',
          footer:
              'Pulszeit unter LT1, zwischen LT1 und LT2 und über LT2 aus deinen '
              'Aufzeichnungen, mit deinen eigenen Schwellen, sonst 82/87 % '
              'der HFmax. Der Puls zeigt in kurzen Intervallen weniger Zone 3, '
              'im Gelände mehr Zone 2 (Seiler 2010).',
          children: [
            if (measured == null)
              const XcText(
                'Noch zu wenig aufgezeichnet: Der Vergleich braucht zehn '
                'Stunden in vier Wochen.',
                small: true,
              )
            else ...[
              _Line(
                key: const ValueKey('model-measured'),
                'Gemessen',
                'Zone 1/2/3: ${measured.lowPercent}/${measured.midPercent}/'
                    '${measured.highPercent} %',
                note:
                    'Richtwert ${_split(measured.targetMid, measured.targetHigh)} · '
                    '${hoursText(measured.minutes)} aufgezeichnet'
                    '${measured.rough ? ' · grob: meist nur Durchschnittspuls' : ''}',
              ),
              XcText(
                measured.action ??
                    'Passt zum Richtwert: Der Plan bleibt, wie er ist.',
                small: true,
                textKey: const ValueKey('model-measured-action'),
              ),
            ],
          ],
        ),
        XcSection(
          title: 'Im Plan, nächste zwei Wochen',
          footer:
              'Geschätzt aus den Einheiten. Der Puls auf der Uhr zeigt in '
              'kurzen Intervallen etwas weniger Zone 3, im Gelände mehr '
              'Zone 2.',
          children: [
            for (final e in planned.entries)
              if (e.value.total > 0)
                _Line(
                  key: ValueKey('model-week-${e.key.key}'),
                  'Woche ab ${_date(e.key)}',
                  e.value.label,
                  note: () {
                    final t = m.targetOn(e.key);
                    return 'Richtwert ${100 - t.mid - t.high}/${t.mid}/${t.high} %';
                  }(),
                ),
          ],
        ),
        XcSection(
          title: 'Wann der Coach bremst',
          children: [XcText(m.stopRule, small: true)],
        ),
      ],
    );
  }
}
