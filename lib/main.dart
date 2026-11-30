import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:xc_coach/app/active_recovery_service.dart';
import 'package:xc_coach/app/coach_plan_service.dart';
import 'package:xc_coach/app/ercolina_normalization.dart';
import 'package:xc_coach/app/training_profiles.dart';
import 'package:xc_coach/app/session_report.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/database/session_repository.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';
import 'package:xc_coach/ui/analysis/unified_analysis_screen.dart';
import 'package:xc_coach/ui/athlete/athlete_management_dialog.dart';
import 'package:xc_coach/ui/athlete/athlete_state_view_screen.dart';
import 'package:xc_coach/ui/design_system.dart';
import 'package:xc_coach/ui/ercolina/training_goals_list_screen.dart';
import 'package:xc_coach/ui/female_athlete/female_athlete_screen.dart';
import 'package:xc_coach/ui/plan/plan_screen.dart';
import 'package:xc_coach/ui/plan/plan_view_model.dart';
import 'package:xc_coach/ui/today/today_screen.dart';
import 'coach_plan.dart';
import 'evidence_screen.dart';
import 'package:xc_coach/lala/application/lala_controller.dart';
import 'package:xc_coach/database/diagnostics_repository.dart';
import 'package:xc_coach/products/garmin_fit_import.dart';
import 'package:xc_coach/ui/lala/lala_area.dart';
import 'package:xc_coach/ui/academy/academy_home_screen.dart';
import 'coach_model_screen.dart';
import 'account_client.dart';
import 'account_page.dart';
import 'account_sync.dart';
import 'archive_backup.dart';
import 'backup_page.dart';
import 'coach_store.dart';
import 'dashboard.dart';
import 'workout_header.dart';
import 'watch_snapshot.dart';
import 'garmin_history_job.dart';
import 'garmin_personal.dart';
import 'heart_rate_estimate.dart';
import 'data_status.dart';
import 'plan_days_view.dart';
import 'today_home.dart';
import 'overview_page.dart';
import 'diary_page.dart';
import 'xc_design.dart';
import 'garmin_training_status.dart';
import 'giulia_garmin.dart';
import 'giulia_garmin_bridge.dart';
import 'package:http/http.dart' as http;
import 'garmin_connect_screen.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'schedule.dart';
import 'month_plan.dart';
import 'scout_screen.dart';
import 'session_sheet.dart';
import 'package:xc_coach/domain/training_sessions.dart';
import 'connections.dart';
import 'onboarding.dart';
import 'goal_forecast.dart';
import 'app_sidebar.dart';
import 'rules_page.dart';
import 'settings_page.dart';
import 'equipment_page.dart';
import 'training_week_page.dart';
import 'garmin_cycle.dart';
import 'provider_import.dart';
import 'recovery_analysis.dart';
import 'load_analysis.dart';
import 'session_analysis.dart';
import 'ski_technique.dart';

/// Light or dark appearance, chosen in the menu and stored per device.
final themeMode = ValueNotifier(ThemeMode.light);

