/// XC-KRANK-1 · «Wie geht's dir heute?» auf Heute: ein Tipp genügt.
///
/// Jan, 11.12.2026: «das muss einfacher gehen! und wenn ich krank auswähle
/// dann muss mein training danach ja auch angepasst werden». Drei Chips
/// (Gut, Nicht fit, Krank) und «Heute frei», direkt über der heutigen
/// Einheit; danach eine Meldung mit «Rückgängig».
///
/// - Gut: Check-in mit Erholung 8.
/// - Nicht fit: Check-in mit Erholung 4; die harte Einheit wartet
///   ([HardDayReadiness]), lockeres Training bleibt.
/// - Krank: eine Frage (Fieber, Gliederschmerzen oder Beschwerden unterhalb
///   des Halses?), dann eine Krankheitsepisode ([IllnessReturn]).
/// - Heute frei: ein Tag Pause (wie Urlaub & Zeiträume).
/// Solange die Episode offen ist, steht oben «Du bist als krank
/// eingetragen seit …» mit «Wieder gesund».
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';

import 'coach_store.dart';
import 'xc_design.dart';

enum TodayMood { good, unfit, ill }

class TodayFeeling extends StatelessWidget {
  const TodayFeeling({
    super.key,
    required this.store,
    required this.athlete,
    required this.day,
    required this.onChanged,
  });

  final CoachStore store;
  final String athlete;
  final CalendarDay day;

  /// Der Plan muss neu rechnen (Eintrag gespeichert oder zurückgenommen).
  final VoidCallback onChanged;

  static String freeId(CalendarDay day) => 'frei-${day.key}';

  /// Die Erholung, die «Gut» und «Nicht fit» eintragen.
  static const goodRecovery = 8.0, unfitRecovery = 4.0;

  static String _dm(CalendarDay d) => '${d.day}.${d.month}.';

  TodayMood? _mood() {
    if (store.openIllness(athlete) != null) return TodayMood.ill;
    final c = store.storage.latestCheckIn(
      athlete,
      onDay: DateTime(day.year, day.month, day.day, 12),
    );
    final r = c?.perceivedRecovery;
    if (r == null) return null;
    if (r >= 7) return TodayMood.good;
    if (r <= 5) return TodayMood.unfit;
    return null;
  }

  bool get _free =>
      store.spans(athlete).any((s) => s.id == freeId(day) && s.covers(day));

