/// Einstellungen: eine Seite statt eines Menüs mit vierzehn Einträgen.
///
/// XC-EINST-1 (Jan, 30.11.2026: «die Einstellungen sind noch Katastrophe»).
/// Reihenfolge nach der Frage, die man sich stellt: Für wen plane ich
/// (Profil)? Worauf und wie viel (Ziel und Woche)? Wie hart, und wie messe
/// ich das (Intensität und Tests)? Woher weiß der Coach etwas (Daten)? Jede
/// Einstellung steht an genau einem Ort, und jede Zeile nennt ihren
/// aktuellen Stand – beim Umfang auch, was diese Woche wirklich im Plan
/// steht und welche Grenze kürzt. Jedes Gerät hat seine eigene Datenbank,
/// darum sieht man hier auf einen Blick, was auf diesem Gerät gilt.
library;

import 'package:clock/clock.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:xc_coach/database/diagnostics_repository.dart';
import 'package:xc_coach/domain/diagnostic_catalogue.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/intelligence/personal_rules/personal_training_rules.dart';

import 'account_page.dart' show accountEmail;
import 'coach_store.dart';
import 'control_test_page.dart';
import 'intensity_model_page.dart';
import 'equipment_page.dart';
import 'settings_kit.dart';
import 'training_week_page.dart';
import 'untracked_page.dart';
import 'xc_design.dart';

/// Was die Einstellungen öffnen; die App-Hülle kennt die Ziele.
class SettingsActions {
  const SettingsActions({
    required this.goals,
    required this.trainingWeek,
    this.equipment,
    required this.strength,
    required this.rules,
    required this.diagnostics,
    required this.garmin,
    required this.sources,
    required this.status,
    required this.insight,
    required this.academy,
    required this.editProfile,
    this.cycle,
    this.watch,
    this.backup,
    this.account,
    this.untracked,
    this.addProfile,
  });

  final Future<void> Function() goals,
      trainingWeek,
      strength,
      rules,
      diagnostics,
      garmin,
      sources,
      status,
      insight,
      academy,
      editProfile;
  final Future<void> Function()? cycle;

  /// XC-GERAET-1: Ercolina, Rollski, Rad-Rolle.
  final Future<void> Function()? equipment;

  /// iPhone: Tagesplan auf die Uhr (true) oder Freigabe beenden (false).
  final void Function(bool on)? watch;

  /// XC-SICHERUNG-1: Sicherung erstellen und einlesen (neues Gerät).
  final Future<void> Function()? backup;

  /// XC-KONTO-1: ein Konto für GIULIA und XC, Abgleich aller Geräte.
  final Future<void> Function()? account;

  /// XC-OHNEUHR-1: Zeitraum ohne Aufzeichnung.
  final Future<void> Function()? untracked;

  /// Ein weiteres Profil anlegen (mit Ziel und Woche, wie beim ersten Start).
  final Future<void> Function()? addProfile;
}

/// «2 Stufentests · zuletzt Radfahren 08/2026» – damit die Diagnostik
/// zeigt, was gespeichert ist, ohne sie zu öffnen.
String diagnosticsSummary(CoachStore s, String athlete) {
  final tests = DiagnosticsRepository(
    s.db,
    platform: s.platform,
  ).testsOfAthlete(athlete);
  if (tests.isEmpty) return 'Noch keiner · misst deine Schwellen LT1 und LT2';
  final last = tests.first;
  final at = DateTime.fromMicrosecondsSinceEpoch(
    last.startedAtUtcUs,
    isUtc: true,
  ).toLocal();
  final sport =
      DiagnosticSport.classify(
        sport: last.sport,
        protocol: last.protocol,
        measurementSource: last.measurementSource,
      )?.label ??
      last.sport;
  return '${tests.length} ${tests.length == 1 ? 'Stufentest' : 'Stufentests'}'
      ' · zuletzt $sport ${at.month.toString().padLeft(2, '0')}/${at.year}';
}

