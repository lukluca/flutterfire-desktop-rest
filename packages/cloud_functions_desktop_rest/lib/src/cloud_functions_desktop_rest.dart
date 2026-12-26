import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_functions_desktop_rest/src/callable_codec.dart';
import 'package:cloud_functions_desktop_rest/src/missing_source_warning.dart';
import 'package:cloud_functions_desktop_rest/src/withheld_token_warning.dart';
import 'package:cloud_functions_platform_interface/cloud_functions_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

/// Returns the ID token of the user signed in to an app, `null` when nobody is.
typedef IdTokenSource = Future<String?> Function(FirebaseApp app);

/// A [FirebaseFunctionsPlatform] that calls the functions over HTTPS.
///
/// Not supported: App Check tokens (neither platform has an attestation
/// provider) and streaming.
class CloudFunctionsRest extends FirebaseFunctionsPlatform {
  /// Creates the implementation; [client] replaces the HTTP client in tests.
  CloudFunctionsRest({
    FirebaseApp? app,
    String region = 'us-central1',
    http.Client? client,
  }) : this._(app, region, client == null ? http.Client.new : () => client);

  CloudFunctionsRest._(super.app, super.region, this._openClient);

  /// Makes this the implementation `FirebaseFunctions` uses. Called by
  /// Flutter's generated plugin registrant.
  static void registerWith() {
    FirebaseFunctionsPlatform.instance = CloudFunctionsRest();
  }

  /// Where the ID token sent with each call comes from. While it is `null`, the
  /// default, calls carry no token, even when a user is signed in, and debug
  /// builds warn once.
  ///
  /// This package does not depend on `firebase_auth`. An app that uses it sets:
  ///
  /// ```dart
  /// CloudFunctionsRest.idTokenSource = (app) async =>
  ///     await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();
  /// ```
  ///
  /// An [Exception] it throws fails the call with a
  /// [FirebaseFunctionsException]: `unavailable` for a network failure or a
  /// timeout, `unauthenticated` for the rest. An [Error] is not caught.
  static IdTokenSource? idTokenSource;

  final http.Client Function() _openClient;

  /// Opened at the first call: [registerWith] runs before `main()`, where the
  /// app may set the `HttpOverrides` that a client reads when it is created.
  late final http.Client _client = _openClient();

  @override
  FirebaseFunctionsPlatform delegateFor({
    required String region,
    FirebaseApp? app,
  }) => CloudFunctionsRest._(app, region, () => _client);

  @override
  HttpsCallablePlatform httpsCallable(
    String? origin,
    String name,
    HttpsCallableOptions options,
  ) => _RestHttpsCallable(this, origin, name, options, null);

  @override
  HttpsCallablePlatform httpsCallableWithUri(
    String? origin,
    Uri uri,
    HttpsCallableOptions options,
  ) => _RestHttpsCallable(this, origin, null, options, uri);
}

class _RestHttpsCallable extends HttpsCallablePlatform {
  _RestHttpsCallable(
    CloudFunctionsRest super.functions,
    super.origin,
    super.name,
    super.options,
    super.uri,
  ) : _functions = functions;

  final CloudFunctionsRest _functions;

  @override
  Future<dynamic> call([dynamic parameters]) async {
    final timedOut = Completer<void>();
    try {
      return await _send(
        parameters as Object?,
        timedOut,
      ).timeout(options.timeout);
    } on TimeoutException catch (_, stackTrace) {
      // `timeout` only stops waiting: this closes the connection.
      timedOut.complete();
      _fail('deadline-exceeded', 'The call timed out.', stackTrace);
    }
  }

  Future<Object?> _send(Object? parameters, Completer<void> timedOut) async {
    final url = _url();
    final request =
        http.AbortableRequest('POST', url, abortTrigger: timedOut.future)
          // A redirect would carry the token to another address.
          ..followRedirects = false
          ..headers['Content-Type'] = 'application/json'
          ..body = jsonEncode({'data': encodeCallableValue(parameters)});
    final String? token;
    if (_mayCarryToken(url)) {
      token = await _idToken();
    } else {
      token = null;
      // Without a source there is no token to hold back.
      CloudFunctionsRest.idTokenSource == null
          ? warnOfMissingSource()
          : warnOfWithheldToken(url);
    }
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    // The caller already has its error: the function must not run after it.
    if (timedOut.isCompleted) return null;

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _functions._client.send(request),
      );
    } on Exception catch (error, stackTrace) {
      _fail(
        'unavailable',
        'The function could not be reached: $error',
        stackTrace,
      );
    }
    return _resultOf(response);
  }

  Uri _url() {
    final uri = this.uri;
    if (uri != null) return uri;
    final project = _functions.app!.options.projectId;
    final region = _functions.region;
    final origin = this.origin;
    return origin == null
        ? Uri.https('$region-$project.cloudfunctions.net', '/$name')
        : Uri.parse('$origin/$project/$region/$name');
  }

  /// A token goes out over HTTPS, or to this machine (the emulator).
  bool _mayCarryToken(Uri url) =>
      url.isScheme('https') ||
      functions.allowInsecureTokenAttachment ||
      const {'localhost', '127.0.0.1', '::1'}.contains(url.host);

  Future<String?> _idToken() async {
    final source = CloudFunctionsRest.idTokenSource;
    if (source == null) {
      warnOfMissingSource();
      return null;
    }
    try {
      return await source(_functions.app!);
    } on FirebaseException catch (error, stackTrace) {
      _fail(
        error.code == 'network-request-failed'
            ? 'unavailable'
            : 'unauthenticated',
        'The ID token could not be read: ${error.code}',
        stackTrace,
      );
    } on Exception catch (error, stackTrace) {
      // The source belongs to the app: it can throw anything.
      _fail(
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

  Object? _resultOf(http.Response response) {
    final body = _bodyOf(response);
    final error = body?['error'];
    if (error is Map<String, Object?>) {
      final code = codeForErrorStatus(error['status']) ?? 'internal';
      final message = error['message'];
      _fail(
        code,
        message is String ? message : code,
        StackTrace.current,
        details: _detailsOf(error),
      );
    }
    if (response.statusCode != 200) {
      final code = codeForHttpStatus(response.statusCode);
      _fail(code, code, StackTrace.current);
    }
    if (body == null || !body.containsKey('result')) {
      _fail('internal', 'The response has no result.', StackTrace.current);
    }
    return _decoded(body['result']);
  }

  /// The details of [error], `null` when they cannot be read: its code and
  /// message matter more.
  Object? _detailsOf(Map<String, Object?> error) {
    try {
      return decodeCallableValue(error['details']);
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?>? _bodyOf(http.Response response) {
    try {
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      return body is Map<String, Object?> ? body : null;
    } on FormatException {
      return null;
    }
  }

  Object? _decoded(Object? value) {
    try {
      return decodeCallableValue(value);
    } on FormatException catch (_, stackTrace) {
      _fail('internal', 'The response cannot be read.', stackTrace);
    }
  }
}

Never _fail(
  String code,
  String message,
  StackTrace stackTrace, {
  Object? details,
}) => Error.throwWithStackTrace(
  FirebaseFunctionsException(
    code: code,
    message: message,
    details: details,
    stackTrace: stackTrace,
  ),
  stackTrace,
);
