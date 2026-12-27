import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth_desktop_rest/src/keyring.dart';
import 'package:firebase_auth_desktop_rest/src/session.dart';
import 'package:firebase_auth_desktop_rest/src/session_cipher.dart';
import 'package:flutter/foundation.dart';

/// Keeps the sessions across restarts, a file each, in a directory that only
/// the user of the system can open. The files are encrypted with a key that is
/// in the keyring of the system.
///
/// The keyring is asked for the key once, and only when there is a session to
/// read or to write. A session can be deleted without it. When anything fails
/// the session just does not outlive the app: no method throws.
class SessionStore {
  /// Uses [directory], or by default one for this executable in the data
  /// directory of the user, and [keyring], by default the one of the system.
  /// Where there is no keyring, [allowUnencrypted] says whether to write the
  /// sessions in clear text.
  SessionStore({
    Directory? directory,
    Keyring? keyring,
    bool Function()? allowUnencrypted,
  }) : _directory =
           directory ??
           defaultDirectory(Platform.environment, Platform.resolvedExecutable),
       _keyring = keyring ?? SecretServiceKeyring(),
       _allowUnencrypted = allowUnencrypted ?? (() => false);

  final Directory? _directory;
  final Keyring _keyring;
  final bool Function() _allowUnencrypted;

  /// How long the keyring can take: it may be waiting for its user.
  @visibleForTesting
  static const timeout = Duration(seconds: 3);

  SessionCipher? _cipher;
  bool _warnedOfMemory = false;

  /// The last request to the keyring. They are made one at a time, not to
  /// create two keys: the next one waits even if this one is out of time.
  Future<void> _lastRequest = Future.value();

  /// How many times each session was written or deleted. What waited for the
  /// keyring goes on only if nothing newer happened to the same session.
  final _revisions = <String, int>{};

  /// Where the sessions of [executable] are, according to the XDG
  /// specification; `null` when [environment] names no home.
  ///
  /// It is not a folder with the name of the executable, because
  /// `path_provider` would take it for the data directory of the app.
  @visibleForTesting
  static Directory? defaultDirectory(
    Map<String, String> environment,
    String executable,
  ) {
    var data = environment['XDG_DATA_HOME'] ?? '';
    if (!data.startsWith('/')) {
      final home = environment['HOME'] ?? '';
      if (!home.startsWith('/')) return null;
      data = '$home/.local/share';
    }
    final name = executable.split('/').last;
    return Directory('$data/firebase_auth_desktop_rest/$name');
  }

  ({File encrypted, File plain})? _files(String key) {
    final directory = _directory;
    if (directory == null) return null;
    final path = '${directory.path}/${Uri.encodeComponent(key)}';
    return (encrypted: File('$path.session'), plain: File('$path.json'));
  }

  /// The session kept as [key], `null` if there is none that can be read.
  ///
  /// One in clear text, of an earlier version or of a time without a keyring,
  /// is encrypted, or deleted if it cannot be and clear text is not allowed.
  Future<Session?> read(String key) async {
    final revision = _revisions[key];
    try {
      final files = _files(key);
      if (files == null) return null;
      if (files.encrypted.existsSync()) {
        final cipher = await _open(create: false);
        if (_revisions[key] != revision) return null;
        if (cipher == null) {
          throw const KeyringException('Its key is not in the keyring');
        }
        final bytes = files.encrypted.readAsBytesSync();
        final session = _parse(cipher.decrypt(bytes, name: key));
        _remove(files.plain);
        return session;
      }
      if (!files.plain.existsSync()) return null;
      Session? session;
      try {
        session = _parse(files.plain.readAsStringSync());
      } finally {
        // It may have a token even if it cannot be read.
        if (session == null) _remove(files.plain);
      }
      if (session != null) await write(key, session);
      return session;
      // A wrong type in the file is an Error.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      _warn('read', error);
      return null;
    }
  }

  /// Fails here, not later, if [text] was altered.
  static Session? _parse(String text) =>
      Session.fromJson(jsonDecode(text))?..describeUser();

  /// Keeps [session], as it is now, as [key].
  Future<void> write(String key, Session session) async {
    final revision = _revise(key);
    final text = jsonEncode(session.toJson());
    try {
      final files = _files(key);
      if (files == null) {
        throw const FileSystemException('There is no home directory');
      }
      SessionCipher? cipher;
      Object? failure;
      try {
        // With the key at hand nothing is waited for.
        cipher = _cipher ?? await _open(create: true);
      } on Object catch (error) {
        failure = error;
      }
      if (_revisions[key] != revision) return;
      if (cipher != null) {
        _replace(files.encrypted, cipher.encrypt(text, name: key));
        _remove(files.plain);
      } else if (_allowUnencrypted()) {
        _replace(files.plain, utf8.encode(text));
        _remove(files.encrypted);
      } else {
        // What is there is of an earlier session.
        _remove(files.encrypted);
        _remove(files.plain);
        // Once: the tokens change every hour.
        if (!_warnedOfMemory) {
          _warnedOfMemory = true;
          _warn('saved, and will end with the app', failure!);
        }
      }
    } on Exception catch (error) {
      _warn('saved', error);
    }
  }

  /// Forgets the session kept as [key]. The files are gone when this returns,
  /// before the future completes.
  Future<void> delete(String key) async {
    _revise(key);
    try {
      final files = _files(key);
      if (files == null) return;
      _remove(files.encrypted);
      _remove(files.plain);
    } on Exception catch (error) {
      _warn('deleted', error);
    }
  }

  int _revise(String key) => _revisions[key] = (_revisions[key] ?? 0) + 1;

  /// The cipher with the key in the keyring; `null` if there is no key, unless
  /// [create] is set. It throws if the keyring cannot be used.
  Future<SessionCipher?> _open({required bool create}) {
    final request = _lastRequest.then((_) async {
      if (_cipher case final cipher?) return cipher;
      final key = await _keyring.key(create: create);
      return _cipher = key == null ? null : SessionCipher(key);
    });
    _lastRequest = request.then((_) {}, onError: (_) {});
    return request.timeout(timeout);
  }

  /// Never leaves half a [file], even if the app is killed.
  void _replace(File file, List<int> bytes) {
    _protect(file.parent);
    File('${file.path}.$pid.tmp')
      ..writeAsBytesSync(bytes, flush: true)
      ..renameSync(file.path);
  }

  static void _remove(File file) {
    if (file.existsSync()) file.deleteSync();
  }

  /// Closes [directory] to the other users before anything is written in it.
  void _protect(Directory directory) {
    directory.createSync(recursive: true);
    bool isOpen() => directory.statSync().mode & 0x3f != 0;
    if (!isOpen()) return;
    Process.runSync('chmod', ['700', directory.path]);
    if (isOpen()) {
      throw FileSystemException('Other users can read it', directory.path);
    }
  }

  void _warn(String action, Object error) => debugPrint(
    'firebase_auth_desktop_rest: the session could not be $action: $error',
  );
}
