import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/xc_athlete_state/subjective_readiness_state.dart';
import 'package:xc_coach/ui/sheet.dart';
import 'package:xc_coach/ui/today/quick_check_in_sheet.dart';
import 'package:xc_ski_coach/day_exception_sheet.dart';
import 'package:xc_ski_coach/main.dart';

import 'phone_fit.dart';

/// Every bottom sheet must close on an iPhone, however long its content:
/// with the close button, a tap above it and a swipe down on the content.
void main() {
  for (final phone in phones) {
    for (final scale in textScales) {
      final label = '${phone.$1} ${(scale * 100).round()} %';
      final top = phone.$3.top;

      Future<void> expectClosable(
        WidgetTester tester,
        OverflowLog log,
        Future<void> Function() open,
      ) async {
        for (final how in ['Knopf', 'Tippen oben', 'Wischen']) {
          await open();
          expect(find.byType(BottomSheet), findsOneWidget, reason: how);
          // The sheet ends below the status bar and leaves a strip free.
          final sheetTop = tester.getTopLeft(find.byType(BottomSheet)).dy;
          expect(sheetTop, greaterThanOrEqualTo(top + 30), reason: how);
          expect(find.byTooltip('Schließen'), findsOneWidget);
          await scrollThrough(tester, log);
          switch (how) {
            case 'Knopf':
              await tester.tap(find.byTooltip('Schließen'));
            case 'Tippen oben':
              await tester.tapAt(Offset(phone.$2.width / 2, top + 10));
            case _:
              // Back to the top of the content, then pull it down.
              final list = find.descendant(
                of: find.byType(BottomSheet),
                matching: find.byType(Scrollable),
              );
              if (list.evaluate().isNotEmpty) {
                await tester.fling(list.first, const Offset(0, 3000), 3000);
                await tester.pumpAndSettle();
              }
              if (find.byType(BottomSheet).evaluate().isNotEmpty) {
                final c = tester.getCenter(find.byType(BottomSheet));
                await tester.dragFrom(c, const Offset(0, 500));
              }
          }
          await tester.pumpAndSettle();
          expect(find.byType(BottomSheet), findsNothing, reason: how);
        }
      }

      testWidgets('$label: Alternatives Training closes', (tester) async {
        usePhone(tester, phone, scale);
        await loadAppFonts();
        final log = OverflowLog()..where = '$label/Alternatives Training';
        final s = seededStore();
        addTearDown(s.db.dispose);
        await tester.pumpWidget(phoneApp(CoachHome(store: s)));
        await tester.pumpAndSettle();
        await expectClosable(
          tester,
          log,
          () => tapCentered(tester, find.text('Alternatives Training')),
        );
        log.close();
        await tester.pumpWidget(const SizedBox());
        expect(log.entries, isEmpty, reason: log.entries.join('\n'));
      });

      // XC-TAUSCH-1: «Tag tauschen» on Heute – the day list and, after a
      // pick, the preview of the swapped week.
      // A Wednesday, so the week has days left to swap with.
      testWidgets('$label: Tag tauschen closes', (tester) async {
        await withClock(Clock.fixed(DateTime(2026, 12, 16, 7)), () async {
          usePhone(tester, phone, scale);
          await loadAppFonts();
          final log = OverflowLog()..where = '$label/Tag tauschen';
          final s = seededStore();
          addTearDown(s.db.dispose);
          await tester.pumpWidget(phoneApp(CoachHome(store: s)));
          await tester.pumpAndSettle();
          await expectClosable(
            tester,
            log,
            () => tapCentered(tester, find.text('Tag tauschen')),
          );
          await tapCentered(tester, find.text('Tag tauschen'));
          await shot(tester, '$label tag-tauschen-liste');
          final pick = find.byWidgetPredicate(
            (w) =>
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith('swap-with-'),
          );
          expect(pick, findsWidgets);
          if (pick.evaluate().isNotEmpty) {
            await tester.ensureVisible(pick.last);
            await tester.tap(pick.last);
            await tester.pump(const Duration(milliseconds: 100));
            await tester.pumpAndSettle();
            await shot(tester, '$label tag-tauschen-vorschau');
            await scrollThrough(tester, log);
          }
          log.close();
          await tester.pumpWidget(const SizedBox());
          expect(log.entries, isEmpty, reason: log.entries.join('\n'));
        });
      });

      testWidgets('$label: other sheets close', (tester) async {
        usePhone(tester, phone, scale);
        await loadAppFonts();
        final log = OverflowLog();
        final s = seededStore();
        addTearDown(s.db.dispose);
        late BuildContext ctx;
        await tester.pumpWidget(
          phoneApp(
            Scaffold(
              body: Builder(
                builder: (c) {
                  ctx = c;
                  return const SizedBox.expand();
                },
              ),
            ),
          ),
        );
        final sheets = <String, Future<Object?> Function()>{
          'Urlaub & Zeiträume': () => showDayException(
            ctx,
            store: s,
            athlete: s.athletes.first.id,
            from: CalendarDay.ofLocal(DateTime.now()),
            skiTrip: true,
          ),
          'Check-in': () => QuickCheckInSheet.show(
            context: ctx,
            initialState: const SubjectiveReadinessState(),
            onSave: (_) {},
          ),
          'Langer Inhalt': () => showXcSheet<void>(
            context: ctx,
            builder: (_) => ListView(
              shrinkWrap: true,
              children: [
                for (var i = 0; i < 80; i++) ListTile(title: Text('Zeile $i')),
              ],
            ),
          ),
        };
        for (final MapEntry(:key, :value) in sheets.entries) {
          log.where = '$label/$key';
          await expectClosable(tester, log, () async {
            value();
            await tester.pumpAndSettle();
          });
        }
        log.close();
        expect(log.entries, isEmpty, reason: log.entries.join('\n'));
      });
    }
  }
}
