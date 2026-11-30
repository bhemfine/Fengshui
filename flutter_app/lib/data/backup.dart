import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../ai/ai_settings.dart';
import '../ai/assistant_store.dart';
import '../ai/notebook_keeper.dart';
import 'current_home.dart';
import 'data_cipher.dart';
import 'home_plan_store.dart';
import 'house_records.dart';
import 'household.dart';
import 'local_store.dart';
import 'notifications.dart';
import 'onboarding.dart';

/// Why a backup could not be read.
class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// An encrypted backup file the user keeps (Downloads, Google Drive, email
/// to themselves...). The operator never sees it.
///
/// Inside: the app's saved settings and personal data (decrypted from this
/// phone's key), the assistant's notebook and chats, and the floor-plan photo.
/// Not inside: AI API keys (paste them again after a restore).
///
/// The whole content is encrypted with AES-256-GCM under a key derived from
/// the user's passphrase (PBKDF2-HMAC-SHA256, random salt), so the file is
/// useless without the passphrase and can be restored on a new phone.
class Backup {
  Backup._();

  static const format = 'sg-oracle-fate-backup';
  static const version = 1;
  static const fileExtension = 'sgof';
  static const lastBackupKey = 'backup.last.v1';

  /// PBKDF2 rounds. Lower in tests for speed.
  static int iterations = 150000;
  static const minPassphrase = 8;

