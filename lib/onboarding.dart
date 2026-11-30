/// Einrichtung für neue Nutzer: Name, Ziel und Zielzeit, Trainingszeiten
/// pro Wochentag und Ruhetage.
///
/// Die Form kommt danach von selbst aus den Trainingsdaten (Garmin): Sobald
/// eine rennähnliche Skieinheit da ist, zeigt das Ziel die Prognose. Wer
/// schon ein Archiv hat, sieht diese Einrichtung nie.
library;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/training_need/personal_performance_calibration.dart';

import 'coach_store.dart';
import 'settings_kit.dart';
import 'training_week_page.dart';
import 'xc_design.dart';

const _sports = [
  TrainingModality.skiSkating,
  TrainingModality.skiClassic,
  TrainingModality.running,
  TrainingModality.bikeOutdoor,
  TrainingModality.bikeIndoor,
];

/// XC-ROLLE-1: the devices get their own question. A phone without history
/// knows nothing about them, and the coach plans only what the athlete has
/// (Jan, 30.11.2026: «immer noch keine Ercolina»).
const _devices = [
  TrainingModality.ercolina,
  TrainingModality.rollerSkiSkating,
  TrainingModality.rollerSkiClassic,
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

  // 3 · Trainingszeiten
  // Laufen geht ohne Schnee und Gerät: ohne es blieben die Wochentage mit
  // 60 min leer, weil Schnee 90 min braucht (XC-GATE-1).
  final Set<TrainingModality> _modalities = {
    TrainingModality.skiSkating,
    TrainingModality.skiClassic,
    TrainingModality.running,
  };
  final List<int> _minutes = [60, 60, 60, 60, 60, 120, 120];
  final List<bool> _rest = [false, true, false, false, true, false, false];
  late final List<Set<TrainingModality>> _daySports = [
    for (var i = 0; i < 7; i++) {..._modalities},
  ];
  int _longDay = 6; // Sonntag

  static const _titles = [
    'Willkommen',
    'Dein Ziel',
    'Wann kannst du trainieren?',
    'Zusammenfassung',
  ];

  @override
  void dispose() {
    for (final c in [_name, _goalName, _goalKm, _goalTime]) {
      c.dispose();
    }
    super.dispose();
  }

  WeekdayAvailability _day(int i) => WeekdayAvailability(
    weekday: i + 1,
    minutes: _rest[i] ? 0 : _minutes[i],
    modalities: _rest[i] ? const {} : {..._daySports[i]},
    restDay: _rest[i],
    longDay: !_rest[i] && i == _longDay,
  );

  WeeklyAvailability get _availability =>
      WeeklyAvailability([for (var i = 0; i < 7; i++) _day(i)]);

  Future<void> _editDay(int i) async {
    final d = await editAvailabilityDay(context, _day(i));
    if (d == null || !mounted) return;
    setState(() {
      _rest[i] = d.restDay || d.minutes == 0 || d.modalities.isEmpty;
      if (!_rest[i]) {
        _minutes[i] = d.minutes;
        _daySports[i] = {...d.modalities};
      }
      if (d.longDay) {
        _longDay = i;
      } else if (_longDay == i) {
        _longDay = -1;
      }
    });
  }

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
        if (_modalities.isEmpty) return 'Wähle mindestens eine Sportart.';
        if (_rest.every((r) => r)) return 'Mindestens ein Trainingstag.';
    }
    return null;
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
    final id = widget.store.completeOnboarding(
      OnboardingData(
        name: _name.text,
        availability: _availability,
        goal: _goal,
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
    final c = XcColors.of(context);
    final last = _step == _titles.length - 1;
    return Scaffold(
      backgroundColor: c.page,
      appBar: AppBar(
        backgroundColor: c.page,
        scrolledUnderElevation: 0,
        title: Text(_titles[_step]),
        leading: _step == 0
            ? null
            : IconButton(
                key: const Key('onboarding-back'),
                tooltip: 'Zurück',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => setState(() {
                  _error = null;
                  _step--;
                }),
              ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(4),
          child: LinearProgressIndicator(
            value: (_step + 1) / _titles.length,
            color: c.action,
            backgroundColor: c.line,
          ),
        ),
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) {
            final pad = box.maxWidth < 500 ? Gap.m : Gap.l;
            return ListView(
              padding: EdgeInsets.fromLTRB(pad, Gap.m, pad, Gap.xl),
              children: [
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Schritt ${_step + 1} von ${_titles.length}',
                          style: XcType.label(c),
                        ),
                        const SizedBox(height: Gap.s),
                        ...switch (_step) {
                          0 => _profileStep(c),
                          1 => _goalStep(c),
                          2 => _timesStep(c),
                          _ => _summaryStep(c),
                        },
                        if (_error != null) ...[
                          const SizedBox(height: Gap.s),
                          Text(
                            _error!,
                            key: const Key('onboarding-error'),
                            style: XcType.body(c).copyWith(color: c.alert),
                          ),
                        ],
                        const SizedBox(height: Gap.m),
                        FilledButton(
                          key: const Key('onboarding-next'),
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                          ),
                          onPressed: _next,
                          child: Text(last ? 'Plan erstellen' : 'Weiter'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  List<Widget> _profileStep(XcColors c) => [
    XcHeroSurface(
      padding: const EdgeInsets.all(Gap.l),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Dein Langlauf-Coach',
            style: XcType.title(c).copyWith(color: c.onHero),
          ),
          const SizedBox(height: Gap.s),
          Text(
            'Er plant jede Einheit für dich – wie lang, wie hart, womit – '
            'und erklärt sie Schritt für Schritt. Grundlage sind dein Ziel, '
            'deine Zeit, deine Uhr und die Trainingswissenschaft.',
            style: XcType.body(c).copyWith(color: c.onHeroMuted),
          ),
          const SizedBox(height: Gap.m),
          for (final (n, t) in const [
            ('1', 'Ziel festlegen: ein Rennen oder einfach fitter werden'),
            ('2', 'Sagen, an welchen Tagen du wie lange Zeit hast'),
            ('3', 'Der Coach plant die nächsten zwei Wochen'),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: Gap.s),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: c.action,
                    child: Text(
                      n,
                      style: TextStyle(
                        color: c.onAction,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  const SizedBox(width: Gap.s),
                  Expanded(
                    child: Text(
                      t,
                      style: XcType.body(c).copyWith(color: c.onHero),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
    const SizedBox(height: Gap.l),
    XcSection(
      title: 'Wie heißt du?',
      footer: 'Alles lässt sich später in den Einstellungen ändern.',
      children: [
        Padding(
          padding: const EdgeInsets.all(Gap.m),
          child: TextField(
            key: const Key('onboarding-name'),
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Vorname'),
          ),
        ),
      ],
    ),
  ];

  List<Widget> _goalStep(XcColors c) => [
    XcSection(
      title: 'Worauf trainierst du?',
      footer: _kind == GoalKind.race
          ? 'Der Plan baut auf dieses Rennen hin auf: erst Grundlage, dann '
                'rennspezifisch, in den letzten 10 Tagen weniger Umfang '
                '(Taper), damit du frisch am Start stehst.'
          : 'Kein Rennen geplant? Dann baut der Coach deine Ausdauer '
                'Schritt für Schritt auf. Ein Rennen kannst du jederzeit '
                'ergänzen.',
      children: [
        Padding(
          padding: const EdgeInsets.all(Gap.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<GoalKind>(
                showSelectedIcon: false,
                segments: [
                  for (final kind in GoalKind.values)
                    ButtonSegment(value: kind, label: Text(kind.label)),
                ],
                selected: {_kind},
                onSelectionChanged: (value) =>
                    setState(() => _kind = value.first),
              ),
              const SizedBox(height: Gap.m),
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
              const SizedBox(height: Gap.s),
              DropdownButtonFormField<TrainingModality>(
                initialValue: _goalModality,
                decoration: const InputDecoration(
                  labelText: 'Renntechnik',
                  helperText:
                      'Bestimmt vor dem Rennen die Technik der harten Tage, '
                      'das Renntempo und die Generalprobe.',
                  helperMaxLines: 3,
                ),
                items: [
                  for (final m in const [
                    TrainingModality.skiSkating,
                    TrainingModality.skiClassic,
                  ])
                    DropdownMenuItem(value: m, child: Text(m.label)),
                ],
                onChanged: (m) =>
                    setState(() => _goalModality = m ?? _goalModality),
              ),
            ],
          ),
        ),
      ],
    ),
    if (_kind == GoalKind.race)
      XcSection(
        title: 'Das Rennen',
        footer:
            'Keine Zielzeit? Leer lassen. Sobald ein paar Skiläufe von deiner '
            'Uhr da sind, rechnet der Coach aus, welche Zeit realistisch ist.',
        children: [
          Padding(
            padding: const EdgeInsets.all(Gap.m),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                        : '${_goalDay!.day}.${_goalDay!.month}.'
                              '${_goalDay!.year} · in '
                              '${_today.daysUntil(_goalDay!)} Tagen',
                  ),
                ),
                const SizedBox(height: Gap.s),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('onboarding-goal-km'),
                        controller: _goalKm,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Strecke (km)',
                        ),
                      ),
                    ),
                    const SizedBox(width: Gap.s),
                    Expanded(
                      child: TextField(
                        key: const Key('onboarding-goal-time'),
                        controller: _goalTime,
                        decoration: const InputDecoration(
                          labelText: 'Zielzeit',
                          hintText: 'optional, h:mm:ss',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
  ];

  Widget _chips(List<TrainingModality> options, {String? keyPrefix}) => Padding(
    padding: const EdgeInsets.all(Gap.m),
    child: Wrap(
      spacing: Gap.s,
      runSpacing: Gap.s,
      children: [
        for (final m in options)
          FilterChip(
            key: keyPrefix == null ? null : Key('$keyPrefix${m.name}'),
            label: Text(m.label),
            selected: _modalities.contains(m),
            onSelected: (on) => setState(() {
              on ? _modalities.add(m) : _modalities.remove(m);
              for (var i = 0; i < 7; i++) {
                _daySports[i] = {..._modalities};
              }
            }),
          ),
      ],
    ),
  );

  List<Widget> _timesStep(XcColors c) {
    final rest = _rest.where((r) => r).length;
    return [
      XcSection(
        title: 'Womit kannst du trainieren?',
        footer:
            'Je näher am Langlauf, desto mehr bringt es fürs Rennen: Schnee, '
            'dann Rollski und Ercolina, dann Laufen und Rad.',
        children: [_chips(_sports)],
      ),
      XcSection(
        title: 'Welche Geräte hast du?',
        footer:
            'Der Coach plant nur ein, was du hast: Ercolina für Doppelstock '
            'und Rollski. Ändern kannst du das jederzeit unter '
            'Einstellungen › Trainingsgeräte.',
        children: [_chips(_devices, keyPrefix: 'onboarding-device-')],
      ),
      XcSection(
        title: 'Wann hast du Zeit?',
        footer:
            'Das sind Obergrenzen, keine Pflicht: Der Coach plant innerhalb '
            'dieser Zeiten, was dir am meisten bringt. Ruhetage bleiben frei. '
            'Tippe auf einen Tag für Details; der Schalter macht ihn zum '
            'Ruhetag.',
        children: [
          for (var i = 0; i < 7; i++)
            Row(
              key: Key('onboarding-day-${i + 1}'),
              children: [
                Expanded(
                  child: AvailabilityDayRow(
                    day: _day(i),
                    onTap: _rest[i] ? null : () => _editDay(i),
                  ),
                ),
                Switch(
                  key: Key('onboarding-rest-${i + 1}'),
                  value: !_rest[i],
                  onChanged: (train) => setState(() => _rest[i] = !train),
                ),
                const SizedBox(width: Gap.s),
              ],
            ),
        ],
      ),
      Text(
        'Zusammen: bis zu ${formatWeeklyHours(_weeklyHours)} pro Woche · '
        '$rest ${rest == 1 ? 'Ruhetag' : 'Ruhetage'}',
        key: const Key('onboarding-weekly-hours'),
        style: XcType.section(c),
      ),
    ];
  }

  List<Widget> _summaryStep(XcColors c) {
    final goal = _goal;
    final rest = _rest.where((r) => r).length;
    return [
      Text('Hallo ${_name.text.trim()}!', style: XcType.title(c)),
      const SizedBox(height: Gap.m),
      XcSection(
        title: 'Dein Plan richtet sich nach',
        children: [
          XcSettingTile(
            icon: Icons.flag_outlined,
            title: goal.name,
            value: goal.day == null
                ? '${goal.kind.label} · ${goal.modality.label}'
                : '${goal.day!.day}.${goal.day!.month}.${goal.day!.year} · '
                      '${_km(goal.distanceKm!)} km ${goal.modality.label}'
                      '${goal.targetSeconds == null ? '' : ' · Zielzeit ${_clock(goal.targetSeconds!)}'}',
          ),
          XcSettingTile(
            icon: Icons.date_range_outlined,
            title: 'Bis zu ${formatWeeklyHours(_weeklyHours)} pro Woche',
            value:
                '${7 - rest} Trainingstage · $rest '
                '${rest == 1 ? 'Ruhetag' : 'Ruhetage'}',
          ),
        ],
      ),
      XcSection(
        title: 'So geht es weiter',
        children: [
          XcSettingTile(
            icon: Icons.watch_outlined,
            title: 'Garmin verbinden',
            value: 'Deine Einheiten, Schlaf und Ruhepuls fließen in den Plan.',
          ),
          XcSettingTile(
            icon: Icons.today_outlined,
            title: 'Heute öffnen',
            value:
                'Dort steht deine Einheit – mit Aufwärmen, Hauptteil, '
                'Puls und Gefühl.',
          ),
          XcSettingTile(
            icon: Icons.water_drop_outlined,
            title: 'Später: Laktattest',
            value:
                'Macht deine Pulsbereiche persönlich. Der Coach plant ihn '
                'ein, wenn er sinnvoll ist.',
          ),
        ],
      ),
    ];
  }
}

String _km(double km) =>
    km == km.roundToDouble() ? '${km.round()}' : '$km'.replaceAll('.', ',');

String _clock(int seconds) =>
    '${seconds ~/ 3600}:${((seconds % 3600) ~/ 60).toString().padLeft(2, '0')}'
    ':${(seconds % 60).toString().padLeft(2, '0')}';

/// «2:15:00» oder «55:30» (mm:ss) → Sekunden.
int? parseClock(String text) {
  final parts = text.trim().split(':');
  if (parts.isEmpty || parts.length > 3 || parts.first.isEmpty) return null;
  final values = [for (final part in parts) int.tryParse(part)];
  if (values.any((value) => value == null || value < 0)) return null;
  final padded = [...List.filled(3 - values.length, 0), ...values.cast<int>()];
  return padded[0] * 3600 + padded[1] * 60 + padded[2];
}
