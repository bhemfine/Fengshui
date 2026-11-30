import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/ai/secret_store.dart';
import 'package:inkstone/data/data_cipher.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('round trip; each value has its own nonce; tampering is detected', () async {
    final a = await DataCipher.encrypt('Chua Boon Eng 26 Jun 1990');
    final b = await DataCipher.encrypt('Chua Boon Eng 26 Jun 1990');
    expect(a, startsWith(DataCipher.prefix));
    expect(a, isNot(b));
    expect(await DataCipher.decrypt(a), 'Chua Boon Eng 26 Jun 1990');
    final broken = '${a.substring(0, a.length - 4)}AAAA';
    expect(await DataCipher.decrypt(broken), isNull);
    expect(await DataCipher.decrypt('plain old value'), 'plain old value');
  });

  test('the key lives in the secure store, not with the data', () async {
    await DataCipher.encrypt('x');
    expect((secretStore as MemorySecretStore).data.keys, contains('data.key.v1'));
    // Another phone (no key) cannot read it.
    final enc = await DataCipher.encrypt('secret');
    secretStore = MemorySecretStore();
    DataCipher.reset();
    expect(await DataCipher.decrypt(enc), isNull);
  });

  test('saved birth details are encrypted; old plain values are encrypted on first read', () async {
    SharedPreferences.setMockInitialValues({householdKey: '[{"name":"Old Plain","birth":"1980-01-01T12:00:00.000","gender":"male"}]'});
    final prefs = await SharedPreferences.getInstance();
    final read = await LocalStore.instance.loadString(householdKey);
    expect(read, contains('Old Plain'));
    expect(prefs.getString(householdKey), startsWith('enc1:'), reason: 'migrated');
    await LocalStore.instance.saveString(householdKey, '[{"name":"Chua Boon Eng"}]');
    expect(prefs.getString(householdKey), isNot(contains('Boon Eng')));
    expect(await LocalStore.instance.loadString(householdKey), contains('Boon Eng'));
  });
}
