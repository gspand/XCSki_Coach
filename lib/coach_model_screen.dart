import 'package:flutter/material.dart';
import 'package:xc_coach/app/athlete_model_service.dart';
import 'package:xc_coach/app/athlete_onboarding.dart';
import 'package:xc_coach/intelligence/athlete_profile/athlete_profile.dart';
import 'package:xc_coach/intelligence/technique/technique_model.dart';

import 'coach_store.dart';
import 'xc_design.dart';

/// Der gesamte Regelkreis eines Athleten auf einer Seite: Einrichtung,
/// Leistungszustand, Limiter, Prognosestatus, nächste Einheit, Änderungen
/// und 14-Tage-Vorschlag. Alles stammt aus [AthleteModelService].
class CoachModelScreen extends StatefulWidget {
  const CoachModelScreen({
    super.key,
    required this.store,
    required this.athlete,
    required this.name,
    this.onAthleteCreated,
  });

  final CoachStore store;
  final String athlete;
  final String name;
  final ValueChanged<String>? onAthleteCreated;

  @override
  State<CoachModelScreen> createState() => _CoachModelScreenState();
}

class _CoachModelScreenState extends State<CoachModelScreen> {
  AthleteModelSnapshot? current;
  AthleteModelSnapshot? previous;
  List<OnboardingStep> steps = const [];
  List<DataSourceStatus> sources = const [];

