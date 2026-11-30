/// XC-ZONEN-1 · Geplante Intensitätsverteilung im Drei-Zonen-Modell
/// (unter LT1 · zwischen LT1 und LT2 · über LT2), geschätzt aus dem Aufbau
/// der Einheiten: Arbeitszeit der Intervalle ohne Pausen, Tempoteile der langen
/// Einheit, Renntempo-Blöcke der Generalprobe, das Rennen selbst
/// zwischen den Schwellen. Ein- und Ausfahren und alles Lockere zählt
/// unten.
///
/// Vergleichbar mit der HF-Zeit nur grob: die Herzfrequenz steigt in
/// kurzen Intervallen verzögert (HF-Zeit unterschätzt oben), und lockeres
/// Training im Gelände liegt bergauf oft über LT1 (HF-Zeit überschätzt die
/// Mitte). Die Schätzung sagt, was der Plan vorsieht, nicht was die Uhr
/// misst.
library;

import '../intelligence/load/stimulus_models.dart';
import '../intelligence/workout_selection/long_tempo.dart';
import '../intelligence/workout_selection/workout_prescription.dart';
import 'canonical_today.dart';
import '../workout_engine/ercolina_canonical_library.dart';
import 'control_test.dart';

class ZoneMinutes {
  const ZoneMinutes(this.low, this.mid, this.high);
  static const zero = ZoneMinutes(0, 0, 0);

  final int low, mid, high;
  int get total => low + mid + high;

  ZoneMinutes operator +(ZoneMinutes o) =>
      ZoneMinutes(low + o.low, mid + o.mid, high + o.high);

  /// Anteile in ganzen Prozent, die Summe 100.
  (int, int, int) get percent {
    if (total == 0) return (0, 0, 0);
    final m = (100 * mid / total).round();
    final h = (100 * high / total).round();
    return (100 - m - h, m, h);
  }

  String get label {
    final (l, m, h) = percent;
    return '$l/$m/$h %';
  }

  /// Geplante Zonenminuten einer Einheit.
  static ZoneMinutes of(WorkoutPrescription p) {
    final total = p.totalDurationMinutes;
    if (ControlTest.isControlTest(p)) return ZoneMinutes(total, 0, 0);
    if (p.hasLongTempo) {
      final t = p.longTempoZoneMinutes;
      return _split(total, t.mid, t.high);
    }
    if (p.modality.isErcolina) {
      final e = _ercolina(p);
      if (e != null) return e;
    }
    if (p.isAssessmentWorkout) {
      // Stufentest 6 × 4 min: zwei Stufen je Zone.
      return _split(total, 8, 8);
    }
    final work = p.workMinutes;
    final s = p.intendedStimuli;
    if (s.contains(StimulusType.vo2max)) {
      // Arbeit ohne Pausen: 4 min / 3 min ≈ 57 %, 30/15 ≈ 67 %.
      return _split(total, 0, (work * .6).round());
    }
    if (s.contains(StimulusType.threshold) ||
        s.contains(StimulusType.raceSpecific)) {
      return _split(total, (work * .85).round(), 0);
    }
    if (s.contains(StimulusType.speedNeuromuscular) ||
        s.contains(StimulusType.doublePolingPower)) {
      return _split(total, 0, (work * .25).round());
    }
    return ZoneMinutes(total, 0, 0);
  }

  /// Ein Ercolina-Programm aus seinen Stufen (% der Schwellenleistung):
  /// unter 76 % unten, bis unter 100 % zwischen den Schwellen, ab 100 %
  /// oben (Leistungszonen nach Allen & Coggan 2010: Tempo 76–90 %,
  /// Schwelle 91–105 %). Das Programm zählt nicht mehr Arbeit, als es hat:
  /// vorher galt seine ganze Dauer als Arbeit (80 min E8 → 68 min Mitte).
  static ZoneMinutes? _ercolina(WorkoutPrescription p) {
    final w = ercolinaCanonicalLibrary
        .where((w) => w.id == p.templateId || w.title == p.title)
        .firstOrNull;
    if (w == null || w.steps.isEmpty) return null;
    var mid = 0, high = 0, all = 0;
    for (final st in w.steps) {
      all += st.seconds;
      if (st.percentFtp >= 100) {
        high += st.seconds;
      } else if (st.percentFtp >= 76) {
        mid += st.seconds;
      }
    }
    if (all == 0) return null;
    final total = p.totalDurationMinutes;
    return _split(
      total,
      (total * mid / all).round(),
      (total * high / all).round(),
    );
  }

  static ZoneMinutes _split(int total, int mid, int high) {
    final m = mid.clamp(0, total);
    final h = high.clamp(0, total - m);
    return ZoneMinutes(total - m - h, m, h);
  }

  /// Geplante Zonenminuten eines Tages: Haupt- und Zweiteinheit, Rennen
  /// (zwischen den Schwellen) und Generalprobe (ihre Renntempo-Blöcke).
  static ZoneMinutes ofDay(CoachDay d) {
    if (d.doneMinutes != null) return ZoneMinutes.zero;
    final special = d.specialMinutes;
    if (d.prescription == null && special != null && special > 0) {
      if (d.isRace) return ZoneMinutes(0, special, 0);
      if (d.special?.startsWith('Generalprobe') ?? false) {
        final b = SideRaceDay.rehearsalBlocks(special);
        return _split(special, b.n * b.block, 0);
      }
      return ZoneMinutes(special, 0, 0);
    }
    var z = ZoneMinutes.zero;
    for (final p in [d.prescription, d.second?.prescription]) {
      if (p != null) z = z + of(p);
    }
    if (d.fixed != null && d.prescription == null) {
      z = z + ZoneMinutes(d.minutes, 0, 0);
    }
    return z;
  }

  /// Summe über [days].
  static ZoneMinutes ofDays(Iterable<CoachDay> days) =>
      days.fold(ZoneMinutes.zero, (a, d) => a + ofDay(d));
}