void main() => runApp(
  ValueListenableBuilder(
    valueListenable: themeMode,
    builder: (context, mode, _) => MaterialApp(
      title: 'XC Ski Coach',
      debugShowCheckedModeBanner: false,
      locale: const Locale('de', 'AT'),
      supportedLocales: const [Locale('de', 'AT')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: xcTheme(),
      darkTheme: xcTheme(dark: true),
      themeMode: mode,
      builder: (context, child) => PaletteScope(child: child!),
      home: const ArchiveStart(),
    ),
  ),
);

/// The one theme of the app; previews use it too.
ThemeData xcTheme({bool dark = false}) {
  final x = dark ? XcColors.dark : XcColors.light;
  // Inputs, cards, dialogs and sheets of the base take the tokens of the
  // mode; text sizes are the same in both.
  final wasDark = GiuliaTokens.dark;
  GiuliaTokens.dark = dark;
  final light = giuliaLightTheme(mode: ProductMode.coach);
  GiuliaTokens.dark = wasDark;
  // Same base for both, so switching never blends incompatible text styles.
  final base = dark
      ? light.copyWith(
          brightness: Brightness.dark,
          textTheme: light.textTheme.apply(
            bodyColor: x.ink,
            displayColor: x.ink,
          ),
          iconTheme: light.iconTheme.copyWith(color: x.ink),
          dividerColor: x.line,
          cardColor: x.surface,
          canvasColor: x.surface,
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: (light.outlinedButtonTheme.style ?? const ButtonStyle())
                .copyWith(
                  foregroundColor: WidgetStatePropertyAll(x.ink),
                  side: WidgetStatePropertyAll(BorderSide(color: x.line)),
                ),
          ),
          textButtonTheme: TextButtonThemeData(
            style: (light.textButtonTheme.style ?? const ButtonStyle())
                .copyWith(foregroundColor: WidgetStatePropertyAll(x.accent)),
          ),
        )
      : light;
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: xcFont),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: xcFont),
    extensions: [x],
    scaffoldBackgroundColor: x.page,
    colorScheme: ColorScheme.fromSeed(
      seedColor: const Color(0xff176651),
      brightness: dark ? Brightness.dark : Brightness.light,
      primary: dark ? x.accent : const Color(0xff155e4c),
      surface: x.surface,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: x.surface,
      foregroundColor: x.ink,
      surfaceTintColor: Colors.transparent,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: x.surface,
      indicatorColor: dark ? x.hero : const Color(0xffdcebc8),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: x.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: x.action.withValues(alpha: dark ? .25 : .7),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: x.ink,
        ),
      ),
    ),
    dividerTheme: DividerThemeData(color: x.line, space: 1, thickness: 1),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        side: WidgetStatePropertyAll(BorderSide(color: x.line)),
        visualDensity: VisualDensity.compact,
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 14),
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(
            fontFamily: xcFont,
            fontSize: 13,
            fontWeight: FontWeight.w700,
          ),
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? (dark ? x.accent.withValues(alpha: .25) : x.hero)
              : x.surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? (dark ? x.ink : x.onHero)
              : x.ink,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: const StadiumBorder(),
        foregroundColor: x.ink,
        backgroundColor: x.surface,
        side: BorderSide(color: x.line),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        textStyle: const TextStyle(
          fontFamily: xcFont,
          fontSize: 13.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: const StadiumBorder(),
        backgroundColor: x.action,
        foregroundColor: x.onAction,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        textStyle: const TextStyle(
          fontFamily: xcFont,
          fontSize: 13.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: x.accent,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontFamily: xcFont,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      shape: StadiumBorder(side: BorderSide(color: x.line)),
      backgroundColor: x.surface,
      labelStyle: TextStyle(
        fontFamily: xcFont,
        color: x.ink,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: x.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: .25),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: x.line),
      ),
      textStyle: TextStyle(color: x.ink, fontSize: 14),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: x.hero,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: TextStyle(color: x.onHero, fontSize: 12),
      waitDuration: const Duration(milliseconds: 400),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: x.hero,
      contentTextStyle: TextStyle(color: x.onHero),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

void _createEmptyArchive(String path) {
  initializeArchive(path, null, withPrivateProfiles: false);
}

/// Öffnet das Archiv auf dem Gerät. Beim ersten Start legt es ein leeres an,
/// und die Einrichtung erstellt das eigene Profil. Danach geht es direkt in
/// die App.
class ArchiveStart extends StatefulWidget {
  const ArchiveStart({super.key});
  @override
  State<ArchiveStart> createState() => _ArchiveStartState();
}

class _ArchiveStartState extends State<ArchiveStart> {
  CoachStore? store;
  String? error;
  String? path;

  @override
  void initState() {
    super.initState();
    open();
  }

  Future<void> open() async {
    setState(() => error = null);
    try {
      final directory = await getApplicationSupportDirectory();
      await directory.create(recursive: true);
      final path = '${directory.path}/$archiveFileName';
      this.path = path;
      if (!File(path).existsSync()) {
        await compute(_createEmptyArchive, path);
      }
      final opened = CoachStore(GiuliaDatabase.open(path));
      if (mounted) setState(() => store = opened);
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    }
  }

  /// XC-SICHERUNG-1: Archiv gegen eine eingelesene Sicherung tauschen.
  /// Erst verschwindet die App-Oberfläche, dann wird die Verbindung
  /// geschlossen und die Datei getauscht, dann öffnet die App neu.
  Future<void> replace(StagedImport staged) async {
    final current = store;
    final live = path;
    if (current == null || live == null) return;
    setState(() => store = null);
    await WidgetsBinding.instance.endOfFrame;
    try {
      commitImport(staged, live: current.db, livePath: live);
    } catch (e) {
      staged.discard();
      current.db.dispose();
      if (mounted) setState(() => error = 'Einlesen abgebrochen: $e');
      return;
    }
    await open();
  }

