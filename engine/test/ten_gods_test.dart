import 'package:inkstone_engine/inkstone_engine.dart';
import 'package:test/test.dart';

void main() {
  Stem s(String p) => stems.firstWhere((x) => x.pinyin == p);

  test('classic Ten God relations for a Jia (yang wood) Day Master', () {
    final jia = s('Jia');
    expect(tenGodOf(jia, s('Jia')), TenGod.friend);
    expect(tenGodOf(jia, s('Yi')), TenGod.robWealth);
    expect(tenGodOf(jia, s('Bing')), TenGod.eatingGod);
    expect(tenGodOf(jia, s('Ding')), TenGod.hurtingOfficer);
    expect(tenGodOf(jia, s('Wu')), TenGod.indirectWealth);
    expect(tenGodOf(jia, s('Ji')), TenGod.directWealth);
    expect(tenGodOf(jia, s('Geng')), TenGod.sevenKillings);
    expect(tenGodOf(jia, s('Xin')), TenGod.directOfficer);
    expect(tenGodOf(jia, s('Ren')), TenGod.indirectResource);
    expect(tenGodOf(jia, s('Gui')), TenGod.directResource);
  });

  test('a Xin (yin metal) Day Master: Bing is Direct Officer, Ren is Hurting Officer', () {
    expect(tenGodOf(s('Xin'), s('Bing')), TenGod.directOfficer);
    expect(tenGodOf(s('Xin'), s('Ren')), TenGod.hurtingOfficer);
    expect(tenGodOf(s('Xin'), s('Ji')), TenGod.indirectResource);
  });
}
