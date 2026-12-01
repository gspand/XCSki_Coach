/// Einstellungen › Daten › Ohne Uhr trainiert (XC-OHNEUHR-1).
///
/// Eine Zeit ohne Aufzeichnung sähe sonst wie eine Pause aus. Eingetragen
/// zählt sie wie Training für die Steigerungsgrenze und den Wiedereinstieg.
/// Gehört zu den Daten (was war), nicht zur Trainingswoche (was kommt).
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:xc_coach/app/untracked_training.dart';
import 'package:xc_coach/domain/training_plan.dart';

import 'coach_store.dart';
import 'settings_kit.dart';

String _date(CalendarDay d) => '${d.day}.${d.month}.${d.year}';

/// «12.8.2026 – 20.10.2026 · 8 h pro Woche» für die Einstellungen.
String untrackedSummary(CoachStore s, String athlete) {
  final u = s.untracked(athlete);
  if (u == null) return 'Nichts eingetragen';
  return '${_date(u.from)} – ${_date(u.to)} · '
      '${hoursText(u.minutesPerWeek)} pro Woche';
}

class UntrackedPage extends StatefulWidget {
  const UntrackedPage({
    super.key,
    required this.store,
    required this.athlete,
    this.today,
  });

  final CoachStore store;
  final String athlete;
  final CalendarDay? today;

  @override
  State<UntrackedPage> createState() => _UntrackedPageState();
}

class _UntrackedPageState extends State<UntrackedPage> {
  CoachStore get s => widget.store;
  String get id => widget.athlete;
  CalendarDay get today => widget.today ?? CalendarDay.ofLocal(clock.now());

  void _set(UntrackedTraining? u) {
    s.setUntracked(id, u);
    setState(() {});
  }

  Future<void> _pick() async {
    final u = s.untracked(id);
    DateTime at(CalendarDay d) => DateTime(d.year, d.month, d.day);
    final last = at(today.addDays(-1));
    final range = await showDateRangePicker(
      context: context,
      firstDate: at(today.addDays(-365)),
      lastDate: last,
      initialDateRange: u == null
          ? null
          : DateTimeRange(
              start: at(u.from),
              end: at(u.to).isAfter(last) ? last : at(u.to),
            ),
      helpText: 'Ohne Uhr trainiert',
    );
    if (range == null) return;
    _set(
      UntrackedTraining(
        from: CalendarDay.ofLocal(range.start),
        to: CalendarDay.ofLocal(range.end),
        // A start value; the athlete sets his own below.
        minutesPerWeek: u?.minutesPerWeek ?? s.ownWeeklyMinutes(id) ?? 8 * 60,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final u = s.untracked(id);
    return XcSettingsPage(
      title: 'Ohne Uhr trainiert',
      intro:
          'Ohne Eintrag sieht eine Zeit ohne Aufzeichnung wie eine Pause aus, '
          'und der Coach plant einen vorsichtigen Wiedereinstieg. Eingetragen '
          'zählt sie wie Training.',
      children: [
        XcSection(
          footer: u == null
              ? null
              : 'Verteilt auf sechs Tage pro Woche; die Sportart bleibt offen.',
          children: [
            XcSettingTile(
              key: const ValueKey('untracked-period'),
              icon: Icons.watch_off_outlined,
              title: u == null ? 'Zeitraum eintragen' : 'Zeitraum',
              value: u == null
                  ? 'Keiner'
                  : '${_date(u.from)} – ${_date(u.to)}',
              onTap: _pick,
            ),
            if (u != null) ...[
              XcStepperRow(
                title: 'Stunden pro Woche',
                value: hoursText(u.minutesPerWeek),
                valueKey: 'untracked-hours',
                onMinus: u.minutesPerWeek <= 60
                    ? null
                    : () => _set(
                        UntrackedTraining(
                          from: u.from,
                          to: u.to,
                          minutesPerWeek: u.minutesPerWeek - 60,
                        ),
                      ),
                onPlus: u.minutesPerWeek >= 25 * 60
                    ? null
                    : () => _set(
                        UntrackedTraining(
                          from: u.from,
                          to: u.to,
                          minutesPerWeek: u.minutesPerWeek + 60,
                        ),
                      ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const ValueKey('untracked-remove'),
                  onPressed: () => _set(null),
                  child: const Text('Zeitraum entfernen'),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}
