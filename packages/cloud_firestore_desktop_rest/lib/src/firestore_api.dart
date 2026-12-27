import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore_desktop_rest/src/firestore_errors.dart';
import 'package:cloud_firestore_desktop_rest/src/firestore_values.dart';
import 'package:cloud_firestore_desktop_rest/src/missing_source_warning.dart';
import 'package:cloud_firestore_desktop_rest/src/withheld_token_warning.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

/// The [REST API](https://firebase.google.com/docs/firestore/reference/rest) of
/// one database.
class FirestoreApi {
  /// Creates the client of the database [databaseId] of [projectId].
  FirestoreApi({
    required this._client,
    required String projectId,
    required String databaseId,
    required this._idTokenSource,
  }) : _database = 'projects/$projectId/databases/$databaseId';

  /// The address of the real service.
  static final Uri defaultOrigin = Uri.https('firestore.googleapis.com');

  /// How long a request may take.
  static const timeout = Duration(seconds: 30);

  /// Read at the first request: it must not be opened before.
  final http.Client Function() _client;

  final String _database;

  /// Read at each request: the app can set it at any time.
  final Future<String?> Function()? Function() _idTokenSource;

  /// Where the requests go: the real service or an emulator.
  Uri origin = defaultOrigin;

  /// The full name of the document at [path].
  String nameOf(String path) => '$_database/documents/$path';

  /// The data of the document at [path], `null` when it does not exist.
  ///
  /// Not with the `get` method, where a database that does not exist gives the
  /// same 404 as a document that does not.
  Future<Map<String, Object?>?> read(String path) => _post(
    'batchGet',
    {
      'documents': [nameOf(path)],
    },
    (body) {
      for (final item in body is List<Object?> ? body : const <Object?>[]) {
        switch (item) {
          case {'missing': _}:
            return null;
          case {'found': final Map<String, Object?> document}:
            // A document without fields has no `fields`.
            return decodeFields(
              document['fields'] as Map<String, Object?>? ?? const {},
            );
        }
      }
      throw const FormatException('No document');
    },
  );

  /// Applies one [write].
  Future<void> commit(Map<String, Object?> write) => _post(
    'commit',
    {
      'writes': [write],
    },
    (body) {
      if (body is! Map<String, Object?>) throw const FormatException();
    },
  );

  /// Calls [method] and returns what [read] finds in the decoded answer.
  Future<T> _post<T>(
    String method,
    Map<String, Object?> body,
    T Function(Object? body) read,
  ) async {
    final timedOut = Completer<void>();
    final http.Response response;
    try {
      response = await _send(
        method,
        jsonEncode(body),
        timedOut,
      ).timeout(timeout);
    } on TimeoutException catch (_, stackTrace) {
      // `timeout` only stops waiting: this closes the connection.
      timedOut.complete();
      fail('deadline-exceeded', 'The request timed out.', stackTrace);
    }

    final answer = _decoded(response);
    if (errorOf(answer) case final error?) {
      fail(error.code, error.message, StackTrace.current);
    }
    if (response.statusCode != 200) {
      final code = codeForHttpStatus(response.statusCode);
      fail(code, 'HTTP ${response.statusCode}', StackTrace.current);
    }
    try {
      return read(answer);
    } on FormatException catch (_, stackTrace) {
      fail('internal', 'The answer cannot be read.', stackTrace);
    }
  }

  Future<http.Response> _send(
    String method,
    String body,
    Completer<void> timedOut,
  ) async {
    final url = origin.replace(path: '/v1/$_database/documents:$method');
    final request =
        http.AbortableRequest('POST', url, abortTrigger: timedOut.future)
          // A redirect would carry the token to another address.
          ..followRedirects = false
          ..headers['Content-Type'] = 'application/json'
          ..body = body;
    final token = await _idTokenFor(url);
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    // The caller already has its error: nothing must be written after it.
    if (timedOut.isCompleted) throw TimeoutException(null);

    try {
      return await http.Response.fromStream(await _client().send(request));
    } on Exception catch (error, stackTrace) {
      fail('unavailable', 'Firestore could not be reached: $error', stackTrace);
    }
  }

  /// A token goes out over HTTPS, or to this machine (the emulator).
  static bool _mayCarryToken(Uri url) =>
      url.isScheme('https') ||
      const {'localhost', '127.0.0.1', '::1'}.contains(url.host);

  Future<String?> _idTokenFor(Uri url) async {
    final source = _idTokenSource();
    if (source == null) {
      warnOfMissingSource();
      return null;
    }
    if (!_mayCarryToken(url)) {
      warnOfWithheldToken(url);
      return null;
    }
    try {
      return await source();
    } on FirebaseException catch (error, stackTrace) {
      fail(
        error.code == 'network-request-failed'
            ? 'unavailable'
            : 'unauthenticated',
        'The ID token could not be read: ${error.code}',
        stackTrace,
      );
    } on Exception catch (error, stackTrace) {
      // The source belongs to the app: it can throw anything.
      fail(
        error is http.ClientException ||
                error is SocketException ||
                error is TimeoutException
            ? 'unavailable'
            : 'unauthenticated',
        'The ID token could not be read: $error',
        stackTrace,
      );
    }
  }

  static Object? _decoded(http.Response response) {
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      return null;
    }
  }
}
