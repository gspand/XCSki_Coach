/// The coach's evaluation of one recorded workout (XC-AUSWERTUNG-1): what
/// was planned, what was done, how hard it really was against the
/// athlete's own thresholds, and what it means for the week and the next
/// unit. Deterministic rules only; every statement names its basis.
///
/// Intensity in three ranges after Seiler (2010): below the first lactate
/// threshold (LT1), between LT1 and LT2, above LT2. Without personal
/// thresholds the Olympiatoppen zones of HFmax are mapped the same way
/// (I1–I2 below, I3 between, I4–I5 above).
library;

import 'package:clock/clock.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:xc_coach/domain/normalized_session_stream_analysis.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/domain/xc_modality.dart';

import 'coach_plan.dart';
import 'plan_actual.dart';
import 'session_analysis.dart';
import 'today_home.dart' show formatMinutes, weekdayOf;

enum ReviewTone { good, note, off, info }

class ReviewFinding {
  const ReviewFinding(this.icon, this.title, this.text, this.tone);
  final IconData icon;
  final String title, text;
  final ReviewTone tone;
}

/// Seconds below LT1, between LT1 and LT2 and above LT2.
class IntensitySplit {
  const IntensitySplit({
    required this.below,
    required this.between,
    required this.above,
    required this.lt1,
    required this.lt2,
    required this.personal,
    required this.basis,
  });
  final double below, between, above;

  /// Heart rate at the borders (bpm).
  final int lt1, lt2;

  /// From the athlete's own thresholds (test or lactate samples), not from
  /// % HFmax.
  final bool personal;

  /// Where the borders come from, one sentence.
  final String basis;

  double get total => below + between + above;
  double get hard => between + above;

  static IntensitySplit? of(SessionDetail d) {
    final th = d.thresholds;
    final mx = d.maxHr;
    final int lt1, lt2;
    final String basis;
    if (th != null) {
      lt1 = th.lt1;
      lt2 = th.lt2;
      basis = 'LT1 $lt1 bpm und LT2 $lt2 bpm ${th.origin}.';
    } else if (mx != null) {
      lt1 = (mx * heartRateZoneUpperPercent[1] / 100).round();
      lt2 = (mx * heartRateZoneUpperPercent[2] / 100).round();
      basis =
          'Ohne eigene Schwellen für diese Sportart: Grenzen bei 82 % und '
          '87 % deiner HFmax $mx bpm (Olympiatoppen-Zonen). Ein Stufentest '
          'oder Laktatproben im Training machen sie persönlich.';
    } else {
      return null;
    }
    var below = 0.0, between = 0.0, above = 0.0;
    void add(double bpm, double seconds) {
      if (bpm < lt1) {
        below += seconds;
      } else if (bpm <= lt2) {
        between += seconds;
      } else {
        above += seconds;
      }
    }

    final hr = d.heartPoints;
    if (hr.length > 10) {
      for (var i = 0; i < hr.length - 1; i++) {
        final dt = math.min(10.0, (hr[i + 1].minute - hr[i].minute) * 60);
        if (dt > 0) add(hr[i].hr!, dt);
      }
    } else if (d.unit?.heartRateHistogram case final h? when h.isNotEmpty) {
      for (final e in h.entries) {
        add(e.key, e.value.toDouble());
      }
    } else if (d.session.internalMetrics.averageHeartRateBpm case final avg?
        when avg > 0) {
      add(avg, d.session.movingTimeSeconds.toDouble());
    } else {
      return null;
    }
    if (below + between + above < 60) return null;
    return IntensitySplit(
      below: below,
      between: between,
      above: above,
      lt1: lt1,
      lt2: lt2,
      personal: th != null,
      basis: basis,
    );
  }
}

/// The week the workout belongs to.
class ReviewWeek {
  const ReviewWeek({
    required this.days,
    required this.plannedMinutes,
    required this.doneMinutes,
    required this.thisMinutes,
    required this.hardPlanned,
    required this.hardDone,
  });
  final List<DayPlanActual> days;
  final int plannedMinutes, doneMinutes, thisMinutes, hardPlanned, hardDone;
}

class SessionReview {
  const SessionReview({
    required this.verdict,
    required this.headline,
    required this.tone,
    required this.findings,
    required this.split,
    required this.week,
    required this.next,
    required this.nextText,
    required this.sources,
  });