class SettingsPage extends StatefulWidget {
  const SettingsPage({
    super.key,
    required this.store,
    required this.athlete,
    required this.actions,
    required this.themeMode,
    required this.onThemeMode,
    this.onProfile,
    this.today,
  });

  final CoachStore store;
  final String athlete;
  final SettingsActions actions;
  final ThemeMode themeMode;
  final ValueChanged<ThemeMode> onThemeMode;

  /// Anderes Profil wählen; null bei nur einem Profil.
  final ValueChanged<String>? onProfile;
  final CalendarDay? today;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  CoachStore get s => widget.store;
  late String id = widget.athlete;
  late ThemeMode mode = widget.themeMode;
  CalendarDay get today => widget.today ?? CalendarDay.ofLocal(clock.now());

  Future<void> open(Future<void> Function() action) async {
    await action();
    if (mounted) setState(() {});
  }

  String _goalSummary() {
    final goal = TrainingGoal.primary(
      s.goals
          .goalsOf(id)
          .where((g) => g.day == null || !g.day!.isBefore(today)),
      today,
    );
    if (goal == null) return 'Noch kein Ziel';
    final day = goal.day;
    final t = goal.targetSeconds;
    return [
      goal.name,
      if (day != null) 'in ${today.daysUntil(day).abs()} Tagen',
      if (t != null)
        'Ziel ${t ~/ 3600}:${(t % 3600 ~/ 60).toString().padLeft(2, '0')}',
    ].join(' · ');
  }

  String _strengthSummary(RecoveryFrequency f) => [
    if (f.strengthOn) 'Maximalkraft',
    '${f.stability}× Stabi',
    '${f.mobility}× Mobilisation',
  ].join(' · ');

