/// «Urlaub & Ausnahmen» (XC-TAG-1): for single dates or a holiday the athlete
/// sets the time and the sports, e.g. skiing on a weekday during a holiday.
/// The coach plans these days like any other, within budget and limits.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';

import 'coach_store.dart';
import 'today_home.dart' show formatMinutes, weekdayOf;
import 'xc_design.dart';

const _sports = [
  (XcModality.skiSkating, 'Skating', Icons.downhill_skiing),
  (XcModality.skiClassic, 'Klassisch', Icons.downhill_skiing),
  (XcModality.ercolinaDoublePoling, 'Ercolina', Icons.fitness_center),
  (XcModality.cycling, 'Rad', Icons.directions_bike),
  (XcModality.running, 'Laufen', Icons.directions_run),
];

String _date(CalendarDay d) =>
    '${weekdayOf(d).substring(0, 2)} ${d.day}.${d.month}.';

/// One line: «Skating, Klassisch · 3 h».
String describeDayException(DayException e) {
  final names = [
    for (final (m, label, _) in _sports)
      if (e.modalities.contains(m)) label,
  ];
  return '${names.isEmpty ? 'wie geplant' : names.join(', ')} · ${formatMinutes(e.minutes)}'
      '${e.note.isEmpty ? '' : ' · ${e.note}'}';
}

/// Opens the editor for [from] (and following days); true when saved.
Future<bool> showDayException(
  BuildContext context, {
  required CoachStore store,
  required String athlete,
  required CalendarDay from,
  bool skiTrip = false,
}) async {
  final changed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 720),
    builder: (context) => _DayExceptionSheet(
      store: store,
      athlete: athlete,
      from: from,
      skiTrip: skiTrip,
    ),
  );
  return changed ?? false;
}

