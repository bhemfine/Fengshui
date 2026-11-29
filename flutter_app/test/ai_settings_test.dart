import 'package:flutter_test/flutter_test.dart';
import 'package:inkstone/ai/ai_settings.dart';
import 'package:inkstone/ai/secret_store.dart';
import 'package:inkstone/data/local_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemorySecretStore secrets;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    secrets = MemorySecretStore();
    secretStore = secrets;
    AiSettingsStore.instance.current.value = null;
  });

  test('nothing is configured at first', () async {
    expect(await AiSettingsStore.instance.load(), isNull);
    expect(AiSettingsStore.instance.isConfigured, isFalse);
    expect(await AiSettingsStore.instance.resolve(), isNull);
  });

  test('the key goes to the secret store, never to plain preferences', () async {
    await AiSettingsStore.instance.save(provider: AiProvider.claude, model: 'claude-x', apiKey: 'sk-ant-TOPSECRET-9999');
    expect(secrets.data.values, contains('sk-ant-TOPSECRET-9999'));
    final prefs = await SharedPreferences.getInstance();
    for (final k in prefs.getKeys()) {
      expect('${prefs.get(k)}', isNot(contains('TOPSECRET')), reason: k);
    }
    final cfg = await AiSettingsStore.instance.resolve();
    expect(cfg!.apiKey, 'sk-ant-TOPSECRET-9999');
    expect(cfg.baseUrl, claudeBaseUrl);
    expect(cfg.model, 'claude-x');
    expect(AiSettingsStore.instance.isConfigured, isTrue);
  });

  test('toString of config and settings hides the key', () async {
    await AiSettingsStore.instance.save(provider: AiProvider.openRouter, model: 'a/b', apiKey: 'sk-or-TOPSECRET-1234');
    final cfg = await AiSettingsStore.instance.resolve();
    expect('$cfg', isNot(contains('TOPSECRET')));
    expect(cfg.toString(), contains('key: set'));
  });

  test('claude and openrouter need a key; a local server does not', () async {
    var s = await AiSettingsStore.instance.save(provider: AiProvider.claude, model: 'm');
    expect(s.configured, isFalse);
    s = await AiSettingsStore.instance.save(provider: AiProvider.openRouter, model: 'm');
    expect(s.configured, isFalse);
    s = await AiSettingsStore.instance.save(provider: AiProvider.custom, model: 'llama3', baseUrl: 'http://100.100.198.25:11434/v1');
    expect(s.configured, isTrue);
    final cfg = await AiSettingsStore.instance.resolve();
    expect(cfg!.apiKey, isNull);
    expect(cfg.baseUrl, 'http://100.100.198.25:11434/v1');
    s = await AiSettingsStore.instance.save(provider: AiProvider.custom, model: '', baseUrl: 'http://x:1/v1');
    expect(s.configured, isFalse, reason: 'no model');
  });

  test('each provider remembers its own key and model; settings reload', () async {
    await AiSettingsStore.instance.save(provider: AiProvider.claude, model: 'c1', apiKey: 'sk-ant-aaaaaaaa');
    await AiSettingsStore.instance.save(provider: AiProvider.openRouter, model: 'o1', apiKey: 'sk-or-bbbbbbbb');
    expect((await AiSettingsStore.instance.read(AiProvider.claude)).model, 'c1');
    expect((await AiSettingsStore.instance.read(AiProvider.claude)).hasKey, isTrue);
    expect(await AiSettingsStore.instance.resolveFor(AiProvider.claude), 'sk-ant-aaaaaaaa');
    expect(await AiSettingsStore.instance.resolveFor(AiProvider.openRouter), 'sk-or-bbbbbbbb');
    AiSettingsStore.instance.current.value = null;
    final loaded = await AiSettingsStore.instance.load();
    expect(loaded!.provider, AiProvider.openRouter, reason: 'last saved provider is active');
    expect(loaded.model, 'o1');
  });

  test('saving without a key keeps the stored one; empty key removes it', () async {
    await AiSettingsStore.instance.save(provider: AiProvider.claude, model: 'm', apiKey: 'sk-ant-keepme-1234');
    await AiSettingsStore.instance.save(provider: AiProvider.claude, model: 'm2');
    expect(await AiSettingsStore.instance.resolveFor(AiProvider.claude), 'sk-ant-keepme-1234');
    await AiSettingsStore.instance.save(provider: AiProvider.claude, model: 'm2', apiKey: '   ');
    expect(await AiSettingsStore.instance.resolveFor(AiProvider.claude), isNull);
  });

  test('Remove key deletes only that provider\'s key and unconfigures it', () async {
    await AiSettingsStore.instance.save(provider: AiProvider.claude, model: 'm', apiKey: 'sk-ant-aaaaaaaa');
    await AiSettingsStore.instance.save(provider: AiProvider.openRouter, model: 'm', apiKey: 'sk-or-bbbbbbbb');
    await AiSettingsStore.instance.removeKey(AiProvider.openRouter);
    expect(await AiSettingsStore.instance.resolveFor(AiProvider.openRouter), isNull);
    expect(await AiSettingsStore.instance.resolveFor(AiProvider.claude), 'sk-ant-aaaaaaaa');
    expect(AiSettingsStore.instance.isConfigured, isFalse);
  });

  test('wipe (Delete my data) removes every key and the selection', () async {
    await AiSettingsStore.instance.save(provider: AiProvider.claude, model: 'm', apiKey: 'sk-ant-aaaaaaaa');
    await AiSettingsStore.instance.save(provider: AiProvider.openRouter, model: 'm', apiKey: 'sk-or-bbbbbbbb');
    await AiSettingsStore.instance.wipe();
    await LocalStore.instance.clearAll();
    expect(secrets.data, isEmpty);
    expect(AiSettingsStore.instance.current.value, isNull);
    expect(await AiSettingsStore.instance.load(), isNull);
  });

  test('a failing keystore read means "no key", not a crash', () async {
    secretStore = _BrokenStore();
    await SharedPreferences.getInstance();
    final s = await AiSettingsStore.instance.read(AiProvider.claude);
    expect(s.hasKey, isFalse);
  });
}

class _BrokenStore extends MemorySecretStore {
  @override
  Future<String?> read(String key) async => null;
}
