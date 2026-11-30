import 'dart:math' as math;
import 'dart:typed_data';

/// Western (tropical) natal chart, worked out on the phone.
///
/// Planet and Moon positions come from tables generated at build time from
/// NASA/JPL DE421 (public domain) by `tools/natal_tables.py`: geocentric
/// apparent ecliptic longitude of date, 1900-2050, interpolated here with a
/// 4-point Lagrange polynomial (error well under 0.001 degrees). The Ascendant,
/// Midheaven and Placidus houses use standard formulas (Meeus, Astronomical
/// Algorithms). No Swiss Ephemeris code or data is used.

enum NatalBody {
  sun('Sun', '☉'),
  moon('Moon', '☽'),
  mercury('Mercury', '☿'),
  venus('Venus', '♀'),
  mars('Mars', '♂'),
  jupiter('Jupiter', '♃'),
  saturn('Saturn', '♄'),
  uranus('Uranus', '♅'),
  neptune('Neptune', '♆'),
  pluto('Pluto', '♇');

  const NatalBody(this.label, this.glyph);
  final String label;
  final String glyph;
}

const zodiacSigns = [
  'Aries', 'Taurus', 'Gemini', 'Cancer', 'Leo', 'Virgo',
  'Libra', 'Scorpio', 'Sagittarius', 'Capricorn', 'Aquarius', 'Pisces',
];
const zodiacGlyphs = ['♈', '♉', '♊', '♋', '♌', '♍', '♎', '♏', '♐', '♑', '♒', '♓'];

int signOf(double lon) => (_norm(lon) ~/ 30) % 12;

/// "12°34′ Gemini".
String formatLongitude(double lon) {
  final l = _norm(lon);
  final inSign = l % 30;
  var d = inSign.floor();
  var m = ((inSign - d) * 60).round();
  if (m == 60) {
    d += 1;
    m = 0;
  }
  return '$d°${m.toString().padLeft(2, '0')}′ ${zodiacSigns[signOf(l)]}';
}

double _norm(double x) => ((x % 360) + 360) % 360;
double _rad(double d) => d * math.pi / 180;
double _deg(double r) => r * 180 / math.pi;

class _Series {
  _Series(this.start, this.step, this.values);
  final double start;
  final double step;
  final Int32List values;
  double get end => start + step * (values.length - 1);
}

/// The position tables (assets/natal/positions.bin).
class NatalTables {
  NatalTables._(this._series);
  final Map<NatalBody, _Series> _series;

  static NatalTables parse(ByteData data) {
    if (String.fromCharCodes([for (var i = 0; i < 4; i++) data.getUint8(i)]) != 'NTL1') {
      throw const FormatException('Not a natal table file');
    }
    final count = data.getInt32(4, Endian.little);
    var o = 8;
    final out = <NatalBody, _Series>{};
    for (var k = 0; k < count; k++) {
      final name = String.fromCharCodes([
        for (var i = 0; i < 8; i++)
          if (data.getUint8(o + i) != 0) data.getUint8(o + i),
      ]);
      o += 8;
      final start = data.getFloat64(o, Endian.little);
      final step = data.getFloat64(o + 8, Endian.little);
      final n = data.getInt32(o + 16, Endian.little);
      o += 20;
      final vals = Int32List(n);
      for (var i = 0; i < n; i++) {
        vals[i] = data.getInt32(o + i * 4, Endian.little);
      }
      o += n * 4;
      final body = NatalBody.values.where((b) => b.name == name);
      if (body.isNotEmpty) out[body.first] = _Series(start, step, vals);
    }
    return NatalTables._(out);
  }

  /// First and last Julian Day (TT) the tables cover.
  (double, double) get range {
    final s = _series[NatalBody.sun]!;
    return (s.start, s.end);
  }

  bool covers(double jdTT) {
    final (a, b) = range;
    return jdTT >= a + 2 && jdTT <= b - 2;
  }

  /// Apparent tropical longitude of [b] at Julian Day [jdTT] (Terrestrial Time).
  double longitude(NatalBody b, double jdTT) {
    final s = _series[b]!;
    final x = (jdTT - s.start) / s.step;
    var i = x.floor() - 1;
    i = i.clamp(0, s.values.length - 4);
    final pts = <double>[for (var k = 0; k < 4; k++) s.values[i + k] / 1e6];
    for (var k = 1; k < 4; k++) {
      var d = pts[k] - pts[k - 1];
      d = ((d + 180) % 360 + 360) % 360 - 180;
      pts[k] = pts[k - 1] + d;
    }
    final t = x - i;
    var est = 0.0;
    for (var k = 0; k < 4; k++) {
      var l = 1.0;
      for (var j = 0; j < 4; j++) {
        if (j != k) l *= (t - j) / (k - j);
      }
      est += l * pts[k];
    }
    return _norm(est);
  }

