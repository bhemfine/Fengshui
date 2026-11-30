"""Build-time city list for natal chart birthplaces.

Data: GeoNames (https://www.geonames.org), licensed CC BY 4.0, via the
`geonamescache` package (MIT). Kept: every place in Singapore, Malaysia
and Brunei in the list (population 15,000+), and cities of 100,000+
elsewhere. Fields: name, country, admin area, latitude, longitude, IANA
time zone (the app works out the historical UTC offset for the birth date).

Run: python -I tools/cities.py flutter_app/assets/natal/cities.json
"""
import json
import sys

import geonamescache

gc = geonamescache.GeonamesCache()
countries = {c['iso']: c['name'] for c in gc.get_countries().values()}
local = {'SG', 'MY', 'BN'}
rows = []
for c in gc.get_cities().values():
    cc = c['countrycode']
    if cc in local or c['population'] >= 100000:
        rows.append([c['name'], countries.get(cc, cc), round(c['latitude'], 4), round(c['longitude'], 4), c['timezone'], c['population']])
rows.sort(key=lambda r: (-r[5]))
out = {
    'source': 'GeoNames (geonames.org), CC BY 4.0, via geonamescache',
    'fields': ['name', 'country', 'lat', 'lon', 'tz'],
    'cities': [r[:5] for r in rows],
}
json.dump(out, open(sys.argv[1], 'w'), ensure_ascii=False, separators=(',', ':'))
print(len(rows), file=sys.stderr)
