/// Persönliche Trainingsregeln anlegen, ändern, pausieren und löschen.
///
/// Ohne Regeln gilt der Plan unverändert. Was eine Regel bewirkt, steht in
/// [PersonalRuleSet].
library;

import 'package:flutter/material.dart';

import '../../database/personal_training_rule_repository.dart';
import '../../database/training_goal_repository.dart';
import '../../intelligence/planning/planning_models.dart';
import '../../domain/training_plan.dart';
import '../../intelligence/personal_rules/personal_training_rules.dart';
import '../design_system.dart';

class PersonalRulesScreen extends StatefulWidget {
  const PersonalRulesScreen({
    super.key,
    required this.athleteId,
    required this.repository,
    this.athleteName,
    this.onChanged,
    this.today,
    this.goalRepository,
    this.organizationId,
  });

  /// Für feste Ruhetage: Sie liegen in der Wochenverfügbarkeit
  /// ([WeekdayAvailability.restDay]), damit Plan und Zielzeit-Prognose
  /// dieselben Tage sehen. Ohne Repository fehlt der Abschnitt.
  final SqliteTrainingGoalRepository? goalRepository;
  final String? organizationId;

  final String athleteId;
  final String? athleteName;
  final PersonalTrainingRuleRepository repository;
  final VoidCallback? onChanged;
  final CalendarDay? today;

  @override
  State<PersonalRulesScreen> createState() => _PersonalRulesScreenState();
}

class _PersonalRulesScreenState extends State<PersonalRulesScreen> {
  late PersonalRuleSet _rules = widget.repository.rulesOf(widget.athleteId);
  late WeeklyAvailability? _availability = widget.goalRepository
      ?.availabilityOf(widget.athleteId);

  static const _weekdayNames = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  void _toggleRestDay(int weekday, bool rest) {
    final repo = widget.goalRepository;
    final org = widget.organizationId;
    if (repo == null || org == null) return;
    final current = _availability;
    final days = [
      for (var d = 1; d <= 7; d++)
        () {
          final entry =
              current?.days.where((e) => e.weekday == d).firstOrNull ??
              WeekdayAvailability(
                weekday: d,
                minutes: 60,
                modalities: const {},
              );
          return d == weekday
              ? WeekdayAvailability(
                  weekday: d,
                  minutes: entry.minutes,
                  modalities: entry.modalities,
                  restDay: rest,
                  longDay: rest ? false : entry.longDay,
                )
              : entry;
        }(),
    ];
    repo.saveAvailability(
      WeeklyAvailability(days),
      organizationId: org,
      athleteId: widget.athleteId,
      nowUtcUs: DateTime.now().toUtc().microsecondsSinceEpoch,
    );
    setState(() => _availability = repo.availabilityOf(widget.athleteId));
    widget.onChanged?.call();
  }

