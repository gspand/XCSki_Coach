import 'package:clock/clock.dart';
import 'package:xc_coach/domain/training_plan.dart';
import 'package:xc_coach/intelligence/race_forecast/race_forecast_model.dart';
import 'package:xc_coach/intelligence/race_forecast/race_forecast_repository.dart';

import 'coach_store.dart';
import 'race_estimate.dart';

/// Rechnet die Tagesprognose aus der vorhandenen Schätzung und speichert sie.
/// Ohne rennähnliche Bezugseinheit wird nichts gespeichert.
class RaceForecastService {
  const RaceForecastService._();

  static RaceForecastSnapshot? refresh(
    CoachStore store,
    String athlete, {
    required double distanceKm,
    required int targetSeconds,
    DateTime? now,
  }) {
    final moment = now ?? clock.now();
    final estimate = RaceEstimate.of(
      store,
      athlete,
      distanceKm: distanceKm,
      targetSeconds: targetSeconds,
      now: moment,
    );
    if (estimate == null) return null;

    final today = CalendarDay.ofLocal(moment);
    final repository = RaceForecastRepository(store.db);
    final previous = repository.latestBefore(athlete, today);
    // Ohne aktuellen VO₂max-Wert bleibt der letzte gültige Formfaktor erhalten,
    // statt still auf 1,0 zu fallen.
    final formFactor = estimate.formNote == null && previous != null
        ? previous.formFactor
        : estimate.formFactor;
    final snapshot = computeRaceForecast(
      today: today,
      previous: previous,
      input: ForecastInput(
        basis: ForecastBasis(
          key: estimate.basis.id,
          day: CalendarDay.ofLocal(estimate.basis.startedAtLocal),
          distanceKm: estimate.basisKm,
          seconds: estimate.basisSeconds,
        ),
        targetDistanceKm: distanceKm,
        formFactor: formFactor,
      ),
    );
    repository.save(
      athleteId: athlete,
      snapshot: snapshot,
      nowUtcUs: moment.toUtc().microsecondsSinceEpoch,
    );
    return snapshot;
  }
}
