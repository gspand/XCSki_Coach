/// Form heute, realistische Zeit am Renntag und die Lücke zur Zielzeit –
/// plus die Erfassung eigener Rennen und Zeitläufe, aus denen das folgt.
library;

import 'package:flutter/material.dart';

import '../../domain/training_plan.dart';
import '../../intelligence/planning/planning_models.dart';
import '../../intelligence/training_need/personal_performance_calibration.dart';
import '../../intelligence/training_need/volume_performance_model.dart';
import '../design_system.dart';

String clockOf(int seconds) =>
    '${seconds ~/ 3600}:${((seconds % 3600) ~/ 60).toString().padLeft(2, '0')}'
    ':${(seconds % 60).toString().padLeft(2, '0')}';

String _hm(int seconds) {
  final rounded = (seconds / 60).round();
  return '${rounded ~/ 60}:${(rounded % 60).toString().padLeft(2, '0')}';
}

/// Die drei Zahlen, um die es geht: wo du stehst, wo du mit deinen Stunden
/// am Renntag ankommst, und was die Zielzeit verlangt.
class GoalOutlookCard extends StatelessWidget {
  const GoalOutlookCard({super.key, required this.outlook});

  final GoalOutlook outlook;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final form = outlook.currentForm;
    final race = outlook.raceDay;
    final target = outlook.targetSeconds;
    final gap = outlook.gapSeconds;
    final Color color;
    final String verdict;
    if (target == null) {
      color = GiuliaTokens.textSecondary;
      verdict = 'Trag eine Zielzeit ein, dann zeigt GIULIA die Lücke.';
    } else if (outlook.targetOutOfReach) {
      color = GiuliaTokens.error;
      verdict =
          'Bis zum Renntag auch mit '
          '${formatWeeklyHours(const VolumePerformanceModel().maxCountedWeeklyHours)} '
          'pro Woche nicht erreichbar. Ein späteres Rennen oder eine andere '
          'Zielzeit wäre ehrlicher.';
    } else if (outlook.needsMoreHours) {
      color = GiuliaTokens.warning;
      verdict =
          'Mit ${formatWeeklyHours(race.plannedWeeklyHours)} pro Woche '
          'schließt sich die Lücke nicht. Dafür bräuchte es ab jetzt etwa '
          '${formatWeeklyHours(outlook.requiredWeeklyHours!)} pro Woche.';
    } else {
      color = GiuliaTokens.success;
      verdict =
          'Mit ${formatWeeklyHours(race.plannedWeeklyHours)} pro Woche '
          'erreichbar – der Plan schließt die Lücke.';
    }
    final probability = race.targetProbability;
    return GiuliaPanel(
      key: const Key('goal-outlook'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Deine Prognose', style: text.titleSmall),
          const SizedBox(height: GiuliaTokens.spacingS),
          _Row(
            label: 'Form heute',
            value: _hm(form.projectedSeconds),
            range: '${_hm(form.fastestSeconds)}–${_hm(form.slowestSeconds)}',
          ),
          _Row(
            key: const Key('goal-outlook-race'),
            label:
                'Am Renntag mit ${formatWeeklyHours(race.plannedWeeklyHours)}/Wo',
            value: _hm(race.projectedSeconds),
            range: '${_hm(race.fastestSeconds)}–${_hm(race.slowestSeconds)}',
          ),
          if (target != null)
            _Row(
              label: 'Zielzeit',
              value: _hm(target),
              range: gap == null
                  ? ''
                  : gap > 0
                  ? '${(gap / 60).round()} min zu langsam'
                  : '${(-gap / 60).round()} min Reserve',
            ),
          const SizedBox(height: GiuliaTokens.spacingS),
          Text(
            verdict,
            key: const Key('goal-outlook-verdict'),
            style: text.bodyMedium?.copyWith(color: color),
          ),
          if (probability != null) ...[
            const SizedBox(height: GiuliaTokens.spacingXs),
            Text(
              'Wahrscheinlichkeit, die Zielzeit zu erreichen: '
              '${(probability * 100).round()} %',
              style: text.bodySmall,
            ),
          ],
          const SizedBox(height: GiuliaTokens.spacingXs),
          Text(
            describePersonalPrediction(race),
            style: text.bodySmall?.copyWith(color: GiuliaTokens.textSecondary),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.label,
    required this.value,
    required this.range,
  });

  final String label;
  final String value;
  final String range;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: GiuliaTokens.spacingXs),
      child: Row(
        children: [
          Expanded(child: Text(label, style: text.bodyMedium)),
          Text(value, style: text.titleMedium),
          const SizedBox(width: GiuliaTokens.spacingS),
          SizedBox(
            width: 120,
            child: Text(
              range,
              textAlign: TextAlign.right,
              style: text.bodySmall?.copyWith(
                color: GiuliaTokens.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Liste der eigenen Ergebnisse mit Hinzufügen und Archivieren.
class RaceResultsSection extends StatelessWidget {
  const RaceResultsSection({
    super.key,
    required this.results,
    required this.hoursOf,
    required this.onAdd,
    required this.onArchive,
  });

  final List<RaceResult> results;
  final WeeklyHoursEvidence Function(RaceResult result) hoursOf;
  final VoidCallback onAdd;
  final ValueChanged<RaceResult> onArchive;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Eigene Rennen & Zeitläufe', style: text.titleLarge),
        const SizedBox(height: GiuliaTokens.spacingXs),
        Text(
          'Daraus rechnet GIULIA deine aktuelle Form. Jedes Ergebnis macht die '
          'Prognose genauer; Rennen mit unterschiedlichen Wochenstunden zeigen, '
          'wie stark du persönlich auf mehr Training reagierst.',
          style: text.bodySmall?.copyWith(color: GiuliaTokens.textSecondary),
        ),
        const SizedBox(height: GiuliaTokens.spacingS),
        for (final result in results)
          _ResultTile(
            result: result,
            hours: hoursOf(result),
            onArchive: () => onArchive(result),
          ),
        OutlinedButton.icon(
          key: const Key('add-race-result'),
          onPressed: onAdd,
          icon: const Icon(Icons.add),
          label: const Text('Ergebnis eintragen'),
        ),
      ],
    );
  }
}

class _ResultTile extends StatelessWidget {
  const _ResultTile({
    required this.result,
    required this.hours,
    required this.onArchive,
  });

  final RaceResult result;
  final WeeklyHoursEvidence hours;
  final VoidCallback onArchive;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final day = result.day;
    final hoursText = switch (hours.source) {
      WeeklyHoursSource.entered =>
        '${formatWeeklyHours(hours.hours!)}/Wo (angegeben)',
      WeeklyHoursSource.measured =>
        '${formatWeeklyHours(hours.hours!)}/Wo (aus Trainingsdaten)',
      WeeklyHoursSource.unknown => 'Trainingsstunden davor unbekannt',
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: GiuliaTokens.spacingS),
      child: GiuliaPanel(
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(result.name, style: text.titleSmall),
                  Text(
                    '${result.kind.label} · ${result.modality.label} · '
                    '${result.distanceKm.toStringAsFixed(result.distanceKm % 1 == 0 ? 0 : 1)} km · '
                    '${clockOf(result.seconds)} · '
                    '${day.day}.${day.month}.${day.year}',
                    style: text.bodySmall,
                  ),
                  Text(
                    hoursText,
                    style: text.bodySmall?.copyWith(
                      color: GiuliaTokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.archive_outlined),
              tooltip: 'Archivieren',
              onPressed: onArchive,
            ),
          ],
        ),
      ),
    );
  }
}

