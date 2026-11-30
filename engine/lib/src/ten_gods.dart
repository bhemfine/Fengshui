import 'models.dart';
import 'stems_branches.dart';

/// The Ten Gods (十神 Shi Shen): how another stem relates to the Day Master,
/// by element (same, produces, controls, controlled by, produced by) and by
/// polarity (same yin/yang or not).
enum TenGod {
  friend('比肩', 'Bi Jian', 'Friend'),
  robWealth('劫财', 'Jie Cai', 'Rob Wealth'),
  eatingGod('食神', 'Shi Shen', 'Eating God'),
  hurtingOfficer('伤官', 'Shang Guan', 'Hurting Officer'),
  indirectWealth('偏财', 'Pian Cai', 'Indirect Wealth'),
  directWealth('正财', 'Zheng Cai', 'Direct Wealth'),
  sevenKillings('七杀', 'Qi Sha', 'Seven Killings'),
  directOfficer('正官', 'Zheng Guan', 'Direct Officer'),
  indirectResource('偏印', 'Pian Yin', 'Indirect Resource'),
  directResource('正印', 'Zheng Yin', 'Direct Resource');

  const TenGod(this.chinese, this.pinyin, this.english);
  final String chinese;
  final String pinyin;
  final String english;
}

/// The Ten God that [other] is to [dayMaster].
TenGod tenGodOf(Stem dayMaster, Stem other) {
  final dm = dayMaster.element;
  final o = other.element;
  final same = dayMaster.isYang == other.isYang;
  if (o == dm) return same ? TenGod.friend : TenGod.robWealth;
  if (o == dm.produces) return same ? TenGod.eatingGod : TenGod.hurtingOfficer;
  if (o == dm.controls) return same ? TenGod.indirectWealth : TenGod.directWealth;
  if (o == dm.controlledBy) return same ? TenGod.sevenKillings : TenGod.directOfficer;
  return same ? TenGod.indirectResource : TenGod.directResource;
}