  @override
  Widget build(BuildContext context) {
    if (store case final s?) {
      if (s.needsOnboarding) {
        return OnboardingScreen(store: s, onDone: (_) => setState(() {}));
      }
      return CoachHome(store: s, archivePath: path, onReplace: replace);
    }
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: error == null
                ? const CircularProgressIndicator()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 16),
                      FilledButton(
                        onPressed: open,
                        child: const Text('Erneut versuchen'),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class CoachHome extends StatefulWidget {
  const CoachHome({
    super.key,
    required this.store,
    this.archivePath,
    this.onReplace,
  });
  final CoachStore store;

  /// Archivdatei und Tausch für «Daten sichern & übertragen»; null in Tests.
  final String? archivePath;
  final Future<void> Function(StagedImport staged)? onReplace;
  @override
  State<CoachHome> createState() => _CoachHomeState();
}

class _CoachHomeState extends State<CoachHome> with WidgetsBindingObserver {
  CoachStore get s => widget.store;
  late String id;
  int section = 0;
  int revision = 0;
  String? watchKey;
  CalendarDay day = CalendarDay.ofLocal(DateTime.now());
  Timer? midnight;
  Timer? syncTimer;
  final garminClient = http.Client();
  static const watch = MethodChannel('at.skybase.xcski/watch');
  static const areas = [
    ('Heute', Icons.today_outlined),
    ('Plan', Icons.calendar_month_outlined),
    ('Tagebuch', Icons.menu_book_outlined),
    ('Analyse', Icons.insights_outlined),
  ];

  /// Sections: 0 Heute, 1 Plan, 2 Verlauf, 3 Analyse, 4 Einheitenliste,
  /// 5 Trainingsdetail, 6 Tagebuch. Navigation shows the four main areas;
  /// detail sections highlight their parent.
  static const _sectionOfArea = [0, 1, 6, 3];
  int get _area => switch (section) {
    1 => 1,
    6 || 4 => 2,
    3 || 2 => 3,
    _ => 0,
  };

  @override
  void initState() {
    super.initState();
    final saved = s.platform.appState('xc.active');
    id = s.athletes.any((a) => a.id == saved) ? saved! : s.athletes.first.id;
    WidgetsBinding.instance.addObserver(this);
    themeMode.value = switch (s.platform.appState('xc.ui.theme')) {
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => ThemeMode.light,
    };
    // Garmin sport keys such as road_biking or skate_skiing_ws were left
    // unknown before 0.28.0; classify stored sessions once again.
    if (s.platform.appState('xc.sport.classification') != 'v2') {
      try {
        if (reclassifyStoredSports(s.db) > 0) {
          for (final a in s.athletes) {
            s.today.invalidate(a.id);
          }
        }
        s.platform.setAppState(
          key: 'xc.sport.classification',
          value: 'v2',
          nowUtcUs: DateTime.now().microsecondsSinceEpoch,
        );
      } catch (_) {
        // Retried on the next start; the sessions stay readable as they are.
      }
    }
    // v2: heart rate from the chest strap and technique by stroke majority.
    final renormalize =
        s.platform.appState('xc.ercolina.normalization') != 'v2';
    var normalized = true;
    for (final a in s.athletes) {
      try {
        final report = backfillErcolinaSessions(
          sessions: SessionRepository(s.db),
          storage: s.storage,
          athleteId: a.id,
          nowUtcUs: DateTime.now().microsecondsSinceEpoch,
          force: renormalize,
        );
        if (report.normalized > 0) s.today.invalidate(a.id);
      } catch (_) {
        // Ercolina sessions already in the book stay as they are; the next
        // start repeats the normalization.
        normalized = false;
      }
      try {
        // XC-ERCOLINA-KALIB-1: the threshold only from calibrated firmware.
        TrainingProfiles(
          platform: s.platform,
          sessions: SessionRepository(s.db),
        ).refreshEstimate(
          a.id,
          nowUtcUs: DateTime.now().microsecondsSinceEpoch,
        );
      } catch (_) {
        // Without a calibrated session the targets fall back to heart rate.
      }
      try {
        applyHeartRateEstimate(s, a.id);
      } catch (_) {
        // An estimate is optional; the coach falls back to mechanical load.
      }
    }
    if (renormalize && normalized) {
      s.platform.setAppState(
        key: 'xc.ercolina.normalization',
        value: 'v2',
        nowUtcUs: DateTime.now().microsecondsSinceEpoch,
      );
    }
    for (final a in s.athletes) {
      try {
        if (syncGarminCycle(s, a.id) > 0) s.cycleChanged(a.id);
      } catch (_) {
        // Cycle data stays as entered; the next sync tries again.
      }
      try {
        SkiTechniqueBook(s, a.id).apply();
      } catch (_) {
        // Techniques stay as imported; the next start applies them again.
      }
    }
    scheduleDay();
    startGarmin();
    _evaluateModel();
  }

  @override
  void dispose() {
    midnight?.cancel();
    syncTimer?.cancel();
    garminClient.close();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    syncTimer?.cancel();
    if (state == AppLifecycleState.resumed) {
      scheduleDay();
      startGarmin();
    }
  }

  /// XC-KONTO-1: Abgleich mit dem Konto, sofern angemeldet und verbunden.
  AccountSync? get accountSync => switch (widget.archivePath) {
    final path? => AccountSync(
      store: s,
      archivePath: path,
      client: AccountClient(garminClient),
      owner: id,
    ),
    _ => null,
  };

  Future<void> syncAccount() async {
    final sync = accountSync;
    if (sync == null || AccountSync.running || sync.linkedAccount == null) {
      return;
    }
    try {
      final r = await sync.sync();
      if (r.reload case final staged?) {
        // Ein anderes Gerät hat das Konto neu geladen: Archiv tauschen.
        if (widget.onReplace case final replace? when mounted) {
          await replace(staged);
        } else {
          staged.discard();
        }
        return;
      }
      if ((r.received > 0 ||
              (r.trainings?.imported.isNotEmpty ?? false) ||
              (r.trainings?.heartRates ?? 0) > 0) &&
          mounted) {
        accountChanged();
      }
    } on MissingPluginException {
      // Kein Schlüsselbund im Widget-Test.
    } catch (e) {
      // Offline oder Server nicht erreichbar: der nächste Lauf holt es nach.
      debugPrint('Konto-Abgleich: $e');
    }
  }

  /// Änderungen anderer Geräte: alle Profile neu bewerten.
  void accountChanged() {
    for (final a in s.athletes) {
      s.today.invalidate(a.id);
    }
    changed();
  }

  void startGarmin() {
    syncTimer?.cancel();
    // The account sync brings new GIULIA trainings into the book; the
    // Garmin bridge then sends them on.
    unawaited(syncAccount().then((_) => sendGiuliaToGarmin()));
    unawaited(syncGarmin(id));
    // Signed in with Garmin: continue loading the full history.
    unawaited(GarminHistoryJob.of(s, id).resume());
    syncTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      unawaited(syncAccount().then((_) => sendGiuliaToGarmin()));
      unawaited(syncGarmin(id));
    });
  }

