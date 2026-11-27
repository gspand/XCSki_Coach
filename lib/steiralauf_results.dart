/// Past results of the Steiralauf, 50 km freestyle, men aged 21–30 in the
/// race year (the band of «AK Herren» 2027: born 1997–2006).
///
/// Source: official result lists on steiralauf.at (Ergebnisarchiv; PDFs of
/// raceresult.at / the timing service), read 27.11.2026. 2021 and 2022 were
/// virtual races and 2024 had no 50 km result list; they are left out.
/// Disqualified and DNF entries are excluded.
class SteiralaufYear {
  const SteiralaufYear(this.year, this.winner, this.ageGroup3rd, this.field);
  final int year;

  /// Fastest man overall, seconds.
  final int winner;

  /// 3rd man aged 21–30, seconds.
  final int ageGroup3rd;

  /// Finishers aged 21–30.
  final int field;

  /// How far 3rd place in the age group was behind the winner.
  double get gapToWinner => ageGroup3rd / winner - 1;
}

const steiralaufResults = [
  SteiralaufYear(2015, 8629, 9316, 10),
  SteiralaufYear(2016, 6848, 7548, 8),
  SteiralaufYear(2017, 8236, 8766, 7),
  SteiralaufYear(2018, 7252, 7271, 9),
  SteiralaufYear(2019, 8621, 8660, 11),
  SteiralaufYear(2020, 7161, 7710, 12),
  SteiralaufYear(2023, 8709, 10042, 10),
  SteiralaufYear(2025, 7155, 8470, 11),
  SteiralaufYear(2026, 7387, 8558, 8),
];

/// Years in which [seconds] would have meant a top-3 place in the age group.
int top3Years(int seconds) =>
    steiralaufResults.where((y) => seconds <= y.ageGroup3rd).length;

/// The median 3rd place of the age group, seconds.
int medianThird() {
  final t = [for (final y in steiralaufResults) y.ageGroup3rd]..sort();
  return t[t.length ~/ 2];
}
