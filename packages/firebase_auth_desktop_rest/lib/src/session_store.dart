import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth_desktop_rest/src/session.dart';
import 'package:flutter/foundation.dart';

/// Keeps the sessions across restarts, a file each, in a directory that only
/// the user of the system can open.
///
/// It works synchronously: `FirebaseAuth.currentUser` must be right as soon as
/// `Firebase.initializeApp` returns. When it fails the session just does not
/// outlive the app.
class SessionStore {
  /// Uses [directory], or by default one for this executable in the data
  /// directory of the user.
  SessionStore([Directory? directory])
    : _directory =
          directory ??
          defaultDirectory(Platform.environment, Platform.resolvedExecutable);

  final Directory? _directory;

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

  File? _file(String key) => switch (_directory) {
    final directory? => File(
      '${directory.path}/${Uri.encodeComponent(key)}.json',
    ),
    null => null,
  };

  /// The session kept as [key], `null` if there is none that can be read.
  Session? read(String key) {
    try {
      final file = _file(key);
      if (file == null || !file.existsSync()) return null;
      final session = Session.fromJson(jsonDecode(file.readAsStringSync()));
      // Fails here, not later, if the file was altered.
      return session?..describeUser();
      // A wrong type in the file is an Error.
      // ignore: avoid_catches_without_on_clauses
    } catch (error) {
      _warn('read', error);
      return null;
    }
  }

  /// Keeps [session] as [key].
  void write(String key, Session session) {
    try {
      final file = _file(key);
      if (file == null) {
        throw const FileSystemException('There is no home directory');
      }
      _protect(file.parent);
      // Never leaves half a file, even if the app is killed.
      File('${file.path}.$pid.tmp')
        ..writeAsStringSync(jsonEncode(session.toJson()), flush: true)
        ..renameSync(file.path);
    } on Exception catch (error) {
      _warn('saved', error);
    }
  }

  /// Forgets the session kept as [key].
  void delete(String key) {
    try {
      final file = _file(key);
      if (file != null && file.existsSync()) file.deleteSync();
    } on Exception catch (error) {
      _warn('deleted', error);
    }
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
