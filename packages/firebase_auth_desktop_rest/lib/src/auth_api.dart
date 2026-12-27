import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth_desktop_rest/src/auth_errors.dart';
import 'package:http/http.dart' as http;

/// The REST APIs of Firebase Authentication: Identity Toolkit for the accounts
/// and Secure Token for the refresh of the ID token.
class AuthApi {
  /// Creates the client of the project of [apiKey].
  AuthApi(this.apiKey, this._client);

  /// Identifies the project.
  final String apiKey;

  /// Read at the first request: it must not be opened before.
  final http.Client Function() _client;

  /// The address of the Auth emulator, `null` for the real service.
  ({String host, int port})? emulator;

  /// The language of the emails, `null` for the default of the project.
  String? languageCode;

  /// How long a request may take.
  static const timeout = Duration(seconds: 30);

  /// Calls `accounts:<method>`, or `accounts/<method>` if [method] is one of a
  /// resource, such as `mfaSignIn:finalize`: those are in the version 2.
  Future<Map<String, Object?>> accounts(
    String method,
    Map<String, Object?> body,
  ) => _post(
    'identitytoolkit.googleapis.com',
    method.contains(':') ? '/v2/accounts/$method' : '/v1/accounts:$method',
    'application/json',
    // The server refuses a null.
    jsonEncode({...body}..removeWhere((_, value) => value == null)),
  );

  /// Exchanges [refreshToken] for new tokens.
  Future<Map<String, Object?>> refresh(String refreshToken) => _post(
    'securetoken.googleapis.com',
    '/v1/token',
    'application/x-www-form-urlencoded',
    Uri(
      queryParameters: {
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
      },
    ).query,
  );

  Future<Map<String, Object?>> _post(
    String host,
    String path,
    String contentType,
    String body,
  ) async {
    final emulator = this.emulator;
    final query = {'key': apiKey};
    final url = emulator == null
        ? Uri.https(host, path, query)
        : Uri(
            scheme: 'http',
            host: emulator.host,
            port: emulator.port,
            path: '/$host$path',
            queryParameters: query,
          );
    final timedOut = Completer<void>();
    final request =
        http.AbortableRequest('POST', url, abortTrigger: timedOut.future)
          // A redirect would carry the tokens to another address.
          ..followRedirects = false
          ..headers['Content-Type'] = contentType
          ..body = body;
    if (languageCode case final language?) {
      request.headers['X-Firebase-Locale'] = language;
    }

    final http.Response response;
    try {
      response = await _client()
          .send(request)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      timedOut.complete();
      throw localError('network-request-failed', 'The request timed out.');
    } on Exception catch (error) {
      throw localError(
        'network-request-failed',
        'The server could not be reached: $error',
      );
    }
    return _resultOf(response);
  }

  Map<String, Object?> _resultOf(http.Response response) {
    Object? body;
    try {
      body = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    if (body case {'error': {'message': final String message}}) {
      throw authError(message);
    }
    if (response.statusCode != 200 || body is! Map<String, Object?>) {
      throw localError(
        'internal-error',
        'The server gave an answer that cannot be read '
            '(HTTP ${response.statusCode}).',
      );
    }
    return body;
  }
}
