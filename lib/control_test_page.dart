/// XC-KONTROLLE-1 · Kontrolltest: Protokoll, Werte eintragen, die Reihe
/// neben dem Training davor.
///
/// Ehrlich über das, was die Reihe kann: Sie zeigt, ob dieselbe Last
/// leichter geworden ist. Welche Trainingsart das bewirkt hat, sagt sie
/// nicht – dafür sind es zu wenige Punkte mit zu vielen Einflüssen.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xc_coach/app/control_test.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'settings_kit.dart';
import 'xc_design.dart';

/// XC-KONTROLLE-2: der Trend der Reihe mit den Erholungswerten und dem
/// Training der App; null: kein Hinweis.
ControlTestTrend? controlTestTrend(CoachStore s, String athlete) =>
    ControlTestTrend.of(
      s.controlTests(athlete),
      recoveryOn: (d) => s.today.recoveryOf?.call(athlete, d)?.status,
      trainingBefore: (d) => s.today.controlTestBlock(athlete, d).minutes,
    );

/// «3 Tests · zuletzt 12.12.» für die Einstellungen.
String controlTestSummary(CoachStore s, String athlete) {
  final setup = s.controlTestSetup(athlete);
  final all = s.controlTests(athlete);
  if (!setup.enabled) return 'Aus';
  final where = '${setup.device.label} ${setup.watts.join('/')} W';
  if (all.isEmpty) return 'Alle zwei Wochen · $where · noch kein Wert';
  final last = all.last.day;
  if (controlTestTrend(s, athlete) != null) {
    return 'Zweimal höher · Vorschlag ansehen';
  }
  return '${all.length} ${all.length == 1 ? 'Test' : 'Tests'} · zuletzt '
      '${last.day}.${last.month}. · $where';
}

/// What a change of the last step's heart rate means, in one sentence.
String controlTestReading(int deltaBpm) {
  if (deltaBpm.abs() < ControlTest.noiseBpm) {
    return 'Im Messrauschen (unter ${ControlTest.noiseBpm} Schlägen): '
        'unverändert.';
  }
  if (deltaBpm < 0) {
    return 'Niedriger: dieselbe Last kostet weniger Puls. Meist bessere '
        'Ausdauer; zusammen mit Müdigkeit und niedriger HRV kann es auch '
        'Ermüdung sein (Buchheit 2014).';
  }
  return 'Höher: Ermüdung, Hitze, Infekt, wenig Schlaf oder Formverlust. '
      'Ein Wert allein entscheidet nichts; der nächste Test zeigt, ob es '
      'bleibt.';
}

class ControlTestPage extends StatefulWidget {
  const ControlTestPage({
    super.key,
    required this.store,
    required this.athlete,
    this.today,
  });

  final CoachStore store;
  final String athlete;
  final CalendarDay? today;

  @override
  State<ControlTestPage> createState() => _ControlTestPageState();
}

class _ControlTestPageState extends State<ControlTestPage> {
  CoachStore get s => widget.store;
  String get id => widget.athlete;
  CalendarDay get today => widget.today ?? CalendarDay.ofLocal(clock.now());

  final _hr = [
    TextEditingController(),
    TextEditingController(),
    TextEditingController(),
  ];
  final _lactate = TextEditingController();
  late CalendarDay _day = today;

  @override
  void dispose() {
    for (final c in [..._hr, _lactate]) {
      c.dispose();
    }
    super.dispose();
  }