  String _rulesSummary(PersonalRuleSet r) {
    final active = r.rules.where((x) => x.enabled).length;
    return switch (active) {
      0 =>
        r.rules.isEmpty ? 'Keine – der Plan gilt, wie er ist' : 'Alle pausiert',
      1 => '1 Regel aktiv',
      _ => '$active Regeln aktiv',
    };
  }

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final a = s.athletes.firstWhere((x) => x.id == id);
    final rules = s.rules.rulesOf(id);
    final hasGoal = _goalSummary() != 'Noch kein Ziel';
    final watched = s.platform.appState('xc.watch.v2.profile') == id;
    final act = widget.actions;
    Future<void> push(Widget page) => Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => page));
    return XcSettingsPage(
      title: 'Einstellungen',
      children: [
        _ProfileHeader(
          name: a.name,
          profiles: [for (final p in s.athletes) (p.id, p.name)],
          selected: id,
          onEdit: () => open(act.editProfile),
          onAdd: act.addProfile == null ? null : () => open(act.addProfile!),
          onSelect: widget.onProfile == null
              ? null
              : (v) {
                  widget.onProfile!(v);
                  setState(() => id = v);
                },
        ),
        const SizedBox(height: Gap.l),
        XcSection(
          title: 'Ziel und Woche',
          children: [
            XcSettingTile(
              key: const ValueKey('settings-goals'),
              icon: Icons.flag_outlined,
              title: 'Wettkampfziel',
              value: _goalSummary(),
              badge: hasGoal ? null : 'offen',
              color: c.accent,
              onTap: () => open(act.goals),
            ),
            XcSettingTile(
              key: const ValueKey('settings-week'),
              icon: Icons.date_range_outlined,
              title: 'Trainingswoche',
              value: trainingWeekSummary(s, id, today: today),
              color: c.power,
              onTap: () => open(act.trainingWeek),
            ),
            if (act.equipment case final equipment?)
              XcSettingTile(
                key: const ValueKey('settings-equipment'),
                icon: Icons.rowing,
                title: 'Sportarten & Geräte',
                value: equipmentSummary(s, id),
                color: c.accent,
                onTap: () => open(equipment),
              ),
            XcSettingTile(
              key: const ValueKey('settings-strength'),
              icon: Icons.fitness_center,
              title: 'Kraft, Stabi & Mobilisation',
              value: _strengthSummary(rules.recovery),
              color: const Color(0xff7b5cc4),
              onTap: () => open(act.strength),
            ),
            // XC-ZYKLUS-1: an einem Ort – Planung und Eintrag zusammen.
            if (act.cycle != null) ...[
              XcSettingTile(
                key: const ValueKey('settings-cycle'),
                icon: Icons.favorite_border,
                title: 'Zyklus & Befinden',
                value: 'Periode und Symptome eintragen',
                color: c.alert,
                onTap: () => open(act.cycle!),
              ),
              XcSwitchRow(
                key: const ValueKey('settings-cycle-adapt'),
                title: 'Training an den Zyklus anpassen',
                subtitle:
                    'Harte Einheiten bevorzugt in der ersten Zyklushälfte; '
                    'dein Befinden geht immer vor.',
                value: s.cycleAdapt(id),
                onChanged: (v) {
                  s.setCycleAdapt(id, v);
                  setState(() {});
                },
              ),
            ],
            XcSettingTile(
              key: const ValueKey('settings-rules'),
              icon: Icons.rule,
              title: 'Eigene Regeln',
              value: _rulesSummary(rules),
              color: c.muted,
              onTap: () => open(act.rules),
            ),
          ],
        ),
        XcSection(
          title: 'Intensität und Tests',
          children: [
            XcSettingTile(
              key: const ValueKey('settings-intensity'),
              icon: Icons.stacked_bar_chart,
              title: 'Intensitätsmodell',
              value: intensityModelSummary(s, id, today),
              color: c.power,
              onTap: () => open(
                () => push(
                  IntensityModelPage(store: s, athlete: id, today: today),
                ),
              ),
            ),
            XcSettingTile(
              key: const ValueKey('settings-control-test'),
              icon: Icons.monitor_heart_outlined,
              title: 'Kontrolltest',
              value: controlTestSummary(s, id),
              color: c.heartRate,
              onTap: () => open(
                () =>
                    push(ControlTestPage(store: s, athlete: id, today: today)),
              ),
            ),
            XcSettingTile(
              key: const ValueKey('settings-diagnostics'),
              icon: Icons.water_drop_outlined,
              title: 'Laktattests',
              value: diagnosticsSummary(s, id),
              color: c.lactate,
              onTap: () => open(act.diagnostics),
            ),
          ],
        ),
        XcSection(
          title: 'Daten',
          children: [
            if (act.account != null)
              XcSettingTile(
                key: const ValueKey('settings-account'),
                icon: Icons.cloud_sync_outlined,
                title: 'Konto & Abgleich',
                value: switch (accountEmail(s)) {
                  final m? when m.isNotEmpty => m,
                  _ => 'Plan und Daten auf jedem Gerät gleich',
                },
                color: c.accent,
                onTap: () => open(act.account!),
              ),
            XcSettingTile(
              key: const ValueKey('settings-garmin'),
              icon: Icons.watch_outlined,
              title: 'Garmin Connect',
              value: 'Aktivitäten, Schlaf, HRV, Ruhepuls',
              color: c.heartRate,
              onTap: () => open(act.garmin),
            ),
            XcSettingTile(
              key: const ValueKey('settings-sources'),
              icon: Icons.upload_file_outlined,
              title: 'Dateien importieren',
              value: 'FIT-Dateien, Strava-Archiv',
              color: c.muted,
              onTap: () => open(act.sources),
            ),
            XcSettingTile(
              key: const ValueKey('settings-untracked'),
              icon: Icons.watch_off_outlined,
              title: 'Ohne Uhr trainiert',
              value: untrackedSummary(s, id),
              color: c.muted,
              onTap: () => open(
                act.untracked ??
                    () => push(UntrackedPage(store: s, athlete: id)),
              ),
            ),
            XcSettingTile(
              icon: Icons.fact_check_outlined,
              title: 'Datenstatus',
              value: 'Was der Coach weiß und was fehlt',
              color: c.muted,
              onTap: () => open(act.status),
            ),
            if (act.backup != null)
              XcSettingTile(
                key: const ValueKey('settings-backup'),
                icon: Icons.phonelink_setup_outlined,
                title: 'Sichern & übertragen',
                value: 'Auf ein neues Gerät, vom Mac aufs iPhone',
                color: c.muted,
                onTap: () => open(act.backup!),
              ),
          ],
        ),
        XcSection(
          title: 'Wissen',
          children: [
            XcSettingTile(
              icon: Icons.school_outlined,
              title: 'Trainingswissen',
              value: 'Artikel und Studien hinter dem Plan',
              onTap: () => open(act.academy),
            ),
            XcSettingTile(
              key: const ValueKey('settings-insight'),
              icon: Icons.psychology_outlined,
              title: 'Coach-Einblick',
              value: 'Was der Coach über dich annimmt und warum',
              onTap: () => open(act.insight),
            ),
          ],
        ),
        XcSection(
          title: 'App',
          children: [
            Padding(
              padding: const EdgeInsets.all(Gap.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Darstellung',
                    style: XcType.body(c).copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: Gap.s),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<ThemeMode>(
                      key: const ValueKey('settings-theme'),
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                          value: ThemeMode.light,
                          icon: Icon(Icons.light_mode_outlined, size: 17),
                          label: Text('Hell'),
                        ),
                        ButtonSegment(
                          value: ThemeMode.dark,
                          icon: Icon(Icons.dark_mode_outlined, size: 17),
                          label: Text('Dunkel'),
                        ),
                        ButtonSegment(
                          value: ThemeMode.system,
                          icon: Icon(Icons.brightness_auto_outlined, size: 17),
                          label: Text('Gerät'),
                        ),
                      ],
                      selected: {mode},
                      onSelectionChanged: (v) {
                        setState(() => mode = v.first);
                        widget.onThemeMode(v.first);
                      },
                    ),
                  ),
                ],
              ),
            ),
            if (act.watch != null && Platform.isIOS)
              XcSwitchRow(
                title: 'Tagesplan auf die Apple Watch',
                subtitle:
                    'Die Uhr zeigt die Einheit von heute für '
                    '${a.name.split(' ').first}.',
                value: watched,
                onChanged: (on) {
                  act.watch!(on);
                  setState(() {});
                },
              ),
          ],
        ),
      ],
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.name,
    required this.profiles,
    required this.selected,
    required this.onEdit,
    this.onSelect,
    this.onAdd,
  });

  final String name;
  final List<(String, String)> profiles;
  final String selected;
  final VoidCallback onEdit;
  final ValueChanged<String>? onSelect;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final c = XcColors.of(context);
    final initials = name
        .split(' ')
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    return XcHeroSurface(
      padding: const EdgeInsets.all(Gap.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: c.action,
                child: Text(
                  initials,
                  style: TextStyle(
                    color: c.onAction,
                    fontWeight: FontWeight.w800,
                    fontSize: 18,
                  ),
                ),
              ),
              const SizedBox(width: Gap.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: XcType.section(
                        c,
                      ).copyWith(color: c.onHero, fontSize: 20),
                    ),
                    Text(
                      'Alles hier gilt für dieses Profil, nur auf diesem Gerät.',
                      style: XcType.small(c).copyWith(color: c.onHeroMuted),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('settings-edit-profile'),
                tooltip: 'Profil bearbeiten',
                onPressed: onEdit,
                icon: Icon(Icons.edit_outlined, color: c.onHero),
              ),
            ],
          ),
          if ((onSelect != null && profiles.length > 1) || onAdd != null) ...[
            const SizedBox(height: Gap.m),
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.s,
              children: [
                if (onSelect != null && profiles.length > 1)
                  for (final (pid, pname) in profiles)
                    ChoiceChip(
                      key: ValueKey('settings-profile-$pid'),
                      label: Text(pname.split(' ').first),
                      selected: pid == selected,
                      onSelected: (_) => onSelect!(pid),
                    ),
                if (onAdd != null)
                  ActionChip(
                    key: const ValueKey('settings-add-profile'),
                    avatar: const Icon(Icons.person_add_alt, size: 18),
                    label: const Text('Profil hinzufügen'),
                    onPressed: onAdd,
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
