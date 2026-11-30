import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:image_picker/image_picker.dart';

import 'package:flutter/material.dart';
import 'package:inkstone/data/bazi_reading.dart';
import 'package:inkstone/data/natal_data.dart';
import 'package:inkstone/data/tarot_reading.dart';
import 'package:inkstone/widgets/tarot_reveal.dart';
import 'package:inkstone_engine/inkstone_engine.dart' show Gender;
import 'package:inkstone/data/notifications.dart';
import 'package:inkstone/ai/assistant_tools.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:inkstone/ai/ai_client.dart';
import 'package:inkstone/ai/ai_settings.dart';
import 'package:inkstone/ai/assistant_engine.dart';
import 'package:inkstone/ai/assistant_store.dart';
import 'package:inkstone/ai/notebook_keeper.dart';
import 'package:inkstone/data/content_repo.dart';
import 'package:inkstone/data/current_home.dart';
import 'package:inkstone/data/house_records.dart';
import 'package:inkstone/data/household.dart';
import 'package:inkstone/data/local_store.dart';
import 'package:inkstone/data/tarot_catalog.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';
import 'package:share_plus/share_plus.dart';

/// v2: the notice now also explains the automatic notebook, so it is shown again once.
const assistantNoticeKey = 'ai.notice_ack.v2';

const _suggestions = [
  'What does next year look like for me?',
  'Which direction should our bed face?',
  'Is today a good day to sign something?',
  'Draw a tarot card about my week',
];

class _Msg {
  _Msg({
    required this.id,
    required this.role,
    required this.body,
    this.sources = const [],
    this.reported = false,
    List<AssistantAction> actions = const [],
    this.cards = const [],
  }) : actions = List.of(actions);
  final int id;
  final String role;
  final String body;
  final List<String> sources;
  bool reported;

  /// Changes offered under this answer; removed once done or declined.
  final List<AssistantAction> actions;

  /// Tarot cards drawn for this answer (animated when it arrives).
  final List<(TarotDrawn, String)> cards;
}

