import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/diagnostics_repository.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/lala/application/lala_controller.dart';
import 'package:xc_coach/ui/lala/lala_area.dart';
import 'package:xc_coach/ui/academy/academy_home_screen.dart';
import 'package:xc_coach/ui/ercolina/training_goal_screen.dart';
import 'package:xc_coach/ui/ercolina/training_goals_list_screen.dart';
import 'package:xc_ski_coach/coach_model_screen.dart';
import 'package:xc_ski_coach/connections.dart';
import 'package:xc_ski_coach/control_test_page.dart';
import 'package:xc_ski_coach/equipment_page.dart';
import 'package:xc_ski_coach/intensity_model_page.dart';
import 'package:xc_ski_coach/data_status.dart';
import 'package:xc_ski_coach/garmin_connect_screen.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/onboarding.dart';
import 'package:xc_ski_coach/scout_screen.dart';
import 'package:xc_ski_coach/session_analysis.dart';
import 'package:xc_ski_coach/schedule.dart';
import 'package:xc_ski_coach/rules_page.dart';
import 'package:xc_ski_coach/settings_page.dart';
import 'package:xc_ski_coach/training_week_page.dart';
import 'package:xc_ski_coach/untracked_page.dart';
import 'package:xc_ski_coach/xc_design.dart';
import 'package:xc_ski_coach/coach_store.dart';

import 'phone_fit.dart';

