import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/ai_settings.dart';
import 'package:inkstone/ai/notebook_keeper.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';

/// Me > AI assistant: pick a provider, paste a key, test it, choose a model.
/// The key is saved in the Android Keystore, never in logs or in plain prefs.
class AiSettingsScreen extends StatefulWidget {
  const AiSettingsScreen({super.key});
  @override
  State<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends State<AiSettingsScreen> {
  AiProvider _provider = AiProvider.claude;
  final _key = TextEditingController();
  final _url = TextEditingController();
  final _model = TextEditingController();
  bool _hasStoredKey = false;
  bool _showKey = false;
  bool _loading = true;
  bool _busy = false;
  String? _status;
  bool _statusOk = false;
  List<AiModelInfo> _models = const [];

  @override
  void initState() {
    super.initState();
    AutoRemember.load();
    _init();
  }

  @override
  void dispose() {
    _key.dispose();
    _url.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final s = await AiSettingsStore.instance.load();
    await _show(s?.provider ?? AiProvider.claude);
  }

  Future<void> _show(AiProvider p) async {
    final s = await AiSettingsStore.instance.read(p);
    if (!mounted) return;
    setState(() {
      _provider = p;
      _hasStoredKey = s.hasKey;
      _key.clear();
      _url.text = s.baseUrl;
      _model.text = s.model;
      _models = const [];
      _status = null;
      _loading = false;
    });
  }

  bool get _isCustom => _provider == AiProvider.custom;

  Future<AiConfig?> _config() async {
    var key = _key.text.trim();
    if (key.isEmpty) {
      final stored = await AiSettingsStore.instance.read(_provider);
      if (stored.hasKey) {
        // Resolve the saved key for this provider only.
        final saved = await AiSettingsStore.instance.resolveFor(_provider);
        key = saved ?? '';
      }
    }
    if (!_isCustom && key.isEmpty) {
      _set('Paste your ${_provider.label} API key first.', false);
      return null;
    }
    String base;
    switch (_provider) {
      case AiProvider.claude:
        base = claudeBaseUrl;
      case AiProvider.openRouter:
        base = openRouterBaseUrl;
      case AiProvider.custom:
        try {
          base = normaliseCustomBaseUrl(_url.text).toString();
        } on AiException catch (e) {
          _set(e.message, false);
          return null;
        }
    }
    return AiConfig(
      provider: _provider,
      baseUrl: base,
      model: _model.text.trim(),
      apiKey: key.isEmpty ? null : key,
    );
  }

  void _set(String text, bool ok) {
    if (!mounted) return;
    setState(() {
      _status = text;
      _statusOk = ok;
    });
  }

  Future<void> _loadModels({bool quiet = false}) async {
    final cfg = await _config();
    if (cfg == null) return;
    setState(() => _busy = true);
    try {
      final list = await aiClientFactory(cfg).listModels();
      if (!mounted) return;
      setState(() => _models = list);
      if (!quiet) {
        _set(
          list.isEmpty
              ? 'Connected, but the server listed no models. Type a model name below.'
              : 'Found ${list.length} models. Tap "Choose model".',
          list.isNotEmpty,
        );
      }
    } on AiException catch (e) {
      _set('${e.message}\nYou can still type a model name below.', false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _test() async {
    final cfg = await _config();
    if (cfg == null) return;
    setState(() {
      _busy = true;
      _status = 'Testing…';
      _statusOk = true;
    });
    try {
      final client = aiClientFactory(cfg);
      await client.verifyAccess();
      List<AiModelInfo> list = _models;
      try {
        list = await client.listModels();
      } on AiException {
        // Access works even if the list does not (keep manual entry).
      }
      if (!mounted) return;
      setState(() => _models = list);
      if (cfg.model.isEmpty) {
        _set(
          'Connected. ${list.isEmpty ? 'Type a model name below.' : '${list.length} models found; tap "Choose model".'}',
          true,
        );
      } else {
        final out = StringBuffer();
        await for (final p in client.chat(
          system: 'Reply with the single word OK.',
          messages: const [ChatTurn('user', 'Test')],
          maxTokens: 16,
        )) {
          out.write(p);
          if (out.length > 40) break;
        }
        _set('Connected. ${cfg.model} answered.', true);
      }
    } on AiException catch (e) {
      _set(e.message, false);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickModel() async {
    if (_models.isEmpty) {
      await _loadModels(quiet: true);
      if (!mounted || _models.isEmpty) return;
    }
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) =>
          _ModelSheet(models: _models, current: _model.text.trim()),
    );
    if (picked != null && mounted) setState(() => _model.text = picked);
  }

  Future<void> _save() async {
    final cfg = await _config();
    if (cfg == null) return;
    if (cfg.model.isEmpty) {
      _set('Choose or type a model first.', false);
      return;
    }
    final typedKey = _key.text.trim();
    await AiSettingsStore.instance.save(
      provider: _provider,
      baseUrl: _isCustom ? normaliseCustomBaseUrl(_url.text).toString() : null,
      model: cfg.model,
      apiKey: typedKey.isEmpty ? null : typedKey,
    );
    if (!mounted) return;
    setState(() {
      _hasStoredKey = typedKey.isNotEmpty || _hasStoredKey;
      _key.clear();
      if (_isCustom) _url.text = cfg.baseUrl;
    });
    _set('Saved. The assistant is ready.', true);
  }

  Future<void> _removeKey() async {
    await AiSettingsStore.instance.removeKey(_provider);
    if (!mounted) return;
    setState(() {
      _hasStoredKey = false;
      _key.clear();
    });
    _set('Key removed from this phone.', true);
  }

  String get _keyHint => switch (_provider) {
    AiProvider.claude => 'sk-ant-…',
    AiProvider.openRouter => 'sk-or-…',
    AiProvider.custom => 'Optional for a local server',
  };

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const InkstoneScaffold(
        title: 'AI assistant',
        showBack: true,
        fallbackRoute: '/profile',
        children: [],
      );
    }
    final http = _isCustom && isCleartext(_url.text);
    return InkstoneScaffold(
      title: 'AI assistant',
      showBack: true,
      fallbackRoute: Routes.profile,
      children: [
        Text(
          'Pick the AI that powers Ask Lumen. Lumen Fate does the feng shui sums on your phone; the AI only explains them.',
          style: InkText.body(size: 15, color: AppColors.ivory2),
        ),
        InkstoneCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Provider',
                style: InkText.body(size: 15, color: AppColors.ivory2),
              ),
              const SizedBox(height: 8),
              ChoicePills<AiProvider>(
                options: [for (final p in AiProvider.values) (p, p.label)],
                selected: _provider,
                onSelected: (p) => _busy ? null : _show(p),
              ),
              const SizedBox(height: 4),
              Text(_provider.blurb, style: InkText.caption),
              if (_isCustom)
                FieldBlock(
                  label: 'Server address',
                  hint:
                      'Example: http://100.100.198.25:11434/v1 (Ollama over Tailscale)',
                  child: TextField(
                    key: const Key('ai-url'),
                    controller: _url,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    style: InkText.body(size: 15),
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: 'http://192.168.1.20:11434/v1',
                    ),
                  ),
                ),
              if (http)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'This address uses plain http, so the traffic is not encrypted. That is fine on your own Wi-Fi or Tailscale (Tailscale encrypts it). Avoid it on public Wi-Fi.',
                    key: const Key('ai-http-warning'),
                    style: InkText.body(size: 14, color: AppColors.care),
                  ),
                ),
              FieldBlock(
                label: _isCustom ? 'API key (optional)' : 'API key',
                hint: _hasStoredKey
                    ? 'A key is saved on this phone (Android Keystore). Type a new one to replace it.'
                    : (_isCustom
                          ? 'Leave empty for Ollama and LM Studio.'
                          : 'Stored encrypted on this phone only.'),
                child: TextField(
                  key: const Key('ai-key'),
                  controller: _key,
                  obscureText: !_showKey,
                  autocorrect: false,
                  enableSuggestions: false,
                  enableInteractiveSelection: true,
                  keyboardType: TextInputType.visiblePassword,
                  style: InkText.body(size: 15),
                  decoration: InputDecoration(
                    hintText: _hasStoredKey ? '•••••••• (saved)' : _keyHint,
                    suffixIcon: IconButton(
                      tooltip: _showKey ? 'Hide key' : 'Show key',
                      icon: Icon(
                        _showKey ? Icons.visibility_off : Icons.visibility,
                        color: AppColors.gold,
                      ),
                      onPressed: () => setState(() => _showKey = !_showKey),
                    ),
                  ),
                ),
              ),
              if (_hasStoredKey)
                LinkButton(
                  key: const Key('ai-remove-key'),
                  label: 'Remove key',
                  color: AppColors.care,
                  center: false,
                  onPressed: _removeKey,
                ),
              FieldBlock(
                label: 'Model',
                hint:
                    'Choose from the provider\'s list, or type the model name.',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      key: const Key('ai-model'),
                      controller: _model,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: InkText.body(size: 15),
                      decoration: InputDecoration(
                        hintText: switch (_provider) {
                          AiProvider.claude => 'claude-sonnet-…',
                          AiProvider.openRouter => 'anthropic/claude-sonnet-…',
                          AiProvider.custom => 'llama3.1:8b',
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    GhostButton(
                      key: const Key('ai-choose-model'),
                      label: _models.isEmpty
                          ? 'Load models'
                          : 'Choose model (${_models.length})',
                      icon: Icons.list,
                      onPressed: _busy ? null : _pickModel,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ButtonRow(
                first: GhostButton(
                  key: const Key('ai-test'),
                  label: _busy ? 'Working…' : 'Test connection',
                  onPressed: _busy ? null : _test,
                ),
                second: MidnightButton(
                  key: const Key('ai-save'),
                  label: 'Save',
                  onPressed: _busy ? null : _save,
                ),
              ),
              if (_status != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _status!,
                    key: const Key('ai-status'),
                    style: InkText.body(
                      size: 15,
                      color: _statusOk ? AppColors.good : AppColors.care,
                    ),
                  ),
                ),
            ],
          ),
        ),
        InkstoneCard(
          title: 'Where your messages go',
          child: Text(
            'Messages you send in Ask Lumen go straight from this phone to the provider you choose here, and nowhere else. '
            'Nothing is sent to the Lumen Fate developers. Your names and chart results are included so the answer can be personal; exact birth dates are not. '
            'The provider\'s own privacy terms apply (a server on your own network stays on your network). '
            'The notebook the assistant keeps about you stays on this phone; the parts that look relevant are sent to the same provider with each question, and a short extra request after each answer updates it. '
            'Your key stays in the phone\'s encrypted key store, and "Delete my data" on the Me screen removes it.',
            style: InkText.body(size: 14, color: AppColors.ivory2),
          ),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: AutoRemember.enabled,
          builder: (context, on, _) => SwitchListTile(
            key: const Key('ai-auto-remember'),
            contentPadding: EdgeInsets.zero,
            activeThumbColor: AppColors.gold,
            title: Text('Remember automatically', style: InkText.body(size: 16)),
            subtitle: Text('The assistant notes lasting facts from your chats in a notebook on this phone.', style: InkText.caption),
            value: on,
            onChanged: (v) => AutoRemember.set(v),
          ),
        ),
        LinkButton(
          key: const Key('ai-open-notebook'),
          label: 'What I remember',
          onPressed: () => context.go(Routes.memories),
        ),
        const SizedBox(height: 10),
        LinkButton(
          key: const Key('ai-open-assistant'),
          label: 'Open Ask Lumen',
          onPressed: () => context.go(Routes.assistant),
        ),
      ],
    );
  }
}