  /// Finished GIULIA trainings to Garmin Connect, for every profile that
  /// switched it on (see giulia_garmin_bridge.dart). Never throws.
  Future<void> sendGiuliaToGarmin() async {
    try {
      await GiuliaGarminBridge(s, garminClient).run();
    } on MissingPluginException {
      // No platform key store when rendering a widget test.
    } catch (_) {
      /* Shown on the Garmin screen; tried again in five minutes. */
    }
  }

  Future<void> syncGarmin(String profile) async {
    final service = GiuliaGarmin(
      s,
      profile,
      garminClient,
      GiuliaGarmin.deviceVault,
    );
    try {
      final oldCheck = service.archive.setting('lastPushCheck');
      var n = await service.synchronize();
      if (syncGarminCycle(s, profile) > 0) s.cycleChanged(profile);
      // A re-imported unit must keep the technique the athlete assigned.
      n += SkiTechniqueBook(s, profile).apply();
      if (mounted && id == profile) {
        if (n > 0) {
          changed();
        } else if (service.archive.setting('lastPushCheck') != oldCheck) {
          setState(() {});
        }
      }
    } on MissingPluginException {
      // No platform key store when rendering a widget test.
    } catch (error) {
      if (mounted)
        service.archive.set(
          'pushError',
          error is GarminFailure
              ? error.message
              : 'Der automatische Garmin-Abruf wird bei der nächsten Verbindung wiederholt.',
        );
    }
  }

  void scheduleDay() {
    midnight?.cancel();
    final now = DateTime.now();
    final current = CalendarDay.ofLocal(now);
    if (current != day) {
      setState(() {
        day = current;
        revision++;
      });
    }
    midnight = Timer(
      DateTime(now.year, now.month, now.day + 1).difference(now),
      scheduleDay,
    );
  }

  void changed() {
    s.today.invalidate(id);
    setState(() => revision++);
    _evaluateModel();
  }

