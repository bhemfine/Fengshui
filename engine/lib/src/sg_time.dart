/// Singapore (and Peninsular Malaysia) clock offset from UTC on a given local
/// date, following the IANA time zone database (Asia/Singapore).
///
/// Births before 1982 must not be converted with UTC+8: Singapore clocks were
/// UTC+7:30 from 1945 until the last day of 1981, so using +8 moves the birth
/// 30 minutes, which changes the year or month pillar (and Kua) for anyone
/// born within half an hour of a solar term such as Li Chun.
double singaporeUtcOffsetHours(DateTime localWall) {
  final d = DateTime.utc(localWall.year, localWall.month, localWall.day);
  if (!d.isBefore(DateTime.utc(1982, 1, 1))) return 8;
  if (!d.isBefore(DateTime.utc(1945, 9, 12))) return 7.5;
  if (!d.isBefore(DateTime.utc(1942, 2, 16))) return 9; // occupation, Tokyo time
  if (!d.isBefore(DateTime.utc(1941, 9, 1))) return 7.5;
  if (!d.isBefore(DateTime.utc(1933, 1, 1))) return 7 + 20 / 60; // +07:20
  if (!d.isBefore(DateTime.utc(1905, 6, 1))) return 6 + 55 / 60 + 25 / 3600; // Singapore Mean Time
  return 6 + 55 / 60 + 25 / 3600;
}
