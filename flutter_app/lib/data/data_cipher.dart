import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import '../ai/secret_store.dart';

/// Encrypts personal data before it is written to the phone's storage.
///
/// AES-256-GCM with a random 256-bit key that lives in the Android Keystore
/// (through flutter_secure_storage), never next to the data. Each value gets
/// its own random nonce and an authentication tag, so a changed or damaged
/// value is detected instead of read as garbage.
///
/// Stored form: `enc1:` + base64(nonce 12 bytes + ciphertext + tag 16 bytes).
/// Values without the prefix are older plain text; they are still read, and
/// are encrypted the next time they are saved.
class DataCipher {
  DataCipher._();

  static const prefix = 'enc1:';
  static const _keyName = 'data.key.v1';
  static final _aes = AesGcm.with256bits();

  static SecretKey? _key;
  static Future<SecretKey?>? _loading;

  /// For tests: forget the cached key (for example after a wipe).
  static void reset() {
    _key = null;
    _loading = null;
  }

  static Future<SecretKey?> _getKey() async {
    final k = _key;
    if (k != null) return k;
    return _loading ??= _loadKey().whenComplete(() => _loading = null);
  }

  static Future<SecretKey?> _loadKey() async {
    try {
      final stored = await secretStore.read(_keyName);
      if (stored != null && stored.isNotEmpty) {
        return _key = SecretKey(base64Decode(stored));
      }
      final rnd = Random.secure();
      final bytes = List<int>.generate(32, (_) => rnd.nextInt(256));
      await secretStore.write(_keyName, base64Encode(bytes));
      return _key = SecretKey(bytes);
    } catch (_) {
      // No Keystore (or it failed): the caller stores plain text rather than
      // losing the user's data. On a normal Android phone this does not happen.
      return null;
    }
  }

  static bool isEncrypted(String? v) => v != null && v.startsWith(prefix);

  static Future<String> encrypt(String plain) async {
    final key = await _getKey();
    if (key == null) return plain;
    final box = await _aes.encryptString(plain, secretKey: key);
    return prefix + base64Encode(box.concatenation());
  }

  /// Plain text in, plain text out. Returns null if the value was encrypted
  /// with a key this phone no longer has, or was damaged.
  static Future<String?> decrypt(String? stored) async {
    if (stored == null) return null;
    if (!isEncrypted(stored)) return stored;
    final key = await _getKey();
    if (key == null) return null;
    try {
      final box = SecretBox.fromConcatenation(
        base64Decode(stored.substring(prefix.length)),
        nonceLength: _aes.nonceLength,
        macLength: _aes.macAlgorithm.macLength,
      );
      return await _aes.decryptString(box, secretKey: key);
    } catch (_) {
      return null;
    }
  }
}