class _DayExceptionSheet extends StatefulWidget {
  const _DayExceptionSheet({
    required this.store,
    required this.athlete,
    required this.from,
    required this.skiTrip,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay from;
  final bool skiTrip;

  @override
  State<_DayExceptionSheet> createState() => _DayExceptionSheetState();
}

class _DayExceptionSheetState extends State<_DayExceptionSheet> {
  late final existing = widget.store.dayException(widget.athlete, widget.from);
  late CalendarDay from = widget.from;
  late int days = 1;
  late int minutes = existing?.minutes ?? (widget.skiTrip ? 150 : 120);
  late Set<XcModality> sports =
      existing?.modalities.toSet() ??
      (widget.skiTrip
          ? {XcModality.skiSkating, XcModality.skiClassic}
          : {XcModality.skiSkating, XcModality.skiClassic, XcModality.running});
  late String note = existing?.note ?? (widget.skiTrip ? 'Loipe' : 'Urlaub');

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final to = from.addDays(days - 1);
    final ski =
        sports.contains(XcModality.skiSkating) ||
        sports.contains(XcModality.skiClassic);
    Widget label(String s) => Padding(
      padding: const EdgeInsets.only(top: Gap.m, bottom: Gap.xs),
      child: Text(s.toUpperCase(), style: XcType.label(c)),
    );
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          Gap.l,
          0,
          Gap.l,
          Gap.l + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Urlaub & Ausnahmen',
              style: XcType.title(c).copyWith(fontSize: 26),
            ),
            const SizedBox(height: Gap.xs),
            Text(
              'Für diese Tage gilt deine Angabe statt der Wochenverfügbarkeit – '
              'z. B. Langlauf unter der Woche im Urlaub. Der Coach plant sie neu, '
              'Wochenbudget und Steigerungsgrenze gelten weiter.',
              style: XcType.small(c),
            ),
            label('Zeitraum'),
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.event, size: 17),
                  label: Text(
                    days == 1 ? _date(from) : '${_date(from)} – ${_date(to)}',
                  ),
                  onPressed: () async {
                    final start = DateTime(from.year, from.month, from.day);
                    final range = await showDateRangePicker(
                      context: context,
                      firstDate: DateTime.now().subtract(
                        const Duration(days: 1),
                      ),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                      initialDateRange: DateTimeRange(
                        start: start,
                        end: start.add(Duration(days: days - 1)),
                      ),
                    );
                    if (range == null) return;
                    setState(() {
                      from = CalendarDay.ofLocal(range.start);
                      days = range.end.difference(range.start).inDays + 1;
                    });
                  },
                ),
                for (final n in [1, 3, 7])
                  ChoiceChip(
                    label: Text(n == 1 ? '1 Tag' : '$n Tage'),
                    selected: days == n,
                    onSelected: (_) => setState(() => days = n),
                  ),
              ],
            ),
            label('Zeit pro Tag'),
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.xs,
              children: [
                for (final m in [60, 90, 120, 150, 180, 240])
                  ChoiceChip(
                    label: Text(formatMinutes(m)),
                    selected: minutes == m,
                    onSelected: (_) => setState(() => minutes = m),
                  ),
              ],
            ),
            label('Möglich an diesen Tagen'),
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.xs,
              children: [
                for (final (m, text, icon) in _sports)
                  FilterChip(
                    showCheckmark: false,
                    avatar: Icon(icon, size: 17),
                    label: Text(text),
                    selected: sports.contains(m),
                    onSelected: (v) =>
                        setState(() => v ? sports.add(m) : sports.remove(m)),
                  ),
              ],
            ),
            if (ski && minutes < 90) ...[
              const SizedBox(height: Gap.xs),
              Text(
                'Auf Schnee plant der Coach mindestens 90 min (XC-SKI-90) – '
                'mit ${formatMinutes(minutes)} wird es ein anderer Sport.',
                style: XcType.small(c).copyWith(color: c.warn),
              ),
            ],
            label('Notiz'),
            Wrap(
              spacing: Gap.s,
              children: [
                for (final n in [
                  'Urlaub',
                  'Loipe',
                  'Trainingslager',
                  'Dienstreise',
                ])
                  ChoiceChip(
                    label: Text(n),
                    selected: note == n,
                    onSelected: (_) => setState(() => note = n),
                  ),
              ],
            ),
            const SizedBox(height: Gap.l),
            Row(
              children: [
                if (existing != null)
                  TextButton.icon(
                    icon: const Icon(Icons.undo, size: 18),
                    label: Text(
                      days == 1 ? 'Ausnahme entfernen' : 'Ausnahmen entfernen',
                    ),
                    onPressed: () {
                      widget.store.setDayException(
                        widget.athlete,
                        from,
                        to,
                        null,
                      );
                      Navigator.pop(context, true);
                    },
                  ),
                const Spacer(),
                FilledButton.icon(
                  icon: const Icon(Icons.check, size: 18),
                  label: Text(
                    days == 1 ? 'Tag neu planen' : '$days Tage neu planen',
                  ),
                  onPressed: sports.isEmpty
                      ? null
                      : () {
                          widget.store.setDayException(
                            widget.athlete,
                            from,
                            to,
                            DayException(
                              minutes: minutes,
                              modalities: sports,
                              note: note,
                            ),
                          );
                          Navigator.pop(context, true);
                        },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Upcoming exceptions as removable chips plus the button to add one.
class DayExceptionBar extends StatelessWidget {
  const DayExceptionBar({
    super.key,
    required this.store,
    required this.athlete,
    required this.today,
    required this.onChanged,
  });
  final CoachStore store;
  final String athlete;
  final CalendarDay today;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final list = store.dayExceptions(athlete, today);
    return Wrap(
      spacing: Gap.s,
      runSpacing: Gap.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          icon: const Icon(Icons.beach_access_outlined, size: 17),
          label: const Text('Urlaub & Ausnahmen'),
          onPressed: () async {
            if (await showDayException(
              context,
              store: store,
              athlete: athlete,
              from: today,
            )) {
              onChanged();
            }
          },
        ),
        for (final (d, e) in list)
          InputChip(
            avatar: Icon(
              e.skiing ? Icons.downhill_skiing : Icons.event_available,
              size: 16,
              color: c.accent,
            ),
            label: Text('${_date(d)} ${describeDayException(e)}'),
            onPressed: () async {
              if (await showDayException(
                context,
                store: store,
                athlete: athlete,
                from: d,
              )) {
                onChanged();
              }
            },
            onDeleted: () {
              store.setDayException(athlete, d, d, null);
              onChanged();
            },
          ),
      ],
    );
  }
}