  /// Degrees a day (negative = retrograde).
  double speed(NatalBody b, double jdTT) {
    final d = longitude(b, jdTT + 0.5) - longitude(b, jdTT - 0.5);
    return ((d + 180) % 360 + 360) % 360 - 180;
  }
}

/// Julian Day of a UTC instant.
double julianDayUtc(DateTime utc) {
  final u = utc.toUtc();
  return u.millisecondsSinceEpoch / 86400000.0 + 2440587.5;
}

/// ΔT = TT - UT in seconds (Espenak and Meeus polynomials, NASA eclipse site).
double deltaTForYear(double year) {
  final y = year;
  if (y < 1900) {
    final t = y - 1860;
    return 7.62 + 0.5737 * t - 0.251754 * t * t + 0.01680668 * t * t * t - 0.0004473624 * math.pow(t, 4) + math.pow(t, 5) / 233174;
  }
  if (y < 1920) {
    final t = y - 1900;
    return -2.79 + 1.494119 * t - 0.0598939 * t * t + 0.0061966 * t * t * t - 0.000197 * math.pow(t, 4);
  }
  if (y < 1941) {
    final t = y - 1920;
    return 21.20 + 0.84493 * t - 0.076100 * t * t + 0.0020936 * t * t * t;
  }
  if (y < 1961) {
    final t = y - 1950;
    return 29.07 + 0.407 * t - t * t / 233 + t * t * t / 2547;
  }
  if (y < 1986) {
    final t = y - 1975;
    return 45.45 + 1.067 * t - t * t / 260 - t * t * t / 718;
  }
  if (y < 2005) {
    final t = y - 2000;
    return 63.86 + 0.3345 * t - 0.060374 * t * t + 0.0017275 * t * t * t + 0.000651814 * math.pow(t, 4) + 0.00002373599 * math.pow(t, 5);
  }
  if (y < 2050) {
    final t = y - 2000;
    return 62.92 + 0.32217 * t + 0.005589 * t * t;
  }
  return -20 + 32 * math.pow((y - 1820) / 100, 2) - 0.5628 * (2150 - y);
}

/// Greenwich mean sidereal time in degrees (Meeus 12.4).
double gmstDegrees(double jdUT) {
  final t = (jdUT - 2451545.0) / 36525;
  return _norm(280.46061837 + 360.98564736629 * (jdUT - 2451545.0) + 0.000387933 * t * t - t * t * t / 38710000);
}

double meanObliquity(double jdTT) {
  final t = (jdTT - 2451545.0) / 36525;
  return 23.43929111 - (46.8150 * t + 0.00059 * t * t - 0.001813 * t * t * t) / 3600;
}

/// Mean lunar North Node (Meeus 22).
double meanNode(double jdTT) {
  final t = (jdTT - 2451545.0) / 36525;
  return _norm(125.04452 - 1934.136261 * t + 0.0020708 * t * t + t * t * t / 450000);
}

/// Ecliptic longitude on the meridian (MC) for local sidereal time [ramc].
double midheaven(double ramc, double eps) =>
    _norm(_deg(math.atan2(math.sin(_rad(ramc)), math.cos(_rad(ramc)) * math.cos(_rad(eps)))));

/// Ascendant (Meeus 14.2 rearranged).
double ascendant(double ramc, double eps, double lat) {
  final r = _rad(ramc), e = _rad(eps), f = _rad(lat);
  final y = math.cos(r);
  final x = -(math.sin(e) * math.tan(f) + math.cos(e) * math.sin(r));
  return _norm(_deg(math.atan2(y, x)));
}

/// Placidus house cusps 1-12 (index 0 = 1st house). Above about 66° latitude,
/// where Placidus breaks down, equal houses from the Ascendant are used.
List<double> placidusCusps(double ramc, double eps, double lat) {
  final asc = ascendant(ramc, eps, lat);
  final mc = midheaven(ramc, eps);
  if (lat.abs() > 66) return [for (var i = 0; i < 12; i++) _norm(asc + 30 * i)];
  final e = _rad(eps), f = _rad(lat);

  double cusp(double frac, {required bool above}) {
    // Start from equal division, then iterate on the cusp's own semi-arc.
    var ra = above ? ramc + frac * 90 : ramc + 180 - frac * 90;
    var lon = 0.0;
    for (var k = 0; k < 50; k++) {
      lon = _norm(_deg(math.atan2(math.sin(_rad(ra)), math.cos(_rad(ra)) * math.cos(e))));
      final dec = math.asin(math.sin(e) * math.sin(_rad(lon)));
      final x = (math.tan(f) * math.tan(dec)).clamp(-1.0, 1.0);
      final ad = _deg(math.asin(x));
      final next = above ? ramc + frac * (90 + ad) : ramc + 180 - frac * (90 - ad);
      if ((next - ra).abs() < 1e-7) break;
      ra = next;
    }
    return lon;
  }

  final c11 = cusp(1 / 3, above: true);
  final c12 = cusp(2 / 3, above: true);
  final c2 = cusp(2 / 3, above: false);
  final c3 = cusp(1 / 3, above: false);
  return [
    asc, c2, c3, _norm(mc + 180), _norm(c11 + 180), _norm(c12 + 180),
    _norm(asc + 180), _norm(c2 + 180), _norm(c3 + 180), mc, c11, c12,
  ];
}