/// Ask the Oracle: chat that uses the app's own engines first, then the AI the
/// user configured. History and the notebook stay on this phone.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({super.key, this.store, this.inputs});

  /// Tests inject an in-memory store and fixed inputs.
  final AssistantStore? store;
  final Future<AssistantInputs> Function()? inputs;

  /// Takes or picks one photo and returns its bytes. Tests replace it.
  static Future<Uint8List?> Function(ImageSource source) pickPhoto = _pickPhoto;

  static Future<Uint8List?> _pickPhoto(ImageSource source) async {
    final x = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1568,
      maxHeight: 1568,
      imageQuality: 85,
    );
    if (x == null) return null;
    final bytes = await x.readAsBytes();
    // Photos are not kept: remove the picker's temporary copy straight away.
    try {
      await File(x.path).delete();
    } catch (_) {}
    return bytes;
  }

  static const maxPhotos = 3;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen>
    with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final List<_Msg> _msgs = [];

  /// What was written into the notebook after each answer, by message id.
  final Map<int, String> _noted = {};
  bool _dirty = false;
  int? _chatId;
  bool _ready = false;
  bool _sending = false;
  String _stream = '';
  String _status = '';

  /// Photos for the next question, in memory only.
  final List<Uint8List> _photos = [];
  String? _error;
  String? _failedQuestion;
  String? _dbError;
  CancelToken? _cancel;
  bool _noticePending = false;

  AssistantStore get _store => widget.store ?? AssistantStore.instance;

  @override
  void initState() {
    super.initState();
    AiSettingsStore.instance.current.addListener(_onSettings);
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Going to the background is a good moment to fold this chat into the summary.
    if (state == AppLifecycleState.paused && _dirty && _chatId != null) {
      _dirty = false;
      unawaited(_digest(_store, chatId: _chatId));
    }
  }

  /// Folds a finished chat (and any earlier ones that were missed) into the
  /// notebook's summary. Never throws, never blocks chat.
  static Future<void> _digest(
    AssistantStore store, {
    int? chatId,
    int? except,
  }) async {
    try {
      if (!AutoRemember.enabled.value) return;
      // Nothing is sent for summarising until the user has accepted the notice
      // that explains it (an upgraded user sees the new wording first).
      if (await LocalStore.instance.loadBool(assistantNoticeKey) != true)
        return;
      final cfg = await AiSettingsStore.instance.resolve();
      if (cfg == null) return;
      final keeper = NotebookKeeper(store: store, client: aiClientFactory(cfg));
      if (chatId != null) await keeper.endChat(chatId);
      await keeper.digestPending(except: except ?? chatId);
    } catch (_) {}
  }

  /// After an answer: note what the user said, in the background.
  Future<void> _remember(
    int chatId,
    String question,
    AssistantReply reply,
    AiConfig cfg,
  ) async {
    if (!AutoRemember.enabled.value) return;
    _dirty = true;
    try {
      final keeper = NotebookKeeper(
        store: _store,
        client: aiClientFactory(cfg),
      );
      final change = await keeper.afterTurn(
        chatId,
        question,
        reply.text,
        readings: reply.readings,
      );
      if (!mounted || !change.changedAnything) return;
      final bits = <String>[
        ...change.added.take(2),
        if (change.added.length > 2) '+${change.added.length - 2} more',
        if (change.added.isEmpty && change.updated > 0)
          'updated ${change.updated} note${change.updated == 1 ? '' : 's'}',
      ];
      setState(() => _noted[reply.messageId] = bits.join('; '));
    } catch (_) {}
  }

  void _onSettings() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AiSettingsStore.instance.current.removeListener(_onSettings);
    if (_dirty && _chatId != null) unawaited(_digest(_store, chatId: _chatId));
    _cancel?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _boot() async {
    await AiSettingsStore.instance.load();
    if (!mounted) return;
    if (!AiSettingsStore.instance.isConfigured) {
      setState(() => _ready = true);
      return;
    }
    try {
      final id = await _store.currentChatId();
      final stored = await _store.messages(id);
      if (!mounted) return;
      setState(() {
        _chatId = id;
        _msgs
          ..clear()
          ..addAll([
            for (final m in stored)
              _Msg(
                id: m.id,
                role: m.role,
                body: m.body,
                sources: m.sources,
                reported: m.reported,
              ),
          ]);
        _ready = true;
      });
      _jump();
    } catch (_) {
      if (mounted) {
        setState(() {
          _dbError =
              'Chat history is not available on this phone, so the assistant cannot run.';
          _ready = true;
        });
      }
      return;
    }
    final acked = await LocalStore.instance.loadBool(assistantNoticeKey);
    if (acked != true && mounted) await _showNotice();
    // Earlier chats that were never summarised are folded in only after the notice.
    final id = _chatId;
    if (id != null) unawaited(_digest(_store, except: id));
  }

  Future<void> _readNotice() async {
    await _showNotice();
  }

  Future<void> _showNotice() async {
    final s = AiSettingsStore.instance.current.value;
    final where = s == null
        ? 'your AI provider'
        : '${s.provider.label} (${s.model})';
    final go = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      barrierColor: AppColors.scrim,
      builder: (ctx) => Dialog(
        backgroundColor: AppColors.panel,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppColors.gold),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Before you chat', style: InkText.h2),
              const SizedBox(height: 8),
              Text(
                'Your messages, and the names and chart results the app works out for the question, are sent to $where, the AI you set up. '
                'They are not sent to us or stored on any SG Oracle Fate server. The provider\'s own privacy terms apply. '
                'Photos you add go to $where with that question only and are not kept on this phone.\n\n'
                'The assistant also keeps a notebook about you on this phone, like the notes a writer keeps about their characters: who lives with you, your home, dates, goals and past readings. '
                'It writes the notebook by itself, using one extra request to $where after each answer and at the end of a chat. '
                'The notebook stays on your phone; the parts that look relevant are sent to $where with each question. '
                'It keeps what matters (people, homes, dates) and lets the rest fade: tarot draws after 3 days, old goals after 6 months. Only the parts that fit the question are sent. '
                'You can read, edit, pin or delete it in What I remember, and turn "Remember automatically" off in the AI settings.\n\n'
                'Answers are written by an AI. They are for guidance and entertainment, can be wrong, and are not medical, legal or financial advice. '
                'Use the flag under any answer to report it.',
                style: InkText.body(size: 15),
              ),
              const SizedBox(height: 12),
              MidnightButton(
                key: const Key('notice-continue'),
                label: 'I understand',
                onPressed: () => Navigator.of(ctx).pop(true),
              ),
              const SizedBox(height: 8),
              GhostButton(
                key: const Key('notice-back'),
                label: 'Not now',
                onPressed: () => Navigator.of(ctx).pop(false),
              ),
            ],
          ),
        ),
      ),
    );
    if (go == true) {
      await LocalStore.instance.saveBool(assistantNoticeKey, true);
      if (mounted) setState(() => _noticePending = false);
    } else if (mounted) {
      // Keep the chat locked until the notice is accepted, even if this screen is
      // kept alive in its tab and shown again later.
      setState(() => _noticePending = true);
      context.canPop() ? context.pop() : context.go(Routes.today);
    }
  }

  void _jump() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The list may not be laid out yet (route still opening, dialog on top).
      if (!mounted ||
          !_scroll.hasClients ||
          !_scroll.position.hasContentDimensions)
        return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<AssistantInputs> _defaultInputs() async {
    AppContent? content;
    try {
      content = await ContentRepo.load();
    } catch (_) {}
    TarotCatalog? tarot;
    try {
      tarot = await TarotCatalog.load();
    } catch (_) {}
    BaziTexts? bazi;
    try {
      bazi = await BaziTexts.load();
    } catch (_) {}
    NatalData? natal;
    try {
      natal = await NatalData.load();
    } catch (_) {}
    return AssistantInputs(
      people: household.value,
      home: currentHome.value,
      records: houseRecords.value,
      now: DateTime.now(),
      content: content,
      tarot: tarot,
      baziTexts: bazi,
      natal: natal,
    );
  }

  Future<void> _send({String? retry}) async {
    final photos = retry == null
        ? List<Uint8List>.of(_photos)
        : const <Uint8List>[];
    var text = (retry ?? _input.text).trim();
    if (text.isEmpty && photos.isNotEmpty)
      text = 'What do you see in this photo?';
    final chatId = _chatId;
    if (text.isEmpty || _sending || chatId == null) return;
    final cfg = await AiSettingsStore.instance.resolve();
    if (!mounted) return;
    if (cfg == null) {
      setState(() => _error = 'Set up an AI provider first.');
      return;
    }
    final cancel = CancelToken();
    setState(() {
      if (retry == null) {
        final note = photos.isEmpty
            ? ''
            : '\n[${photos.length == 1 ? 'photo' : '${photos.length} photos'} sent]';
        _msgs.add(
          _Msg(
            id: -DateTime.now().microsecondsSinceEpoch,
            role: 'user',
            body: '$text$note',
          ),
        );
        _input.clear();
        _photos.clear();
      }
      _sending = true;
      _stream = '';
      _status = '';
      _error = null;
      _failedQuestion = null;
      _cancel = cancel;
    });
    _jump();
    final session = AssistantSession(
      store: _store,
      client: aiClientFactory(cfg),
      inputs: widget.inputs ?? _defaultInputs,
      toolsKey: '${cfg.provider.name}:${cfg.model}',
    );
    try {
      final reply = await session.send(
        chatId,
        text,
        addUser: retry == null,
        cancel: cancel,
        images: [for (final b in photos) AiImage(b)],
        onPartial: (p) {
          if (!mounted) return;
          setState(() => _stream = p);
          _jump();
        },
        onStatus: (s) {
          if (mounted) setState(() => _status = s);
        },
      );
      if (!mounted) return;
      setState(() {
        _msgs.add(
          _Msg(
            id: reply.messageId,
            role: 'assistant',
            body: reply.text,
            sources: reply.sources,
            actions: reply.actions,
            cards: reply.cards,
          ),
        );
      });
      unawaited(_remember(chatId, text, reply, cfg));
    } on AiException catch (e) {
      if (!mounted) return;
      if (cancel.cancelled) {
        setState(() => _error = null);
      } else {
        setState(() {
          _error = e.message;
          _failedQuestion = text;
        });
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'Something went wrong on this phone. Try again.';
        _failedQuestion = text;
      });
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
          _stream = '';
          _status = '';
          _cancel = null;
        });
        _jump();
      }
    }
  }

  Future<void> _newChat() async {
    if (_sending) return;
    try {
      final old = _chatId;
      final id = await _store.createChat();
      if (!mounted) return;
      if (old != null && _dirty) {
        _dirty = false;
        unawaited(_digest(_store, chatId: old, except: id));
      }
      setState(() {
        _chatId = id;
        _msgs.clear();
        _noted.clear();
        _error = null;
        _failedQuestion = null;
      });
    } catch (_) {
      if (mounted) showInkSnack(context, 'Could not start a new chat.');
    }
  }

  Future<void> _report(_Msg m) async {
    var reason = 'Wrong or made-up facts';
    final note = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      barrierColor: AppColors.scrim,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => Dialog(
          backgroundColor: AppColors.panel,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: AppColors.gold),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Report this answer', style: InkText.h2),
                const SizedBox(height: 8),
                Text(
                  'What was wrong with it? The report is saved on this phone. You can also share it with the developer, which sends only this answer.',
                  style: InkText.body(size: 14),
                ),
                const SizedBox(height: 10),
                ChoicePills<String>(
                  options: const [
                    ('Wrong or made-up facts', 'Wrong facts'),
                    ('Harmful or unsafe', 'Harmful or unsafe'),
                    ('Offensive or inappropriate', 'Offensive'),
                    ('Other', 'Other'),
                  ],
                  selected: reason,
                  onSelected: (v) => setD(() => reason = v),
                ),
                const SizedBox(height: 10),
                TextField(
                  key: const Key('report-note'),
                  controller: note,
                  minLines: 1,
                  maxLines: 3,
                  style: InkText.body(size: 15),
                  decoration: const InputDecoration(hintText: 'Optional note'),
                ),
                const SizedBox(height: 12),
                MidnightButton(
                  key: const Key('report-save'),
                  label: 'Save report',
                  onPressed: () => Navigator.of(ctx).pop('save'),
                ),
                const SizedBox(height: 8),
                GhostButton(
                  key: const Key('report-share'),
                  label: 'Save and share with developer',
                  onPressed: () => Navigator.of(ctx).pop('share'),
                ),
                const SizedBox(height: 8),
                GhostButton(
                  label: 'Cancel',
                  onPressed: () => Navigator.of(ctx).pop(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final noteText = note.text.trim();
    // The dialog is still animating out; dispose once it has gone.
    Future<void>.delayed(const Duration(milliseconds: 500), note.dispose);
    if (res == null || !mounted) return;
    try {
      await _store.addReport(
        m.id,
        reason,
        note: noteText.isEmpty ? null : noteText,
      );
    } catch (_) {
      if (mounted) showInkSnack(context, 'Could not save the report.');
      return;
    }
    if (!mounted) return;
    setState(() => m.reported = true);
    showInkSnack(context, 'Thanks. The report is saved on this phone.');
    if (res == 'share') {
      await Share.share(
        'SG Oracle Fate AI answer report\nReason: $reason${noteText.isEmpty ? '' : '\nNote: $noteText'}\n\nAnswer:\n${m.body}',
        subject: 'SG Oracle Fate answer report',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = AiSettingsStore.instance.current.value;
    final configured = settings?.configured ?? false;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
              child: SizedBox(
                height: 44,
                child: Row(
                  children: [
                    InkIconButton(
                      icon: Icons.chevron_left,
                      semanticLabel: 'Back',
                      onTap: () => context.canPop()
                          ? context.pop()
                          : context.go(Routes.today),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Ask the Oracle',
                        style: InkText.topBar,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (configured) ...[
                      InkIconButton(
                        key: const Key('open-memories'),
                        icon: Icons.bookmark_border,
                        semanticLabel: 'What I remember',
                        onTap: () => context.push(Routes.memories),
                      ),
                      const SizedBox(width: 6),
                      InkIconButton(
                        key: const Key('new-chat'),
                        icon: Icons.add_comment_outlined,
                        semanticLabel: 'New chat',
                        onTap: _sending ? null : _newChat,
                      ),
                      const SizedBox(width: 6),
                      InkIconButton(
                        key: const Key('open-ai-settings'),
                        icon: Icons.tune,
                        semanticLabel: 'AI settings',
                        onTap: () => context.push(Routes.aiSettings),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Expanded(
              child: !_ready
                  ? const Center(child: CircularProgressIndicator())
                  : (!configured
                        ? _setupPrompt()
                        : (_noticePending
                              ? _noticePrompt()
                              : _chat(settings!))),
            ),
          ],
        ),
      ),
    );
  }

  Widget _setupPrompt() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
    children: [
      InkstoneCard(
        title: 'Set up an AI first',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Ask the Oracle needs an AI provider: Claude, OpenRouter, or a server of your own such as Ollama. Add a key or address in AI assistant settings and pick a model.',
              key: const Key('assistant-setup-text'),
              style: InkText.body(size: 15),
            ),
            const SizedBox(height: 12),
            MidnightButton(
              key: const Key('assistant-setup'),
              label: 'Open AI assistant settings',
              onPressed: () => context.push(Routes.aiSettings),
            ),
          ],
        ),
      ),
    ],
  );

  Widget _noticePrompt() => ListView(
    padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
    children: [
      InkstoneCard(
        title: 'One thing first',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Please read how your messages are handled before you chat.',
              style: InkText.body(size: 15),
            ),
            const SizedBox(height: 12),
            MidnightButton(
              key: const Key('assistant-read-notice'),
              label: 'Read the notice',
              onPressed: _readNotice,
            ),
          ],
        ),
      ),
    ],
  );

  Widget _chat(AiSettings s) {
    if (_dbError != null) {
      return Padding(
        padding: const EdgeInsets.all(20),
        child: Text(_dbError!, style: InkText.body(color: AppColors.care)),
      );
    }
    final empty = _msgs.isEmpty && !_sending;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  'Sent to ${s.provider.label} · ${s.model}, not to us. AI-written guidance, not advice.',
                  key: const Key('assistant-privacy-line'),
                  style: InkText.caption,
                ),
              ),
              const SizedBox(width: 8),
              // For when an answer leaves the user unsure: an honest page (masters are not open yet).
              Semantics(
                button: true,
                label: 'Unsure? Talk to a master',
                child: InkWell(
                  key: const Key('assistant-master-link'),
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => context.push(Routes.mastersWaitlist),
                  child: ExcludeSemantics(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 4,
                        horizontal: 2,
                      ),
                      child: Text(
                        'Unsure? Talk to a master',
                        style: InkText.caption.copyWith(
                          color: AppColors.gold2,
                          decoration: TextDecoration.underline,
                          decorationColor: AppColors.gold2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            children: [
              if (empty) ...[
                const SizedBox(height: 8),
                Text(
                  'Ask about your year, your home, today, or draw a card. I work from the app\'s own calculations.',
                  style: InkText.body(size: 15, color: AppColors.ivory2),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final t in _suggestions)
                      InkPill(
                        key: Key('suggest-${_suggestions.indexOf(t)}'),
                        label: t,
                        selected: false,
                        onTap: () {
                          _input.text = t;
                          _send();
                        },
                      ),
                  ],
                ),
              ],
              for (final m in _msgs) _bubble(m),
              if (_sending) _typing(),
              if (_error != null) _errorCard(),
            ],
          ),
        ),
        _inputBar(),
      ],
    );
  }

  Widget _bubble(_Msg m) {
    final mine = m.role == 'user';
    final noted = _noted[m.id];
    return Padding(
      key: Key('msg-${m.id}'),
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (!mine && m.cards.isNotEmpty)
            Padding(
              key: Key('reveal-${m.id}'),
              padding: const EdgeInsets.only(bottom: 8),
              child: TarotReveal(cards: m.cards),
            ),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.86,
            ),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: mine ? AppColors.primaryTop : AppColors.cardFill,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: mine
                      ? AppColors.gold.withValues(alpha: 0.6)
                      : AppColors.goldDim,
                ),
              ),
              child: SelectableText(
                m.body,
                style: InkText.body(size: 15.5, height: 1.45),
              ),
            ),
          ),
          if (!mine) ...[
            if (m.sources.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('Based on', style: InkText.caption),
                    for (final s in m.sources) InkTag(label: s),
                  ],
                ),
              ),
            if (m.sources.contains('Tarot draw'))
              Padding(
                key: Key('tarot-fade-${m.id}'),
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text(
                  'Tarot draws are remembered for 3 days.',
                  style: InkText.caption,
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  key: Key('copy-${m.id}'),
                  tooltip: 'Copy',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(
                    Icons.copy,
                    size: 18,
                    color: AppColors.ivory2,
                  ),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: m.body));
                    if (mounted) showInkSnack(context, 'Copied.');
                  },
                ),
                IconButton(
                  key: Key('report-${m.id}'),
                  tooltip: m.reported ? 'Reported' : 'Report this answer',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                    m.reported ? Icons.flag : Icons.flag_outlined,
                    size: 18,
                    color: m.reported ? AppColors.care : AppColors.ivory2,
                  ),
                  onPressed: m.reported ? null : () => _report(m),
                ),
              ],
            ),
            for (final a in m.actions) _actionCard(m, a),
            if (noted != null && noted.isNotEmpty)
              Padding(
                key: Key('noted-${m.id}'),
                padding: const EdgeInsets.only(top: 2, left: 4),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.86,
                  ),
                  child: Text(
                    'Added to your notebook: $noted',
                    style: InkText.caption,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _actionCard(_Msg m, AssistantAction a) => Padding(
    key: Key('action-${m.id}-${a.kind}'),
    padding: const EdgeInsets.only(top: 6),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * 0.86,
      ),
      child: InkstoneCard(
        margin: EdgeInsets.zero,
        borderColor: AppColors.gold2,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(a.title, style: InkText.body(weight: FontWeight.w600)),
            if (a.detail.isNotEmpty) Text(a.detail, style: InkText.small),
            const SizedBox(height: 8),
            ButtonRow(
              first: MidnightButton(
                key: Key('action-do-${m.id}-${a.kind}'),
                label: a.kind == 'open_screen' ? 'Open' : 'Do it',
                onPressed: () => _doAction(m, a),
              ),
              second: GhostButton(
                label: 'No thanks',
                onPressed: () => setState(() => m.actions.remove(a)),
              ),
            ),
          ],
        ),
      ),
    ),
  );

  /// Runs a change the assistant offered, after the user tapped it.
  Future<void> _doAction(_Msg m, AssistantAction a) async {
    try {
      switch (a.kind) {
        case 'add_family_member':
          final d = DateTime.parse('${a.args['birth_date']}');
          final t = RegExp(
            r'^(\d{1,2}):(\d{2})$',
          ).firstMatch('${a.args['birth_time'] ?? ''}');
          await addFamilyMember(
            KuaPerson(
              name: '${a.args['name']}'.trim(),
              birth: DateTime(
                d.year,
                d.month,
                d.day,
                t == null ? 12 : int.parse(t.group(1)!),
                t == null ? 0 : int.parse(t.group(2)!),
              ),
              gender: '${a.args['gender']}' == 'male'
                  ? Gender.male
                  : Gender.female,
              timeKnown: t != null,
              relation: '${a.args['relation']}',
            ),
          );
          if (mounted)
            showInkSnack(context, 'Added ${a.args['name']} to your family.');
        case 'daily_reminder':
          final time = '${a.args['time']}';
          if (time == 'off') {
            await DailyNotifications.cancel();
            if (mounted) showInkSnack(context, 'Daily reminder turned off.');
          } else {
            if (!await DailyNotifications.requestPermission()) {
              if (mounted)
                showInkSnack(
                  context,
                  'Notifications are off in system settings.',
                );
              return;
            }
            final p = time.split(':');
            await DailyNotifications.enable(
              hour: int.parse(p[0]),
              minute: int.parse(p[1]),
            );
            if (mounted)
              showInkSnack(context, 'Daily card reminder set for $time.');
          }
        case 'open_screen':
          final route = switch ('${a.args['screen']}') {
            'good_dates' => Routes.goodDates,
            'read_my_home' => Routes.readHome,
            'bazi' => Routes.bazi,
            'your_year' => Routes.yearly,
            'family' => Routes.family,
            'backup' => Routes.backup,
            'home' => Routes.homeHub,
            'tarot' => Routes.tarot,
            'month' => Routes.monthly,
            'masters_waitlist' => Routes.mastersWaitlist,
            _ => null,
          };
          if (route != null && mounted) unawaited(context.push(route));
      }
      if (mounted) setState(() => m.actions.remove(a));
    } catch (_) {
      if (mounted)
        showInkSnack(
          context,
          'That did not work. You can do it from the app\'s screens instead.',
        );
    }
  }

  Widget _typing() => Padding(
    key: const Key('assistant-typing'),
    padding: const EdgeInsets.only(top: 10),
    child: Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.86,
        ),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.cardFill,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.goldDim),
          ),
          child: Semantics(
            liveRegion: true,
            child: Text(
              _stream.isNotEmpty
                  ? _stream
                  : (_status.isEmpty ? 'Working it out…' : '$_status…'),
              style: InkText.body(
                size: 15.5,
                color: _stream.isEmpty ? AppColors.ivory2 : AppColors.ivory,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _errorCard() => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: InkstoneCard(
      key: const Key('assistant-error'),
      margin: EdgeInsets.zero,
      borderColor: AppColors.care,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_error!, style: InkText.body(size: 15, color: AppColors.care)),
          const SizedBox(height: 8),
          Row(
            children: [
              if (_failedQuestion != null)
                Expanded(
                  child: GhostButton(
                    key: const Key('assistant-retry'),
                    label: 'Try again',
                    onPressed: () => _send(retry: _failedQuestion),
                  ),
                ),
              if (_failedQuestion != null) const SizedBox(width: 10),
              Expanded(
                child: GhostButton(
                  key: const Key('assistant-to-settings'),
                  label: 'AI settings',
                  onPressed: () => context.push(Routes.aiSettings),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Future<void> _addPhoto() async {
    if (_photos.length >= AssistantScreen.maxPhotos) {
      showInkSnack(
        context,
        'Up to ${AssistantScreen.maxPhotos} photos per question.',
      );
      return;
    }
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: AppColors.ink2,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('photo-camera'),
              leading: const Icon(
                Icons.photo_camera_outlined,
                color: AppColors.gold2,
              ),
              title: Text('Take a photo', style: InkText.body()),
              onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
            ),
            ListTile(
              key: const Key('photo-gallery'),
              leading: const Icon(
                Icons.photo_library_outlined,
                color: AppColors.gold2,
              ),
              title: Text('Choose from gallery', style: InkText.body()),
              onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Text(
                'The photo goes to your AI provider with this question and is not kept on the phone.',
                style: InkText.caption,
              ),
            ),
          ],
        ),
      ),
    );
    if (source == null) return;
    try {
      final b = await AssistantScreen.pickPhoto(source);
      if (b != null && mounted) setState(() => _photos.add(b));
    } catch (_) {
      if (mounted)
        showInkSnack(
          context,
          source == ImageSource.camera
              ? 'Could not open the camera.'
              : 'Could not open the photos.',
        );
    }
  }

  Widget _inputBar() => Container(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: AppColors.hairline)),
    ),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_photos.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Wrap(
              spacing: 8,
              children: [
                for (final (i, b) in _photos.indexed)
                  Stack(
                    key: Key('photo-thumb-$i'),
                    clipBehavior: Clip.none,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(
                          b,
                          width: 64,
                          height: 64,
                          fit: BoxFit.cover,
                          semanticLabel: 'Photo ${i + 1} to send',
                          errorBuilder: (_, __, ___) => const SizedBox(width: 64, height: 64, child: ColoredBox(color: AppColors.field, child: Icon(Icons.image_outlined, color: AppColors.ivory2))),
                        ),
                      ),
                      Positioned(
                        right: -10,
                        top: -10,
                        child: IconButton(
                          tooltip: 'Remove photo ${i + 1}',
                          icon: const Icon(
                            Icons.cancel,
                            color: AppColors.goldHi,
                            size: 22,
                          ),
                          onPressed: () => setState(() => _photos.removeAt(i)),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            InkIconButton(
              key: const Key('attach-photo'),
              icon: Icons.add_photo_alternate_outlined,
              semanticLabel: 'Add a photo',
              onTap: _sending ? null : _addPhoto,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: TextField(
                key: const Key('chat-input'),
                controller: _input,
                minLines: 1,
                maxLines: 4,
                maxLength: 1000,
                textInputAction: TextInputAction.newline,
                style: InkText.body(size: 15.5),
                decoration: const InputDecoration(
                  hintText: 'Ask a question',
                  counterText: '',
                  semanticCounterText: '',
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (_sending)
              InkIconButton(
                key: const Key('stop'),
                icon: Icons.stop,
                semanticLabel: 'Stop',
                onTap: () => _cancel?.cancel(),
              )
            else
              InkIconButton(
                key: const Key('send'),
                icon: Icons.send,
                semanticLabel: 'Send',
                onTap: _send,
              ),
          ],
        ),
      ],
    ),
  );
}