  Widget _restDays(TextTheme text) {
    final availability = _availability;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(GiuliaTokens.spacingM),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Feste Ruhetage', style: text.titleMedium),
            const SizedBox(height: GiuliaTokens.spacingXs),
            Wrap(
              spacing: GiuliaTokens.spacingXs,
              children: [
                for (var d = 1; d <= 7; d++)
                  FilterChip(
                    key: ValueKey('rest-day-$d'),
                    label: Text(_weekdayNames[d - 1]),
                    selected: availability?.weekday(d).restDay ?? false,
                    onSelected: (on) => _toggleRestDay(d, on),
                  ),
              ],
            ),
            const SizedBox(height: GiuliaTokens.spacingXs),
            Text(
              availability == null || availability.trainableMinutesPerWeek == 0
                  ? 'Trainingszeiten je Tag stellst du bei den Wettkampfzielen ein.'
                  : 'Trainingszeit pro Woche: '
                        '${_hours(availability.trainableMinutesPerWeek)}. '
                        'Darauf richtet sich das Wochenbudget aus.',
              style: text.bodySmall?.copyWith(
                color: GiuliaTokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _hours(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '$h h' : '$h h ${m.toString().padLeft(2, '0')} min';
  }

  Widget _volume(TextTheme text) {
    final v = _rules.volume;
    void set(VolumeSettings next) => _save(_rules.withVolume(next));
    Widget toggle(
      String key,
      String title,
      String subtitle,
      bool value,
      ValueChanged<bool> onChanged,
    ) => SwitchListTile(
      key: ValueKey(key),
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      onChanged: onChanged,
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: GiuliaTokens.spacingM,
          vertical: GiuliaTokens.spacingXs,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: GiuliaTokens.spacingS),
            Text('Wochenumfang', style: text.titleMedium),
            toggle(
              'volume-ramp',
              'Einstieg',
              'Höchstens 30 % mehr als zuletzt gemessen, mindestens 70 %. '
                  'Endet von selbst.',
              v.autoRampUp,
              (on) => set(v.copyWith(autoRampUp: on)),
            ),
            toggle(
              'volume-deload',
              'Entlastungswochen',
              'Nach 3 Aufbauwochen eine Woche mit 65 %.',
              v.deloadWeeks,
              (on) => set(v.copyWith(deloadWeeks: on)),
            ),
            toggle(
              'volume-taper',
              'Tapering vor dem A-Wettkampf',
              '8–14 Tage vorher 70 %, letzte Woche 50 %, Intensität bleibt.',
              v.taper,
              (on) => set(v.copyWith(taper: on)),
            ),
          ],
        ),
      ),
    );
  }

  CalendarDay get _today => widget.today ?? CalendarDay.ofLocal(DateTime.now());

  void _save(PersonalRuleSet rules) {
    widget.repository.save(
      widget.athleteId,
      rules,
      nowUtcUs: DateTime.now().toUtc().microsecondsSinceEpoch,
    );
    setState(() => _rules = widget.repository.rulesOf(widget.athleteId));
    widget.onChanged?.call();
  }

  Future<void> _edit([PersonalTrainingRule? rule]) async {
    final result = await Navigator.of(context).push<PersonalTrainingRule>(
      MaterialPageRoute(
        builder: (_) => PersonalRuleEditor(rule: rule, today: _today),
      ),
    );
    if (result != null) _save(_rules.upsert(result));
  }

  Future<void> _delete(PersonalTrainingRule rule) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Regel löschen?'),
        content: Text(rule.summary),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(backgroundColor: GiuliaTokens.error),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (confirmed == true) _save(_rules.remove(rule.id));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.athleteName == null
              ? 'Persönliche Regeln'
              : 'Regeln von ${widget.athleteName!.split(' ').first}',
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('add-personal-rule'),
        onPressed: _edit,
        icon: const Icon(Icons.add),
        label: const Text('Regel hinzufügen'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          GiuliaTokens.spacingL,
          GiuliaTokens.spacingL,
          GiuliaTokens.spacingL,
          96,
        ),
        children: [
          Text(
            'Standard ist, was der Plan vorsieht. Regeln passen nur die Dauer '
            'an – Schutz bei Krankheit oder Schmerz und dein Zeitfenster '
            'gehen immer vor.',
            style: text.bodyMedium?.copyWith(color: GiuliaTokens.textSecondary),
          ),
          const SizedBox(height: GiuliaTokens.spacingL),
          if (widget.goalRepository != null) ...[
            _restDays(text),
            const SizedBox(height: GiuliaTokens.spacingM),
          ],
          _volume(text),
          const SizedBox(height: GiuliaTokens.spacingL),
          Text('Eigene Regeln', style: text.titleMedium),
          const SizedBox(height: GiuliaTokens.spacingXs),
          if (_rules.rules.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(GiuliaTokens.spacingL),
                child: Text(
                  'Noch keine Regeln. Beispiel: «Skilanglauf draußen: '
                  'mindestens 1,5 h» oder eine Einstiegsphase, die in den '
                  'ersten zwei Wochen kürzer trainiert.',
                  style: text.bodyMedium,
                ),
              ),
            ),
          for (final rule in _rules.rules)
            Card(
              key: ValueKey('rule-${rule.id}'),
              child: ListTile(
                leading: Icon(switch (rule.kind) {
                  PersonalRuleKind.minDuration => Icons.vertical_align_bottom,
                  PersonalRuleKind.maxDuration => Icons.vertical_align_top,
                  PersonalRuleKind.rampUp => Icons.trending_up,
                }),
                title: Text(rule.kind.label),
                subtitle: Text(
                  [
                    rule.summary,
                    if (rule.kind == PersonalRuleKind.rampUp) _rampStatus(rule),
                    ?rule.note,
                  ].join('\n'),
                ),
                isThreeLine:
                    rule.note != null || rule.kind == PersonalRuleKind.rampUp,
                onTap: () => _edit(rule),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      key: ValueKey('rule-enabled-${rule.id}'),
                      value: rule.enabled,
                      onChanged: (v) =>
                          _save(_rules.upsert(rule.copyWith(enabled: v))),
                    ),
                    IconButton(
                      tooltip: 'Löschen',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => _delete(rule),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  String _rampStatus(PersonalTrainingRule rule) {
    final start = rule.rampStart;
    if (start == null) return '';
    final factor = rule.rampFactorOn(_today);
    if (_today.isBefore(start))
      return 'Beginnt in ${_today.daysUntil(start)} Tagen.';
    if (factor >= 1.0) return 'Abgeschlossen.';
    return 'Heute: ${(factor * 100).round()} % der normalen Dauer.';
  }
}

/// Formular für eine Regel. Gibt die fertige Regel zurück oder null.
class PersonalRuleEditor extends StatefulWidget {
  const PersonalRuleEditor({super.key, this.rule, required this.today});

  final PersonalTrainingRule? rule;
  final CalendarDay today;

  @override
  State<PersonalRuleEditor> createState() => _PersonalRuleEditorState();
}

class _PersonalRuleEditorState extends State<PersonalRuleEditor> {
  late PersonalRuleKind _kind =
      widget.rule?.kind ?? PersonalRuleKind.minDuration;
  late RuleSportScope _sport = widget.rule?.sport ?? RuleSportScope.snowSkiing;
  late RuleIntensityScope _intensity =
      widget.rule?.intensity ?? RuleIntensityScope.all;
  late Set<int> _weekdays = {...?widget.rule?.weekdays};
  late final _minutes = TextEditingController(
    text: '${widget.rule?.minutes ?? 90}',
  );
  late final _note = TextEditingController(text: widget.rule?.note ?? '');
  late CalendarDay _rampStart = widget.rule?.rampStart ?? widget.today;
  late int _rampWeeks = widget.rule?.rampWeeks ?? 2;
  late int _rampPercent = widget.rule?.rampStartPercent ?? 70;
  String? _error;

  static const _weekdayLabels = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  @override
  void dispose() {
    _minutes.dispose();
    _note.dispose();
    super.dispose();
  }

  PersonalTrainingRule _build() => PersonalTrainingRule(
    id:
        widget.rule?.id ??
        'rule-${DateTime.now().toUtc().microsecondsSinceEpoch}',
    kind: _kind,
    sport: _sport,
    intensity: _intensity,
    weekdays: _weekdays,
    enabled: widget.rule?.enabled ?? true,
    minutes: _kind == PersonalRuleKind.rampUp
        ? null
        : int.tryParse(_minutes.text.trim()),
    rampStart: _kind == PersonalRuleKind.rampUp ? _rampStart : null,
    rampWeeks: _rampWeeks,
    rampStartPercent: _rampPercent,
    note: _note.text.trim().isEmpty ? null : _note.text.trim(),
  );

  void _submit() {
    final rule = _build();
    final error = rule.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(rule);
  }

  Future<void> _pickStart() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_rampStart.year, _rampStart.month, _rampStart.day),
      firstDate: DateTime(widget.today.year - 1),
      lastDate: DateTime(widget.today.year + 2),
    );
    if (picked != null)
      setState(() => _rampStart = CalendarDay.ofLocal(picked));
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final preview = _build();
    final gap = const SizedBox(height: GiuliaTokens.spacingL);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.rule == null ? 'Neue Regel' : 'Regel bearbeiten'),
        actions: [
          TextButton(
            key: const ValueKey('save-personal-rule'),
            onPressed: _submit,
            child: const Text('Speichern'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(GiuliaTokens.spacingL),
        children: [
          SegmentedButton<PersonalRuleKind>(
            segments: [
              for (final kind in PersonalRuleKind.values)
                ButtonSegment(value: kind, label: Text(kind.label)),
            ],
            selected: {_kind},
            onSelectionChanged: (s) => setState(() => _kind = s.first),
          ),
          gap,
          DropdownButtonFormField<RuleSportScope>(
            key: const ValueKey('rule-sport'),
            initialValue: _sport,
            decoration: const InputDecoration(labelText: 'Sportart'),
            items: [
              for (final s in RuleSportScope.values)
                DropdownMenuItem(value: s, child: Text(s.label)),
            ],
            onChanged: (v) => setState(() => _sport = v ?? _sport),
          ),
          gap,
          DropdownButtonFormField<RuleIntensityScope>(
            initialValue: _intensity,
            decoration: const InputDecoration(labelText: 'Einheiten'),
            items: [
              for (final s in RuleIntensityScope.values)
                DropdownMenuItem(value: s, child: Text(s.label)),
            ],
            onChanged: (v) => setState(() => _intensity = v ?? _intensity),
          ),
          gap,
          if (_kind == PersonalRuleKind.rampUp) ...[
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Beginn'),
              subtitle: Text(
                '${_rampStart.day.toString().padLeft(2, '0')}.'
                '${_rampStart.month.toString().padLeft(2, '0')}.'
                '${_rampStart.year}',
              ),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: _pickStart,
            ),
            Text('Dauer: $_rampWeeks ${_rampWeeks == 1 ? 'Woche' : 'Wochen'}'),
            Slider(
              value: _rampWeeks.toDouble(),
              min: 1,
              max: 8,
              divisions: 7,
              label: '$_rampWeeks',
              onChanged: (v) => setState(() => _rampWeeks = v.round()),
            ),
            Text('Erste Woche: $_rampPercent % der normalen Dauer'),
            Slider(
              value: _rampPercent.toDouble(),
              min: 30,
              max: 95,
              divisions: 13,
              label: '$_rampPercent %',
              onChanged: (v) => setState(() => _rampPercent = v.round()),
            ),
            Text(
              'Danach steigt die Dauer jede Woche gleichmäßig bis 100 %. '
              'Die Einstiegsphase kürzt auch eine Mindestdauer.',
              style: text.bodySmall?.copyWith(
                color: GiuliaTokens.textSecondary,
              ),
            ),
          ] else
            TextField(
              key: const ValueKey('rule-minutes'),
              controller: _minutes,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: _kind == PersonalRuleKind.minDuration
                    ? 'Mindestens (Minuten)'
                    : 'Höchstens (Minuten)',
                helperText: '90 min = 1,5 h',
                errorText: _error,
              ),
              onChanged: (_) => setState(() => _error = null),
            ),
          gap,
          Text('Wochentage', style: text.titleSmall),
          const SizedBox(height: GiuliaTokens.spacingXs),
          Wrap(
            spacing: GiuliaTokens.spacingXs,
            children: [
              for (var d = 1; d <= 7; d++)
                FilterChip(
                  label: Text(_weekdayLabels[d - 1]),
                  selected: _weekdays.contains(d),
                  onSelected: (on) => setState(() {
                    _weekdays = {..._weekdays};
                    on ? _weekdays.add(d) : _weekdays.remove(d);
                  }),
                ),
            ],
          ),
          Text(
            _weekdays.isEmpty ? 'Keiner gewählt: gilt jeden Tag.' : '',
            style: text.bodySmall?.copyWith(color: GiuliaTokens.textSecondary),
          ),
          gap,
          TextField(
            controller: _note,
            decoration: const InputDecoration(
              labelText: 'Notiz (optional)',
              hintText: 'z. B. damit sich die Anfahrt lohnt',
            ),
          ),
          gap,
          Card(
            child: Padding(
              padding: const EdgeInsets.all(GiuliaTokens.spacingM),
              child: Text(
                _error ?? preview.validate() ?? preview.summary,
                style: text.bodyMedium?.copyWith(
                  color: _error != null ? GiuliaTokens.error : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
