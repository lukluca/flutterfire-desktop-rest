import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// Encrypts the sessions with AES-GCM, which also reveals any alteration.
class SessionCipher {
  /// Uses [_key], of 32 bytes.
  const SessionCipher(this._key);

  final Uint8List _key;

  /// The version of the format: the byte before the nonce.
  static const _version = 1;
  static const _nonceLength = 12;
  static const _tagBits = 128;

  /// Encrypts [text]. Only [decrypt] with the same [name] can read it, so one
  /// session cannot be put in the place of another.
  Uint8List encrypt(String text, {required String name}) {
    final random = Random.secure();
    final nonce = Uint8List.fromList([
      for (var i = 0; i < _nonceLength; i++) random.nextInt(256),
    ]);
    final data = _aes(name, nonce, encrypt: true).process(utf8.encode(text));
    return Uint8List.fromList([_version, ...nonce, ...data]);
  }

  /// Reads what [encrypt] returned; throws if it is anything else.
  String decrypt(Uint8List bytes, {required String name}) {
    if (bytes.length <= _nonceLength || bytes.first != _version) {
      throw const FormatException('Not an encrypted session');
    }
    final nonce = bytes.sublist(1, _nonceLength + 1);
    final data = bytes.sublist(_nonceLength + 1);
    try {
      return utf8.decode(_aes(name, nonce, encrypt: false).process(data));
    } on InvalidCipherTextException {
      throw const FormatException('The file was altered, or has another key');
    }
  }

  GCMBlockCipher _aes(String name, Uint8List nonce, {required bool encrypt}) =>
      GCMBlockCipher(AESEngine())..init(
        encrypt,
        AEADParameters(KeyParameter(_key), _tagBits, nonce, utf8.encode(name)),
      );
}
