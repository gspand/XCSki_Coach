/// «Urlaub & Zeiträume» (XC-URLAUB-1): one entry with start and end for a
/// holiday, a training camp, a trip or a ski day during the week. The athlete
/// says what is possible in that time (Trainingsblock, Form halten, Pause);
/// the coach recommends one from the time per day and plans the days as one
/// block, also across a week boundary.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:xc_coach/ui/sheet.dart';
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

/// «22.12.–28.12.» or «Di 1.12.» for one day.
String spanDates(PlanSpan s) => s.days == 1
    ? _date(s.from)
    : '${s.from.day}.${s.from.month}.–${s.to.day}.${s.to.month}.';

/// One line: «Urlaub 22.12.–28.12. · Trainingsblock · 3 h/Tag».
String describeSpan(PlanSpan s) {
  final names = [
    for (final (m, label, _) in _sports)
      if (s.modalities.contains(m)) label,
  ];
  return [
    '${s.note.isEmpty ? 'Urlaub' : s.note} ${spanDates(s)}',
    s.kind.label,
    if (s.kind != SpanKind.pause) '${formatMinutes(s.minutes)}/Tag',
    if (s.kind != SpanKind.pause && names.isNotEmpty) names.join(', '),
  ].join(' · ');
}

/// The label of [day] inside its period, for the plan: «Urlaub · Tag 2/7».
String spanDayLabel(PlanSpan s, CalendarDay day) =>
    '${s.note.isEmpty ? 'Urlaub' : s.note} · ${s.kind.label}'
    '${s.days > 1 ? ' · Tag ${s.dayIndex(day) + 1}/${s.days}' : ''}';

/// Opens the editor for the period around [from] (a new one starts there);
/// true when saved or removed.
Future<bool> showDayException(
  BuildContext context, {
  required CoachStore store,
  required String athlete,
  required CalendarDay from,
  bool skiTrip = false,
}) async {
  final changed = await showXcSheet<bool>(
    context: context,
    maxWidth: 720,
    builder: (context) => _SpanSheet(
      store: store,
      athlete: athlete,
      from: from,
      skiTrip: skiTrip,
    ),
  );
  return changed ?? false;
}

