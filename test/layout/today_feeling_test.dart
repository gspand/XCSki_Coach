// XC-KRANK-1 (Jan, 11.12.2026: «das muss einfacher gehen!»): «Wie geht's
// dir heute?» und «Heute frei» stehen auf Heute ohne Scrollen, auch auf dem
// iPhone SE und mit größerer Schrift; ein Tipp genügt, «Rückgängig» hebt
// ihn auf.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_ski_coach/main.dart';

import 'phone_fit.dart';

void main() {
  const keys = ['mood-good', 'mood-unfit', 'mood-ill', 'today-free'];

  for (final phone in phones) {
    for (final scale in textScales) {
      final label = '${phone.$1} ${(scale * 100).round()} %';
      testWidgets('$label: Wie geht\'s dir heute? ohne Scrollen', (
        tester,
      ) async {
        usePhone(tester, phone, scale);
        await loadAppFonts();
        final log = OverflowLog()..where = '$label/Heute';
        final s = seededStore();
        addTearDown(s.db.dispose);
        await tester.pumpWidget(phoneApp(CoachHome(store: s)));
        await tester.pumpAndSettle();
        await shot(tester, 'heute_${phone.$1}_${(scale * 100).round()}');
        final screen = phone.$2.height;
        for (final k in keys) {
          final f = find.byKey(ValueKey(k));
          expect(f, findsOneWidget, reason: k);
          final r = tester.getRect(f);
          expect(r.bottom, lessThanOrEqualTo(screen), reason: '$k: $r');
          expect(f.hitTestable(), findsOneWidget, reason: k);
        }
        log.checkWords();
        log.close();
        expect(log.entries, isEmpty, reason: log.entries.join('\n'));
      });
    }
  }

  testWidgets('Krank, Wieder gesund, Heute frei und Rückgängig', (
    tester,
  ) async {
    usePhone(tester, phones.last, 1);
    await loadAppFonts();
    final s = seededStore();
    addTearDown(s.db.dispose);
    final athlete = s.athletes.first.id;
    final today = CalendarDay.ofLocal(DateTime.now());
    await tester.pumpWidget(phoneApp(CoachHome(store: s)));
    await tester.pumpAndSettle();

    // Krank, mit Fieber: der Eintrag steht oben, heute kein Training.
    await tester.tap(find.byKey(const ValueKey('mood-ill')));
    await tester.pumpAndSettle();
    expect(find.textContaining('unterhalb des Halses'), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('ill-yes')));
    await tester.pumpAndSettle();
    expect(s.openIllness(athlete)?.systemic, isTrue);
    expect(find.byKey(const ValueKey('ill-banner')), findsOneWidget);
    expect(s.plan.days(athlete).first.isRest, isTrue);
    ScaffoldMessenger.of(
      tester.element(find.byKey(const ValueKey('ill-banner'))),
    ).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await shot(tester, 'heute_krank_iPhone SE');
    // Rückgängig: der Eintrag fällt weg (Lösch-Knopf wie Rückgängig).
    await tester.tap(find.byKey(const ValueKey('ill-delete')));
    await tester.pumpAndSettle();
    expect(s.illnesses(athlete), isEmpty);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(s.openIllness(athlete), isNotNull);
    await tester.tap(find.byKey(const ValueKey('ill-delete')));
    await tester.pumpAndSettle();
    expect(s.illnesses(athlete), isEmpty);
    expect(find.byKey(const ValueKey('ill-banner')), findsNothing);

    // Nur oberhalb des Halses, dann wieder gesund (am selben Tag: der
    // Eintrag fällt weg).
    await tester.tap(find.byKey(const ValueKey('mood-ill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ill-no')));
    await tester.pumpAndSettle();
    expect(s.openIllness(athlete)?.systemic, isFalse);
    await tester.tap(find.byKey(const ValueKey('ill-healthy')));
    await tester.pumpAndSettle();
    expect(s.openIllness(athlete), isNull);

    // Nicht fit: ein Check-in mit Erholung 4.
    await tester.tap(find.byKey(const ValueKey('mood-unfit')));
    await tester.pumpAndSettle();
    expect(
      s.storage
          .latestCheckIn(athlete, onDay: DateTime.now())
          ?.perceivedRecovery,
      4,
    );
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(s.storage.latestCheckIn(athlete, onDay: DateTime.now()), isNull);

    // Heute frei: heute 0 min; Rückgängig nimmt den Tag zurück.
    await tester.tap(find.byKey(const ValueKey('today-free')));
    await tester.pumpAndSettle();
    expect(s.spanOn(athlete, today), isNotNull);
    expect(s.plan.days(athlete).first.minutes, 0);
    await tester.tap(find.text('Rückgängig'));
    await tester.pumpAndSettle();
    expect(s.spanOn(athlete, today), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
