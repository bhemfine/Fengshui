import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import 'secret_store.dart';

/// Which kind of AI service the user picked.
enum AiProvider {
  claude('Claude', 'Anthropic API'),
  openRouter('OpenRouter', 'openrouter.ai'),
  custom('Local or custom', 'Ollama, LM Studio or any OpenAI-compatible server');

  const AiProvider(this.label, this.blurb);
  final String label;
  final String blurb;

  static AiProvider? byName(String? n) {
    for (final p in values) {
      if (p.name == n) return p;
    }
    return null;
  }
}

const claudeBaseUrl = 'https://api.anthropic.com';
const openRouterBaseUrl = 'https://openrouter.ai/api/v1';

/// What the user configured. The key itself is never in this object; it stays
/// in the [SecretStore] and is read only when a request is made.
class AiSettings {
  const AiSettings({
    required this.provider,
    this.baseUrl = '',
    this.model = '',
    this.hasKey = false,
  });

  final AiProvider provider;

  /// Only used by [AiProvider.custom].
  final String baseUrl;
  final String model;
  final bool hasKey;

  /// Ready to chat: a model is chosen and the provider has what it needs.
  bool get configured {
    if (model.trim().isEmpty) return false;
    return switch (provider) {
      AiProvider.claude || AiProvider.openRouter => hasKey,
      AiProvider.custom => baseUrl.trim().isNotEmpty,
    };
  }

  AiSettings copyWith({
    AiProvider? provider,
    String? baseUrl,
    String? model,
    bool? hasKey,
  }) => AiSettings(
    provider: provider ?? this.provider,
    baseUrl: baseUrl ?? this.baseUrl,
    model: model ?? this.model,
    hasKey: hasKey ?? this.hasKey,
  );
}

/// A resolved config for one request, including the key.
class AiConfig {
  const AiConfig({
    required this.provider,
    required this.baseUrl,
    required this.model,
    this.apiKey,
  });
  final AiProvider provider;
  final String baseUrl;
  final String model;
  final String? apiKey;

  @override
  String toString() => 'AiConfig(${provider.name}, $baseUrl, $model, key: ${apiKey == null ? 'none' : 'set'})';
}

const _providerKey = 'ai.provider.v1';
String _urlKey() => 'ai.custom_url.v1';
String _modelKey(AiProvider p) => 'ai.model.v1.${p.name}';
String _secretKey(AiProvider p) => 'ai.key.v1.${p.name}';

/// Non-secret settings in SharedPreferences, keys in the Keystore.
/// Each provider keeps its own key and model so switching does not lose them.
class AiSettingsStore {
  AiSettingsStore._();
  static final AiSettingsStore instance = AiSettingsStore._();

  /// Drives "hide the assistant until a provider is set up".
  final ValueNotifier<AiSettings?> current = ValueNotifier<AiSettings?>(null);

  bool get isConfigured => current.value?.configured ?? false;

  Future<AiSettings?> load() async {
    final ls = LocalStore.instance;
    final p = AiProvider.byName(await ls.loadString(_providerKey));
    if (p == null) {
      current.value = null;
      return null;
    }
    final s = await _read(p);
    current.value = s;
    return s;
  }

  /// Settings for a given provider (used by the screen when the user switches).
  Future<AiSettings> read(AiProvider p) => _read(p);

  Future<AiSettings> _read(AiProvider p) async {
    final ls = LocalStore.instance;
    return AiSettings(
      provider: p,
      baseUrl: p == AiProvider.custom ? (await ls.loadString(_urlKey()) ?? '') : '',
      model: await ls.loadString(_modelKey(p)) ?? '',
      hasKey: ((await secretStore.read(_secretKey(p))) ?? '').isNotEmpty,
    );
  }

  /// Save the choice. [apiKey] null leaves the stored key alone; '' removes it.
  Future<AiSettings> save({
    required AiProvider provider,
    String? baseUrl,
    String? model,
    String? apiKey,
  }) async {
    final ls = LocalStore.instance;
    await ls.saveString(_providerKey, provider.name);
    if (provider == AiProvider.custom && baseUrl != null) {
      await ls.saveString(_urlKey(), baseUrl.trim());
    }
    if (model != null) await ls.saveString(_modelKey(provider), model.trim());
    if (apiKey != null) {
      final k = apiKey.trim();
      if (k.isEmpty) {
        await secretStore.delete(_secretKey(provider));
      } else {
        await secretStore.write(_secretKey(provider), k);
      }
    }
    final s = await _read(provider);
    current.value = s;
    return s;
  }

  Future<void> removeKey(AiProvider p) async {
    await secretStore.delete(_secretKey(p));
    final cur = current.value;
    if (cur != null && cur.provider == p) current.value = cur.copyWith(hasKey: false);
  }

  /// The saved key for one provider (the settings screen uses it for "Test connection").
  Future<String?> resolveFor(AiProvider p) async {
    final k = await secretStore.read(_secretKey(p));
    return (k == null || k.isEmpty) ? null : k;
  }

  /// Resolve the key and URL for a request. Null if not configured.
  Future<AiConfig?> resolve() async {
    final s = current.value ?? await load();
    if (s == null || !s.configured) return null;
    final key = await secretStore.read(_secretKey(s.provider));
    return AiConfig(
      provider: s.provider,
      baseUrl: switch (s.provider) {
        AiProvider.claude => claudeBaseUrl,
        AiProvider.openRouter => openRouterBaseUrl,
        AiProvider.custom => s.baseUrl,
      },
      model: s.model,
      apiKey: (key == null || key.isEmpty) ? null : key,
    );
  }

  /// "Delete my data": every key, every setting.
  Future<void> wipe() async {
    await secretStore.deleteAll();
    for (final p in AiProvider.values) {
      await secretStore.delete(_secretKey(p));
    }
    // Prefs are cleared by LocalStore.clearAll(); drop the in-memory copy.
    current.value = null;
  }
}