  CoachStore get s => widget.store;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  void _refresh({bool invalidate = false}) {
    if (invalidate) s.today.invalidate(widget.athlete);
    final now = DateTime.now();
    final snapshot = s.model.evaluate(widget.athlete, now: now);
    final history = s.model.history(widget.athlete);
    final before = history.reversed
        .where((h) => h.signature != snapshot.signature)
        .firstOrNull;
    setState(() {
      current = snapshot;
      previous = before;
      sources = s.onboarding.dataSources(widget.athlete);
      steps = s.onboarding.steps(
        widget.athlete,
        now: now,
        informationNeeds: s.today
            .of(widget.athlete, now: now)
            .needs
            .informationNeeds,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final snap = current;
    return Scaffold(
      appBar: AppBar(
        title: Text('Coach-Modell · ${widget.name}'),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.person_add_alt),
            label: const Text('Neuer Athlet'),
            onPressed: _createAthlete,
          ),
        ],
      ),
      body: snap == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(Gap.m),
              children: [
                _setup(),
                _gap,
                _next(snap),
                _gap,
                _forecast(snap),
                _gap,
                _capacity(snap),
                _gap,
                _limiters(snap),
                _gap,
                _changes(snap),
                _gap,
                _plan(snap),
                _gap,
                _sources(),
              ],
            ),
    );
  }

  static const _gap = SizedBox(height: Gap.m);

  Widget _setup() => XcCard(
    title: 'Einrichtung',
    icon: Icons.checklist,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final step in steps)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              step.done ? Icons.check_circle : Icons.radio_button_unchecked,
              color: step.done
                  ? XcColors.of(context).ok
                  : XcColors.of(context).muted,
            ),
            title: Text(step.title),
            subtitle: Text([step.summary, ?step.nextAction].join('\n')),
          ),
        Wrap(
          spacing: Gap.s,
          children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.badge_outlined),
              label: const Text('Profil'),
              onPressed: _editProfile,
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.downhill_skiing),
              label: const Text('Technik einschätzen'),
              onPressed: _editTechnique,
            ),
          ],
        ),
      ],
    ),
  );

  Widget _next(AthleteModelSnapshot snap) {
    final d = snap.decision;
    final cues = (d['techniqueCues'] as List? ?? const [])
        .cast<Map<String, dynamic>>();
    final deferred = (d['techniqueDeferred'] as List? ?? const [])
        .cast<String>();
    return XcCard(
      title: 'Nächste Einheit',
      period: 'für ${d['forDay']}',
      icon: Icons.flag_outlined,
      figure: '${d['minutes'] ?? 0}',
      figureUnit: 'min',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if ((d['doneTodayMinutes'] as int? ?? 0) >=
              AthleteModelService.minTrainedMinutesForDone)
            Text('Heute erledigt: ${d['doneTodayMinutes']} min Training'),
          Text(
            '${d['title'] ?? d['action']}',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (d['intensity'] != null) Text('${d['intensity']}'),
          if (d['intensitySource'] != null)
            Text('Vorgaben aus: ${d['intensitySource']}', style: _muted),
          const SizedBox(height: Gap.s),
          Text('Warum: ${d['reason']}'),
          for (final c in cues) ...[
            const SizedBox(height: Gap.s),
            Text(
              'Technik ${c['skill']} (${c['basis']})',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            Text('Fokus: ${c['focus']}'),
            Text('Übung: ${c['drill']}'),
          ],
          for (final t in deferred) Text(t, style: _muted),
        ],
      ),
    );
  }

  Widget _forecast(AthleteModelSnapshot snap) {
    final f = snap.forecast;
    final central = f['centralSeconds'] as int?;
    final gap = f['gapSeconds'] as int?;
    return XcCard(
      title: 'Rennprognose',
      period: 'Status: ${f['label']}',
      icon: Icons.timer_outlined,
      figure: central == null ? '–' : _clock(central),
      source: f['method'] as String?,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (central != null)
            Text(
              'Spanne ${_clock(f['lowSeconds'] as int)}–${_clock(f['highSeconds'] as int)} '
              '(Sensitivität, kein Konfidenzintervall)',
            ),
          if (gap != null)
            Text(
              'Abstand zur Zielzeit ${_clock(f['targetSeconds'] as int)}: '
              '${gap >= 0 ? '+' : '−'}${_clock(gap.abs())}',
            ),
          for (final r in (f['reasons'] as List).cast<String>())
            Text('• $r', style: _muted),
        ],
      ),
    );
  }

  Widget _capacity(AthleteModelSnapshot snap) => XcCard(
    title: 'Leistungszustand',
    icon: Icons.monitor_heart_outlined,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final c in snap.capacity.values.cast<Map>())
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text('${c['label']}'),
            subtitle: c['reason'] == null ? null : Text('${c['reason']}'),
            trailing: Text(
              c['value'] == null
                  ? _kind(c['kind'] as String)
                  : '${(c['value'] as num).toStringAsFixed(1)} ${c['unit'] ?? ''}\n${_kind(c['kind'] as String)}',
              textAlign: TextAlign.end,
            ),
          ),
        Text(_coverage(snap), style: _muted),
        Text(_volume(snap), style: _muted),
        Text(_response(snap), style: _muted),
        Text(_adaptation(snap), style: _muted),
        Text(
          'Bereitschaft: ${(snap.document['readiness'] as Map)['label']} · '
          '${((snap.document['readiness'] as Map)['signals'] as List).join(' · ')}',
          style: _muted,
        ),
      ],
    ),
  );

  Widget _limiters(AthleteModelSnapshot snap) => XcCard(
    title: 'Limiter und offene Diagnostik',
    icon: Icons.troubleshoot,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in snap.limiters)
          Padding(
            padding: const EdgeInsets.only(bottom: Gap.s),
            child: Text(
              '${l['label']} – ${l['dataGap'] == true ? 'Datenlücke, kein Befund' : 'Sicherheit ${l['confidence']}'}\n${l['reason']}',
            ),
          ),
        const Divider(),
        for (final n in snap.diagnostics)
          Text('Empfohlen: ${n['label']} (${n['priority']})'),
      ],
    ),
  );

  Widget _changes(AthleteModelSnapshot snap) => XcCard(
    title: 'Was sich durch neue Daten geändert hat',
    period: previous == null
        ? 'erster Stand'
        : 'seit ${previous!.asOf.toLocal().toString().substring(0, 16)}',
    icon: Icons.history,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final c in describeModelChanges(previous, snap)) Text('• $c'),
      ],
    ),
  );

  Widget _plan(AthleteModelSnapshot snap) => XcCard(
    title: '14-Tage-Vorschlag',
    period: 'Vorschlag – gespeicherter Plan bleibt unverändert',
    icon: Icons.calendar_view_week,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in snap.plan)
          Text(
            '${p['day']}  ${p['title']} · ${p['minutes']} min'
            '${p['intensity'] == null ? '' : ' · ${p['intensity']}'}'
            '${p['need'] == null ? '' : ' · ${p['need']}'}',
          ),
      ],
    ),
  );

  Widget _sources() => XcCard(
    title: 'Datenquellen',
    icon: Icons.sync_alt,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final src in sources)
          Text(
            '${src.label}: ${src.count}'
            '${src.lastAt == null ? '' : ' · zuletzt ${src.lastAt!.toLocal().toString().substring(0, 10)}'}'
            '${src.note == null ? '' : ' · ${src.note}'}',
          ),
      ],
    ),
  );

  static String _volume(AthleteModelSnapshot snap) {
    final v = (snap.document['volume'] as Map?)?.cast<String, dynamic>();
    if (v == null) return '';
    String h(Object? m) =>
        '${(((m as num?) ?? 0) / 60).toStringAsFixed(1).replaceAll('.', ',')} h';
    return 'Umfang: Schnitt der letzten 4 Wochen ${h(v['chronicWeeklyMinutes'])}/Woche, '
        '${v['historyKnown'] == true ? 'Grenze für 7 Tage ${h(v['capMinutes'])}' : 'keine Steigerungsgrenze (Historie unvollständig)'}'
        '${v['budgetMinutes'] == null ? '' : ' (Budget ${h(v['budgetMinutes'])})'}, '
        'geplant ${h(v['plannedNext7Minutes'])}. ${v['rule']}.';
  }

  /// XC-REAKTION-1: was der Coach aus deinen eigenen Nächten gelernt hat.
  static String _response(AthleteModelSnapshot snap) {
    final r = (snap.document['response'] as Map?)?.cast<String, dynamic>();
    if (r == null || (r['nights'] as num? ?? 0) == 0) {
      return 'Eigene Trainingsreaktion: keine nächtlichen HRV-Werte – noch nichts gelernt.';
    }
    final findings = [
      for (final f in (r['findings'] as List).cast<Map>())
        if (f['verdict'] != 'insufficient') f['summary'] as String,
    ];
    final effects = [
      if (r['intenseNeedsThirdEasyDay'] == true)
        'nach intensiven Tagen drei lockere Tage',
      if (r['longNeedsEasyNextDay'] == true)
        'nach langen Tagen kein intensiver Reiz',
    ];
    return 'Eigene Trainingsreaktion (${r['nights']} Nächte ${r['from']} bis ${r['to']}, '
        'ab ${r['minimumN']} Fällen, bedeutsam ab ${r['swcSd'].toString().replaceAll('.', ',')} SD): '
        '${findings.isEmpty ? 'noch kein belastbarer Befund' : findings.join('; ')}. '
        'Wirkung auf den Plan: ${effects.isEmpty ? 'keine (Regeln für alle gelten)' : effects.join(', ')}.';
  }

  /// XC-REAKTION-2: Fitnessmarker und was bei dir messbar wirkt.
  static String _adaptation(AthleteModelSnapshot snap) {
    final a = (snap.document['adaptation'] as Map?)?.cast<String, dynamic>();
    if (a == null) return '';
    return 'Eigene Trainingswirkung: '
        '${(a['statements'] as List).cast<String>().join('; ')}. '
        'Beobachtung über Blöcke, kein Experiment; noch ohne Planwirkung.';
  }

  static String _coverage(AthleteModelSnapshot snap) {
    final c = (snap.document['coverage'] as Map).cast<String, dynamic>();
    String pct(Object? v) => '${(((v as num?) ?? 0) * 100).round()} %';
    return 'Belastung 28 Tage: gemessen ${pct(c['loadCoverageMeasured28d'])} '
        '(${c['measuredLoadDays28d']} Trainingstage mit HF), mit Schätzungen '
        '${pct(c['loadCoverageWithEstimates28d'])} '
        '(${c['imputedLoadDays28d']} Tage geschätzt, '
        '${c['derivedRestDays28d']} trainingsfrei laut Uhr, '
        '${c['unknownDays28d']} unbekannt)';
  }

  TextStyle? get _muted => Theme.of(
    context,
  ).textTheme.bodySmall?.copyWith(color: XcColors.of(context).muted);

  static String _kind(String k) => switch (k) {
    'measured' => 'gemessen',
    'estimated' => 'geschätzt',
    'derived' => 'abgeleitet',
    _ => 'unbekannt',
  };

  static String _clock(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final sec = seconds % 60;
    return '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  Future<void> _editProfile() async {
    final repo = AthleteProfileRepository(s.db);
    final p = repo.load(widget.athlete);
    final hours = TextEditingController(
      text: p.weeklyHoursMax?.toString() ?? '',
    );
    final years = TextEditingController(
      text: p.trainingYears?.toString() ?? '',
    );
    final limits = TextEditingController(text: p.limitations ?? '');
    final sports = {...p.sports};
    final devices = {...p.devices};
    const sportOptions = {
      'skiSkating': 'Skating',
      'skiClassic': 'Klassisch',
      'rollerSki': 'Rollski',
      'ercolina': 'Ercolina',
      'running': 'Laufen',
      'cycling': 'Rad',
      'strength': 'Kraft',
    };
    const deviceOptions = {
      'garmin': 'Garmin',
      'hrStrap': 'HF-Gurt',
      'powerMeter': 'Leistungsmesser',
      'favero': 'Favero',
      'ercolina': 'Ercolina',
      'lactateScout': 'Lactate Scout',
      'strava': 'Strava',
    };
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Athletenprofil'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: hours,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Verfügbare Stunden pro Woche (max.)',
                  ),
                ),
                TextField(
                  controller: years,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Trainingsjahre',
                  ),
                ),
                const SizedBox(height: Gap.s),
                const Text('Sportarten'),
                Wrap(
                  spacing: Gap.xs,
                  children: [
                    for (final e in sportOptions.entries)
                      FilterChip(
                        label: Text(e.value),
                        selected: sports.contains(e.key),
                        onSelected: (v) => set(
                          () => v ? sports.add(e.key) : sports.remove(e.key),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: Gap.s),
                const Text('Geräte und Quellen'),
                Wrap(
                  spacing: Gap.xs,
                  children: [
                    for (final e in deviceOptions.entries)
                      FilterChip(
                        label: Text(e.value),
                        selected: devices.contains(e.key),
                        onSelected: (v) => set(
                          () => v ? devices.add(e.key) : devices.remove(e.key),
                        ),
                      ),
                  ],
                ),
                TextField(
                  controller: limits,
                  decoration: const InputDecoration(
                    labelText: 'Einschränkungen (optional)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Speichern'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    final h = double.tryParse(hours.text.replaceAll(',', '.'));
    final y = double.tryParse(years.text.replaceAll(',', '.'));
    repo.save(
      AthleteProfile(
        athleteId: widget.athlete,
        weeklyHoursMax: h != null && h > 0 ? h : null,
        trainingYears: y != null && y >= 0 ? y : null,
        sports: sports.toList(),
        devices: devices.toList(),
        limitations: limits.text.trim().isEmpty ? null : limits.text.trim(),
        preferences: p.preferences,
      ),
      nowUtcUs: DateTime.now().microsecondsSinceEpoch,
    );
    _refresh(invalidate: true);
  }

  Future<void> _editTechnique() async {
    final discipline = switch ((current?.document['goal']
        as Map?)?['modality']) {
      'ski_skating' => TechniqueDiscipline.skating,
      'ski_classic' => TechniqueDiscipline.classic,
      _ => null,
    };
    final skills = [
      for (final skill in TechniqueSkill.values)
        if (discipline == null ||
            TechniqueProfile.relevanceFor(skill, discipline) > 0)
          skill,
    ];
    final ratings = <TechniqueSkill, int>{};
    var source = TechniqueSource.self;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Technik einschätzen'),
          content: SizedBox(
            width: 520,
            child: ListView(
              shrinkWrap: true,
              children: [
                const Text(
                  '1 = große Schwäche · 3 = solide · 5 = sehr gut. '
                  'Leer lassen, was du nicht einschätzen kannst.',
                ),
                DropdownButton<TechniqueSource>(
                  value: source,
                  items: [
                    for (final src in TechniqueSource.values)
                      DropdownMenuItem(value: src, child: Text(src.label)),
                  ],
                  onChanged: (v) => set(() => source = v ?? source),
                ),
                for (final skill in skills) ...[
                  Text(skill.label),
                  Wrap(
                    spacing: Gap.xs,
                    children: [
                      for (var r = 1; r <= 5; r++)
                        ChoiceChip(
                          label: Text('$r'),
                          selected: ratings[skill] == r,
                          onSelected: (v) => set(
                            () =>
                                v ? ratings[skill] = r : ratings.remove(skill),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Speichern'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || ratings.isEmpty || !mounted) return;
    final now = DateTime.now().toUtc();
    final repo = TechniqueAssessmentRepository(s.db);
    for (final e in ratings.entries) {
      repo.add(
        TechniqueAssessment(
          id: '${widget.athlete}-${e.key.key}-${now.microsecondsSinceEpoch}',
          athleteId: widget.athlete,
          skill: e.key,
          rating: e.value,
          source: source,
          assessedAt: now,
        ),
        nowUtcUs: now.microsecondsSinceEpoch,
      );
    }
    _refresh(invalidate: true);
  }

  Future<void> _createAthlete() async {
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Neuen Athleten anlegen'),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Anlegen'),
          ),
        ],
      ),
    );
    final n = name.text.trim();
    if (ok != true || n.isEmpty || !mounted) return;
    final now = DateTime.now().microsecondsSinceEpoch;
    final id = 'ath-$now';
    s.onboarding.createAthlete(
      id: id,
      organizationId: organization,
      name: n,
      nowUtcUs: now,
    );
    widget.onAthleteCreated?.call(id);
    if (mounted) Navigator.of(context).pop();
  }
}
