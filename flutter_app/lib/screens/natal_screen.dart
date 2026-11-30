import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkstone_engine/inkstone_engine.dart' as eng;

import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/natal_data.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/person_sheet.dart';
import 'package:inkstone/widgets/widgets.dart';

/// Western natal chart (tropical zodiac, Placidus houses), worked out on the
/// phone from NASA/JPL DE421 tables. For anyone in the family.
class NatalScreen extends StatefulWidget {
  const NatalScreen({super.key});

  @override
  State<NatalScreen> createState() => _NatalScreenState();
}

class _NatalScreenState extends State<NatalScreen> {
  int _who = 0;
  bool _full = false;

  Future<void> _pickPlace(int index, NatalData d) async {
    final place = await showModalBottomSheet<BirthPlace>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.ink2,
      builder: (_) => _PlacePicker(data: d),
    );
    if (place == null) return;
    await replaceHouseholdMember(index, household.value[index].copyWith(birthPlace: place));
  }

  Future<void> _editTime(int index) async {
    if (index == 0) {
      await context.push(Routes.birth);
      return;
    }
    final p = household.value[index];
    final edited = await showPersonSheet(context, initial: p, title: 'Edit ${shortName(p)}', fixedRelation: index == 1 ? 'partner' : null);
    if (edited == null) return;
    await replaceHouseholdMember(index, edited.copyWith(birthPlace: p.birthPlace, relation: p.relation));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<KuaPerson>>(
    valueListenable: household,
    builder: (context, people, _) => FutureBuilder<NatalData>(
      future: NatalData.load(),
      builder: (context, snap) {
        if (_who >= people.length) _who = 0;
        final d = snap.data;
        final person = people.isEmpty ? mainUser : people[_who];
        return InkstoneScaffold(
          title: 'Natal chart',
          showBack: true,
          fallbackRoute: Routes.readings,
          example: person.example,
          children: [
            if (people.length > 1)
              ChoicePills<int>(
                options: [for (final (i, p) in people.indexed) (i, shortName(p))],
                selected: _who,
                onSelected: (i) => setState(() {
                  _who = i;
                  _full = false;
                }),
              ),
            if (snap.hasError)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text('The chart tables could not be read on this phone.', style: InkText.body(color: AppColors.care)),
              )
            else if (d == null)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator(color: AppColors.gold2)))
            else
              ..._chart(person, d),
          ],
        );
      },
    ),
  );

  List<Widget> _chart(KuaPerson person, NatalData d) {
    if (person.birth.year < 1900 || person.birth.year > 2050) {
      return [Padding(padding: const EdgeInsets.only(top: 12), child: Text('Natal charts cover births from 1900 to 2050.', style: InkText.body()))];
    }
    final n = natalFor(person, d);
    final c = n.chart;
    final summary = composeNatalSummary(n, d.texts);
    final full = composeNatalFull(n, d.texts);
    return [
      InkstoneCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${birthLabel(person)} · ${n.usedDefaultPlace ? 'birthplace not set' : n.place.label}', style: InkText.body(weight: FontWeight.w600)),
            if (!c.timeKnown)
              Text(
                person.timeKnown
                    ? 'Add the birthplace for the rising sign and houses.'
                    : 'Without a birth time${n.usedDefaultPlace ? ' and place' : ''} there is no rising sign or houses, and planets are shown for noon.',
                style: InkText.body(size: 14, color: AppColors.care),
              ),
            ButtonRow(
              first: GhostButton(
                key: const Key('natal-place'),
                label: n.usedDefaultPlace ? 'Set birthplace' : 'Change place',
                icon: Icons.place_outlined,
                onPressed: () => _pickPlace(_who, d),
              ),
              second: GhostButton(
                key: const Key('natal-time'),
                label: person.timeKnown ? 'Change time' : 'Add birth time',
                icon: Icons.schedule,
                onPressed: () => _editTime(_who),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 8),
      Semantics(
        label: 'Chart wheel. ${[for (final p in c.placements) '${p.body.label} in ${eng.zodiacSigns[p.sign]}'].join(', ')}'
            '${c.ascendant == null ? '' : '. Rising ${eng.zodiacSigns[eng.signOf(c.ascendant!)]}'}',
        child: AspectRatio(aspectRatio: 1, child: CustomPaint(painter: _WheelPainter(c))),
      ),
      const SizedBox(height: 4),
      Row(
        children: [
          Expanded(
            child: ChoicePills<bool>(
              options: const [(false, 'Summary'), (true, 'Full details')],
              selected: _full,
              onSelected: (v) => setState(() => _full = v),
            ),
          ),
        ],
      ),
      if (!_full) ..._summary(summary) else ..._fullDetails(full, c),
      const SizedBox(height: 8),
      Text(
        'Tropical zodiac, Placidus houses. Positions from NASA/JPL DE421, worked out on this phone. '
        'Birthplaces from GeoNames (CC BY 4.0). For reflection and entertainment.',
        style: InkText.caption,
      ),
    ];
  }

  List<Widget> _summary(NatalSummary s) => [
    InkstoneCard(
      key: const Key('natal-reading'),
      title: 'Your big three',
      source: SourceBadge.calculated,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final p in s.bigThree)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(p.title, style: InkText.body(size: 18, weight: FontWeight.w600, color: AppColors.gold2)),
                  Text(p.text, style: InkText.body(size: 17, height: 1.5)),
                ],
              ),
            ),
          if (s.bigThree.length < 3)
            Text('Add a birth time and place to see your rising sign.', style: InkText.small),
        ],
      ),
    ),
    InkstoneCard(
      key: const Key('natal-summary-balance'),
      title: 'Your style',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (s.balance.isNotEmpty) Text(s.balance, style: InkText.body(size: 16, height: 1.5)),
          if (s.mode.isNotEmpty) ...[const SizedBox(height: 6), Text(s.mode, style: InkText.body(size: 16, height: 1.5))],
        ],
      ),
    ),
    if (s.aspects.isNotEmpty)
      InkstoneCard(
        title: 'Strongest links',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final a in s.aspects) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• $a', style: InkText.body(size: 16)))],
        ),
      ),
    LinkButton(key: const Key('natal-to-full'), label: 'See the full details', center: false, onPressed: () => setState(() => _full = true)),
  ];

  List<Widget> _fullDetails(List<NatalSection> sections, eng.NatalChart c) => [
    for (final sec in sections)
      InkstoneCard(
        key: Key('natal-full-${sec.heading}'),
        title: sec.heading,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (sec.intro != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(sec.intro!, style: InkText.small)),
            for (final (i, p) in sec.parts.indexed)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(border: i == 0 ? null : const Border(top: BorderSide(color: AppColors.hairline))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.title, style: InkText.body(weight: FontWeight.w600, color: AppColors.gold2)),
                    Text(p.text, style: InkText.body(height: 1.5)),
                    if (p.basis.isNotEmpty) Text(p.basis, style: InkText.caption),
                  ],
                ),
              ),
          ],
        ),
      ),
    InkstoneCard(
      title: 'Positions',
      child: Column(
        children: [
          for (final p in c.placements)
            _Row(
              '${p.body.glyph}  ${p.body.label}',
              '${eng.formatLongitude(p.longitude)}${p.retrograde ? ' R' : ''}${p.house == null ? '' : ' · house ${p.house}'}',
            ),
          if (c.ascendant != null) _Row('AC  Ascendant', eng.formatLongitude(c.ascendant!)),
          if (c.midheaven != null) _Row('MC  Midheaven', eng.formatLongitude(c.midheaven!)),
          _Row('☊  North Node (mean)', eng.formatLongitude(c.northNode)),
        ],
      ),
    ),
  ];
}