class _SpanSheet extends StatefulWidget {
  const _SpanSheet({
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
  State<_SpanSheet> createState() => _SpanSheetState();
}

class _SpanSheetState extends State<_SpanSheet> {
  late final existing = widget.store.spanOn(widget.athlete, widget.from);
  late final snowMinimum = widget.store.today.snowMinimumOf(widget.athlete);
  late CalendarDay from = existing?.from ?? widget.from;
  late int days = existing?.days ?? (widget.skiTrip ? 1 : 7);
  late int minutes = existing?.minutes ?? (widget.skiTrip ? 150 : 120);
  late Set<XcModality> sports =
      existing?.modalities.toSet() ??
      (widget.skiTrip
          ? {XcModality.skiSkating, XcModality.skiClassic}
          : {XcModality.skiSkating, XcModality.skiClassic, XcModality.running});
  late String note = existing?.note ?? (widget.skiTrip ? 'Skitag' : 'Urlaub');
  late bool full = existing?.full ?? false;

  /// The athlete picked the kind; until then it follows the recommendation.
  late SpanKind? picked = existing?.kind;

  /// The usual training day: the weekly volume over seven days.
  late final int usualDay =
      ((widget.store.weeklyVolume(widget.athlete).minutes ?? 420) / 7).round();

  SpanKind get recommended => PlanSpan.recommendedKind(minutes, usualDay);
  SpanKind get kind => picked ?? recommended;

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
    final pause = kind == SpanKind.pause;
    return SafeArea(
      top: false,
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
              'Urlaub & Zeiträume',
              style: XcType.title(c).copyWith(fontSize: 26),
            ),
            const SizedBox(height: Gap.xs),
            Text(
              'Trag den ganzen Zeitraum ein. Der Coach plant die Tage als '
              'zusammenhängenden Block, auch über das Wochenende hinaus.',
              style: XcType.small(c),
            ),
            label('Zeitraum'),
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const Key('span-dates'),
                  icon: const Icon(Icons.event, size: 17),
                  label: Text(
                    days == 1
                        ? _date(from)
                        : '${_date(from)} – ${_date(to)} · $days Tage',
                  ),
                  onPressed: () async {
                    final start = DateTime(from.year, from.month, from.day);
                    final now = clock.now();
                    final first = DateTime(now.year, now.month, now.day - 1);
                    final range = await showDateRangePicker(
                      context: context,
                      firstDate: start.isBefore(first) ? start : first,
                      lastDate: now.add(const Duration(days: 365)),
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
                for (final n in [1, 3, 7, 14])
                  ChoiceChip(
                    label: Text(n == 1 ? '1 Tag' : '$n Tage'),
                    selected: days == n,
                    onSelected: (_) => setState(() => days = n),
                  ),
              ],
            ),
            label('Was ist in dieser Zeit möglich?'),
            for (final k in SpanKind.values)
              Padding(
                padding: const EdgeInsets.only(bottom: Gap.xs),
                child: _KindTile(
                  kind: k,
                  selected: kind == k,
                  recommended: recommended == k,
                  onTap: () => setState(() => picked = k),
                ),
              ),
            if (!pause) ...[
              label('Zeit pro Tag'),
              Wrap(
                spacing: Gap.s,
                runSpacing: Gap.xs,
                children: [
                  for (final m in [30, 45, 60, 90, 120, 150, 180, 240])
                    ChoiceChip(
                      label: Text(formatMinutes(m)),
                      selected: minutes == m,
                      onSelected: (_) => setState(() => minutes = m),
                    ),
                ],
              ),
              label('Sportarten'),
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
              if (ski && minutes < snowMinimum) ...[
                const SizedBox(height: Gap.xs),
                Text(
                  'Deine kürzeste Skieinheit ist $snowMinimum min '
                  '(Einstellungen › Sportarten & Geräte) – mit '
                  '${formatMinutes(minutes)} wird es ein anderer Sport.',
                  style: XcType.small(c).copyWith(color: c.warn),
                ),
              ],
            ],
            if (kind == SpanKind.block && days > 1) ...[
              const SizedBox(height: Gap.s),
              SwitchListTile(
                key: const Key('span-full'),
                contentPadding: EdgeInsets.zero,
                value: full,
                onChanged: (v) => setState(() => full = v),
                title: const Text('Ohne Begrenzung'),
                subtitle: Text(
                  'Sonst plant der Coach im Block höchstens das 1,5-Fache '
                  'deines Tagesschnitts der letzten vier Wochen – darüber '
                  'steigt das Verletzungsrisiko (Gabbett 2016). Mit dem '
                  'Schalter nutzt er die ganze eingetragene Zeit.',
                  style: XcType.small(c),
                ),
              ),
            ],
            label('Notiz'),
            Wrap(
              spacing: Gap.s,
              children: [
                for (final n in ['Urlaub', 'Trainingslager', 'Skitag', 'Reise'])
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
                    key: const Key('span-remove'),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: const Text('Entfernen'),
                    onPressed: () {
                      widget.store.removeSpan(widget.athlete, existing!.id);
                      Navigator.pop(context, true);
                    },
                  ),
                const Spacer(),
                FilledButton.icon(
                  key: const Key('span-save'),
                  icon: const Icon(Icons.check, size: 18),
                  label: Text(days == 1 ? 'Tag planen' : '$days Tage planen'),
                  onPressed: !pause && sports.isEmpty
                      ? null
                      : () {
                          widget.store.saveSpan(
                            widget.athlete,
                            PlanSpan(
                              id:
                                  existing?.id ??
                                  '${from.key}-${clock.now().microsecondsSinceEpoch}',
                              from: from,
                              to: to,
                              kind: kind,
                              minutes: pause ? 0 : minutes,
                              modalities: pause ? const {} : sports,
                              note: note,
                              full: kind == SpanKind.block && full,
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

class _KindTile extends StatelessWidget {
  const _KindTile({
    required this.kind,
    required this.selected,
    required this.recommended,
    required this.onTap,
  });
  final SpanKind kind;
  final bool selected;
  final bool recommended;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return Material(
      color: selected ? c.accent.withValues(alpha: .12) : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: selected ? c.accent : c.line),
      ),
      child: InkWell(
        key: Key('span-kind-${kind.name}'),
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: Gap.m,
            vertical: Gap.s,
          ),
          child: Row(
            children: [
              Icon(
                switch (kind) {
                  SpanKind.block => Icons.terrain_outlined,
                  SpanKind.maintain => Icons.timer_outlined,
                  SpanKind.pause => Icons.beach_access_outlined,
                },
                size: 20,
                color: selected ? c.accent : c.muted,
              ),
              const SizedBox(width: Gap.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      recommended ? '${kind.label} · Empfehlung' : kind.label,
                      style: XcType.body(
                        c,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                    Text(kind.summary, style: XcType.small(c)),
                  ],
                ),
              ),
              if (selected) Icon(Icons.check, size: 18, color: c.accent),
            ],
          ),
        ),
      ),
    );
  }
}

/// Upcoming periods as chips (tap: edit, ×: remove) plus the button to add
/// one.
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
    final list = store.upcomingSpans(athlete, today);
    return Wrap(
      spacing: Gap.s,
      runSpacing: Gap.xs,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          key: const Key('span-add'),
          icon: const Icon(Icons.beach_access_outlined, size: 17),
          label: const Text('Urlaub & Zeiträume'),
          onPressed: () async {
            // A new period: the first day without one from today on.
            var d = today;
            while (store.spanOn(athlete, d) != null) {
              d = d.addDays(1);
            }
            if (await showDayException(
              context,
              store: store,
              athlete: athlete,
              from: d,
            )) {
              onChanged();
            }
          },
        ),
        for (final s in list)
          InputChip(
            avatar: Icon(
              switch (s.kind) {
                SpanKind.block =>
                  s.skiing ? Icons.downhill_skiing : Icons.terrain_outlined,
                SpanKind.maintain => Icons.timer_outlined,
                SpanKind.pause => Icons.beach_access_outlined,
              },
              size: 16,
              color: c.accent,
            ),
            label: Text(describeSpan(s)),
            onPressed: () async {
              if (await showDayException(
                context,
                store: store,
                athlete: athlete,
                from: s.from,
              )) {
                onChanged();
              }
            },
            onDeleted: () {
              store.removeSpan(athlete, s.id);
              onChanged();
            },
          ),
      ],
    );
  }
}
