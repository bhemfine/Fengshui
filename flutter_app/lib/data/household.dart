import 'package:inkstone_engine/inkstone_engine.dart';

/// A person for the quick check: a saved profile or a quick entry.
/// Quick entries live only in memory for the current check.
class KuaPerson {
  const KuaPerson({
    required this.name,
    required this.birth,
    required this.gender,
    this.saved = false,
    this.example = false,
    this.timeKnown = true,
  });

  final String name;
  final DateTime birth;
  final Gender gender;
  final bool saved;
  final bool example;
  final bool timeKnown;

  KuaResult get kua => computeKua(timeKnown ? birth : DateTime(birth.year, birth.month, birth.day, 12), gender);

  /// Birth falls on or next to Li Chun day, where an unknown time matters.
  bool get nearLiChun => birth.month == 2 && birth.day >= 3 && birth.day <= 5;
}

/// Saved household profiles (example data until local profiles ship).
/// Alex Tan is the main user ("me"); Sam Lee is the partner.
final savedProfiles = <KuaPerson>[
  // Example couple supplied for testing (birth times unknown).
  KuaPerson(
      name: 'Alex Tan',
      birth: DateTime(1990, 1, 1, 12),
      gender: Gender.male,
      saved: true,
      example: true,
      timeKnown: false),
  KuaPerson(
      name: 'Sam Lee',
      birth: DateTime(1992, 1, 1, 12),
      gender: Gender.female,
      saved: true,
      example: true,
      timeKnown: false),
];

String dirs(Iterable<DirectionInfo> list) => list.map((d) => directionShort[d.direction]).join(', ');

KuaPerson profileNamed(String name) => savedProfiles.firstWhere((p) => p.name == name);

/// The main user ("me") on every screen.
KuaPerson get mainUser => savedProfiles.first;

/// The partner (person 2 in compatibility and the quick check).
KuaPerson get partner => savedProfiles[1];

String genderLabel(Gender g) => g == Gender.male ? 'Male' : 'Female';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "1 Jan 1990" (plus the time when it is known).
String birthLabel(KuaPerson p) =>
    '${p.birth.day} ${_months[p.birth.month - 1]} ${p.birth.year}${p.timeKnown ? ', ${p.birth.hour.toString().padLeft(2, '0')}:${p.birth.minute.toString().padLeft(2, '0')}' : ''}';

/// Short first name used in sentences ("Alex", "Sam").
String shortName(KuaPerson p) => switch (p.name) {
      'Alex Tan' => 'Alex',
      'Sam Lee' => 'Sam',
      _ => p.name,
    };