/// Renders every page and settings screen of the seeded store as tall PNGs
/// for review by eye. Set XC_SCREENS_OUT to a folder; without it the test
/// does nothing.
void main() {
  final out = Platform.environment['XC_SCREENS_OUT'];
  final only = Platform.environment['XC_SCREENS']?.split(',');
  final dark = Platform.environment['XC_SCREENS_DARK'] == '1';
  testWidgets('screens preview', (tester) async {
    if (out == null) return;
    await loadAppFonts();
    // XC_SCREENS_WIDTH=1280: Mac/tablet layout instead of the phone.
    final width =
        double.tryParse(Platform.environment['XC_SCREENS_WIDTH'] ?? '') ?? 390;
    final size = Size(
      width,
      double.tryParse(Platform.environment['XC_SCREENS_HEIGHT'] ?? '') ?? 2400,
    );
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = size * 2;
    addTearDown(tester.view.reset);
    final s = seededStore();
    addTearDown(s.db.dispose);
    final a = s.athletes.first;
    final day = CalendarDay.ofLocal(DateTime.now());
    final key = GlobalKey();
    Widget app(Widget home) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: xcTheme(),
      darkTheme: xcTheme(dark: true),
      themeMode: dark ? ThemeMode.dark : ThemeMode.light,
      locale: const Locale('de', 'AT'),
      supportedLocales: const [Locale('de', 'AT')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      builder: (context, child) => RepaintBoundary(
        key: key,
        child: PaletteScope(child: child!),
      ),
      home: home,
    );
    Future<void> save(String name) async {
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png')
          ..createSync(recursive: true)
          ..writeAsBytesSync(png!.buffer.asUint8List());
      });
    }

    bool wanted(String name) => only == null || only.contains(name);
    final home = <String, String>{
      'heute': 'Heute',
      'plan': 'Plan',
      'tagebuch': 'Tagebuch',
      'analyse': 'Analyse',
    };
    if (home.keys.any(wanted)) {
      await tester.pumpWidget(app(CoachHome(store: s)));
      await settle(tester);
      for (final MapEntry(:key, :value) in home.entries) {
        if (!wanted(key)) continue;
        await tester.tap(find.text(value).last);
        await settle(tester);
        await save(key);
      }
      await tester.pumpWidget(const SizedBox());
    }
    // XC-EINHEIT-1: the plan with today's unit opened, as Jan opens it.
    if (wanted('plan-offen')) {
      await tester.pumpWidget(app(CoachHome(store: s)));
      await settle(tester);
      await tester.tap(find.text('Plan').last);
      await settle(tester);
      final more = find.byIcon(Icons.expand_more);
      await tester.ensureVisible(more.first);
      await tester.tap(more.first, warnIfMissed: false);
      await settle(tester);
      await tester.ensureVisible(find.byIcon(Icons.expand_less).first);
      await settle(tester);
      await save('plan-offen');
      await tester.pumpWidget(const SizedBox());
    }
    // A finished workout of today: the analysis with full data, with only
    // a summary (old watch), and Heute in its done state.
    final done = <String, Widget Function(CoachStore)>{
      'auswertung': (d) => SessionAnalysisScreen(
        store: d,
        athlete: d.athletes.first.id,
        session: seedTodayWorkout(d, d.athletes.first.id),
      ),
      'auswertung-karg': (d) => SessionAnalysisScreen(
        store: d,
        athlete: d.athletes.first.id,
        session: seedTodayWorkout(
          d,
          d.athletes.first.id,
          streams: false,
          lactate: false,
        ),
      ),
      'heute-erledigt': (d) {
        seedTodayWorkout(d, d.athletes.first.id);
        return CoachHome(store: d);
      },
    };
    for (final MapEntry(:key, :value) in done.entries) {
      if (!wanted(key)) continue;
      final d = seededStore();
      await tester.pumpWidget(app(value(d)));
      await settle(tester);
      await save(key);
      await tester.pumpWidget(const SizedBox());
      d.db.dispose();
    }
    final screens = <String, Widget Function()>{
      'einstellungen': () => SettingsPage(
        store: s,
        athlete: a.id,
        themeMode: ThemeMode.light,
        onThemeMode: (_) {},
        onProfile: (_) {},
        actions: SettingsActions(
          goals: () async {},
          trainingWeek: () async {},
          equipment: () async {},
          strength: () async {},
          rules: () async {},
          diagnostics: () async {},
          garmin: () async {},
          sources: () async {},
          status: () async {},
          insight: () async {},
          academy: () async {},
          editProfile: () async {},
          addProfile: () async {},
        ),
      ),
      'trainingswoche': () => TrainingWeekPage(store: s, athlete: a.id),
      'kraft': () => StrengthPage(athleteId: a.id, repository: s.rules),
      'ziele': () => TrainingGoalsListScreen(
        athleteId: a.id,
        organizationId: organization,
        goalRepository: s.goals,
      ),
      'ziel-editor': () => TrainingGoalScreen(
        goal: s.goals.goalsOf(a.id).first,
        availability: s.goals.availabilityOf(a.id),
        today: day,
      ),
      'regeln': () => PersonalRulesScreen(
        athleteId: a.id,
        athleteName: a.name,
        repository: s.rules,
      ),
      'coach-modell': () =>
          CoachModelScreen(store: s, athlete: a.id, name: a.name),
      'datenstatus': () =>
          DataStatusScreen(store: s, athlete: a.id, name: a.name, day: day),
      'datenquellen': () => Connections(store: s, athlete: a),
      'garmin': () =>
          GarminConnectScreen(archive: GarminArchive(s, a.id), name: a.name),
      'einheit-planen': () => Schedule(store: s, athlete: a),
      'wissen': () => const Scaffold(body: AcademyHomeScreen()),
      'onboarding': () => OnboardingScreen(store: s, onDone: (_) {}),
      'diagnostik': () {
        final controller = LalaController(
          diagnostics: DiagnosticsRepository(s.db, platform: s.platform),
          session: LalaSession(
            userId: owner,
            organizationId: organization,
            roles: s.platform.rolesOf(
              userId: owner,
              organizationId: organization,
            ),
          ),
        )..selectAthlete(a.id);
        return Scaffold(
          appBar: AppBar(title: const Text('Leistungsdiagnostik')),
          body: LalaArea(controller: controller, showAthleteSelector: false),
        );
      },
      'einzelproben': () => ScoutScreen(store: s, athlete: a),
      'intensitaet': () =>
          IntensityModelPage(store: s, athlete: a.id, today: day),
      'kontrolltest': () => ControlTestPage(store: s, athlete: a.id, today: day),
      'geraete': () => EquipmentPage(store: s, athlete: a.id),
      'ohne-uhr': () => UntrackedPage(store: s, athlete: a.id),
    };
    for (final MapEntry(:key, :value) in screens.entries) {
      if (!wanted(key)) continue;
      final w = value();
      await tester.pumpWidget(app(w));
      await settle(tester);
      await save(key);
      await tester.pumpWidget(const SizedBox());
    }
  });
}
