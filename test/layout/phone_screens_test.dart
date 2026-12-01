import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';
import 'package:xc_coach/ui/academy/academy_home_screen.dart';
import 'package:xc_coach/ui/ercolina/training_goals_list_screen.dart';
import 'package:xc_ski_coach/coach_model_screen.dart';
import 'package:xc_ski_coach/coach_store.dart';
import 'package:xc_ski_coach/connections.dart';
import 'package:xc_ski_coach/data_status.dart';
import 'package:xc_ski_coach/evidence_screen.dart';
import 'package:xc_ski_coach/garmin_connect_screen.dart';
import 'package:xc_ski_coach/garmin_personal.dart';
import 'package:xc_ski_coach/load_analysis.dart';
import 'package:xc_ski_coach/main.dart';
import 'package:xc_ski_coach/month_plan.dart';
import 'package:xc_ski_coach/recovery_analysis.dart';
import 'package:xc_ski_coach/schedule.dart';
import 'package:xc_ski_coach/scout_screen.dart';
import 'package:xc_ski_coach/session_analysis.dart';

import 'phone_fit.dart';

void main() {
  for (final phone in phones) {
    for (final scale in textScales) {
      final label = '${phone.$1} ${(scale * 100).round()} %';
      testWidgets('$label: main areas and opened units fit', (tester) async {
        usePhone(tester, phone, scale);
        await loadAppFonts();
        final log = OverflowLog();
        final s = seededStore();
        addTearDown(s.db.dispose);
        // Today is a training day, whatever the calendar makes of the seeded
        // history (the test opens today's unit).
        for (final a in s.athletes) {
          s.chooseModality(
            a.id,
            CalendarDay.ofLocal(DateTime.now()),
            XcModality.cycling,
          );
        }
        await tester.pumpWidget(phoneApp(CoachHome(store: s)));
        await tester.pumpAndSettle();
        Future<void> area(String name) async {
          log.where = '$label/$name';
          await tester.tap(find.text(name).last);
          await tester.pumpAndSettle();
          await scrollThrough(tester, log);
        }

        log.where = '$label/Heute';
        await scrollThrough(tester, log);
        await area('Plan');
        // Open every unit of the 14-day plan.
        log.where = '$label/Plan offen';
        for (var i = 0; i < 14; i++) {
          final more = find.byIcon(Icons.expand_more);
          if (more.evaluate().isEmpty) break;
          await tester.ensureVisible(more.first);
          await tester.tap(more.first, warnIfMissed: false);
          await tester.pumpAndSettle();
        }
        await scrollThrough(tester, log);
        await area('Tagebuch');
        await area('Analyse');
        await area('Heute');
        // The unit of the day as the athlete opens it.
        log.where = '$label/Training öffnen';
        await tapCentered(tester, find.text('Training öffnen'));
        await scrollThrough(tester, log);
        await area('Heute');
        log.where = '$label/Alle Vorgaben';
        await tapCentered(tester, find.text('Alle Vorgaben und Steuerung'));
        await scrollThrough(tester, log);
        log.where = '$label/Alternatives Training';
        await tapCentered(tester, find.text('Alternatives Training'));
        await scrollThrough(tester, log);
        await tester.tap(find.byIcon(Icons.close).last);
        await tester.pumpAndSettle();
        await area('Heute');
        log.where = '$label/Ziel & Entwicklung';
        await tapCentered(tester, find.text('Ziel & Entwicklung'));
        expect(find.byKey(const ValueKey('week-review')), findsOneWidget);
        await scrollThrough(tester, log);
        log.close();
        await tester.pumpWidget(const SizedBox());
        expect(log.entries, isEmpty, reason: log.entries.join('\n'));
      });

      testWidgets('$label: detail screens fit', (tester) async {
        usePhone(tester, phone, scale);
        await loadAppFonts();
        final log = OverflowLog();
        final s = seededStore();
        addTearDown(s.db.dispose);
        final a = s.athletes.first;
        final day = CalendarDay.ofLocal(DateTime.now());
        final session = s.storage.loadNormalizedSessions(a.id).first;
        final screens = <String, Widget>{
          'Training': SessionAnalysisScreen(
            store: s,
            athlete: a.id,
            session: session,
          ),
          'Einheit planen': Schedule(store: s, athlete: a),
          'Monatskalender': MonthPlan(store: s, athlete: a),
          'Wettkampfziele': TrainingGoalsListScreen(
            athleteId: a.id,
            organizationId: organization,
            goalRepository: s.goals,
          ),
          'Datenstatus': DataStatusScreen(
            store: s,
            athlete: a.id,
            name: a.name,
            day: day,
          ),
          'Belastung': LoadAnalysisScreen(
            store: s,
            athlete: a.id,
            name: a.name,
            day: day,
            today: s.today.of(a.id),
          ),
          'Erholung': RecoveryAnalysisScreen(
            store: s,
            athlete: a.id,
            name: a.name,
            day: day,
          ),
          'Coach-Modell': CoachModelScreen(
            store: s,
            athlete: a.id,
            name: a.name,
          ),
          'Datenquellen': Connections(store: s, athlete: a),
          'Garmin': GarminConnectScreen(
            archive: GarminArchive(s, a.id),
            name: a.name,
          ),
          'Einzelproben': ScoutScreen(store: s, athlete: a),
          'Trainingswissen': const Scaffold(body: AcademyHomeScreen()),
          'Quellen': const EvidenceScreen(),
        };
        for (final MapEntry(:key, :value) in screens.entries) {
          log.where = '$label/$key';
          await tester.pumpWidget(phoneApp(value));
          await settle(tester);
          await scrollThrough(tester, log);
          await tester.pumpWidget(const SizedBox());
        }
        log.close();
        expect(log.entries, isEmpty, reason: log.entries.join('\n'));
      });
    }
  }
}
