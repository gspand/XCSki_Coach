/// Einrichtung für neue Nutzer: Name, Ziel und Zielzeit, aktuelle Form,
/// Trainingszeiten pro Wochentag und Ruhetage.
///
/// Danach kann GIULIA sofort planen und die Zielzeit-Prognose rechnen. Wer
/// schon ein Archiv hat, sieht diese Einrichtung nie.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';
import 'package:xc_coach/intelligence/training_need/volume_performance_model.dart';
import 'package:xc_coach/ui/ercolina/goal_outlook_widgets.dart';

import 'coach_store.dart';

const _weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
const _minuteChoices = [30, 45, 60, 75, 90, 120, 150, 180, 240, 300];
const _sports = [
  TrainingModality.skiSkating,
  TrainingModality.skiClassic,
  TrainingModality.ercolina,
  TrainingModality.running,
  TrainingModality.bikeOutdoor,
  TrainingModality.bikeIndoor,
];

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.store,
    required this.onDone,
    this.today,
  });

  final CoachStore store;
  final ValueChanged<String> onDone;
  final CalendarDay? today;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final CalendarDay _today =
      widget.today ?? CalendarDay.ofLocal(DateTime.now());
  int _step = 0;
  String? _error;

  // 1 · Profil
  final _name = TextEditingController();

  // 2 · Ziel
  GoalKind _kind = GoalKind.race;
  final _goalName = TextEditingController();
  TrainingModality _goalModality = TrainingModality.skiSkating;
  CalendarDay? _goalDay;
  final _goalKm = TextEditingController();
  final _goalTime = TextEditingController();

  // 3 · Form (optional)
  bool _hasResult = false;
  RaceResultKind _resultKind = RaceResultKind.race;
  final _resultName = TextEditingController();
  TrainingModality _resultModality = TrainingModality.skiSkating;
  late CalendarDay _resultDay = _today;
  final _resultKm = TextEditingController();
  final _resultTime = TextEditingController();
  final _resultHours = TextEditingController();

  // 4 · Trainingszeiten
  final Set<TrainingModality> _modalities = {
    TrainingModality.skiSkating,
    TrainingModality.skiClassic,
  };
  final List<int> _minutes = [60, 60, 60, 60, 60, 120, 120];
  final List<bool> _rest = [false, true, false, false, true, false, false];
  int _longDay = 6; // Sonntag

  static const _titles = [
    'Willkommen',
    'Dein Ziel',
    'Deine aktuelle Form',
    'Wann kannst du trainieren?',
    'Zusammenfassung',
  ];

  @override
  void dispose() {
    for (final c in [
      _name,
      _goalName,
      _goalKm,
      _goalTime,
      _resultName,
      _resultKm,
      _resultTime,
      _resultHours,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  WeeklyAvailability get _availability => WeeklyAvailability([
    for (var i = 0; i < 7; i++)
      WeekdayAvailability(
        weekday: i + 1,
        minutes: _rest[i] ? 0 : _minutes[i],
        modalities: _rest[i] ? const {} : {..._modalities},
        restDay: _rest[i],
        longDay: !_rest[i] && i == _longDay,
      ),
  ]);

  double get _weeklyHours => _availability.trainableMinutesPerWeek / 60;

  String? _validate(int step) {
    switch (step) {
      case 0:
        if (_name.text.trim().isEmpty) return 'Wie heißt du?';
      case 1:
        if (_goalName.text.trim().isEmpty)
          return 'Gib deinem Ziel einen Namen.';
        if (_kind == GoalKind.race) {
          if (_goalDay == null) return 'Ein Rennen braucht ein Datum.';
          final km = double.tryParse(_goalKm.text.replaceAll(',', '.'));
          if (km == null || km <= 0) return 'Distanz in km angeben.';
          if (_goalTime.text.trim().isNotEmpty &&
              parseClock(_goalTime.text) == null) {
            return 'Zielzeit als h:mm:ss, z. B. 2:15:00.';
          }
        }
      case 2:
        if (!_hasResult) return null;
        final km = double.tryParse(_resultKm.text.replaceAll(',', '.'));
        if (km == null || km <= 0) return 'Distanz des Ergebnisses angeben.';
        if (parseClock(_resultTime.text) == null) {
          return 'Zeit des Ergebnisses als h:mm:ss.';
        }
        final hours = _resultHours.text.trim();
        if (hours.isNotEmpty &&
            double.tryParse(hours.replaceAll(',', '.')) == null) {
          return 'Stunden pro Woche als Zahl, z. B. 5,5.';
        }
      case 3:
        if (_modalities.isEmpty) return 'Wähle mindestens eine Sportart.';
        if (_rest.every((r) => r)) return 'Mindestens ein Trainingstag.';
    }
    return null;
  }

  RaceResult? get _result {
    if (!_hasResult) return null;
    final hours = _resultHours.text.trim().replaceAll(',', '.');
    return RaceResult(
      id: 'race-onboarding-${DateTime.now().microsecondsSinceEpoch}',
      name: _resultName.text.trim().isEmpty
          ? _resultKind.label
          : _resultName.text.trim(),
      day: _resultDay,
      modality: _resultModality,
      distanceKm: double.parse(_resultKm.text.replaceAll(',', '.')),
      seconds: parseClock(_resultTime.text)!,
      kind: _resultKind,
      weeklyHoursOverride: hours.isEmpty ? null : double.tryParse(hours),
    );
  }

  OnboardingGoal get _goal => OnboardingGoal(
    name: _goalName.text.trim(),
    modality: _goalModality,
    kind: _kind,
    day: _kind == GoalKind.race ? _goalDay : null,
    distanceKm: _kind == GoalKind.race
        ? double.tryParse(_goalKm.text.replaceAll(',', '.'))
        : null,
    targetSeconds: _kind == GoalKind.race && _goalTime.text.trim().isNotEmpty
        ? parseClock(_goalTime.text)
        : null,
  );

  void _next() {
    final error = _validate(_step);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    if (_step < _titles.length - 1) {
      setState(() {
        _error = null;
        _step++;
      });
      return;
    }
    final result = _result;
    final id = widget.store.completeOnboarding(
      OnboardingData(
        name: _name.text,
        availability: _availability,
        goal: _goal,
        results: [?result],
      ),
    );
    widget.onDone(id);
  }

  Future<CalendarDay?> _pick(
    CalendarDay initial,
    DateTime first,
    DateTime last,
  ) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(initial.year, initial.month, initial.day),
      firstDate: first,
      lastDate: last,
    );
    return picked == null ? null : CalendarDay.ofLocal(picked);
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(_titles[_step]),
        leading: _step == 0
            ? null
            : IconButton(
                key: const Key('onboarding-back'),
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() {
                  _error = null;
                  _step--;
                }),
              ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: LinearProgressIndicator(value: (_step + 1) / _titles.length),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            ...switch (_step) {
              0 => _profileStep(text),
              1 => _goalStep(text),
              2 => _formStep(text),
              3 => _timesStep(text),
              _ => _summaryStep(text),
            },
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                key: const Key('onboarding-error'),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            const SizedBox(height: 20),
            FilledButton(
              key: const Key('onboarding-next'),
              onPressed: _next,
              child: Text(
                _step == _titles.length - 1 ? 'Los geht’s' : 'Weiter',
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _profileStep(TextTheme text) => [
    Text(
      'GIULIA plant dein Langlauftraining auf ein Ziel hin – aus deiner Form, '
      'deinen Zeiten und wissenschaftlichen Regeln. Dafür braucht es ein paar '
      'Angaben. Alles lässt sich später ändern.',
      style: text.bodyLarge,
    ),
    const SizedBox(height: 20),
    TextField(
      key: const Key('onboarding-name'),
      controller: _name,
      textCapitalization: TextCapitalization.words,
      decoration: const InputDecoration(labelText: 'Dein Name'),
    ),
  ];

  List<Widget> _goalStep(TextTheme text) => [
    SegmentedButton<GoalKind>(
      segments: [
        for (final kind in GoalKind.values)
          ButtonSegment(value: kind, label: Text(kind.label)),
      ],
      selected: {_kind},
      onSelectionChanged: (value) => setState(() => _kind = value.first),
    ),
    const SizedBox(height: 12),
    TextField(
      key: const Key('onboarding-goal-name'),
      controller: _goalName,
      decoration: InputDecoration(
        labelText: _kind == GoalKind.race ? 'Rennen' : 'Ziel',
        hintText: _kind == GoalKind.race
            ? 'z. B. Engadin Skimarathon'
            : 'z. B. Grundlagenausdauer verbessern',
      ),
    ),
    DropdownButtonFormField<TrainingModality>(
      initialValue: _goalModality,
      decoration: const InputDecoration(labelText: 'Technik'),
      items: [
        for (final m in const [
          TrainingModality.skiSkating,
          TrainingModality.skiClassic,
        ])
          DropdownMenuItem(value: m, child: Text(m.label)),
      ],
      onChanged: (m) => setState(() => _goalModality = m ?? _goalModality),
    ),
    if (_kind == GoalKind.race) ...[
      const SizedBox(height: 8),
      OutlinedButton.icon(
        key: const Key('onboarding-goal-date'),
        onPressed: () async {
          final day = await _pick(
            _goalDay ?? _today.addDays(90),
            DateTime(_today.year, _today.month, _today.day),
            DateTime(_today.year + 3),
          );
          if (day != null) setState(() => _goalDay = day);
        },
        icon: const Icon(Icons.event_outlined),
        label: Text(
          _goalDay == null
              ? 'Datum wählen'
              : '${_goalDay!.day}.${_goalDay!.month}.${_goalDay!.year}',
        ),
      ),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const Key('onboarding-goal-km'),
              controller: _goalKm,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'Distanz (km)'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              key: const Key('onboarding-goal-time'),
              controller: _goalTime,
              decoration: const InputDecoration(
                labelText: 'Zielzeit (optional)',
                hintText: 'h:mm:ss',
              ),
            ),
          ),
        ],
      ),
    ],
  ];

  List<Widget> _formStep(TextTheme text) => [
    Text(
      'Ein eigenes Rennen oder ein Zeitlauf aus den letzten Monaten zeigt, wo '
      'du stehst. Daraus rechnet GIULIA, welche Zeit am Renntag realistisch ist '
      'und wie viele Stunden die Zielzeit braucht. Ohne Ergebnis gelten '
      'Studiendaten, bis du eines einträgst.',
      style: text.bodyMedium,
    ),
    SwitchListTile(
      key: const Key('onboarding-has-result'),
      contentPadding: EdgeInsets.zero,
      title: const Text('Ich habe ein Ergebnis'),
      value: _hasResult,
      onChanged: (v) => setState(() => _hasResult = v),
    ),
    if (_hasResult) ...[
      SegmentedButton<RaceResultKind>(
        segments: [
          for (final kind in RaceResultKind.values)
            ButtonSegment(value: kind, label: Text(kind.label)),
        ],
        selected: {_resultKind},
        onSelectionChanged: (v) => setState(() => _resultKind = v.first),
      ),
      TextField(
        key: const Key('onboarding-result-name'),
        controller: _resultName,
        decoration: const InputDecoration(labelText: 'Name (optional)'),
      ),
      DropdownButtonFormField<TrainingModality>(
        initialValue: _resultModality,
        decoration: const InputDecoration(labelText: 'Technik'),
        items: [
          for (final m in const [
            TrainingModality.skiSkating,
            TrainingModality.skiClassic,
          ])
            DropdownMenuItem(value: m, child: Text(m.label)),
        ],
        onChanged: (m) =>
            setState(() => _resultModality = m ?? _resultModality),
      ),
      TextButton.icon(
        onPressed: () async {
          final day = await _pick(
            _resultDay,
            DateTime(_today.year - 10),
            DateTime(_today.year, _today.month, _today.day),
          );
          if (day != null) setState(() => _resultDay = day);
        },
        icon: const Icon(Icons.event_outlined),
        label: Text('${_resultDay.day}.${_resultDay.month}.${_resultDay.year}'),
      ),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const Key('onboarding-result-km'),
              controller: _resultKm,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'Distanz (km)'),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: TextField(
              key: const Key('onboarding-result-time'),
              controller: _resultTime,
              decoration: const InputDecoration(
                labelText: 'Zeit',
                hintText: 'h:mm:ss',
              ),
            ),
          ),
        ],
      ),
      TextField(
        key: const Key('onboarding-result-hours'),
        controller: _resultHours,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(
          labelText: 'Stunden Training pro Woche davor (optional)',
          helperText: 'Ungefähr reicht, z. B. 5.',
        ),
      ),
    ],
  ];

  List<Widget> _timesStep(TextTheme text) => [
    Text(
      'Das sind Grenzen, keine Vorgaben: GIULIA wählt innerhalb dieser Zeiten, '
      'was dir am meisten bringt. Ruhetage bleiben immer frei.',
      style: text.bodyMedium,
    ),
    const SizedBox(height: 12),
    Text('Womit trainierst du?', style: text.titleSmall),
    Wrap(
      spacing: 8,
      children: [
        for (final m in _sports)
          FilterChip(
            label: Text(m.label),
            selected: _modalities.contains(m),
            onSelected: (on) =>
                setState(() => on ? _modalities.add(m) : _modalities.remove(m)),
          ),
      ],
    ),
    const SizedBox(height: 12),
    for (var i = 0; i < 7; i++)
      Row(
        key: Key('onboarding-day-${i + 1}'),
        children: [
          SizedBox(
            width: 32,
            child: Text(_weekdays[i], style: text.titleSmall),
          ),
          Expanded(
            child: _rest[i]
                ? Text(
                    'Ruhetag',
                    style: text.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  )
                : DropdownButton<int>(
                    value: _minutes[i],
                    isExpanded: true,
                    items: [
                      for (final m in _minuteChoices)
                        DropdownMenuItem(value: m, child: Text('bis $m min')),
                    ],
                    onChanged: (m) => setState(() => _minutes[i] = m ?? 60),
                  ),
          ),
          IconButton(
            tooltip: 'Langer Tag',
            onPressed: _rest[i] ? null : () => setState(() => _longDay = i),
            icon: Icon(
              i == _longDay && !_rest[i] ? Icons.star : Icons.star_border,
            ),
          ),
          Switch(
            key: Key('onboarding-rest-${i + 1}'),
            value: !_rest[i],
            onChanged: (train) => setState(() => _rest[i] = !train),
          ),
        ],
      ),
    const SizedBox(height: 8),
    Text(
      'Zusammen: bis zu ${formatWeeklyHours(_weeklyHours)} pro Woche · '
      '${_rest.where((r) => r).length} Ruhetage',
      key: const Key('onboarding-weekly-hours'),
      style: text.titleSmall,
    ),
  ];

  List<Widget> _summaryStep(TextTheme text) {
    final goal = _goal;
    final result = _result;
    final outlook = goal.day == null || result == null
        ? null
        : goalOutlook(
            goal: TrainingGoal(
              name: goal.name,
              day: goal.day,
              modality: goal.modality,
              distanceKm: goal.distanceKm,
              targetSeconds: goal.targetSeconds,
            ),
            results: [result],
            hoursOf: (r) => WeeklyHoursEvidence(
              hours: r.weeklyHoursOverride,
              source: r.weeklyHoursOverride == null
                  ? WeeklyHoursSource.unknown
                  : WeeklyHoursSource.entered,
            ),
            plannedWeeklyHours: _weeklyHours,
            currentWeeklyHours: result.weeklyHoursOverride,
            today: _today,
          );
    return [
      Text('Hallo ${_name.text.trim()}!', style: text.headlineSmall),
      const SizedBox(height: 8),
      Text(
        goal.day == null
            ? 'Ziel: ${goal.name} (${goal.modality.label})'
            : 'Ziel: ${goal.name}, ${goal.day!.day}.${goal.day!.month}.'
                  '${goal.day!.year}, ${goal.distanceKm} km ${goal.modality.label}'
                  '${goal.targetSeconds == null ? '' : ', Zielzeit ${clockOf(goal.targetSeconds!)}'}',
      ),
      Text(
        'Training: bis ${formatWeeklyHours(_weeklyHours)} pro Woche, '
        '${_rest.where((r) => r).length} Ruhetage',
      ),
      const SizedBox(height: 12),
      if (outlook != null)
        GoalOutlookCard(outlook: outlook)
      else
        Text(
          result == null
              ? 'Sobald du ein Rennen oder einen Zeitlauf einträgst, rechnet '
                    'GIULIA deine realistische Zeit und die Lücke zur Zielzeit.'
              : 'Mit einem Renntermin zeigt GIULIA hier deine Prognose.',
          style: text.bodyMedium,
        ),
    ];
  }
}
