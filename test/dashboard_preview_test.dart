import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/database/giulia_database.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/dashboard.dart';
import 'package:xc_ski_coach/data_status.dart';
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/month_plan.dart';
import 'package:xc_ski_coach/plan_days_view.dart';
import 'package:xc_ski_coach/overview_page.dart';
import 'package:xc_ski_coach/diary_page.dart';
import 'package:xc_ski_coach/heart_rate_estimate.dart';
import 'package:xc_ski_coach/xc_design.dart';
import 'package:xc_ski_coach/app_sidebar.dart';
import 'package:xc_ski_coach/recovery_analysis.dart';
import 'package:xc_ski_coach/load_analysis.dart';
import 'package:xc_ski_coach/session_analysis.dart';
import 'package:xc_ski_coach/ski_technique.dart';
import 'package:xc_coach/domain/normalized_session.dart';
import 'package:xc_coach/intelligence/planning/planning_models.dart';

/// Renders the dashboard of every real profile to PNG files for visual review.
/// Set XC_PREVIEW_ARCHIVE to a copy of the archive and XC_PREVIEW_OUT to the
/// output folder.
void main() {
  final archive = Platform.environment['XC_PREVIEW_ARCHIVE'];
  final out = Platform.environment['XC_PREVIEW_OUT'];
  // Optional subset, e.g. XC_PREVIEW_PAGES=einheit,tagebuch
  final only = Platform.environment['XC_PREVIEW_PAGES']?.split(',');
  testWidgets('dashboard preview with real data', (tester) async {
    await _loadFonts();
    final s = CoachStore(GiuliaDatabase.open(archive!));
    for (final a in s.athletes) {
      applyHeartRateEstimate(s, a.id);
      SkiTechniqueBook(s, a.id).apply();
    }
    addTearDown(s.db.dispose);
    // The app's own coach, with budget, limits and Garmin recovery.
    final engine = s.today;
    final day = CalendarDay.ofLocal(DateTime.now());
    const pages = [
      'heute',
      'dunkel',
      'tagebuch',
      'plan',
      'plan-offen',
      'dunkel-plan',
      'analyse',
      'dunkel-analyse',
      'erholung',
      'dunkel-erholung',
      'belastung',
      'dunkel-belastung',
      'kalender',
      'daten',
      'einheit',
      'dunkel-einheit',
      'einheit-ercolina',
    ];
    NormalizedSession? latest(String athlete, String where) {
      final id = s.db.raw.select(
        'SELECT id FROM normalized_session_record WHERE athlete_id = ? AND $where '
        'ORDER BY started_at_utc_us DESC LIMIT 1',
        [athlete],
      ).firstOrNull?['id'];
      if (id == null) return null;
      return s.storage
          .loadNormalizedSessions(athlete, limit: null)
          .where((x) => x.id == id)
          .firstOrNull;
    }

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final (label, width, scale) in [
      ('window', 1440.0, 1.0),
      ('tablet', 768.0, 1.0),
      ('phone', 390.0, 1.0),
      ('phone-large-text', 390.0, 1.6),
    ]) {
      for (final a in s.athletes) {
        for (final page in pages) {
          if (only != null && !only.contains(page)) continue;
          tester.view.physicalSize = Size(width, width < 600 ? 24000 : 6000);
          final key = GlobalKey();
          if (page == 'heute' && label == 'window') {
            final watch = Stopwatch()..start();
            s.plan.days(a.id);
            // ignore: avoid_print
            print('PLAN ${a.id} ${watch.elapsedMilliseconds} ms');
          }
          Widget body() => switch (page) {
            'heute' || 'dunkel' => OverviewPage(
              store: s,
              athlete: a.id,
              name: a.name,
              day: day,
              today: engine.of(a.id),
              onWorkout: () {},
              onPlan: () {},
              onDiary: () {},
              onAnalysis: () {},
              onGoals: () {},
              onStatus: () {},
              onDiagnostics: () {},
              onGarmin: () {},
            ),
            'tagebuch' => DiaryPage(
              store: s,
              athlete: a.id,
              name: a.name,
              day: day,
              onList: () {},
              onChanged: () {},
            ),
            'einheit' || 'dunkel-einheit' || 'einheit-ercolina' => () {
              final session = page == 'einheit-ercolina'
                  ? latest(
                      a.id,
                      "modality = 'ercolina_double_poling' AND duration_seconds >= 1200",
                    )
                  : latest(
                          a.id,
                          "json_type(data_json, '\$.rawMetadata.garmin.samples') = 'array' AND modality LIKE 'ski%'",
                        ) ??
                        latest(
                          a.id,
                          "json_type(data_json, '\$.rawMetadata.garmin.samples') = 'array'",
                        );
              if (session == null) return const SizedBox(height: 200);
              return SessionAnalysisView(
                detail: SessionDetail.load(s, a.id, session),
                store: s,
                athlete: a.id,
                onChanged: () {},
              );
            }(),
            'plan' || 'plan-offen' || 'dunkel-plan' => CoachPlanView(
              store: s,
              athlete: a.id,
              name: a.name,
              day: day,
              onSchedule: (_) {},
              onCalendar: () {},
              onWeekDetail: () {},
            ),
            'kalender' => MonthPlan(store: s, athlete: a),
            'belastung' || 'dunkel-belastung' => LoadAnalysisView(
              analysis: LoadAnalysis.of(
                s,
                a.id,
                day,
                engine.of(a.id),
                LoadRange.weeks12,
              ),
              onRange: (_) {},
            ),
            'erholung' || 'dunkel-erholung' => RecoveryAnalysisView(
              analysis: RecoveryAnalysis.of(
                s,
                a.id,
                day,
                RecoveryRange.weeks12,
              ),
              onRange: (_) {},
            ),
            'daten' => DataStatusScreen(
              store: s,
              athlete: a.id,
              name: a.name,
              day: day,
            ),
            _ => SkiDashboard(
              key: ValueKey('$label-${a.id}'),
              store: s,
              athlete: a.id,
              name: a.name,
              day: day,
              today: engine.of(a.id),
              onWorkout: () {},
              onPlan: () {},
              onGoals: () {},
              onSchedule: (_) {},
              onChanged: () {},
            ),
          };
          await tester.pumpWidget(
            MaterialApp(
              theme: xcTheme(dark: page.startsWith('dunkel')),
              builder: (context, child) => MediaQuery(
                key: ValueKey(XcColors.of(context)),
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(scale)),
                child: PaletteScope(child: child!),
              ),
              locale: const Locale('de', 'AT'),
              supportedLocales: const [Locale('de', 'AT')],
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              home: RepaintBoundary(
                key: key,
                child: Scaffold(
                  body: width < 850
                      ? body()
                      : Row(
                          children: [
                            XcSidebar(
                              compact: width < 1100,
                              items: const [
                                ('Heute', Icons.today_outlined),
                                ('Plan', Icons.calendar_month_outlined),
                                ('Tagebuch', Icons.menu_book_outlined),
                                ('Analyse', Icons.insights_outlined),
                              ],
                              selected: switch (page) {
                                'heute' || 'dunkel' => 0,
                                'plan' || 'plan-offen' || 'dunkel-plan' => 1,
                                'tagebuch' ||
                                'einheit' ||
                                'dunkel-einheit' ||
                                'einheit-ercolina' => 2,
                                _ => 3,
                              },
                              onSelect: (_) {},
                              profiles: [
                                for (final p in s.athletes) (p.id, p.name),
                              ],
                              profileId: a.id,
                              onProfile: (_) {},
                              race: () {
                                final g = TrainingGoal.primary(
                                  s.goals
                                      .goalsOf(a.id)
                                      .where(
                                        (g) =>
                                            g.day != null &&
                                            !g.day!.isBefore(day),
                                      ),
                                  day,
                                );
                                final d = g?.day;
                                if (g == null || d == null) return null;
                                return (
                                  g.name,
                                  DateTime(d.year, d.month, d.day)
                                      .difference(
                                        DateTime(day.year, day.month, day.day),
                                      )
                                      .inDays,
                                  '${d.day}.${d.month}.${d.year}',
                                );
                              }(),
                              tools: [
                                IconButton(
                                  onPressed: () {},
                                  icon: const Icon(Icons.watch_outlined),
                                ),
                                IconButton(
                                  onPressed: () {},
                                  icon: const Icon(Icons.more_horiz),
                                ),
                              ],
                            ),
                            Expanded(child: body()),
                          ],
                        ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.runAsync(
            () => precacheImage(
              const AssetImage('assets/nordic-dawn.jpg'),
              key.currentContext!,
            ),
          );
          await tester.pumpAndSettle();
          if (page == 'plan-offen') {
            // Open the first two days to show targets, studies and changes.
            for (final i in [6, 2, 1, 0]) {
              final more = find.byIcon(Icons.expand_more);
              if (more.evaluate().length > i) {
                await tester.tap(more.at(i));
                await tester.pumpAndSettle();
              }
            }
          }
          final err = tester.takeException();
          expect(
            err,
            isNull,
            reason:
                '$page $label ${a.id}: ${err is FlutterError ? err.toStringDeep() : err}',
          );
          final columns = find.descendant(
            of: find.byType(ListView),
            matching: find.byType(Column),
          );
          final bottom = columns.evaluate().isEmpty
              ? (width < 600 ? 2400.0 : 1200.0)
              : [
                  for (final e in columns.evaluate())
                    (e.renderObject! as RenderBox)
                            .localToGlobal(Offset.zero)
                            .dy +
                        (e.renderObject! as RenderBox).size.height,
                ].reduce(math.max);
          final height = math.min(bottom + 30, width < 600 ? 24000.0 : 6000.0);
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await boundary.toImage();
            const slice = 1500.0;
            for (var top = 0.0, part = 1; top < height; top += slice, part++) {
              final h = math.min(slice, height - top);
              final recorder = ui.PictureRecorder();
              Canvas(recorder).drawImageRect(
                image,
                Rect.fromLTWH(0, top, width, h),
                Rect.fromLTWH(0, 0, width, h),
                Paint(),
              );
              final cropped = await recorder.endRecording().toImage(
                width.toInt(),
                h.toInt(),
              );
              final png = await cropped.toByteData(
                format: ui.ImageByteFormat.png,
              );
              File(
                '$out/$page-$label-${a.id}-$part.png',
              ).writeAsBytesSync(png!.buffer.asUint8List());
            }
          });
        }
      }
    }
  }, skip: archive == null || out == null);
}

Future<void> _loadFonts() async {
  final fonts =
      '${Platform.environment['FLUTTER_ROOT'] ?? _flutterRoot()}'
      '/bin/cache/artifacts/material_fonts';
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      final bytes = File('$fonts/$file').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Roboto', [
    'Roboto-Regular.ttf',
    'Roboto-Medium.ttf',
    'Roboto-Bold.ttf',
    'Roboto-Light.ttf',
  ]);
  await load('MaterialIcons', ['MaterialIcons-Regular.otf']);
  // The app's own typeface from the project assets.
  final inter = FontLoader('Inter');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
    inter.addFont(
      Future.value(
        ByteData.sublistView(
          File('assets/fonts/inter/Inter-$w.ttf').readAsBytesSync(),
        ),
      ),
    );
  }
  await inter.load();
}

String _flutterRoot() {
  final dart = File(Platform.resolvedExecutable).parent;
  return dart.parent.parent.parent.parent.path;
}