/// Which house (1-12) a longitude falls in.
int houseOf(double lon, List<double> cusps) {
  for (var i = 0; i < 12; i++) {
    final a = cusps[i], b = cusps[(i + 1) % 12];
    final span = _norm(b - a);
    if (_norm(lon - a) < span) return i + 1;
  }
  return 1;
}

enum AspectKind {
  conjunction('Conjunction', 0, 8),
  sextile('Sextile', 60, 5),
  square('Square', 90, 7),
  trine('Trine', 120, 7),
  opposition('Opposition', 180, 8);

  const AspectKind(this.label, this.angle, this.orb);
  final String label;
  final double angle;
  final double orb;
}

class NatalAspect {
  const NatalAspect(this.a, this.b, this.kind, this.orb);
  final NatalBody a;
  final NatalBody b;
  final AspectKind kind;
  final double orb;
}

class NatalPlacement {
  const NatalPlacement(this.body, this.longitude, this.retrograde, this.house);
  final NatalBody body;
  final double longitude;
  final bool retrograde;

  /// Null when the birth time or place is unknown (no houses).
  final int? house;
  int get sign => signOf(longitude);
}

class NatalChart {
  const NatalChart({
    required this.placements,
    required this.aspects,
    required this.timeKnown,
    this.ascendant,
    this.midheaven,
    this.cusps,
    required this.northNode,
    required this.jdTT,
  });
  final List<NatalPlacement> placements;
  final List<NatalAspect> aspects;
  final bool timeKnown;

  /// Null without a birth time and place.
  final double? ascendant;
  final double? midheaven;
  final List<double>? cusps;
  final double northNode;
  final double jdTT;

  NatalPlacement of(NatalBody b) => placements.firstWhere((p) => p.body == b);
}

/// Works out a chart for a UTC birth instant. With [timeKnown] false the time
/// should be noon local; houses, Ascendant and MC are then left out, and the
/// caller should say the Moon's sign may differ if [moonMayChangeSign].
NatalChart computeNatal({
  required NatalTables tables,
  required DateTime birthUtc,
  required bool timeKnown,
  double? latitude,
  double? longitude,
}) {
  final jdUT = julianDayUtc(birthUtc);
  final yearFrac = birthUtc.year + (birthUtc.month - 0.5) / 12;
  final jdTT = jdUT + deltaTForYear(yearFrac) / 86400;
  if (!tables.covers(jdTT)) {
    throw RangeError('Natal positions cover 1900 to 2050 only.');
  }
  List<double>? cusps;
  double? asc, mc;
  final withHouses = timeKnown && latitude != null && longitude != null;
  if (withHouses) {
    final eps = meanObliquity(jdTT);
    final ramc = _norm(gmstDegrees(jdUT) + longitude);
    cusps = placidusCusps(ramc, eps, latitude);
    asc = cusps[0];
    mc = cusps[9];
  }
  final placements = <NatalPlacement>[
    for (final b in NatalBody.values)
      NatalPlacement(
        b,
        tables.longitude(b, jdTT),
        b != NatalBody.sun && b != NatalBody.moon && tables.speed(b, jdTT) < 0,
        cusps == null ? null : houseOf(tables.longitude(b, jdTT), cusps),
      ),
  ];
  final aspects = <NatalAspect>[];
  for (var i = 0; i < placements.length; i++) {
    for (var j = i + 1; j < placements.length; j++) {
      // Without a birth time the Moon can move up to ~7 degrees either way.
      if (!timeKnown && (placements[i].body == NatalBody.moon || placements[j].body == NatalBody.moon)) continue;
      final sep = _norm(placements[i].longitude - placements[j].longitude);
      final d = sep > 180 ? 360 - sep : sep;
      for (final k in AspectKind.values) {
        final orb = (d - k.angle).abs();
        if (orb <= k.orb) {
          aspects.add(NatalAspect(placements[i].body, placements[j].body, k, orb));
          break;
        }
      }
    }
  }
  aspects.sort((a, b) => a.orb.compareTo(b.orb));
  return NatalChart(
    placements: placements,
    aspects: aspects,
    timeKnown: timeKnown,
    ascendant: asc,
    midheaven: mc,
    cusps: cusps,
    northNode: meanNode(jdTT),
    jdTT: jdTT,
  );
}

/// True when the Moon changes sign during the local calendar day of [birthUtc]
/// (only matters when the birth time is unknown).
bool moonMayChangeSign(NatalTables t, DateTime localMidnightUtc) {
  final a = julianDayUtc(localMidnightUtc);
  return signOf(t.longitude(NatalBody.moon, a)) != signOf(t.longitude(NatalBody.moon, a + 1));
}