  void _setup(ControlTestSetup v) {
    s.setControlTestSetup(id, v);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final setup = s.controlTestSetup(id);
    final all = s.controlTests(id);
    final protocol = ControlTest.prescription(setup, minutes: 45);
    return XcSettingsPage(
      title: 'Kontrolltest',
      intro:
          'Alle zwei Wochen drei feste, lockere Stufen auf demselben Gerät. '
          'Sinkt dein Puls bei gleicher Leistung, ist die Ausdauer besser '
          'geworden (Lamberts et al. 2011; Buchheit 2014).',
      children: [
        XcSection(
          title: 'Einstellung',
          footer:
              'Gerät und Watt einmal festlegen, dann nicht mehr ändern: nur '
              'dieselbe Last ist vergleichbar. Alle Stufen in Zone 1.',
          children: [
            XcSwitchRow(
              key: const ValueKey('control-enabled'),
              title: 'Im Plan alle zwei Wochen',
              value: setup.enabled,
              onChanged: (on) => _setup(setup.copyWith(enabled: on)),
            ),
            Padding(
              padding: const EdgeInsets.all(Gap.m),
              child: Wrap(
                spacing: Gap.s,
                children: [
                  for (final d in ControlTestDevice.values)
                    ChoiceChip(
                      key: ValueKey('control-device-${d.name}'),
                      label: Text(d.label),
                      selected: setup.device == d,
                      onSelected: (_) => _setup(setup.copyWith(device: d)),
                    ),
                ],
              ),
            ),
            for (var i = 0; i < 3; i++)
              XcStepperRow(
                valueKey: 'control-watt-$i',
                title: 'Stufe ${i + 1}',
                value: '${setup.watts[i]} W',
                onMinus: setup.watts[i] <= 40
                    ? null
                    : () => _setup(
                        setup.copyWith(
                          watts: [
                            for (var k = 0; k < 3; k++)
                              k == i ? setup.watts[k] - 10 : setup.watts[k],
                          ],
                        ),
                      ),
                onPlus: () => _setup(
                  setup.copyWith(
                    watts: [
                      for (var k = 0; k < 3; k++)
                        k == i ? setup.watts[k] + 10 : setup.watts[k],
                    ],
                  ),
                ),
              ),
          ],
        ),
        XcSection(
          title: 'So läuft der Test',
          children: [
            XcText(
              protocol.testProtocol ?? '',
              small: true,
              textKey: const ValueKey('control-protocol'),
            ),
          ],
        ),
        XcSection(
          title: 'Werte eintragen',
          footer: 'Puls: Mittel der letzten zwei Minuten jeder Stufe.',
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.s, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Tag: ${_day.day}.${_day.month}.${_day.year}',
                      style: XcType.body(c),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('control-day'),
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: DateTime(_day.year, _day.month, _day.day),
                        firstDate: DateTime(today.year - 2),
                        lastDate: DateTime(today.year, today.month, today.day),
                      );
                      if (picked != null) {
                        setState(() => _day = CalendarDay.ofLocal(picked));
                      }
                    },
                    child: const Text('Ändern'),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(Gap.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      for (var i = 0; i < 3; i++) ...[
                        if (i > 0) const SizedBox(width: Gap.s),
                        Expanded(
                          child: TextField(
                            key: ValueKey('control-hr-$i'),
                            controller: _hr[i],
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                            ],
                            decoration: InputDecoration(
                              labelText: '${setup.watts[i]} W',
                              suffixText: 'bpm',
                            ),
                            onChanged: (_) => setState(() {}),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: Gap.s),
                  TextField(
                    key: const ValueKey('control-lactate'),
                    controller: _lactate,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Laktat nach Stufe 3 (optional)',
                      suffixText: 'mmol/l',
                    ),
                  ),
                  const SizedBox(height: Gap.m),
                  FilledButton(
                    key: const ValueKey('control-save'),
                    onPressed: _valid() ? () => _save(setup) : null,
                    child: const Text('Speichern'),
                  ),
                ],
              ),
            ),
          ],
        ),
        XcSection(
          title: 'Verlauf',
          footer:
              'Die Reihe zeigt, ob dieselbe Last leichter geworden ist – nicht, '
              'welches Training das bewirkt hat. Unter '
              '${ControlTest.noiseBpm} Schlägen ist es Messrauschen '
              '(Buchheit 2014). Neben jedem Test steht das Training der 14 '
              'Tage davor. Die Leistung bei gleichem Puls geht in die '
              'Rennprognose ein; die Pulszonen bleiben, weil sich der Puls an '
              'den Schwellen mit dem Training kaum verschiebt (Faude et al. '
              '2009).',
          children: [
            if (all.isEmpty)
              const XcText('Noch kein Test eingetragen.', small: true)
            else ...[
              if (ControlTestForm.of(
                    all,
                    recoveryOn: (d) => s.today.recoveryOf?.call(id, d)?.status,
                  )
                  case final f?)
                Padding(
                  key: const ValueKey('control-form'),
                  padding: const EdgeInsets.only(bottom: Gap.s),
                  child: XcText(
                    'Form: ${f.note}. Das zählt in der Rennprognose.',
                    small: true,
                  ),
                ),
              if (controlTestTrend(s, id) case final t?)
                Container(
                  key: const ValueKey('control-trend'),
                  margin: const EdgeInsets.only(bottom: Gap.s),
                  padding: const EdgeInsets.all(Gap.s),
                  decoration: BoxDecoration(
                    border: Border.all(color: c.warn),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(t.title, style: XcType.label(c)),
                      const SizedBox(height: 4),
                      Text(t.proposal, style: XcType.small(c)),
                      const SizedBox(height: 4),
                      Text(
                        'Ein Vorschlag, du entscheidest. Zwei Werte über dem '
                        'Messrauschen bei normaler Erholung; bei belasteten '
                        'Werten erklärt die Ermüdung den Puls.',
                        style: XcType.small(c),
                      ),
                    ],
                  ),
                ),
              if (all.length >= 2)
                Padding(
                  padding: const EdgeInsets.all(Gap.m),
                  child: SizedBox(
                    height: 120,
                    child: CustomPaint(
                      key: const ValueKey('control-chart'),
                      painter: _SeriesPainter(all, c),
                      size: Size.infinite,
                    ),
                  ),
                ),
              for (final (i, r) in all.indexed.toList().reversed)
                _resultRow(c, r, i == 0 ? null : _previousComparable(all, i)),
            ],
          ],
        ),
      ],
    );
  }

  ControlTestResult? _previousComparable(List<ControlTestResult> all, int i) {
    for (var k = i - 1; k >= 0; k--) {
      if (all[k].comparableTo(all[i])) return all[k];
    }
    return null;
  }

  Widget _resultRow(XcColors c, ControlTestResult r, ControlTestResult? prev) {
    final block = s.today.controlTestBlock(id, r.day);
    final h = (block.minutes / 60).toStringAsFixed(1).replaceAll('.', ',');
    final ski = block.minutes == 0
        ? 0
        : (100 * block.skiMinutes / block.minutes).round();
    final delta = prev == null ? null : r.heartRates[2] - prev.heartRates[2];
    return Padding(
      key: ValueKey('control-result-${r.day.key}'),
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s, Gap.s, Gap.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${r.day.day}.${r.day.month}.${r.day.year} · '
                  '${r.device.label} ${r.watts.join('/')} W',
                  style: XcType.label(c),
                ),
              ),
              IconButton(
                tooltip: 'Löschen',
                icon: const Icon(Icons.delete_outline, size: 18),
                onPressed: () {
                  s.deleteControlTest(id, r.day);
                  setState(() {});
                },
              ),
            ],
          ),
          Text(
            'Puls ${r.heartRates.join(' / ')} bpm'
            '${r.lactate == null ? '' : ' · Laktat ${r.lactate!.toStringAsFixed(1).replaceAll('.', ',')} mmol/L'}'
            '${delta == null ? '' : ' · Stufe 3 ${delta > 0 ? '+' : ''}$delta bpm'}',
            style: XcType.number(c),
          ),
          if (delta != null)
            Text(controlTestReading(delta), style: XcType.small(c)),
          if (prev == null && r != s.controlTests(id).first)
            Text(
              'Andere Stufen oder anderes Gerät als vorher: eine neue Reihe.',
              style: XcType.small(c),
            ),
          Text(
            '14 Tage davor: $h h in ${block.sessions} Einheiten, '
            '${block.intenseDays} Tage mit intensivem Reiz, $ski % auf Ski '
            'oder Ercolina.',
            key: ValueKey('control-block-${r.day.key}'),
            style: XcType.small(c),
          ),
        ],
      ),
    );
  }

  bool _valid() => _hr.every((c) {
    final v = int.tryParse(c.text);
    return v != null && v >= 60 && v <= 220;
  });

  void _save(ControlTestSetup setup) {
    s.saveControlTest(
      id,
      ControlTestResult(
        day: _day,
        device: setup.device,
        watts: setup.watts,
        heartRates: [for (final c in _hr) int.parse(c.text)],
        lactate: double.tryParse(_lactate.text.replaceAll(',', '.')),
      ),
    );
    for (final c in [..._hr, _lactate]) {
      c.clear();
    }
    setState(() {});
  }
}

