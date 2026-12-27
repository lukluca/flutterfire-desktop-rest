import 'dart:async';
import 'dart:typed_data';

import 'package:firebase_auth_desktop_rest/src/keyring.dart';

/// A keyring in memory.
class FakeKeyring implements Keyring {
  Uint8List? _key;

  /// What every request throws, `null` if the keyring works.
  Exception? failure;

  /// What every request waits for, if anything.
  Completer<void>? delay;

  /// How many requests were made.
  int requests = 0;

  @override
  Future<Uint8List?> key({required bool create}) async {
    requests++;
    await delay?.future;
    if (failure case final failure?) throw failure;
    return _key ??= create ? Uint8List(32) : null;
  }
}
