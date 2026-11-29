/// Persönliche Trainingsregeln anlegen, ändern, pausieren und löschen.
///
/// Ohne Regeln gilt der Plan unverändert. Was eine Regel bewirkt, steht in
/// [PersonalRuleSet].
library;

import 'package:flutter/material.dart';

import '../../database/personal_training_rule_repository.dart';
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
  });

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
            Text(
              'Ruhetage und Trainingszeiten je Wochentag stellst du bei den '
              'Wettkampfzielen ein. Tapering vor dem Wettkampf ist immer an.',
              style: text.bodySmall?.copyWith(
                color: GiuliaTokens.textSecondary,
              ),
            ),
            toggle(
              'volume-ramp',
              'Steigerungsgrenze',
              'Pro Woche höchstens 1,3 × dein Schnitt der letzten vier Wochen. '
                  'So steigst du nach einer Pause langsam wieder ein.',
              v.autoRampUp,
              (on) => set(v.copyWith(autoRampUp: on)),
            ),
            toggle(
              'volume-deload',
              'Entlastungswochen',
              'Nach 3 Wochen mit mindestens 80 % deines Budgets eine Woche '
                  'mit 65 %.',
              v.deloadWeeks,
              (on) => set(v.copyWith(deloadWeeks: on)),
            ),
          ],
        ),
      ),
    );
  }

  CalendarDay get _today => widget.today ?? CalendarDay.ofLocal(DateTime.now());

  /// Stabi und Mobilisation pro Woche, dauerhaft oder nur nächste Woche.
  Widget _recovery(TextTheme text) {
    final f = _rules.recovery;
    final nextWeek = _today.weekStart.addDays(7);
    final override = f.weekOverride?.weekStart == nextWeek
        ? f.weekOverride
        : null;
    void set(RecoveryFrequency next) => _save(_rules.withRecovery(next));
    Widget counter(
      String key,
      String title,
      int value,
      ValueChanged<int> onChanged,
    ) => Row(
      children: [
        Expanded(child: Text(title)),
        IconButton(
          key: ValueKey('$key-minus'),
          tooltip: 'Weniger',
          onPressed: value > 0 ? () => onChanged(value - 1) : null,
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(
          width: 36,
          child: Text(
            '$value×',
            key: ValueKey('$key-value'),
            textAlign: TextAlign.center,
            style: text.titleMedium,
          ),
        ),
        IconButton(
          key: ValueKey('$key-plus'),
          tooltip: 'Mehr',
          onPressed: value < RecoveryFrequency.maxPerWeek
              ? () => onChanged(value + 1)
              : null,
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: GiuliaTokens.spacingM,
          vertical: GiuliaTokens.spacingS,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Kraft, Stabi und Mobilisation', style: text.titleMedium),
            Text(
              'So oft pro Woche schlägt der Plan die Einheiten vor. Standard: '
              '${RecoveryFrequency.defaultStability}× Stabi, '
              '${RecoveryFrequency.defaultMobility}× Mobilisation. Der Plan '
              'verteilt sie auf ruhige Tage, Stabi nicht an Tagen mit '
              'intensiver Einheit.',
              style: text.bodySmall?.copyWith(
                color: GiuliaTokens.textSecondary,
              ),
            ),
            const SizedBox(height: GiuliaTokens.spacingXs),
            counter(
              'recovery-stability',
              'Stabi pro Woche',
              f.stability,
              (v) => set(f.copyWith(stabilityPerWeek: v)),
            ),
            counter(
              'recovery-mobility',
              'Mobilisation pro Woche',
              f.mobility,
              (v) => set(f.copyWith(mobilityPerWeek: v)),
            ),
            SwitchListTile(
              key: const ValueKey('recovery-strength'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Maximalkraft im Kraftraum'),
              subtitle: const Text(
                '2× pro Woche in der Grundlage, 1× ab acht Wochen vor dem '
                'Rennen, keine im Taper (Woche beginnt weniger als 14 Tage '
                'vor dem Rennen). Enthält einen Rumpfblock und zählt als '
                'Stabi.',
              ),
              value: f.strengthOn,
              onChanged: (on) => set(f.copyWith(strength: on)),
            ),
            SwitchListTile(
              key: const ValueKey('recovery-next-week'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Nächste Woche anders'),
              subtitle: Text(
                'Nur für die Woche ab ${nextWeek.day}.${nextWeek.month}.; '
                'danach gilt wieder die Einstellung oben.',
              ),
              value: override != null,
              onChanged: (on) => set(
                on
                    ? f.copyWith(
                        weekOverride: RecoveryWeekOverride(
                          weekStart: nextWeek,
                          stability: f.stability,
                          mobility: f.mobility,
                        ),
                      )
                    : f.copyWith(clearOverride: true),
              ),
            ),
            if (override case final o?) ...[
              counter(
                'recovery-week-stability',
                'Stabi nächste Woche',
                o.stability,
                (v) => set(
                  f.copyWith(
                    weekOverride: RecoveryWeekOverride(
                      weekStart: nextWeek,
                      stability: v,
                      mobility: o.mobility,
                    ),
                  ),
                ),
              ),
              counter(
                'recovery-week-mobility',
                'Mobilisation nächste Woche',
                o.mobility,
                (v) => set(
                  f.copyWith(
                    weekOverride: RecoveryWeekOverride(
                      weekStart: nextWeek,
                      stability: o.stability,
                      mobility: v,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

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
            'Standard ist, was der Plan vorsieht. Regeln passen die Dauer an '
            'oder schließen eine Sportart an bestimmten Tagen aus – Schutz '
            'bei Krankheit oder Schmerz und dein Zeitfenster gehen immer vor.',
            style: text.bodyMedium?.copyWith(color: GiuliaTokens.textSecondary),
          ),
          const SizedBox(height: GiuliaTokens.spacingL),
          _volume(text),
          const SizedBox(height: GiuliaTokens.spacingL),

          Text('Eigene Regeln', style: text.titleMedium),
          const SizedBox(height: GiuliaTokens.spacingXs),
          if (_rules.rules.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(GiuliaTokens.spacingL),
                child: Text(
                  'Noch keine Regeln. Beispiele: «Kein Skilanglauf draußen '
                  'am Mo–Fr», «Radfahren: höchstens 1,5 h» oder eine '
                  'Einstiegsphase, die in den ersten zwei Wochen kürzer '
                  'trainiert.',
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
                  PersonalRuleKind.exclude => Icons.block,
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
          const SizedBox(height: GiuliaTokens.spacingL),
          _recovery(text),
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
    weekdays: _weekdays,
    enabled: widget.rule?.enabled ?? true,
    minutes:
        _kind == PersonalRuleKind.rampUp || _kind == PersonalRuleKind.exclude
        ? null
        : int.tryParse(_minutes.text.trim()),
    intensity: _kind == PersonalRuleKind.exclude
        ? RuleIntensityScope.all
        : _intensity,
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
          Wrap(
            spacing: GiuliaTokens.spacingXs,
            runSpacing: GiuliaTokens.spacingXs,
            children: [
              for (final kind in PersonalRuleKind.values)
                ChoiceChip(
                  key: ValueKey('rule-kind-${kind.name}'),
                  label: Text(kind.label),
                  selected: _kind == kind,
                  onSelected: (_) => setState(() {
                    _kind = kind;
                    _error = null;
                  }),
                ),
            ],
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
          if (_kind != PersonalRuleKind.exclude) ...[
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
          ],
          if (_kind == PersonalRuleKind.exclude)
            Text(
              'An diesen Tagen plant der Coach diese Sportart nicht und wählt '
              'aus deinen übrigen Sportarten die Einheit, die heute am besten '
              'passt. Eine Ausnahme für ein bestimmtes Datum (z. B. Skitag im '
              'Urlaub) geht vor.',
              style: text.bodySmall?.copyWith(
                color: GiuliaTokens.textSecondary,
              ),
            )
          else if (_kind == PersonalRuleKind.rampUp) ...[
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
              ActionChip(
                key: const ValueKey('rule-weekdays-workdays'),
                label: const Text('Mo–Fr'),
                onPressed: () => setState(() => _weekdays = {1, 2, 3, 4, 5}),
              ),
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