  /// Two or three words: «Ziel erreicht», «Zu intensiv» …
  final String verdict;

  /// One sentence the athlete reads first.
  final String headline;
  final ReviewTone tone;
  final List<ReviewFinding> findings;
  final IntensitySplit? split;
  final ReviewWeek? week;

  /// The next planned training after this one, if it still lies ahead.
  final PlanDay? next;
  final String? nextText;
  final List<String> sources;

  static const _seiler =
      'Seiler S (2010). What is best practice for training intensity and '
      'duration distribution in endurance athletes? IJSPP 5:276–291.';
  static const _seilerXc =
      'Seiler S, Kjerland GØ (2006). Quantifying training intensity '
      'distribution in elite endurance athletes. Scand J Med Sci Sports 16:49–56.';
  static const _maunder =
      'Maunder E et al. (2021). The importance of «durability» in the '
      'physiological profiling of endurance athletes. Sports Med 51:1619–1628.';
  static const _walther =
      'Walther J, Kocbach J, Sandbakk Ø (2025). Day-to-day endurance training '
      'periodization of world-class cross-country skiers. Eur J Sport Sci.';

  static SessionReview of(SessionDetail d, {DateTime? now}) {
    final today = CalendarDay.ofLocal(now ?? clock.now());
    final day = CalendarDay.ofLocal(d.session.startedAtLocal);
    final plan = d.plan?.planned;
    final split = IntensitySplit.of(d);
    final findings = <ReviewFinding>[];
    final sources = <String>{};
    final moving = d.session.movingTimeSeconds / 60;
    final dayMinutes = d.plan?.doneMinutes ?? moving.round();
    String mins(double seconds) => formatMinutes((seconds / 60).round());
    String pct(double part, double whole) =>
        '${whole <= 0 ? 0 : (100 * part / whole).round()} %';

    String verdict;
    String headline;
    var tone = ReviewTone.good;

    // What the session was, whatever was planned.
    String character() {
      if (split == null) return 'Einheit ohne Pulsdaten';
      if (split.above >= 4 * 60) return 'Hochintensiver Reiz';
      if (split.between >= 10 * 60 && split.between / split.total >= .15) {
        return 'Schwellenreiz';
      }
      if (split.hard / split.total < .1) {
        return moving >= 90 ? 'Lange Grundlage' : 'Lockere Grundlage';
      }
      return 'Gemischte Intensität';
    }

    if (plan == null || plan.isUnplanned || plan.isRest) {
      verdict = plan?.isRest == true ? 'Am Ruhetag' : 'Ohne Plan';
      tone = ReviewTone.info;
      headline =
          '${character()}${plan?.isRest == true ? ' an einem geplanten Ruhetag' : ''}. '
          'Sie zählt voll in Wochenumfang und Belastung; die folgenden Tage '
          'rechnen mit diesen ${formatMinutes(moving.round())}.';
    } else {
      // Duration against the plan (all recordings of the day count).
      final ratio = plan.minutes <= 0 ? 1.0 : dayMinutes / plan.minutes;
      final durationTone = ratio < .75
          ? ReviewTone.off
          : ratio < .9 || ratio > 1.25
          ? ReviewTone.note
          : ReviewTone.good;
      findings.add(
        ReviewFinding(
          Icons.timer_outlined,
          'Dauer ${formatMinutes(dayMinutes)} von ${formatMinutes(plan.minutes)}',
          switch (durationTone) {
            ReviewTone.good => 'Im geplanten Rahmen.',
            _ when ratio > 1 =>
              '${(100 * (ratio - 1)).round()} % länger als geplant. Mehr ist '
                  'deine Entscheidung; der Coach rechnet die Woche mit den echten Minuten.',
            ReviewTone.off =>
              'Deutlich kürzer als geplant. Die fehlende Zeit wird nicht '
                  'nachgeholt, die Woche rechnet mit dem, was du gemacht hast.',
            _ => 'Etwas kürzer als geplant – für den Reiz unerheblich.',
          },
          durationTone,
        ),
      );

      final band = d.plan?.mainTarget?.band;
      final main = d.plan?.mainTarget;
      ReviewTone intensityTone;
      String intensityVerdict;
      if (split == null) {
        intensityTone = ReviewTone.info;
        intensityVerdict = 'Durchgeführt';
        final avg = d.session.internalMetrics.averageHeartRateBpm;
        findings.add(
          ReviewFinding(
            Icons.monitor_heart_outlined,
            'Intensität nicht einzuordnen',
            avg != null && avg > 0
                ? 'Ø-Puls ${avg.round()} bpm – ohne HFmax oder eigene Schwellen '
                      'kann der Coach ihn nicht einordnen. Ein Stufentest oder '
                      'Laktatproben im Training legen deine Schwellen fest.'
                : 'Ohne Pulsaufzeichnung kann der Coach nicht prüfen, ob die '
                      'Intensität gepasst hat. Brustgurt oder Pulsmessung der Uhr '
                      'einschalten, dann folgt hier die Auswertung.',
            ReviewTone.info,
          ),
        );
      } else if (!plan.intense) {
        // Easy, base or long: below LT1 is the whole point.
        final share = split.hard / split.total;
        intensityTone = share > .15 && split.hard > 10 * 60
            ? ReviewTone.off
            : share > .05
            ? ReviewTone.note
            : ReviewTone.good;
        intensityVerdict = switch (intensityTone) {
          ReviewTone.off => 'Zu intensiv',
          ReviewTone.note => 'Fast locker',
          _ => 'Locker getroffen',
        };
        findings.add(
          ReviewFinding(
            Icons.favorite_outline,
            intensityTone == ReviewTone.good
                ? '${pct(split.below, split.total)} unter deiner ersten Schwelle'
                : '${mins(split.hard)} über deiner ersten Schwelle',
            switch (intensityTone) {
              ReviewTone.good =>
                'Genau so wirkt eine lockere Einheit: viel Zeit in Zone 1 '
                    '(unter ${split.lt1} bpm) baut die aerobe Grundlage, ohne müde zu machen.',
              ReviewTone.note =>
                '${mins(split.hard)} lagen über LT1 (${split.lt1} bpm), meist '
                    'an Anstiegen. Das ist im Gelände normal; bergauf kürzere '
                    'Schritte oder Doppelstock statt Tempo halten.',
              _ =>
                '${mins(split.hard)} über LT1 (${split.lt1} bpm). Zwischen den '
                    'Schwellen ermüdest du deutlich mehr, ohne den Reiz einer '
                    'echten Schwelleneinheit zu bekommen. Lockere Tage wirken nur, '
                    'wenn sie wirklich locker sind.',
            },
            intensityTone,
          ),
        );
        sources.addAll([_seiler, _seilerXc]);
      } else {
        // Threshold, VO₂max, race pace: was the stimulus there?
        final low = band?.hrLow ?? split.lt1;
        final high = band?.hrHigh ?? split.lt2;
        // Bike with a watt band: the plan lets the power lead and allows the
        // pulse up to 5 bpm above the band before the power comes down
        // (training_targets.dart). The review uses the same limit, so a
        // session ridden at the planned watts with the usual cardiac drift
        // is not called too hard.
        final wattHigh = band?.wattHigh;
        final powerLed =
            d.session.modality == XcModality.cycling &&
            wattHigh != null &&
            d.hasPower;
        final limit = high + (powerLed ? powerLedHrTolerance : 0);
        var atOrAbove = 0.0, over = 0.0, drift = 0.0;
        final hr = d.heartPoints;
        if (hr.length > 10) {
          for (var i = 0; i < hr.length - 1; i++) {
            final dt = math.min(10.0, (hr[i + 1].minute - hr[i].minute) * 60);
            if (hr[i].hr! >= low) atOrAbove += dt;
            // Tolerance only at the planned power: above the watt band
            // (+5 %) a pulse over the band is too hard, not drift.
            final w = hr[i].power;
            final onPower = !powerLed || w == null || w <= wattHigh * 1.05;
            if (hr[i].hr! > (onPower ? limit : high)) {
              over += dt;
            } else if (hr[i].hr! > high) {
              drift += dt;
            }
          }
        } else {
          atOrAbove = split.hard;
          over = band?.hrHigh == null ? split.above : 0;
        }
        final planned = (main?.totalMinutes ?? 0) * 60.0;
        final ratio = planned <= 0 ? 1.0 : atOrAbove / planned;
        intensityTone = ratio >= .7
            ? ReviewTone.good
            : ratio >= .4
            ? ReviewTone.note
            : ReviewTone.off;
        final short = (main?.minutes ?? 10) <= 4;
        intensityVerdict = switch (intensityTone) {
          ReviewTone.good => 'Reiz gesetzt',
          ReviewTone.note => 'Reiz teilweise',
          _ => 'Reiz zu schwach',
        };
        findings.add(
          ReviewFinding(
            Icons.bolt_outlined,
            '${mins(atOrAbove)} im Zielbereich ab $low bpm'
            '${planned > 0 ? ' (geplant ${mins(planned)})' : ''}',
            switch (intensityTone) {
              ReviewTone.good =>
                'Die geplante Belastung ist angekommen. Dieser Reiz hebt '
                    'Schwelle und Tempo, die du im Rennen halten kannst.',
              _ when short =>
                'Bei kurzen Intervallen braucht der Puls 1–2 min, bis er oben '
                    'ist; die Zeit im Bereich ist deshalb unterschätzt. Gefühl '
                    'und Tempo der Wiederholungen zählen mit.',
              ReviewTone.note =>
                'Ein Teil der geplanten Arbeit lag unter dem Bereich. Beim '
                    'nächsten Mal die Wiederholungen etwas zügiger beginnen.',
              _ =>
                'Der Puls blieb meist unter dem Zielbereich – die Einheit wirkt '
                    'eher wie eine Grundlage. Kein Nachholen: der nächste harte '
                    'Tag kommt mit genügend Abstand im Plan.',
            },
            intensityTone,
          ),
        );
        if (band?.hrHigh != null && atOrAbove > 0 && over / atOrAbove > .3) {
          findings.add(
            ReviewFinding(
              Icons.trending_up,
              '${mins(over)} über dem Bereich (> $limit bpm)',
              'Schwelleneinheiten wirken am besten knapp unter der zweiten '
                  'Schwelle; darüber steigt die Ermüdung stark, der Nutzen kaum. '
                  'Nächstes Mal etwas Tempo rausnehmen.',
              ReviewTone.note,
            ),
          );
          if (intensityTone == ReviewTone.good) intensityTone = ReviewTone.note;
          intensityVerdict = 'Etwas zu hart';
        } else if (powerLed && drift >= 60) {
          findings.add(
            ReviewFinding(
              Icons.trending_up,
              '${mins(drift)} Puls über $high bpm, unter $limit bpm',
              'Bei gleicher Leistung steigt der Puls in langen Intervallen '
                  'langsam an (kardiovaskulärer Drift). Das liegt in der '
                  'Toleranz des Plans: Erst ab $limit bpm wird die Leistung '
                  'gesenkt. Grenze +$powerLedHrTolerance bpm: Trainingspraxis.',
              ReviewTone.info,
            ),
          );
        }
        sources.addAll([_seiler, _walther]);
      }
      tone = [
        durationTone,
        intensityTone,
      ].reduce((a, b) => _rank(a) >= _rank(b) ? a : b);
      // Duration fine but intensity unknown: no «Ziel erreicht».
      if (tone == ReviewTone.good && intensityTone == ReviewTone.info) {
        tone = ReviewTone.info;
      }
      verdict = tone == ReviewTone.good
          ? 'Ziel erreicht'
          : tone == ReviewTone.info
          ? 'Durchgeführt'
          : intensityTone != ReviewTone.good && intensityTone != ReviewTone.info
          ? intensityVerdict
          : durationTone == ReviewTone.off
          ? 'Kürzer als geplant'
          : ratio > 1.25
          ? 'Länger als geplant'
          : intensityVerdict;
      headline = switch (tone) {
        ReviewTone.good =>
          '${plan.title}: so umgesetzt, wie der Coach sie geplant hat.',
        ReviewTone.info =>
          '${plan.title}: ${durationTone == ReviewTone.good ? 'Dauer wie geplant' : findings.first.title}. '
              'Ob die Intensität gepasst hat, kann der Coach hier nicht prüfen.',
        _ =>
          '${plan.title}: ${findings.where((f) => f.tone == tone).first.title}.',
      };
    }

    // Durability: heart-rate drift over the second half of long easy work.
    final dec = d.decoupling;
    final easyDone = split == null || split.hard / split.total < .2;
    if (dec != null && moving >= 60 && plan?.intense != true && easyDone) {
      final ok = dec < 5;
      findings.add(
        ReviewFinding(
          Icons.compare_arrows,
          'Pulsdrift ${dec >= 0 ? '+' : ''}${dec.toStringAsFixed(1).replaceFirst('.', ',')} %',
          ok
              ? 'Puls und Tempo blieben auch in der zweiten Hälfte im Verhältnis: '
                    'deine Grundlage trägt diese Dauer.'
              : 'In der zweiten Hälfte stieg der Puls bei gleichem Tempo. '
                    'Häufige Gründe: zu schneller Beginn, zu wenig getrunken, Wärme, '
                    'Müdigkeit. Im Gelände nur grob. Grenze 5 %: Trainingspraxis.',
          ok ? ReviewTone.good : ReviewTone.note,
        ),
      );
      sources.add(_maunder);
    }

    // Lactate samples against the planned range.
    final la = d.plan?.mainTarget?.band;
    for (final m in d.lactate) {
      final hi = la?.lactateHigh;
      final above = hi != null && m.value > hi + .05;
      findings.add(
        ReviewFinding(
          Icons.water_drop_outlined,
          'Laktat ${m.value.toStringAsFixed(1).replaceFirst('.', ',')} mmol/L nach ${formatMinutes(m.minute.round())}',
          [
            if (hi != null)
              above
                  ? 'Über dem Zielbereich (bis ${hi.toStringAsFixed(1).replaceFirst('.', ',')} mmol/L).'
                  : 'Im Zielbereich (bis ${hi.toStringAsFixed(1).replaceFirst('.', ',')} mmol/L).',
            ?d.lactateReaction,
          ].join(' '),
          above ? ReviewTone.note : ReviewTone.good,
        ),
      );
    }

    // The week.
    ReviewWeek? week;
    if (d.week.isNotEmpty) {
      var hardPlanned = 0, hardDone = 0;
      for (final w in d.week) {
        final p = w.planned;
        if (p == null || !p.intense || p.isRest) continue;
        hardPlanned++;
        if (w.units.isNotEmpty &&
            (w.state == DayState.done ||
                w.state == DayState.partial ||
                w.day == today && w.units.isNotEmpty)) {
          hardDone++;
        }
      }
      week = ReviewWeek(
        days: d.week,
        plannedMinutes: d.week.fold(0, (a, w) => a + w.plannedMinutes),
        doneMinutes: d.week.fold(0, (a, w) => a + w.doneMinutes),
        thisMinutes: moving.round(),
        hardPlanned: hardPlanned,
        hardDone: hardDone,
      );
    }

    // The next unit, while it still lies ahead.
    final next = d.next;
    String? nextText;
    if (next != null) {
      final gap = day.daysUntil(next.day);
      final when = gap == 1
          ? 'Morgen'
          : '${weekdayOf(next.day)}, ${next.day.day}.${next.day.month}.';
      final hardNow =
          plan?.intense == true ||
          (split != null &&
              (split.above >= 4 * 60 || split.between >= 20 * 60));
      nextText = next.isRest
          ? '$when ist Ruhetag: Anpassung entsteht in der Erholung.'
          : hardNow && next.intense && gap <= 1
          ? '$when steht wieder ein harter Reiz an. Wenn du dich müde fühlst, '
                'tausch ihn über „Alternatives Training“ – der Coach empfiehlt, '
                'du entscheidest.'
          : hardNow
          ? '$when: ${next.title}, ${formatMinutes(next.minutes)} – bewusst locker, '
                'damit der harte Reiz von heute wirken kann.'
          : '$when: ${next.title}, ${formatMinutes(next.minutes)}.';
      if (hardNow) sources.add(_walther);
    }

    return SessionReview(
      verdict: verdict,
      headline: headline,
      tone: tone,
      findings: findings,
      split: split,
      week: week,
      next: next,
      nextText: nextText,
      sources: sources.toList(),
    );
  }

  /// Pulse above the band the plan accepts while the power is on target.
  static const powerLedHrTolerance = 5;

  static int _rank(ReviewTone t) => switch (t) {
    ReviewTone.info => 0,
    ReviewTone.good => 1,
    ReviewTone.note => 2,
    ReviewTone.off => 3,
  };
}
