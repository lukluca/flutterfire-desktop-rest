/// `firebase_core` for Linux in pure Dart.
library;

import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart';
import 'package:flutter/foundation.dart';

/// A [FirebasePlatform] that keeps the apps and their options in memory. The
/// options must be passed to `Firebase.initializeApp`: there is no native
/// configuration file to read them from.
class FirebaseCoreRest extends FirebasePlatform {
  /// Makes this the implementation `Firebase` uses. Called by Flutter's
  /// generated plugin registrant.
  static void registerWith() {
    FirebasePlatform.instance = FirebaseCoreRest();
  }

  /// What the other packages have to prepare for each new app, such as the user
  /// signed in when the last run ended. `Firebase.initializeApp` waits for all
  /// of them, so none must take long; one that fails is reported and ignored.
  static final Set<Future<void> Function(FirebaseAppPlatform app)>
  initializers = {};

  final Map<String, _RestFirebaseApp> _apps = {};

  @override
  List<FirebaseAppPlatform> get apps => _apps.values.toList(growable: false);

  @override
  Future<FirebaseAppPlatform> initializeApp({
    String? name,
    FirebaseOptions? options,
  }) async {
    final appName = name ?? defaultFirebaseAppName;
    final existing = _apps[appName];
    if (existing != null) {
      if (options != null && !_sameProject(options, existing.options)) {
        throw duplicateApp(appName);
      }
      await existing.ready;
      return existing;
    }
    if (options == null) throw coreNotInitialized();
    final app = _apps[appName] = _RestFirebaseApp(
      appName,
      options,
      onDelete: () => _apps.remove(appName),
    );
    await (app.ready = _prepare(app));
    return app;
  }

  static Future<void> _prepare(FirebaseAppPlatform app) => Future.wait([
    for (final initializer in initializers)
      Future.sync(() => initializer(app)).catchError(
        (Object error, StackTrace stack) => FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            library: 'firebase_core_desktop_rest',
          ),
        ),
      ),
  ]);

  @override
  FirebaseAppPlatform app([String name = defaultFirebaseAppName]) =>
      _apps[name] ?? (throw noAppExists(name));

  /// The comparison the official implementation makes: an option left out of
  /// [requested] is not a difference.
  static bool _sameProject(
    FirebaseOptions requested,
    FirebaseOptions existing,
  ) =>
      requested.apiKey == existing.apiKey &&
      (requested.databaseURL == null ||
          requested.databaseURL == existing.databaseURL) &&
      (requested.storageBucket == null ||
          requested.storageBucket == existing.storageBucket);
}

class _RestFirebaseApp extends FirebaseAppPlatform {
  _RestFirebaseApp(super.name, super.options, {required this.onDelete});

  final void Function() onDelete;

  /// Completes when the [FirebaseCoreRest.initializers] have.
  Future<void> ready = Future.value();

  @override
  bool get isAutomaticDataCollectionEnabled => false;

  @override
  Future<void> delete() async {
    if (name == defaultFirebaseAppName) throw noDefaultAppDelete();
    onDelete();
  }

  /// Nothing is collected here, so there is nothing to switch.
  @override
  Future<void> setAutomaticDataCollectionEnabled(bool enabled) async {}

  /// Nothing is held here that memory pressure could release.
  @override
  Future<void> setAutomaticResourceManagementEnabled(bool enabled) async {}
}