/// Puls der Stufen 2 und 3 über die Zeit; nur vergleichbare Tests der
/// neuesten Reihe.
class _SeriesPainter extends CustomPainter {
  _SeriesPainter(List<ControlTestResult> all, this.c)
    : series = [
        for (final r in all)
          if (r.comparableTo(all.last)) r,
      ];

  final List<ControlTestResult> series;
  final XcColors c;

  @override
  void paint(Canvas canvas, Size size) {
    if (series.length < 2) return;
    final values = [
      for (final r in series) ...[r.heartRates[1], r.heartRates[2]],
    ];
    final lo = values.reduce((a, b) => a < b ? a : b) - 3;
    final hi = values.reduce((a, b) => a > b ? a : b) + 3;
    final first = series.first.day;
    final span = first.daysUntil(series.last.day).clamp(1, 1 << 20);
    Offset at(ControlTestResult r, int hr) => Offset(
      size.width * first.daysUntil(r.day) / span,
      size.height * (1 - (hr - lo) / (hi - lo)),
    );
    for (final (step, color) in [(1, c.muted), (2, c.heartRate)]) {
      final paint = Paint()
        ..color = color
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      final path = Path();
      for (final (i, r) in series.indexed) {
        final p = at(r, r.heartRates[step]);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
        canvas.drawCircle(p, 3, Paint()..color = color);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_SeriesPainter old) => true;
}
