"""Build-time generator for the natal chart position tables.

Reads NASA/JPL DE421 (public domain; via the `de421` PyPI package, MIT) with
`jplephem` (MIT) and writes geocentric apparent ecliptic longitudes of date
(tropical zodiac) for the Sun, Moon and planets, 1900-2050, as compact
little-endian int32 tables (microdegrees, 1e-6 deg) for the app to
interpolate. No Swiss Ephemeris code or data is used.

Run:  python -I tools/natal_tables.py flutter_app/assets/natal/positions.bin
Needs: pip install jplephem de421 numpy
"""
import math
import struct
import sys

import numpy as np
from jplephem.ephem import Ephemeris
import de421

EPH = Ephemeris(de421)
EMRAT = 81.3005690699153  # Earth/Moon mass ratio in DE421
AU_KM = 149597870.7
C_AU_PER_DAY = 173.1446326846693
J2000 = 2451545.0

START_JD = 2415020.5  # 1900-01-01 00:00 TT
END_JD = 2469807.5    # 2050-12-31 00:00 TT

# (name, ephemeris body, step in days)
BODIES = [
    ('sun', 'sun', 1.0),
    ('moon', 'moon', 0.5),
    ('mercury', 'mercury', 1.0),
    ('venus', 'venus', 1.0),
    ('mars', 'mars', 1.0),
    ('jupiter', 'jupiter', 4.0),
    ('saturn', 'saturn', 4.0),
    ('uranus', 'uranus', 4.0),
    ('neptune', 'neptune', 4.0),
    ('pluto', 'pluto', 4.0),
]


def pos(name, jd):
    return np.asarray(EPH.position(name, jd)).reshape(3)


def earth(jd):
    em = pos('earthmoon', jd)
    moon = pos('moon', jd)  # geocentric Moon
    return em - moon / (1.0 + EMRAT)


def geocentric(body, jd):
    """Geocentric position (km, ICRF/J2000 equator) with light-time correction."""
    e = earth(jd)
    if body == 'moon':
        # The moon vector is geocentric already; light-time ~1.3 s.
        return pos('moon', jd - 1.3 / 86400.0)
    t = jd
    for _ in range(3):
        g = pos(body, t) - e
        t = jd - np.linalg.norm(g) / AU_KM / C_AU_PER_DAY
    return pos(body, t) - e


def rot_x(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, s], [0, -s, c]])


def rot_y(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, -s], [0, 1, 0], [s, 0, c]])


def rot_z(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, s, 0], [-s, c, 0], [0, 0, 1]])


def precession(jd):
    """IAU 1976 precession matrix from J2000 to the mean equator of date (Meeus 21.2)."""
    T = (jd - J2000) / 36525.0
    asec = math.pi / 180.0 / 3600.0
    zeta = (2306.2181 * T + 0.30188 * T * T + 0.017998 * T ** 3) * asec
    z = (2306.2181 * T + 1.09468 * T * T + 0.018203 * T ** 3) * asec
    theta = (2004.3109 * T - 0.42665 * T * T - 0.041833 * T ** 3) * asec
    return rot_z(-z) @ rot_y(theta) @ rot_z(-zeta)


def mean_obliquity(jd):
    T = (jd - J2000) / 36525.0
    return (23.43929111 - (46.8150 * T + 0.00059 * T * T - 0.001813 * T ** 3) / 3600.0) * math.pi / 180.0


def nutation(jd):
    d = np.asarray(EPH.position('nutations', jd)).reshape(-1)
    return float(d[0]), float(d[1])  # dpsi, deps in radians


def sun_longitude_geometric(jd):
    s = geocentric('sun', jd)
    return s


def apparent_longitude(body, jd):
    g = geocentric(body, jd)
    g = precession(jd) @ g
    eps = mean_obliquity(jd)
    ecl = rot_x(eps) @ g
    lon = math.atan2(ecl[1], ecl[0])
    lat = math.atan2(ecl[2], math.hypot(ecl[0], ecl[1]))
    dpsi, _ = nutation(jd)
    lon += dpsi
    if body != 'moon':
        # Annual aberration (Meeus 23.2), using the Sun's longitude.
        s = precession(jd) @ geocentric('sun', jd)
        se = rot_x(eps) @ s
        lsun = math.atan2(se[1], se[0])
        k = 20.49552 / 3600.0 * math.pi / 180.0
        if body == 'sun':
            lon -= k
        else:
            T = (jd - J2000) / 36525.0
            e = 0.016708634 - 0.000042037 * T
            pi = (102.93735 + 1.71946 * T) * math.pi / 180.0
            lon += (-k * math.cos(lsun - lon) + e * k * math.cos(pi - lon)) / max(math.cos(lat), 1e-6)
    return math.degrees(lon) % 360.0


def main(out_path):
    header = b'NTL1'
    chunks = []
    for name, body, step in BODIES:
        n = int(round((END_JD - START_JD) / step)) + 1
        vals = [int(round(apparent_longitude(body, START_JD + i * step) * 1e6)) for i in range(n)]
        name_b = name.encode('ascii').ljust(8, b'\0')
        chunks.append(name_b + struct.pack('<ddi', START_JD, step, n) + struct.pack('<%di' % n, *vals))
        print(name, n, file=sys.stderr)
    with open(out_path, 'wb') as f:
        f.write(header + struct.pack('<i', len(chunks)))
        for c in chunks:
            f.write(c)


if __name__ == '__main__':
    if len(sys.argv) > 1 and sys.argv[1] == '--check':
        jd = 2451545.0  # 2000-01-01 12:00 TT
        for name, body, _ in BODIES:
            print(name, round(apparent_longitude(body, jd), 4))
    elif len(sys.argv) > 1 and sys.argv[1] == '--moonstep':
        # Worst error of 4-point Lagrange interpolation of the Moon at a given step.
        for step in (1.0, 0.5, 0.25):
            worst = 0.0
            base = 2460000.5
            for k in range(0, 200):
                t0 = base + k * step
                pts = [apparent_longitude('moon', t0 + (i - 1) * step) for i in range(4)]
                for i in range(1, 4):
                    pts[i] = pts[i - 1] + ((pts[i] - pts[i - 1] + 180) % 360 - 180)
                for frac in (0.25, 0.5, 0.75):
                    x = frac
                    xs = [-1, 0, 1, 2]
                    est = 0.0
                    for i in range(4):
                        li = 1.0
                        for j in range(4):
                            if j != i:
                                li *= (x - xs[j]) / (xs[i] - xs[j])
                        est += li * pts[i]
                    true = apparent_longitude('moon', t0 + frac * step)
                    err = abs(((est - true) + 180) % 360 - 180)
                    worst = max(worst, err)
            print('moon step', step, 'worst deg', round(worst, 6))
    elif len(sys.argv) > 1 and sys.argv[1] == '--fixture':
        pass  # handled below
    else:
        main(sys.argv[1])


def fixture(out_path):
    """Reference longitudes computed directly (not from the tables), for the Dart tests."""
    import json
    import random
    rnd = random.Random(42)
    rows = []
    for _ in range(80):
        jd = rnd.uniform(START_JD + 2, END_JD - 2)
        name, body, _ = rnd.choice(BODIES)
        rows.append({'jd': round(jd, 6), 'body': name, 'lon': round(apparent_longitude(body, round(jd, 6)), 6)})
    json.dump({'source': 'DE421 via jplephem, direct (tools/natal_tables.py --fixture)', 'rows': rows}, open(out_path, 'w'), indent=1)


if __name__ == '__main__' and len(sys.argv) > 2 and sys.argv[1] == '--fixture':
    fixture(sys.argv[2])