/// Erfasst ein Ergebnis. Gibt null zurück, wenn abgebrochen wurde.
Future<RaceResult?> showRaceResultDialog(
  BuildContext context, {
  required CalendarDay today,
}) => showDialog<RaceResult>(
  context: context,
  builder: (_) => _RaceResultDialog(today: today),
);

class _RaceResultDialog extends StatefulWidget {
  const _RaceResultDialog({required this.today});

  final CalendarDay today;

  @override
  State<_RaceResultDialog> createState() => _RaceResultDialogState();
}

class _RaceResultDialogState extends State<_RaceResultDialog> {
  final _name = TextEditingController();
  final _distance = TextEditingController();
  final _time = TextEditingController();
  final _hours = TextEditingController();
  late CalendarDay _day = widget.today;
  TrainingModality _modality = TrainingModality.skiSkating;
  RaceResultKind _kind = RaceResultKind.race;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _distance.dispose();
    _time.dispose();
    _hours.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_day.year, _day.month, _day.day),
      firstDate: DateTime(widget.today.year - 10),
      lastDate: DateTime(
        widget.today.year,
        widget.today.month,
        widget.today.day,
      ),
    );
    if (picked != null) setState(() => _day = CalendarDay.ofLocal(picked));
  }

  void _save() {
    final km = double.tryParse(_distance.text.replaceAll(',', '.'));
    final seconds = parseClock(_time.text);
    final hoursText = _hours.text.trim().replaceAll(',', '.');
    final hours = hoursText.isEmpty ? null : double.tryParse(hoursText);
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Gib dem Ergebnis einen Namen.');
      return;
    }
    if (km == null || km <= 0 || seconds == null || seconds <= 0) {
      setState(() => _error = 'Distanz in km und Zeit als h:mm:ss angeben.');
      return;
    }
    if (hoursText.isNotEmpty && (hours == null || hours < 0 || hours > 40)) {
      setState(() => _error = 'Stunden pro Woche zwischen 0 und 40.');
      return;
    }
    Navigator.of(context).pop(
      RaceResult(
        id: 'race-${DateTime.now().toUtc().microsecondsSinceEpoch}',
        name: _name.text.trim(),
        day: _day,
        modality: _modality,
        distanceKm: km,
        seconds: seconds,
        kind: _kind,
        weeklyHoursOverride: hours,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Ergebnis eintragen'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<RaceResultKind>(
            segments: [
              for (final kind in RaceResultKind.values)
                ButtonSegment(value: kind, label: Text(kind.label)),
            ],
            selected: {_kind},
            onSelectionChanged: (value) => setState(() => _kind = value.first),
          ),
          TextField(
            key: const Key('race-name'),
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'z. B. Engadin Skimarathon 2026',
            ),
          ),
          DropdownButtonFormField<TrainingModality>(
            initialValue: _modality,
            decoration: const InputDecoration(labelText: 'Technik'),
            items: [
              for (final m in const [
                TrainingModality.skiSkating,
                TrainingModality.skiClassic,
              ])
                DropdownMenuItem(value: m, child: Text(m.label)),
            ],
            onChanged: (value) =>
                setState(() => _modality = value ?? _modality),
          ),
          TextButton.icon(
            key: const Key('race-date'),
            onPressed: _pickDate,
            icon: const Icon(Icons.event_outlined),
            label: Text('${_day.day}.${_day.month}.${_day.year}'),
          ),
          TextField(
            key: const Key('race-distance'),
            controller: _distance,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Distanz (km)'),
          ),
          TextField(
            key: const Key('race-time'),
            controller: _time,
            decoration: const InputDecoration(labelText: 'Zeit (h:mm:ss)'),
          ),
          TextField(
            key: const Key('race-hours'),
            controller: _hours,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              labelText: 'Stunden pro Woche davor (optional)',
              helperText:
                  'Leer lassen: GIULIA nimmt die 12 Wochen davor aus deinen '
                  'Trainingsdaten.',
              helperMaxLines: 2,
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: GiuliaTokens.spacingS),
              child: Text(
                _error!,
                style: const TextStyle(color: GiuliaTokens.error),
              ),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Abbrechen'),
      ),
      FilledButton(
        key: const Key('race-save'),
        onPressed: _save,
        child: const Text('Speichern'),
      ),
    ],
  );
}

/// «2:15:00» oder «55:30» (mm:ss) → Sekunden.
int? parseClock(String text) {
  final parts = text.trim().split(':');
  if (parts.isEmpty || parts.length > 3 || parts.first.isEmpty) return null;
  final values = [for (final part in parts) int.tryParse(part)];
  if (values.any((value) => value == null || value < 0)) return null;
  final padded = [...List.filled(3 - values.length, 0), ...values.cast<int>()];
  return padded[0] * 3600 + padded[1] * 60 + padded[2];
}