  static Pbkdf2 _kdf(int rounds) => Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: rounds, bits: 256);
  static final _aes = AesGcm.with256bits();

  /// Builds the backup file. [store] defaults to the app's assistant store.
  static Future<Uint8List> create(String passphrase, {AssistantStore? store, DateTime? now}) async {
    if (passphrase.length < minPassphrase) {
      throw const BackupException('Use a passphrase of at least $minPassphrase characters.');
    }
    final payload = <String, Object?>{
      'prefs': await _exportPrefs(),
      'assistant': await _tryExportAssistant(store ?? AssistantStore.instance),
      'plan': await _exportPlan(),
    };
    final rnd = Random.secure();
    final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
    final key = await _kdf(iterations).deriveKeyFromPassword(password: passphrase, nonce: salt);
    final box = await _aes.encrypt(utf8.encode(jsonEncode(payload)), secretKey: key);
    final file = {
      'format': format,
      'version': version,
      'created': (now ?? DateTime.now()).toIso8601String(),
      'kdf': {'name': 'pbkdf2-hmac-sha256', 'iterations': iterations, 'salt': base64Encode(salt)},
      'cipher': 'aes-256-gcm',
      'data': base64Encode(box.concatenation()),
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(file)));
  }

  /// When the backup was made, without the passphrase. Throws [BackupException] if it is not a backup.
  static DateTime? createdAt(Uint8List bytes) => DateTime.tryParse('${_header(bytes)['created']}');

  static Map<String, Object?> _header(Uint8List bytes) {
    try {
      final m = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
      if (m['format'] != format) throw const FormatException();
      if ((m['version'] as num? ?? 0) > version) {
        throw const BackupException('This backup was made by a newer version of the app. Update the app, then try again.');
      }
      return m;
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException('This file is not an SG Oracle Fate backup.');
    }
  }

  /// Decrypts and checks the file. Nothing on the phone changes.
  static Future<Map<String, Object?>> open(Uint8List bytes, String passphrase) async {
    final m = _header(bytes);
    final kdf = m['kdf'] as Map<String, Object?>;
    final key = await _kdf((kdf['iterations'] as num).toInt())
        .deriveKeyFromPassword(password: passphrase, nonce: base64Decode('${kdf['salt']}'));
    try {
      final box = SecretBox.fromConcatenation(
        base64Decode('${m['data']}'),
        nonceLength: _aes.nonceLength,
        macLength: _aes.macAlgorithm.macLength,
      );
      return jsonDecode(utf8.decode(await _aes.decrypt(box, secretKey: key))) as Map<String, Object?>;
    } on SecretBoxAuthenticationError {
      throw const BackupException('Wrong passphrase, or the file was changed.');
    } catch (_) {
      throw const BackupException('This backup could not be read.');
    }
  }

  /// Replaces what is on this phone with [payload] from [open], and reloads the app's state.
  static Future<void> restore(Map<String, Object?> payload, {AssistantStore? store}) async {
    await _importPrefs(payload['prefs']);
    final a = payload['assistant'];
    if (a is Map) {
      try {
        await (store ?? AssistantStore.instance).importAll(Map<String, Object?>.from(a));
      } catch (_) {}
    }
    await _importPlan(payload['plan']);
    await bootstrapCurrentHome();
    await bootstrapHousehold();
    await bootstrapHouseRecords();
    await bootstrapOnboarding();
    try {
      await AiSettingsStore.instance.load();
      await AutoRemember.load();
    } catch (_) {}
    try {
      final n = await DailyNotifications.loadPrefs();
      if (n.on) await DailyNotifications.enable(hour: n.hour, minute: n.minute);
    } catch (_) {}
  }

  static Future<DateTime?> lastBackup() async {
    final v = await LocalStore.instance.loadInt(lastBackupKey);
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v);
  }

  static Future<void> markBackedUp([DateTime? at]) =>
      LocalStore.instance.saveInt(lastBackupKey, (at ?? DateTime.now()).millisecondsSinceEpoch);

  // -- parts ------------------------------------------------------------------

  static Future<Map<String, Object?>> _exportPrefs() async {
    final raw = await LocalStore.instance.rawAll();
    final out = <String, Object?>{};
    for (final e in raw.entries) {
      final v = e.value;
      if (v is String && DataCipher.isEncrypted(v)) {
        final plain = await DataCipher.decrypt(v);
        if (plain != null) out[e.key] = {'t': 'e', 'v': plain};
      } else if (v is String) {
        out[e.key] = {'t': 's', 'v': v};
      } else if (v is bool) {
        out[e.key] = {'t': 'b', 'v': v};
      } else if (v is int) {
        out[e.key] = {'t': 'i', 'v': v};
      } else if (v is double) {
        out[e.key] = {'t': 'd', 'v': v};
      } else if (v is List) {
        out[e.key] = {'t': 'l', 'v': [for (final x in v) '$x']};
      }
    }
    return out;
  }

  static Future<void> _importPrefs(Object? data) async {
    if (data is! Map) return;
    SharedPreferences? p;
    try {
      p = await SharedPreferences.getInstance();
    } catch (_) {
      return;
    }
    await p.clear();
    for (final e in data.entries) {
      final k = '${e.key}';
      final m = e.value;
      if (m is! Map) continue;
      final v = m['v'];
      switch (m['t']) {
        case 'e':
          await LocalStore.instance.saveString(k, '$v');
        case 's':
          await p.setString(k, '$v');
        case 'b':
          if (v is bool) await p.setBool(k, v);
        case 'i':
          if (v is num) await p.setInt(k, v.toInt());
        case 'd':
          if (v is num) await p.setDouble(k, v.toDouble());
        case 'l':
          if (v is List) await p.setStringList(k, [for (final x in v) '$x']);
      }
    }
  }

  static Future<Map<String, Object?>?> _tryExportAssistant(AssistantStore s) async {
    try {
      return await s.exportAll();
    } catch (_) {
      return null; // No chat history on this phone (or it could not be opened).
    }
  }

  static Future<Map<String, Object?>?> _exportPlan() async {
    try {
      final p = await HomePlanStore.load();
      if (p == null) return null;
      final name = p.file.uri.pathSegments.last;
      return {
        'ext': name.contains('.') ? name.split('.').last : 'jpg',
        'source': p.source,
        'confirmed': p.confirmed,
        'bytes': base64Encode(await p.file.readAsBytes()),
      };
    } catch (_) {
      return null;
    }
  }

  static Future<void> _importPlan(Object? data) async {
    try {
      if (data is! Map) {
        await HomePlanStore.remove();
        return;
      }
      await HomePlanStore.save(
        base64Decode('${data['bytes']}'),
        ext: '${data['ext'] ?? 'jpg'}',
        source: '${data['source'] ?? 'upload'}',
        confirmed: data['confirmed'] == true,
      );
    } catch (_) {}
  }
}