  /// Neue Daten: Modellstand (Zustand, Limiter, Prognosestatus, Plan)
  /// nach dem Zeichnen neu bewerten und als Tagesstand speichern.
  void _evaluateModel() {
    final athlete = id;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || athlete != id) return;
      try {
        s.model.evaluate(athlete);
      } on Object catch (e) {
        debugPrint('Modellstand nicht aktualisiert: $e');
      }
    });
  }

  void selectProfile(String value) {
    if (value != id && Platform.isIOS) {
      s.platform.setAppState(
        key: 'xc.watch.v2.profile',
        value: '',
        nowUtcUs: DateTime.now().microsecondsSinceEpoch,
      );
    }
    s.platform.setAppState(
      key: 'xc.active',
      value: value,
      nowUtcUs: DateTime.now().microsecondsSinceEpoch,
    );
    setState(() => id = value);
    startGarmin();
  }

  Future<void> visit(Widget screen, {bool refresh = false}) async {
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (mounted && refresh) changed();
  }

  void goals() {
    visit(
      TrainingGoalsListScreen(
        athleteId: id,
        organizationId: organization,
        goalRepository: s.goals,
        diagnostics: s.today.of(id).state.diagnostics,
        outlookOf: goalOutlookSource(s, id),
      ),
      refresh: true,
    );
  }

  Future<void> diagnostics() async {
    final controller = LalaController(
      diagnostics: DiagnosticsRepository(s.db, platform: s.platform),
      session: LalaSession(
        userId: owner,
        organizationId: organization,
        roles: s.platform.rolesOf(userId: owner, organizationId: organization),
      ),
    )..selectAthlete(id);
    try {
      await visit(
        Scaffold(
          appBar: AppBar(
            title: const Text('Leistungsdiagnostik'),
            actions: [
              TextButton.icon(
                icon: const Icon(Icons.water_drop_outlined),
                label: const Text('Einzelproben'),
                onPressed: () {
                  final athlete = s.athletes
                      .where((a) => a.id == controller.selectedAthleteId)
                      .firstOrNull;
                  if (athlete != null)
                    visit(ScoutScreen(store: s, athlete: athlete));
                },
              ),
            ],
          ),
          body: LalaArea(
            controller: controller,
            activityImport: garminFitImport(context: context),
          ),
        ),
        refresh: true,
      );
    } finally {
      controller.dispose();
    }
  }

  void openSession(NormalizedSession session) => visit(
    SessionAnalysisScreen(store: s, athlete: id, session: session),
    refresh: true,
  );

  Future<void> edit() async {
    if (await editAthleteDialog(
          context: context,
          platform: s.platform,
          athleteId: id,
          actorUserId: owner,
        ) &&
        mounted) {
      changed();
    }
  }

  List<String> _outlook() => [
    for (final d in s.plan.days(id).skip(1).take(7))
      '${weekdayOf(d.day).substring(0, 2)} ${d.day.day}.${d.day.month}. · ${d.title} · ${planSummary(d)}',
  ];

  Future<void> sendWatch(Map<String, Object> payload) async {
    try {
      await watch.invokeMethod<void>('update', payload);
    } on PlatformException {
      watchKey = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final profiles = s.athletes;
    final a = profiles.firstWhere((x) => x.id == id);
    final today = s.today.of(id);
    if (Platform.isIOS) {
      final bound = s.platform.appState('xc.watch.v2.profile');
      final payload = bound == id
          ? watchSnapshot(today, a.name)
          : <String, Object>{'schema': 2, 'kind': 'clear'};
      final key = [
        payload['kind'],
        payload['decisionId'],
        payload['decisionVersion'],
        payload['planVersion'],
        payload['athlete'],
      ].join('|');
      if (key != watchKey) {
        watchKey = key;
        unawaited(sendWatch(payload));
      }
    }
    final sessions = SessionRepository(s.db);
    final weekWorkouts = s.plans
        .planOf(id, from: day.weekStart, to: day.weekStart.addDays(6))
        .workouts;
    final plans = CoachPlanService(
      repository: s.plans,
      organizationId: organization,
      userId: owner,
    );
    // Stabi and mobility for every day the plan tab shows, with the loads
    // of the coach plan (not only self-entered workouts).
    final horizonEnd = day.addDays(CoachPlan.horizon - 1);
    final horizonWorkouts = s.plans
        .planOf(id, from: day.weekStart, to: horizonEnd)
        .workouts;
    final recoverySuggestions = horizonRecoverySuggestions(
      today: day,
      workouts: horizonWorkouts,
      days: CoachPlan.horizon,
      availability: s.goals.availabilityOf(id),
      goals: s.goals.goalsOf(id),
      todayDecision: today.decision,
      frequency: s.today.personalRulesOf(id).recovery,
      loads: {
        for (final p in s.plan.days(id))
          if (!p.isUnplanned)
            p.day: recoveryLoadOf(
              rest: p.isRest,
              race: p.kind == PlanDayKind.race,
              intense: p.intense,
              minutes: p.minutes,
            ),
      },
    );
    void planRecovery(CalendarDay planDay, RecoveryUnitView unit) {
      plans.planRecovery(
        athleteId: id,
        day: planDay,
        session: unit.session,
        reason: unit.reason,
      );
      changed();
    }

    void completeRecovery(String workoutId) {
      final workout = s.plans.byId(workoutId);
      if (workout != null && workout.isOpen) plans.markDone(workout);
      changed();
    }

    void status() => visit(
      DataStatusScreen(
        store: s,
        athlete: id,
        name: a.name,
        day: day,
        onConnect: () => visit(
          GarminConnectScreen(archive: GarminArchive(s, id), name: a.name),
          refresh: true,
        ),
      ),
    );
    final page = switch (section) {
      0 => OverviewPage(
        key: ValueKey('home-$id-$revision-${day.key}'),
        store: s,
        athlete: id,
        name: a.name,
        day: day,
        today: today,
        onWorkout: () => setState(() => section = 5),
        onOpenSession: openSession,
        onPlan: () => setState(() => section = 1),
        onDiary: () => setState(() => section = 6),
        onAnalysis: () => setState(() => section = 3),
        onGoals: goals,
        onStatus: status,
        onDiagnostics: diagnostics,
        onGarmin: () => visit(
          GarminConnectScreen(archive: GarminArchive(s, id), name: a.name),
          refresh: true,
        ),
        onLoad: () => visit(
          LoadAnalysisScreen(
            store: s,
            athlete: id,
            name: a.name,
            day: day,
            today: today,
          ),
        ),
        onRecovery: () => visit(
          RecoveryAnalysisScreen(
            store: s,
            athlete: id,
            name: a.name,
            day: day,
            onConnect: () => visit(
              GarminConnectScreen(archive: GarminArchive(s, id), name: a.name),
              refresh: true,
            ),
          ),
        ),
      ),
      6 => DiaryPage(
        key: ValueKey('diary-$id-$revision-${day.key}'),
        store: s,
        athlete: id,
        name: a.name,
        day: day,
        onList: () => setState(() => section = 4),
        onChanged: changed,
        onOpenSession: openSession,
      ),
      3 => SkiDashboard(
        key: ValueKey('$id-$revision-${day.key}'),
        store: s,
        athlete: id,
        name: a.name,
        day: day,
        today: today,
        onWorkout: () => setState(() => section = 5),
        onPlan: () => setState(() => section = 1),
        onGoals: goals,
        onSchedule: (date) => visit(
          Schedule(store: s, athlete: a, initialDay: date),
          refresh: true,
        ),
        onChanged: changed,
        onState: () => setState(() => section = 2),
        onAnalysis: () => setState(() => section = 4),
        onDiagnostics: diagnostics,
      ),
      5 => TodayScreen(
        key: ValueKey('$id-$revision'),
        initialState: today.state,
        initialNeeds: today.needs,
        recommendationHeader: (vm) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            WorkoutHeader(workout: vm, planNote: today.dayNote),
            if (s.plan.days(id).first case final d
                when !d.isRest && !d.isUnplanned) ...[
              const SizedBox(height: 12),
              SessionSheetView(sheet: SessionSheet.ofDay(d), framed: true),
            ],
            const SizedBox(height: 12),
            GarminTrainingStatus(
              archive: GarminArchive(s, id),
              state: today.state,
              onConnect: () => visit(
                GarminConnectScreen(
                  archive: GarminArchive(s, id),
                  name: a.name,
                ),
                refresh: true,
              ),
            ),
          ],
        ),
        plannedOutlook: _outlook(),
        initialAvailability: today.availability,
        initialDecision: today.decision,
        initialFemaleContext: today.femaleContext,
        femaleRepository: s.state.femaleRepository,
        plannedWorkout: today.plannedWorkout,
        personalRules: s.today.personalRulesOf(id),
        athleteName: a.name,
        athleteId: id,
        storage: s.storage,
        stateService: s.state,
        onInputsChanged: changed,
        showAppBar: false,
        showAthleteSwitcher: false,
        onOpenDevelopment: () => setState(() => section = 2),
        onNavigateToSection: (_) => setState(() => section = 2),
      ),
      1 => CoachPlanView(
        key: ValueKey('plan-$id-$revision-${day.key}'),
        onTrainingWeek: () =>
            visit(TrainingWeekPage(store: s, athlete: id), refresh: true),
        onEquipment: () =>
            visit(EquipmentPage(store: s, athlete: id), refresh: true),
        store: s,
        athlete: id,
        name: a.name,
        day: day,
        recovery: {
          for (var d = day.weekStart; !horizonEnd.isBefore(d); d = d.addDays(1))
            d: recoveryUnitsOn(
              d,
              weekWorkouts: horizonWorkouts,
              suggestions: recoverySuggestions,
            ),
        },
        onPlanRecovery: planRecovery,
        onCompleteRecovery: completeRecovery,
        onSchedule: (date) => visit(
          Schedule(store: s, athlete: a, initialDay: date),
          refresh: true,
        ),
        onCalendar: () => visit(MonthPlan(store: s, athlete: a), refresh: true),
        onWeekDetail: () => visit(
          Scaffold(
            appBar: AppBar(title: const Text('Wochenauswertung')),
            body: PlanScreen(
              key: ValueKey('$id-$revision'),
              viewModel: PlanViewModel.build(
                today: day,
                primaryGoal: TrainingGoal.primary(s.goals.goalsOf(id), day),
                weekWorkouts: weekWorkouts,
                availability: s.goals.availabilityOf(id),
                recoverySuggestions: recoverySuggestions,
                observed: trainingSessions(
                  s.storage.loadNormalizedSessions(
                    id,
                    fromUtcUs: DateTime(
                      day.weekStart.year,
                      day.weekStart.month,
                      day.weekStart.day,
                    ).microsecondsSinceEpoch,
                    toUtcUs: DateTime.now().microsecondsSinceEpoch,
                    limit: null,
                  ),
                ),
                needs: today.needs,
                state: today.state,
                todayDecision: today.decision,
                coachPlan: {
                  for (final d in s.plan.days(id))
                    d.day: (
                      title: d.title,
                      minutes: d.minutes,
                      modality: d.modality ?? d.kind.label,
                      intensity: d.intensity,
                      rest: d.isRest,
                      note: d.isUnplanned
                          ? d.reason
                          : '${d.phase ?? ''} · Coach-Plan (Version ${d.revision})',
                    ),
                },
              ),
              onEditGoal: goals,
              onPlanRecovery: planRecovery,
              onCompleteRecovery: completeRecovery,
              showAppBar: false,
            ),
          ),
        ),
      ),
      2 => AthleteStateViewScreen(
        key: ValueKey(id),
        athleteState: today.state,
        athleteName: a.name,
        onEditProfile: edit,
      ),
      _ => UnifiedAnalysisScreen(
        key: ValueKey(id),
        athleteId: id,
        athleteName: a.name,
        storage: s.storage,
        sessions: sessions,
        reports: SessionReportReader(sessions),
        onOpenSession: openSession,
      ),
    };
    final wide = MediaQuery.sizeOf(context).width >= 850;
    final tools = <Widget>[
      IconButton(
        key: const ValueKey('open-diagnostics'),
        tooltip: 'Leistungsdiagnostik',
        onPressed: diagnostics,
        icon: const Icon(Icons.water_drop_outlined),
      ),
      if (section == 1)
        IconButton(
          tooltip: 'Monatskalender',
          onPressed: () =>
              visit(MonthPlan(store: s, athlete: a), refresh: true),
          icon: const Icon(Icons.calendar_month),
        ),
    ];
    final profileMenu = DropdownButtonHideUnderline(
      child: DropdownButton<String>(
        key: const ValueKey('athlete-selector'),
        value: id,
        items: [
          for (final p in profiles)
            DropdownMenuItem(value: p.id, child: Text(p.name.split(' ').first)),
        ],
        onChanged: (v) {
          if (v != null) selectProfile(v);
        },
      ),
    );
    Future<void> sub(Widget screen) => visit(screen, refresh: true);
    void setTheme(ThemeMode mode) {
      themeMode.value = mode;
      s.platform.setAppState(
        key: 'xc.ui.theme',
        value: mode.name,
        nowUtcUs: DateTime.now().microsecondsSinceEpoch,
      );
    }

    // One settings page instead of a menu: profile, training, data,
    // knowledge, app – each row shows its current value.
    Future<void> openSettings() => visit(
      SettingsPage(
        store: s,
        athlete: id,
        themeMode: themeMode.value,
        onThemeMode: setTheme,
        onProfile: profiles.length > 1 ? selectProfile : null,
        actions: SettingsActions(
          goals: () async => goals(),
          trainingWeek: () => sub(TrainingWeekPage(store: s, athlete: id)),
          equipment: () => sub(EquipmentPage(store: s, athlete: id)),
          strength: () => sub(
            StrengthPage(
              athleteId: id,
              repository: s.rules,
              onChanged: () => s.today.invalidate(id),
            ),
          ),
          rules: () => sub(
            PersonalRulesScreen(
              athleteId: id,
              athleteName: a.name,
              repository: s.rules,
              onChanged: () => s.today.invalidate(id),
            ),
          ),
          diagnostics: diagnostics,
          cycle: GarminArchive(s, id).cycleApplies
              ? () => sub(
                  FemaleAthleteScreen(
                    athleteId: id,
                    femaleRepository: s.state.femaleRepository,
                    femaleContext: s.state.buildFemaleAthleteContext(
                      athleteId: id,
                    ),
                    onChanged: changed,
                  ),
                )
              : null,
          garmin: () => sub(
            GarminConnectScreen(archive: GarminArchive(s, id), name: a.name),
          ),
          sources: () => sub(Connections(store: s, athlete: a)),
          backup: switch ((widget.archivePath, widget.onReplace)) {
            (final path?, final replace?) => () => visit(
              BackupPage(store: s, archivePath: path, onReplace: replace),
              refresh: true,
            ),
            _ => null,
          },
          account: switch ((accountSync, widget.onReplace)) {
            (final sync?, final replace?) => () => visit(
              AccountPage(
                store: s,
                sync: sync,
                onReplace: replace,
                onSynced: accountChanged,
              ),
              refresh: true,
            ),
            _ => null,
          },
          status: () async => status(),
          // Ein neues Profil bekommt Ziel und Woche wie beim ersten Start.
          addProfile: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (route) => OnboardingScreen(
                store: s,
                onDone: (newId) {
                  Navigator.of(route).popUntil((r) => r.isFirst);
                  selectProfile(newId);
                },
              ),
            ),
          ),
          insight: () =>
              sub(CoachModelScreen(store: s, athlete: id, name: a.name)),
          academy: () => visit(
            Scaffold(
              appBar: AppBar(
                title: const Text('Trainingswissen'),
                actions: [
                  TextButton.icon(
                    onPressed: () => visit(const EvidenceScreen()),
                    icon: const Icon(Icons.search),
                    label: const Text('Quellen suchen'),
                  ),
                ],
              ),
              body: const AcademyHomeScreen(),
            ),
          ),
          editProfile: edit,
          watch: Platform.isIOS
              ? (on) {
                  s.platform.setAppState(
                    key: 'xc.watch.v2.profile',
                    value: on ? id : '',
                    nowUtcUs: DateTime.now().microsecondsSinceEpoch,
                  );
                  setState(() => watchKey = null);
                }
              : null,
        ),
      ),
      refresh: true,
    );
    final settingsButton = IconButton(
      key: const ValueKey('open-settings'),
      tooltip: 'Einstellungen',
      onPressed: openSettings,
      icon: const Icon(Icons.settings_outlined),
    );
    final raceGoal = TrainingGoal.primary(
      s.goals.goalsOf(id).where((g) => g.day != null && !g.day!.isBefore(day)),
      day,
    );
    final raceDay = raceGoal?.day;
    return Scaffold(
      appBar: wide
          ? null
          : AppBar(
              title: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.landscape_outlined, color: Color(0xff196752)),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'XC Ski Coach',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        letterSpacing: -.7,
                      ),
                    ),
                  ),
                ],
              ),
              actions: [...tools, profileMenu, settingsButton],
            ),
      body: wide
          ? Row(
              children: [
                XcSidebar(
                  compact: MediaQuery.sizeOf(context).width < 1100,
                  items: [for (final x in areas) (x.$1, x.$2)],
                  selected: _area,
                  onSelect: (i) => setState(() => section = _sectionOfArea[i]),
                  profiles: [for (final p in profiles) (p.id, p.name)],
                  profileId: id,
                  onProfile: selectProfile,
                  race: raceGoal == null || raceDay == null
                      ? null
                      : (
                          raceGoal.name,
                          DateTime(raceDay.year, raceDay.month, raceDay.day)
                              .difference(
                                DateTime(day.year, day.month, day.day),
                              )
                              .inDays,
                          '${raceDay.day}.${raceDay.month}.${raceDay.year}',
                        ),
                  tools: tools.skip(1).toList(),
                  onDiagnostics: diagnostics,
                  onSettings: openSettings,
                ),
                Expanded(child: page),
              ],
            )
          : page,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: _area,
              onDestinationSelected: (i) =>
                  setState(() => section = _sectionOfArea[i]),
              destinations: [
                for (final x in areas)
                  NavigationDestination(icon: Icon(x.$2), label: x.$1),
              ],
            ),
    );
  }
}