class _Row extends StatelessWidget {
  const _Row(this.a, this.b);
  final String a;
  final String b;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(a, style: InkText.body(size: 15))),
        Flexible(child: Text(b, textAlign: TextAlign.end, style: InkText.body(size: 15, color: AppColors.gold2))),
      ],
    ),
  );
}

class _PlacePicker extends StatefulWidget {
  const _PlacePicker({required this.data});
  final NatalData data;
  @override
  State<_PlacePicker> createState() => _PlacePickerState();
}

class _PlacePickerState extends State<_PlacePicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final hits = widget.data.search(_q);
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 12 + MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Where were they born?', style: InkText.h2),
            Text('The nearest big town is fine.', style: InkText.small),
            const SizedBox(height: 10),
            TextField(
              key: const Key('natal-place-search'),
              autofocus: true,
              style: InkText.body(size: 15),
              decoration: const InputDecoration(labelText: 'Town or city', prefixIcon: Icon(Icons.search, color: AppColors.gold2)),
              onChanged: (v) => setState(() => _q = v),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: hits.isEmpty
                  ? Text('No match. Try the nearest big town.', style: InkText.body())
                  : ListView.builder(
                      itemCount: hits.length,
                      itemBuilder: (context, i) => ListTile(
                        key: Key('natal-city-$i'),
                        title: Text(hits[i].name, style: InkText.body()),
                        subtitle: Text(hits[i].country, style: InkText.small),
                        onTap: () => Navigator.of(context).pop(hits[i]),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The chart wheel: signs on the outer ring, houses inside, planets placed by longitude.
/// The Ascendant (or 0° Aries without one) sits at the left, as on paper charts.
class _WheelPainter extends CustomPainter {
  _WheelPainter(this.c);
  final eng.NatalChart c;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.shortestSide / 2;
    final o = Offset(size.width / 2, size.height / 2);
    final left = c.ascendant ?? 0;
    Offset at(double lon, double radius) {
      // The Ascendant at the left; the zodiac runs counter-clockwise on screen
      // (down from the Ascendant), so the Midheaven ends up near the top.
      final a = math.pi - (lon - left) * math.pi / 180;
      return o + Offset(math.cos(a) * radius, math.sin(a) * radius);
    }

    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..color = AppColors.gold.withValues(alpha: 0.7)
      ..strokeWidth = 1.2;
    final faint = Paint()
      ..style = PaintingStyle.stroke
      ..color = AppColors.gold.withValues(alpha: 0.3)
      ..strokeWidth = 1;
    canvas.drawCircle(o, r * 0.98, ring);
    canvas.drawCircle(o, r * 0.82, ring);
    canvas.drawCircle(o, r * 0.42, faint);
    for (var i = 0; i < 12; i++) {
      canvas.drawLine(at(i * 30.0, r * 0.82), at(i * 30.0, r * 0.98), faint);
      _text(canvas, eng.zodiacSigns[i].substring(0, 3), at(i * 30.0 + 15, r * 0.9), 11, AppColors.gold2);
    }
    final cusps = c.cusps;
    if (cusps != null) {
      for (var i = 0; i < 12; i++) {
        final strong = i == 0 || i == 3 || i == 6 || i == 9;
        canvas.drawLine(at(cusps[i], r * 0.42), at(cusps[i], r * 0.82), strong ? ring : faint);
        final mid = cusps[i] + (((cusps[(i + 1) % 12] - cusps[i]) % 360 + 360) % 360) / 2;
        _text(canvas, '${i + 1}', at(mid, r * 0.47), 10, AppColors.ivory2);
      }
      _text(canvas, 'AC', at(cusps[0], r * 0.36), 11, AppColors.goldHi);
      _text(canvas, 'MC', at(cusps[9], r * 0.36), 11, AppColors.goldHi);
    }
    // Planets: spread out ones that would overlap.
    final ps = [...c.placements]..sort((a, b) => a.longitude.compareTo(b.longitude));
    var last = -999.0;
    var lane = 0;
    for (final p in ps) {
      lane = (p.longitude - last) < 8 ? (lane + 1) % 3 : 0;
      last = p.longitude;
      final rad = r * (0.72 - lane * 0.09);
      canvas.drawLine(at(p.longitude, r * 0.80), at(p.longitude, r * 0.82), ring);
      _text(canvas, p.body.label.substring(0, 2), at(p.longitude, rad), 12, AppColors.ivory);
    }
  }

  void _text(Canvas canvas, String s, Offset at, double size, Color color) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: InkText.body(size: size, color: color, weight: FontWeight.w600, height: 1)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, at - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(_WheelPainter old) => old.c != c;
}
