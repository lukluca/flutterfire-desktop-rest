import 'dart:math';

import 'package:cloud_firestore_desktop_rest/src/firestore_api.dart';
import 'package:cloud_firestore_desktop_rest/src/firestore_values.dart';
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

/// Returns the ID token of the user signed in to an app, `null` when nobody is.
typedef IdTokenSource = Future<String?> Function(FirebaseApp app);

/// A [FirebaseFirestorePlatform] that talks to the Firestore REST API.
///
/// Only single documents are supported: read, written whole and deleted.
/// Everything else throws an [UnimplementedError].
class CloudFirestoreRest extends FirebaseFirestorePlatform {
  /// Creates the implementation; [client] replaces the HTTP client in tests.
  CloudFirestoreRest({http.Client? client})
    : this._(null, null, client == null ? http.Client.new : () => client);

  CloudFirestoreRest._(FirebaseApp? app, String? databaseId, this._openClient)
    : super(appInstance: app, databaseChoice: databaseId);

  /// Makes this the implementation `FirebaseFirestore` uses. Called by
  /// Flutter's generated plugin registrant.
  static void registerWith() {
    FirebaseFirestorePlatform.instance = CloudFirestoreRest();
    FieldValueFactoryPlatform.instance = _RestFieldValueFactory();
  }

  /// Where the ID token sent with each request comes from. While it is `null`,
  /// the default, requests carry no token, even when a user is signed in, and
  /// debug builds warn once.
  ///
  /// This package does not depend on `firebase_auth`. An app that uses it sets:
  ///
  /// ```dart
  /// CloudFirestoreRest.idTokenSource = (app) async =>
  ///     await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();
  /// ```
  ///
  /// An [Exception] it throws fails the request with a [FirebaseException]:
  /// `unavailable` for a network failure or a timeout, `unauthenticated` for
  /// the rest. An [Error] is not caught.
  static IdTokenSource? idTokenSource;

  final http.Client Function() _openClient;

  /// Opened at the first request: [registerWith] runs before `main()`, where
  /// the app may set the `HttpOverrides` that a client reads when created.
  late final http.Client _client = _openClient();

  late final FirestoreApi _api = FirestoreApi(
    client: () => _client,
    projectId: app.options.projectId,
    databaseId: databaseId,
    idTokenSource: () => switch (idTokenSource) {
      null => null,
      final source => () => source(app),
    },
  );

  // Not the default of `Settings`, which means "enabled" on other platforms.
  Settings _settings = const Settings(persistenceEnabled: false);

  @override
  FirebaseFirestorePlatform delegateFor({
    required FirebaseApp app,
    required String databaseId,
  }) => CloudFirestoreRest._(app, databaseId, () => _client);

  /// `persistenceEnabled` is always false: there is no offline cache.
  @override
  Settings get settings => _settings;

  /// Throws an [UnimplementedError] if [settings] enable the offline cache.
  /// Only `host` and `sslEnabled` have an effect.
  @override
  set settings(Settings settings) {
    if (settings.persistenceEnabled ?? false) {
      throw UnimplementedError(
        'persistenceEnabled: cloud_firestore_desktop_rest has no offline cache',
      );
    }
    _api.origin = switch (settings.host) {
      null => FirestoreApi.defaultOrigin,
      final host => Uri.parse(
        '${settings.sslEnabled ?? true ? 'https' : 'http'}://$host',
      ),
    };
    _settings = settings.copyWith(persistenceEnabled: false);
  }

  @override
  void useEmulator(String host, int port) {
    settings = settings.copyWith(host: '$host:$port', sslEnabled: false);
  }

  @override
  CollectionReferencePlatform collection(String collectionPath) =>
      _RestCollectionReference(this, collectionPath);

  @override
  DocumentReferencePlatform doc(String documentPath) =>
      _RestDocumentReference(this, documentPath);
}

class _RestCollectionReference extends CollectionReferencePlatform {
  _RestCollectionReference(super.firestore, super.path);

  static const _idLength = 20;
  static const _idAlphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  static final _random = Random.secure();

  /// The ones of the base class are empty, and `cloud_firestore` reads these
  /// before it calls [where] and [orderBy]: without them those would fail with
  /// a [TypeError], not with an [UnimplementedError].
  @override
  Map<String, dynamic> get parameters => const {
    'where': <List<dynamic>>[],
    'orderBy': <List<dynamic>>[],
  };

  @override
  DocumentReferencePlatform doc([String? path]) =>
      firestore.doc('${this.path}/${path ?? _newId()}');

  static String _newId() => String.fromCharCodes([
    for (var i = 0; i < _idLength; i++)
      _idAlphabet.codeUnitAt(_random.nextInt(_idAlphabet.length)),
  ]);
}

class _RestDocumentReference extends DocumentReferencePlatform {
  _RestDocumentReference(CloudFirestoreRest super.firestore, super.path)
    : _api = firestore._api;

  final FirestoreApi _api;

  /// The `serverTimestampBehavior` of [options] has nothing to act on: it is
  /// about local writes the server has not confirmed, and there are none.
  @override
  Future<DocumentSnapshotPlatform> get([
    GetOptions options = const GetOptions(),
  ]) async {
    if (options.source == Source.cache) {
      throw UnimplementedError(
        'Source.cache: cloud_firestore_desktop_rest has no offline cache',
      );
    }
    return DocumentSnapshotPlatform(
      firestore,
      path,
      await _api.read(path),
      InternalSnapshotMetadata(hasPendingWrites: false, isFromCache: false),
    );
  }

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) async {
    if (options != null) {
      throw UnimplementedError('set() with SetOptions is not implemented');
    }
    final (:fields, :serverTimestamps) = encodeDocument(data);
    await _api.commit({
      'update': {'name': _api.nameOf(path), 'fields': fields},
      if (serverTimestamps.isNotEmpty)
        'updateTransforms': [
          for (final field in serverTimestamps)
            {'fieldPath': field, 'setToServerValue': 'REQUEST_TIME'},
        ],
    });
  }

  @override
  Future<void> delete() => _api.commit({'delete': _api.nameOf(path)});
}

class _RestFieldValueFactory extends FieldValueFactoryPlatform {
  @override
  dynamic serverTimestamp() => const ServerTimestamp();
}
