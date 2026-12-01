/// Einstellungen › Eigene Regeln und › Kraft, Stabi & Mobilisation.
///
/// Ohne Regeln gilt der Plan unverändert. Was eine Regel bewirkt, steht in
/// [PersonalRuleSet]; Wochenumfang und Steigerung stehen in der
/// Trainingswoche.
library;

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:xc_coach/database/personal_training_rule_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';

import 'settings_kit.dart';
import 'xc_design.dart';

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

  CalendarDay get _today => widget.today ?? CalendarDay.ofLocal(clock.now());

  void _save(PersonalRuleSet rules) {
    widget.repository.save(
      widget.athleteId,
      rules,
      nowUtcUs: clock.now().toUtc().microsecondsSinceEpoch,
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
            style: FilledButton.styleFrom(
              backgroundColor: XcColors.of(ctx).alert,
              foregroundColor: Colors.white,
            ),
            child: const Text('Löschen'),
          ),
        ],
      ),
    );
    if (confirmed == true) _save(_rules.remove(rule.id));
  }

  String _rampStatus(PersonalTrainingRule rule) {
    final start = rule.rampStart;
    if (start == null) return '';
    final factor = rule.rampFactorOn(_today);
    if (_today.isBefore(start)) {
      return 'Beginnt in ${_today.daysUntil(start)} Tagen.';
    }
    if (factor >= 1.0) return 'Abgeschlossen.';
    return 'Heute: ${(factor * 100).round()} % der normalen Dauer.';
  }

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    return XcSettingsPage(
      title: 'Eigene Regeln',
      intro:
          'Standard ist, was der Plan vorsieht. Regeln passen die Dauer an '
          'oder schließen eine Sportart an bestimmten Tagen aus. Schutz bei '
          'Krankheit oder Schmerz und dein Zeitfenster gehen immer vor.',
      children: [
        XcSection(
          title: 'Regeln',
          children: [
            if (_rules.rules.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Gap.m),
                child: Text(
                  'Noch keine Regeln. Beispiele: «Kein Skilanglauf draußen '
                  'am Mo–Fr», «Radfahren: höchstens 1,5 h» oder eine '
                  'Einstiegsphase, die in den ersten zwei Wochen kürzer '
                  'trainiert.',
                  style: XcType.small(c),
                ),
              ),
            for (final rule in _rules.rules)
              InkWell(
                key: ValueKey('rule-${rule.id}'),
                onTap: () => _edit(rule),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.m, 12, Gap.xs, 12),
                  child: Row(
                    children: [
                      XcIconBadge(
                        switch (rule.kind) {
                          PersonalRuleKind.minDuration =>
                            Icons.vertical_align_bottom,
                          PersonalRuleKind.maxDuration =>
                            Icons.vertical_align_top,
                          PersonalRuleKind.rampUp => Icons.trending_up,
                          PersonalRuleKind.exclude => Icons.block,
                        },
                        color: rule.enabled ? c.accent : c.muted,
                        size: 34,
                      ),
                      const SizedBox(width: Gap.m),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              rule.kind.label,
                              style: XcType.body(
                                c,
                              ).copyWith(fontWeight: FontWeight.w600),
                            ),
                            Text(
                              [
                                rule.summary,
                                if (rule.kind == PersonalRuleKind.rampUp)
                                  _rampStatus(rule),
                                ?rule.note,
                              ].join('\n'),
                              style: XcType.small(c),
                            ),
                          ],
                        ),
                      ),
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
            InkWell(
              key: const ValueKey('add-personal-rule'),
              onTap: _edit,
              child: Padding(
                padding: const EdgeInsets.all(Gap.m),
                child: Row(
                  children: [
                    Icon(Icons.add_circle_outline, color: c.accent),
                    const SizedBox(width: Gap.m),
                    Text(
                      'Regel hinzufügen',
                      style: XcType.body(
                        c,
                      ).copyWith(color: c.accent, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Kraft, Stabi und Mobilisation pro Woche, dauerhaft oder nur nächste
/// Woche.
class StrengthPage extends StatefulWidget {
  const StrengthPage({
    super.key,
    required this.athleteId,
    required this.repository,
    this.onChanged,
    this.today,
  });

  final String athleteId;
  final PersonalTrainingRuleRepository repository;
  final VoidCallback? onChanged;
  final CalendarDay? today;

  @override
  State<StrengthPage> createState() => _StrengthPageState();
}

class _StrengthPageState extends State<StrengthPage> {
  late PersonalRuleSet _rules = widget.repository.rulesOf(widget.athleteId);
  CalendarDay get _today => widget.today ?? CalendarDay.ofLocal(clock.now());

  void _set(RecoveryFrequency next) {
    widget.repository.save(
      widget.athleteId,
      _rules.withRecovery(next),
      nowUtcUs: clock.now().toUtc().microsecondsSinceEpoch,
    );
    setState(() => _rules = widget.repository.rulesOf(widget.athleteId));
    widget.onChanged?.call();
  }

  @override
  Widget build(BuildContext context) {
    final f = _rules.recovery;
    final nextWeek = _today.weekStart.addDays(7);
    final override = f.weekOverride?.weekStart == nextWeek
        ? f.weekOverride
        : null;
    XcStepperRow counter(
      String key,
      String title,
      String subtitle,
      int value,
      ValueChanged<int> onChanged,
    ) => XcStepperRow(
      valueKey: key,
      title: title,
      subtitle: subtitle,
      value: '$value×',
      onMinus: value > 0 ? () => onChanged(value - 1) : null,
      onPlus: value < RecoveryFrequency.maxPerWeek
          ? () => onChanged(value + 1)
          : null,
    );
    return XcSettingsPage(
      title: 'Kraft, Stabi & Mobilisation',
      intro:
          'Diese Einheiten kommen neben das Ausdauertraining. Der Plan legt '
          'sie auf ruhige Tage, nie auf Tage mit harter Einheit.',
      children: [
        XcSection(
          title: 'Kraft',
          footer:
              'Maximalkraft verbessert die Doppelstock-Ökonomie und die '
              'Leistung im Langlauf (Østerås et al. 2002; Losnegard et al. '
              '2011). Sie zählt auch als Stabi-Einheit.',
          children: [
            XcSwitchRow(
              key: const ValueKey('recovery-strength'),
              title: 'Maximalkraft im Kraftraum',
              subtitle:
                  '2× pro Woche in der Grundlage, 1× ab sechs Wochen vor dem '
                  'Rennen, keine in den letzten 14 Tagen davor. Mit '
                  'Rumpfblock.',
              value: f.strengthOn,
              onChanged: (on) => _set(f.copyWith(strength: on)),
            ),
          ],
        ),
        XcSection(
          title: 'Pro Woche',
          footer:
              'Standard: ${RecoveryFrequency.defaultStability}× Stabi (Dosis '
              'der Langlaufstudie RG01, je etwa 15 min), '
              '${RecoveryFrequency.defaultMobility}× Mobilisation (Blackroll '
              'und Dehnen, bevorzugt nach harten Tagen).',
          children: [
            counter(
              'recovery-stability',
              'Stabi',
              'Rumpf und Rücken, am Boden',
              f.stability,
              (v) => _set(f.copyWith(stabilityPerWeek: v)),
            ),
            counter(
              'recovery-mobility',
              'Mobilisation',
              'Beweglichkeit, weniger Muskelkater',
              f.mobility,
              (v) => _set(f.copyWith(mobilityPerWeek: v)),
            ),
          ],
        ),
        XcSection(
          title: 'Nur nächste Woche',
          children: [
            XcSwitchRow(
              key: const ValueKey('recovery-next-week'),
              title: 'Nächste Woche anders',
              subtitle:
                  'Nur für die Woche ab ${nextWeek.day}.${nextWeek.month}.; '
                  'danach gilt wieder die Einstellung oben.',
              value: override != null,
              onChanged: (on) => _set(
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
                'statt ${f.stability}×',
                o.stability,
                (v) => _set(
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
                'statt ${f.mobility}×',
                o.mobility,
                (v) => _set(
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
      ],
    );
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
        'rule-${clock.now().toUtc().microsecondsSinceEpoch}',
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
    final gap = const SizedBox(height: Gap.l);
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
        padding: const EdgeInsets.all(Gap.l),
        children: [
          Wrap(
            spacing: Gap.xs,
            runSpacing: Gap.xs,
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
              'passt. Ein eingetragener Zeitraum (z. B. Skiurlaub unter '
              'Urlaub & Zeiträume im Plan) geht vor.',
              style: XcType.small(XcColors.of(context)),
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
              style: XcType.small(XcColors.of(context)),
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
          const SizedBox(height: Gap.xs),
          Wrap(
            spacing: Gap.xs,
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
            style: XcType.small(XcColors.of(context)),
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
              padding: const EdgeInsets.all(Gap.m),
              child: Text(
                _error ?? preview.validate() ?? preview.summary,
                style: text.bodyMedium?.copyWith(
                  color: _error != null ? XcColors.of(context).alert : null,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