class _ModelSheet extends StatefulWidget {
  const _ModelSheet({required this.models, required this.current});
  final List<AiModelInfo> models;
  final String current;
  @override
  State<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<_ModelSheet> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.toLowerCase();
    final shown = [
      for (final m in widget.models)
        if (q.isEmpty ||
            m.id.toLowerCase().contains(q) ||
            (m.name ?? '').toLowerCase().contains(q))
          m,
    ];
    final h = MediaQuery.of(context).size.height;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SizedBox(
        height: h * 0.75,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: TextField(
                key: const Key('ai-model-search'),
                autofocus: false,
                style: InkText.body(size: 15),
                onChanged: (v) => setState(() => _q = v),
                decoration: const InputDecoration(
                  hintText: 'Search models',
                  prefixIcon: Icon(Icons.search, color: AppColors.gold),
                ),
              ),
            ),
            Expanded(
              child: shown.isEmpty
                  ? Center(child: Text('No match', style: InkText.small))
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (ctx, i) {
                        final m = shown[i];
                        final sel = m.id == widget.current;
                        return ListTile(
                          key: Key('model-${m.id}'),
                          title: Text(
                            m.name ?? m.id,
                            style: InkText.body(
                              size: 15,
                              weight: sel ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                          subtitle: m.name == null || m.name == m.id
                              ? null
                              : Text(m.id, style: InkText.caption),
                          trailing: sel
                              ? const Icon(Icons.check, color: AppColors.gold)
                              : null,
                          onTap: () => Navigator.of(ctx).pop(m.id),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
