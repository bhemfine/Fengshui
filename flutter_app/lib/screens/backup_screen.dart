import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import 'package:inkstone/data/backup.dart';
import 'package:inkstone/router.dart';
import 'package:inkstone/theme/colors.dart';
import 'package:inkstone/theme/typography.dart';
import 'package:inkstone/widgets/widgets.dart';

/// Hooks for tests (no system file dialogs there).
typedef SaveBackupFile = Future<bool> Function(Uint8List bytes, String fileName);
typedef PickBackupFile = Future<Uint8List?> Function();

/// Me > Backup: make an encrypted backup file, or restore one.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  static SaveBackupFile saveFile = _saveWithSystem;
  static PickBackupFile pickFile = _pickWithSystem;

  static Future<bool> _saveWithSystem(Uint8List bytes, String fileName) async {
    try {
      final path = await FilePicker.saveFile(
        dialogTitle: 'Save the backup',
        fileName: fileName,
        bytes: bytes,
      );
      if (path != null) return true;
      return false;
    } catch (_) {
      // No document picker: offer the share sheet (Drive, email to yourself...).
      await Share.shareXFiles([XFile.fromData(bytes, name: fileName, mimeType: 'application/octet-stream')]);
      return true;
    }
  }

  static Future<Uint8List?> _pickWithSystem() async {
    final r = await FilePicker.pickFiles(withData: true);
    return r?.files.single.bytes;
  }

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  DateTime? _last;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    Backup.lastBackup().then((d) {
      if (mounted) setState(() => _last = d);
    });
  }

  String _date(DateTime d) => '${d.day}/${d.month}/${d.year}';

  Future<void> _make() async {
    final pass = await _askPassphrase(context, confirm: true);
    if (pass == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final now = DateTime.now();
      final bytes = await Backup.create(pass, now: now);
      final name = 'sg-oracle-fate-backup-${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.${Backup.fileExtension}';
      final saved = await BackupScreen.saveFile(bytes, name);
      if (!saved) return;
      await Backup.markBackedUp(now);
      if (!mounted) return;
      setState(() => _last = now);
      showInkSnack(context, 'Backup saved. Keep the passphrase somewhere safe.');
    } on BackupException catch (e) {
      if (mounted) showInkSnack(context, e.message);
    } catch (_) {
      if (mounted) showInkSnack(context, 'The backup could not be made. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final bytes = await BackupScreen.pickFile();
    if (bytes == null || !mounted) return;
    DateTime? made;
    try {
      made = Backup.createdAt(bytes);
    } on BackupException catch (e) {
      showInkSnack(context, e.message);
      return;
    }
    final pass = await _askPassphrase(context, confirm: false);
    if (pass == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final payload = await Backup.open(bytes, pass);
      if (!mounted) return;
      final ok = await showDialog<bool>(
        context: context,
        barrierColor: AppColors.scrim,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.panel,
          title: Text('Replace what is on this phone?', style: InkText.h2),
          content: Text(
            'The backup${made == null ? '' : ' from ${_date(made)}'} replaces the family, homes, readings, notebook and chats on this phone. AI keys are not in backups; paste yours again afterwards.',
            style: InkText.body(),
          ),
          actions: [
            LinkButton(label: 'Cancel', onPressed: () => Navigator.of(ctx).pop(false)),
            DangerButton(key: const Key('bk-restore-confirm'), label: 'Restore', expand: false, onPressed: () => Navigator.of(ctx).pop(true)),
          ],
        ),
      );
      if (ok != true) return;
      await Backup.restore(payload);
      if (mounted) showInkSnack(context, 'Restored.');
      final d = await Backup.lastBackup();
      if (mounted) setState(() => _last = d);
    } on BackupException catch (e) {
      if (mounted) showInkSnack(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => InkstoneScaffold(
    title: 'Backup',
    showBack: true,
    fallbackRoute: Routes.profile,
    children: [
      InkstoneCard(
        borderColor: _last == null ? AppColors.care : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _last == null ? 'No backup yet' : 'Last backup ${_date(_last!)}',
              style: InkText.body(weight: FontWeight.w600, color: _last == null ? AppColors.care : AppColors.ivory),
            ),
            const SizedBox(height: 4),
            Text(
              'Everything is kept only on this phone. If you uninstall the app, reset or lose the phone without a backup, it is gone; we cannot get it back.',
              style: InkText.body(size: 15),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      MidnightButton(key: const Key('bk-make'), label: 'Make a backup', icon: Icons.lock_outline, onPressed: _busy ? null : _make),
      const SizedBox(height: 10),
      GhostButton(key: const Key('bk-restore'), label: 'Restore from a backup', icon: Icons.settings_backup_restore, onPressed: _busy ? null : _restore),
      if (_busy) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator(color: AppColors.gold2)),
      const SizedBox(height: 16),
      for (final (i, t) in const [
        'The file is locked with a passphrase you choose. Without it nobody can open the file, and we cannot reset it.',
        'Save it anywhere you like: Google Drive, Downloads, or email it to yourself.',
        'Inside: your family and birth details, homes and readings, the floor plan, settings, and the assistant\'s notebook and chats.',
        'Not inside: AI keys. Paste yours again after a restore.',
      ].indexed)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(border: i == 0 ? null : const Border(top: BorderSide(color: AppColors.hairline))),
          child: Text(t, style: InkText.small),
        ),
    ],
  );
}

Future<String?> _askPassphrase(BuildContext context, {required bool confirm}) => showDialog<String>(
  context: context,
  barrierColor: AppColors.scrim,
  builder: (_) => _PassphraseDialog(confirm: confirm),
);

class _PassphraseDialog extends StatefulWidget {
  const _PassphraseDialog({required this.confirm});
  final bool confirm;
  @override
  State<_PassphraseDialog> createState() => _PassphraseDialogState();
}

class _PassphraseDialogState extends State<_PassphraseDialog> {
  final _a = TextEditingController();
  final _b = TextEditingController();
  bool _show = false;
  String? _error;

  @override
  void dispose() {
    _a.dispose();
    _b.dispose();
    super.dispose();
  }

  void _ok() {
    final a = _a.text;
    if (widget.confirm && a.length < Backup.minPassphrase) {
      setState(() => _error = 'Use at least ${Backup.minPassphrase} characters.');
      return;
    }
    if (widget.confirm && a != _b.text) {
      setState(() => _error = 'The two passphrases are different.');
      return;
    }
    if (a.isEmpty) {
      setState(() => _error = 'Type the passphrase.');
      return;
    }
    Navigator.of(context).pop(a);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: AppColors.panel,
    title: Text(widget.confirm ? 'Choose a passphrase' : 'Backup passphrase', style: InkText.h2),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.confirm) Text('You need it to restore. Write it down; it cannot be reset.', style: InkText.small),
          const SizedBox(height: 10),
          TextField(
            key: const Key('bk-pass'),
            controller: _a,
            obscureText: !_show,
            autofocus: true,
            style: InkText.body(size: 15),
            decoration: InputDecoration(
              labelText: 'Passphrase',
              errorText: widget.confirm ? null : _error,
              suffixIcon: IconButton(
                tooltip: _show ? 'Hide passphrase' : 'Show passphrase',
                icon: Icon(_show ? Icons.visibility_off_outlined : Icons.visibility_outlined, color: AppColors.gold2),
                onPressed: () => setState(() => _show = !_show),
              ),
            ),
          ),
          if (widget.confirm) ...[
            const SizedBox(height: 10),
            TextField(
              key: const Key('bk-pass2'),
              controller: _b,
              obscureText: !_show,
              style: InkText.body(size: 15),
              decoration: InputDecoration(labelText: 'Type it again', errorText: _error),
              onSubmitted: (_) => _ok(),
            ),
          ],
        ],
      ),
    ),
    actions: [
      LinkButton(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
      MidnightButton(key: const Key('bk-pass-ok'), label: widget.confirm ? 'Make backup' : 'Open', expand: false, onPressed: _ok),
    ],
  );
}
