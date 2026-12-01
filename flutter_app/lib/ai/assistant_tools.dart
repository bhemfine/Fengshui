import 'package:inkstone_engine/inkstone_engine.dart' as eng;

import '../data/current_home.dart';
import '../data/household.dart';
import '../data/natal_data.dart';
import '../data/tarot_reading.dart';
import '../data/your_year.dart';
import 'ai_client.dart';
import 'assistant_engine.dart';

/// Something the assistant proposes to change in the app. Nothing happens
/// until the user taps "Do it" under the answer.
class AssistantAction {
  const AssistantAction({required this.kind, required this.title, required this.detail, required this.args});

  /// 'add_family_member', 'daily_reminder' or 'open_screen'.
  final String kind;
  final String title;
  final String detail;
  final Map<String, Object?> args;
}

/// What the tools did during one answer.
class ToolRun {
  final List<String> sources = [];
  final List<String> readings = [];
  final List<AssistantAction> actions = [];
  final List<String> steps = [];
  final List<(TarotDrawn, String)> cards = [];

  void source(String s) {
    if (!sources.contains(s)) sources.add(s);
  }
}

const _person = {'type': 'string', 'description': 'A first name or nickname from the household (default: the user).'};
const _date = {'type': 'string', 'description': 'Date as YYYY-MM-DD.'};

/// Screens the assistant can offer to open.
const assistantScreens = {
  'good_dates': 'Find a good date',
  'read_my_home': 'Read my home',
  'bazi': 'Your BaZi',
  'your_year': 'Your year',
  'family': 'Family',
  'backup': 'Backup',
  'home': 'Home',
  'tarot': 'Tarot',
  'month': 'This month',
  'masters_waitlist': 'Talk to a master',
};

