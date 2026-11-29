import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xc_coach/app/coach_plan_service.dart';
import 'package:xc_coach/intelligence/workout_selection/modality_dose.dart';
import 'package:xc_coach/intelligence/workout_selection/workout_family.dart';
import 'package:xc_coach/training/technique_focus.dart';
import 'package:xc_coach/ui/technique/technique_session_screen.dart';
import 'package:xc_coach/workout_engine/workout_engine.dart';
import 'package:xc_coach/workout_engine/workout_library.dart';

Set<String> registeredClaimIds() {
  final file = File('../../docs/evidence/claims.json');
  final decoded = jsonDecode(file.readAsStringSync());
  final list = decoded is Map ? decoded['claims'] as List : decoded as List;
  return {for (final claim in list) (claim as Map)['id'] as String};
}

void main() {
  group('Katalog', () {
    test(
      'je zwei Einheiten für Skating und Klassisch, eine davon Saisonstart',
      () {
        expect(techniqueCatalogue, hasLength(4));
        for (final style in TechniqueStyle.values) {
          final sessions = techniqueSessionsOf(style);
          expect(sessions, hasLength(2), reason: style.label);
          expect(sessions.where((s) => s.earlySeason), hasLength(1));
        }
        expect(techniqueCatalogue.map((s) => s.id).toSet(), hasLength(4));
      },
    );

    test('auf Schnee mindestens 90 min (XC-SKI-90), Rest ruhig übertragen', () {
      for (final session in techniqueCatalogue) {
        expect(
          session.minutes,
          ModalityDoseModel.snowMinimumMinutes,
          reason: session.id,
        );
        expect(session.transferMinutes, greaterThanOrEqualTo(20));
        expect(
          session.minutes,
          TechniqueSession.warmupMinutes +
              session.drillMinutes +
              session.transferMinutes +
              TechniqueSession.cooldownMinutes,
        );
      }
    });

    test('jede Belegstelle steht im Evidenzregister', () {
      final claims = registeredClaimIds();
      for (final session in techniqueCatalogue) {
        expect(session.evidenceClaimIds, isNotEmpty, reason: session.id);
        for (final id in session.evidenceClaimIds) {
          expect(claims, contains(id), reason: '${session.id}: $id');
        }
        for (final drill in session.drills) {
          for (final id in drill.claimIds) {
            expect(claims, contains(id), reason: '${drill.id}: $id');
          }
        }
      }
    });

    test('Studienbasis nur mit Belegstelle, Praxis ohne', () {
      for (final session in techniqueCatalogue) {
        for (final drill in session.drills) {
          if (drill.basis == DrillBasis.study) {
            expect(drill.claimIds, isNotEmpty, reason: drill.id);
          } else {
            expect(drill.claimIds, isEmpty, reason: drill.id);
          }
        }
        // Jede Einheit hat den Videoblock mit Rückmeldung.
        expect(
          session.drills.where((d) => d.basis == DrillBasis.study),
          isNotEmpty,
          reason: session.id,
        );
      }
    });
  });

  group('Ausführbare Einheit', () {
    test('Einlaufen, je Übung ein Technikschritt, Übertragen, Auslaufen', () {
      for (final session in techniqueCatalogue) {
        final blueprint = session.blueprint;
        expect(blueprint.id, session.id);
        final steps = blueprint.steps;
        expect(steps.first.kind, WorkoutStepKind.warmup);
        expect(steps.last.kind, WorkoutStepKind.cooldown);
        final transfer = steps[steps.length - 2];
        expect(transfer.kind, WorkoutStepKind.work);
        expect(transfer.intensity, Intensity.base);
        expect(transfer.seconds, session.transferMinutes * 60);
        final drills = steps.sublist(1, steps.length - 2);
        expect(drills, hasLength(session.drills.length));
        for (var i = 0; i < drills.length; i++) {
          expect(drills[i].kind, WorkoutStepKind.technique);
          expect(drills[i].seconds, session.drills[i].minutes * 60);
          expect(drills[i].note, startsWith(session.drills[i].name));
        }
        expect(blueprint.duration, Duration(minutes: session.minutes));
      }
    });

    test('blueprintById findet die Technikeinheiten', () {
      for (final session in techniqueCatalogue) {
        expect(blueprintById(session.id)?.name, session.name);
      }
    });
  });

  group('Tagesentscheidung', () {
    test('Technikfamilien bieten genau die Katalogeinheiten an', () {
      final families = WorkoutFamily.standardFamilies;
      final skate = families.firstWhere((f) => f.id == 'fam_skate_tech');
      final classic = families.firstWhere((f) => f.id == 'fam_classic_tech');
      for (final (family, style) in [
        (skate, TechniqueStyle.skating),
        (classic, TechniqueStyle.classic),
      ]) {
        final sessions = techniqueSessionsOf(style);
        expect(
          family.allowedVariants.map((v) => v.id),
          sessions.map((s) => s.id),
        );
        for (final variant in family.allowedVariants) {
          final session = techniqueSessionById(variant.id)!;
          expect(variant.blueprintId, session.id);
          expect(variant.totalDurationMinutes, session.minutes);
          expect(
            variant.totalDurationMinutes,
            inInclusiveRange(
              family.minDurationMinutes,
              family.maxDurationMinutes,
            ),
          );
        }
      }
    });
  });

  testWidgets('Ansicht zeigt Übungen, Grundlage und Forschungsstand', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var planned = false;
    final session = techniqueCatalogue.first;
    await tester.pumpWidget(
      MaterialApp(
        home: TechniqueSessionScreen(
          session: session,
          actionLabel: 'Einplanen',
          onAction: () => planned = true,
        ),
      ),
    );
    for (final drill in session.drills) {
      expect(find.text('${drill.minutes} min · ${drill.name}'), findsOneWidget);
    }
    expect(find.text(DrillBasis.practice.label), findsWidgets);
    expect(find.textContaining(DrillBasis.study.label), findsWidgets);
    await tester.tap(find.text('Einplanen'));
    expect(planned, isTrue);
  });
}