  void _tell(BuildContext context, String text, VoidCallback undo) {
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(label: 'Rückgängig', onPressed: undo),
        ),
      );
  }

  void _checkIn(BuildContext context, double recovery, String text) {
    final us = clock.now().toUtc().microsecondsSinceEpoch;
    store.storage.saveCheckIn(
      athleteId: athlete,
      readiness: SubjectiveReadinessState(
        perceivedRecovery: recovery,
        recordedAt: DateTime.fromMicrosecondsSinceEpoch(us, isUtc: true),
      ),
      recordedAtUtcUs: us,
    );
    store.today.invalidate(athlete);
    final s = store, a = athlete, changed = onChanged;
    onChanged();
    _tell(context, text, () {
      s.storage.deleteCheckIn(athleteId: a, recordedAtUtcUs: us);
      s.today.invalidate(a);
      changed();
    });
  }

  Future<void> _ill(BuildContext context) async {
    final systemic = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => const IllnessQuestion(),
    );
    if (systemic == null || !context.mounted) return;
    final before = store.illnesses(athlete);
    store.startIllness(athlete, day, systemic: systemic);
    final s = store, a = athlete, changed = onChanged;
    onChanged();
    _tell(
      context,
      systemic
          ? 'Als krank eingetragen: kein Training, bis es dir besser geht.'
          : 'Als verkühlt eingetragen: höchstens kurz und locker.',
      () {
        s.restoreIllnesses(a, before);
        changed();
      },
    );
  }

  void _toggleFree(BuildContext context) {
    final before = store.spans(athlete);
    final s = store, a = athlete, changed = onChanged;
    if (_free) {
      store.removeSpan(athlete, freeId(day));
      onChanged();
      _tell(context, 'Heute wieder mit Training.', () {
        s.restoreSpans(a, before);
        changed();
      });
      return;
    }
    // A sport chosen for today would still train: «Heute frei» wins.
    final chosen = store.chosenModality(athlete, day);
    if (chosen != null) store.chooseModality(athlete, day, null);
    store.saveSpan(
      athlete,
      PlanSpan(
        id: freeId(day),
        from: day,
        to: day,
        kind: SpanKind.pause,
        note: 'Heute frei',
      ),
    );
    onChanged();
    _tell(
      context,
      'Heute frei: kein Training. Der Plan rechnet die Woche neu.',
      () {
        s.restoreSpans(a, before);
        if (chosen != null) s.chooseModality(a, day, chosen);
        changed();
      },
    );
  }

  void _healthy(BuildContext context) {
    final before = store.illnesses(athlete);
    store.endIllness(athlete, day);
    final s = store, a = athlete, changed = onChanged;
    onChanged();
    _tell(context, 'Wieder gesund: Der Plan steigt behutsam wieder ein.', () {
      s.restoreIllnesses(a, before);
      changed();
    });
  }

  void _delete(BuildContext context, String id) {
    final before = store.illnesses(athlete);
    store.removeIllness(athlete, id);
    final s = store, a = athlete, changed = onChanged;
    onChanged();
    _tell(context, 'Krankheitseintrag gelöscht.', () {
      s.restoreIllnesses(a, before);
      changed();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final mood = _mood();
    final open = store.openIllness(athlete);
    final free = _free;
    Widget chip(TodayMood m, String label, VoidCallback onTap) => ChoiceChip(
      key: ValueKey('mood-${m.name}'),
      label: Text(label),
      selected: mood == m,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.s + 2, Gap.m, Gap.s + 2),
      decoration: xcSurface(c),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (open != null) ...[
            Row(
              children: [
                Icon(Icons.sick_outlined, size: 20, color: c.alert),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: Text(
                    'Du bist als krank eingetragen seit ${_dm(open.from)}'
                    '${open.systemic ? '' : ', nur oberhalb des Halses'}',
                    key: const ValueKey('ill-banner'),
                    style: XcType.body(c).copyWith(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: Gap.xs),
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  key: const ValueKey('ill-healthy'),
                  onPressed: () => _healthy(context),
                  icon: const Icon(Icons.favorite_outline, size: 18),
                  label: const Text('Wieder gesund'),
                ),
                TextButton(
                  key: const ValueKey('ill-delete'),
                  onPressed: () => _delete(context, open.id),
                  child: const Text('Eintrag löschen'),
                ),
              ],
            ),
            Divider(height: Gap.m, color: c.line),
          ],
          Text('Wie geht\'s dir heute?', style: XcType.label(c)),
          const SizedBox(height: Gap.xs),
          Wrap(
            spacing: Gap.xs + 2,
            runSpacing: Gap.xs,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              chip(
                TodayMood.good,
                'Gut',
                () => _checkIn(
                  context,
                  goodRecovery,
                  'Gut: Der Plan bleibt, wie er ist.',
                ),
              ),
              chip(
                TodayMood.unfit,
                'Nicht fit',
                () => _checkIn(
                  context,
                  unfitRecovery,
                  'Nicht fit: heute keine harte Einheit, lockeres Training '
                  'bleibt.',
                ),
              ),
              chip(TodayMood.ill, 'Krank', () => _ill(context)),
              FilledButton.tonalIcon(
                key: const ValueKey('today-free'),
                onPressed: () => _toggleFree(context),
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                ),
                icon: Icon(
                  free ? Icons.check : Icons.event_busy_outlined,
                  size: 18,
                ),
                label: Text(free ? 'Heute frei ✓' : 'Heute frei'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Die eine Frage nach «Krank»: true – Fieber, Gliederschmerzen oder
/// Beschwerden unterhalb des Halses; false – nur oberhalb.
class IllnessQuestion extends StatelessWidget {
  const IllnessQuestion({super.key});

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Krank', style: XcType.section(c)),
            const SizedBox(height: Gap.s),
            Text(
              'Fieber, Gliederschmerzen oder Beschwerden unterhalb des Halses '
              '(Husten, Brust, Magen-Darm)?',
              style: XcType.body(c),
            ),
            const SizedBox(height: Gap.xs),
            Text(
              'Ja: kein Training, bis es dir besser geht. Nein (nur Schnupfen '
              'oder Halskratzen): höchstens kurz und locker.',
              style: XcType.small(c),
            ),
            const SizedBox(height: Gap.m),
            Row(
              children: [
                Expanded(
                  child: FilledButton(
                    key: const ValueKey('ill-yes'),
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Ja'),
                  ),
                ),
                const SizedBox(width: Gap.s),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('ill-no'),
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Nein'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