/// The app's functions, offered to the model. Look-ups run at once; the
/// `propose_` ones only suggest a change for the user to confirm.
const assistantTools = <AiTool>[
  AiTool(
    name: 'get_family',
    description: 'The people in the household: name, role, Kua number and group, zodiac sign and Day Master element.',
    parameters: {'type': 'object', 'properties': {}},
  ),
  AiTool(
    name: 'get_almanac',
    description: 'Tong Shu almanac for one day or up to 14 days from a date: day pillar, Day Officer, good for, avoid, clash animal, good hours, and each person\'s day score.',
    parameters: {
      'type': 'object',
      'properties': {
        'date': _date,
        'days': {'type': 'integer', 'minimum': 1, 'maximum': 14, 'description': 'How many days from date (default 1).'},
        'people': {'type': 'array', 'items': _person, 'description': 'Whose day scores to include (default: the user).'},
      },
      'required': ['date'],
    },
  ),
  AiTool(
    name: 'find_good_dates',
    description: 'Best days in a date range for an activity, for the people taking part: the Day Officer must favour it, no clash with anyone, ranked by day score.',
    parameters: {
      'type': 'object',
      'properties': {
        'activity': {'type': 'string', 'enum': eng.dateActivities},
        'from': _date,
        'to': _date,
        'people': {'type': 'array', 'items': _person},
        'weekends_only': {'type': 'boolean'},
      },
      'required': ['activity', 'from', 'to'],
    },
  ),
  AiTool(
    name: 'get_bazi',
    description: 'A person\'s Four Pillars: pillars, Day Master, strength, favourable elements, element count, and the app\'s plain-English reading including the current ten-year luck phase.',
    parameters: {'type': 'object', 'properties': {'person': _person}},
  ),
  AiTool(
    name: 'get_natal_chart',
    description: 'A person\'s Western natal chart (tropical, Placidus): Sun, Moon, rising sign, planets by sign and house, closest aspects, with the app\'s plain-English texts. Says when the birth time or place is missing.',
    parameters: {'type': 'object', 'properties': {'person': _person}},
  ),
  AiTool(
    name: 'get_your_year',
    description: 'A person\'s year forecast from the app (zodiac, Tai Sui, overview, career, money, love, health, do and avoid, lucky lists, afflicted sectors). Years run from Li Chun.',
    parameters: {
      'type': 'object',
      'properties': {'person': _person, 'year': {'type': 'integer', 'minimum': 1950, 'maximum': 2100}},
      'required': ['year'],
    },
  ),
  AiTool(
    name: 'get_home',
    description: 'The user\'s current home (facing, period, Flying Stars per sector, placement tips, facing fit for the household) and their saved house readings.',
    parameters: {'type': 'object', 'properties': {'year': {'type': 'integer', 'description': 'Year for placement tips (default this year).'}}},
  ),
  AiTool(
    name: 'check_home_facing',
    description: 'Check any home: facing bearing in degrees and completion year give the period, the facing direction, Flying Stars and how the facing suits each person.',
    parameters: {
      'type': 'object',
      'properties': {
        'degrees': {'type': 'number', 'minimum': 0, 'maximum': 359.9},
        'completion_year': {'type': 'integer', 'minimum': 1900, 'maximum': 2100},
        'people': {'type': 'array', 'items': _person},
      },
      'required': ['degrees', 'completion_year'],
    },
  ),
  AiTool(
    name: 'compare_people',
    description: 'Compatibility of two people: zodiac relation, Kua groups and the directions good for both.',
    parameters: {
      'type': 'object',
      'properties': {'person_a': _person, 'person_b': _person},
      'required': ['person_a', 'person_b'],
    },
  ),
  AiTool(
    name: 'draw_tarot',
    description: 'Draw tarot cards with the app\'s own shuffle and get the written reading. Only when the user asks for a tarot draw.',
    parameters: {
      'type': 'object',
      'properties': {'question': {'type': 'string'}, 'cards': {
          'type': 'integer',
          'enum': [1, 3, 5, 10],
          'description': '1 single card, 3 past-present-future, 5 five-card cross, 10 Celtic Cross (only when the user asks for it or a deep reading).',
        }},
      'required': ['question'],
    },
  ),
  AiTool(
    name: 'propose_add_family_member',
    description: 'Offer to add someone to the household in the app. The user confirms with a button; nothing is saved until then. Only use when the user gave the birth date.',
    parameters: {
      'type': 'object',
      'properties': {
        'name': {'type': 'string'},
        'birth_date': _date,
        'birth_time': {'type': 'string', 'description': 'HH:MM, only if the user said it.'},
        'gender': {'type': 'string', 'enum': ['female', 'male']},
        'relation': {'type': 'string', 'enum': ['parent', 'child', 'sibling', 'grandparent', 'other']},
      },
      'required': ['name', 'birth_date', 'gender', 'relation'],
    },
  ),
  AiTool(
    name: 'propose_daily_reminder',
    description: 'Offer to turn the daily card reminder on at a time, or off. The user confirms with a button.',
    parameters: {
      'type': 'object',
      'properties': {'time': {'type': 'string', 'description': 'HH:MM (24-hour), or "off".'}},
      'required': ['time'],
    },
  ),
  AiTool(
    name: 'propose_open_screen',
    description: 'Offer a button that opens a screen of the app (for example Read my home to save their home, Find a good date, or masters_waitlist when the user is unsure, anxious about a big decision, or asks for a real person).',
    parameters: {
      'type': 'object',
      'properties': {'screen': {'type': 'string', 'enum': ['good_dates', 'read_my_home', 'bazi', 'your_year', 'family', 'backup', 'home', 'tarot', 'month', 'masters_waitlist']}},
      'required': ['screen'],
    },
  ),
];

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
String _d(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

DateTime? _parseDate(Object? v) {
  final s = '${v ?? ''}'.trim();
  final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
  if (m == null) return null;
  final y = int.parse(m.group(1)!), mo = int.parse(m.group(2)!), d = int.parse(m.group(3)!);
  if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
  final r = DateTime(y, mo, d);
  return r.month == mo ? r : null;
}

/// Finds a household member by the name the model used.
KuaPerson? findPerson(String? name, List<KuaPerson> people) {
  if (people.isEmpty) return null;
  final n = (name ?? '').trim().toLowerCase();
  if (n.isEmpty || n == 'me' || n == 'user' || n == 'the user' || n == 'i') return people.first;
  for (final p in people) {
    final full = p.name.toLowerCase();
    if (full == n || shortName(p).toLowerCase() == n) return p;
  }
  for (final p in people) {
    final words = p.name.toLowerCase().split(RegExp(r'\s+'));
    if (words.contains(n) || p.name.toLowerCase().contains(n)) return p;
  }
  if (n == 'partner' || n == 'wife' || n == 'husband' || n == 'spouse') return people.length > 1 ? people[1] : null;
  return null;
}

List<KuaPerson> _peopleArg(Object? v, List<KuaPerson> people, {bool defaultAll = false}) {
  if (v is List && v.isNotEmpty) {
    final out = <KuaPerson>[];
    for (final x in v) {
      final p = findPerson('$x', people);
      if (p != null && !out.contains(p)) out.add(p);
    }
    if (out.isNotEmpty) return out;
  }
  if (people.isEmpty) return const [];
  return defaultAll ? people : [people.first];
}

String _unknown(String? name, List<KuaPerson> people) =>
    'No one called "$name" is in the household. People: ${people.map(shortName).join(', ')}. '
    'You can offer to add them with propose_add_family_member if the user gives the birth date.';

/// Runs one tool call against the phone's data and engines. Never throws:
/// problems come back as text the model can explain.
String runAssistantTool(AiToolCall call, AssistantInputs i, ToolRun run) {
  final a = call.args;
  final people = i.people;
  try {
    switch (call.name) {
      case 'get_family':
        run.source('Your profiles');
        run.steps.add('Checked the family');
        return peopleText(people);

      case 'get_almanac':
        final from = _parseDate(a['date']);
        if (from == null) return 'Give the date as YYYY-MM-DD.';
        final n = ((a['days'] as num?)?.toInt() ?? 1).clamp(1, 14);
        final who = _peopleArg(a['people'], people);
        run.source('Almanac · ${_d(from)}${n > 1 ? ' +${n - 1}' : ''}');
        run.steps.add('Read the almanac from ${_d(from)}');
        return [for (var k = 0; k < n; k++) almanacText(DateTime(from.year, from.month, from.day + k), who)].join('\n\n');

      case 'find_good_dates':
        final act = '${a['activity']}';
        if (!eng.dateActivities.contains(act)) return 'Activity must be one of ${eng.dateActivities.join(', ')}.';
        final from = _parseDate(a['from']) ?? i.now;
        var to = _parseDate(a['to']) ?? from.add(const Duration(days: 90));
        if (to.difference(from).inDays > 400) to = from.add(const Duration(days: 400));
        final who = _peopleArg(a['people'], people, defaultAll: false);
        final r = eng.findGoodDates(
          activity: act,
          from: from,
          to: to,
          people: [for (final p in who) (shortName(p), chartFor(p))],
          weekendsOnly: a['weekends_only'] == true,
          limit: 6,
        );
        run.source('Good dates · ${act.replaceAll('_', ' ')}');
        run.steps.add('Searched ${_d(from)} to ${_d(to)} for ${act.replaceAll('_', ' ')}');
        if (r.isEmpty) return 'No day from ${_d(from)} to ${_d(to)} suits $act for ${who.map(shortName).join(', ')}.';
        return [
          'Best days for $act (${who.map(shortName).join(', ')}), best first:',
          for (final c in r)
            '- ${_d(c.date)} (${['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][c.date.weekday - 1]}): score ${c.score}. '
                '${c.reasons.join('; ')}.${c.cautions.isEmpty ? '' : ' Careful: ${c.cautions.join('; ')}.'} '
                'Good hours: ${c.almanac.luckyHourBranches.map((b) => b.pinyin).join(', ')}.',
        ].join('\n');

      case 'get_bazi':
        final p = findPerson(a['person'] as String?, people);
        if (p == null) return _unknown(a['person'] as String?, people);
        run.source('BaZi · ${shortName(p)}');
        run.steps.add('Read ${shortName(p)}\'s BaZi');
        return baziText(p, texts: i.baziTexts, now: i.now);

      case 'get_natal_chart':
        final p = findPerson(a['person'] as String?, people);
        if (p == null) return _unknown(a['person'] as String?, people);
        final d = i.natal;
        if (d == null) return 'The natal tables are not loaded on this phone right now.';
        if (p.birth.year < 1900 || p.birth.year > 2050) return 'Natal charts cover births from 1900 to 2050.';
        final n = natalFor(p, d);
        run.source('Natal chart · ${shortName(p)}');
        run.steps.add('Read ${shortName(p)}\'s natal chart');
        final c = n.chart;
        return [
          'Natal chart for ${shortName(p)} (tropical zodiac, Placidus houses)'
              '${n.usedDefaultPlace ? '. Birthplace not set (Singapore clock assumed)' : ', born in ${n.place.label}'}'
              '${c.timeKnown ? '' : '. No birth time or place: no rising sign or houses; positions at noon'}'
              '${n.moonUncertain ? '. The Moon changed sign that day, so its sign is uncertain' : ''}.',
          for (final part in composeNatalReading(n, d.texts)) '- ${part.title}: ${part.text} [${part.basis}]',
          if (c.aspects.isNotEmpty) 'Closest aspects: ${c.aspects.take(6).map((x) => '${x.a.label} ${x.kind.label.toLowerCase()} ${x.b.label} (${x.orb.toStringAsFixed(1)}°)').join('; ')}.',
        ].join('\n');

      case 'get_your_year':
        final p = findPerson(a['person'] as String?, people);
        if (p == null) return _unknown(a['person'] as String?, people);
        final y = (a['year'] as num?)?.toInt() ?? currentSolarYear(i.now);
        run.source('Your Year $y · ${shortName(p)}');
        run.steps.add('Read ${shortName(p)}\'s year $y');
        return yourYearText(p, y, i.content);

      case 'get_home':
        final y = (a['year'] as num?)?.toInt() ?? currentSolarYear(i.now);
        run.source(i.home.example ? 'Sample home' : 'Your home');
        run.source('Flying Stars');
        run.steps.add('Read the home');
        return homeText(i.home, y, people, i.records);

      case 'check_home_facing':
        final deg = (a['degrees'] as num?)?.toDouble();
        final year = (a['completion_year'] as num?)?.toInt();
        if (deg == null || deg < 0 || deg >= 360 || year == null) return 'Give degrees from 0 to 359 and a completion year.';
        final period = eng.periodForCompletion(year);
        final h = CurrentHome(label: 'The home being checked', facingDegrees: deg, completionYear: year, period: period.period);
        final who = _peopleArg(a['people'], people, defaultAll: true);
        run.source('Facing check · ${deg.round()}°');
        run.steps.add('Checked a home facing ${deg.round()}°');
        return '${homeText(h, currentSolarYear(i.now), who, const [])}'
            '${period.ambiguous ? '\nThe period changes in $year; this assumes completion after Li Chun.' : ''}';

      case 'compare_people':
        final pa = findPerson(a['person_a'] as String?, people);
        final pb = findPerson(a['person_b'] as String?, people);
        if (pa == null) return _unknown(a['person_a'] as String?, people);
        if (pb == null) return _unknown(a['person_b'] as String?, people);
        run.source('Match · ${shortName(pa)} & ${shortName(pb)}');
        run.steps.add('Compared ${shortName(pa)} and ${shortName(pb)}');
        return coupleText(pa, pb);

      case 'draw_tarot':
        final t = i.tarot;
        if (t == null) return 'The tarot deck is not loaded on this phone right now.';
        final d = tarotDraw(t, '${a['question'] ?? ''}', cards: (a['cards'] as num?)?.toInt() ?? 1, rng: i.rng, now: i.now);
        run.source('Tarot draw');
        run.readings.add(d.record);
        run.cards.addAll(d.cards);
        run.steps.add('Drew tarot cards');
        return d.text;

      case 'propose_add_family_member':
        final birth = _parseDate(a['birth_date']);
        final name = '${a['name'] ?? ''}'.trim();
        if (birth == null || name.isEmpty) return 'Need a name and a birth date (YYYY-MM-DD) to offer this.';
        final time = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch('${a['birth_time'] ?? ''}');
        run.actions.add(AssistantAction(
          kind: 'add_family_member',
          title: 'Add $name to your family',
          detail: '${_d(birth)}${time == null ? '' : ', ${a['birth_time']}'} · ${a['gender']} · ${relationLabel('${a['relation']}')}',
          args: a,
        ));
        return 'Offered to the user as a button. Tell them they can tap "Do it" to add $name; nothing is saved until they do.';

      case 'propose_daily_reminder':
        final t = '${a['time'] ?? ''}'.trim().toLowerCase();
        final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(t);
        if (t != 'off' && (m == null || int.parse(m.group(1)!) > 23 || int.parse(m.group(2)!) > 59)) return 'Time must be HH:MM or "off".';
        run.actions.add(AssistantAction(
          kind: 'daily_reminder',
          title: t == 'off' ? 'Turn off the daily reminder' : 'Daily card reminder at $t',
          detail: t == 'off' ? 'No more daily notifications' : 'A notification each day at $t',
          args: {'time': t},
        ));
        return 'Offered to the user as a button; nothing changes until they tap it.';

      case 'propose_open_screen':
        final sc = '${a['screen']}';
        final label = assistantScreens[sc];
        if (label == null) return 'Unknown screen.';
        run.actions.add(AssistantAction(kind: 'open_screen', title: 'Open $label', detail: '', args: {'screen': sc}));
        return 'A button to open $label is shown under your answer.';
    }
    return 'Unknown tool ${call.name}.';
  } catch (e) {
    return 'That look-up failed on the phone. Answer without it, and say so.';
  }
}
