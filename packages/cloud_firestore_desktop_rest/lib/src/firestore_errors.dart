import 'package:firebase_core/firebase_core.dart';

const _codes = {
  'cancelled',
  'unknown',
  'invalid-argument',
  'deadline-exceeded',
  'not-found',
  'already-exists',
  'permission-denied',
  'resource-exhausted',
  'failed-precondition',
  'aborted',
  'out-of-range',
  'unimplemented',
  'internal',
  'unavailable',
  'data-loss',
  'unauthenticated',
};

/// The error in the decoded [body] of an answer, `null` when there is none.
///
/// The methods that stream their answer, such as `batchGet`, put it in a list.
({String code, String message})? errorOf(Object? body) {
  for (final item in body is List<Object?> ? body : [body]) {
    if (item case {'error': final Map<String, Object?> error}) {
      final code = _codeForStatus(error['status']);
      final message = error['message'];
      return (code: code, message: message is String ? message : code);
    }
  }
  return null;
}

/// `NOT_FOUND` is `not-found`.
String _codeForStatus(Object? status) {
  final code = '$status'.toLowerCase().replaceAll('_', '-');
  return _codes.contains(code) ? code : 'unknown';
}

/// The error code of a failed answer with no usable error in its body.
String codeForHttpStatus(int status) => switch (status) {
  400 => 'invalid-argument',
  401 => 'unauthenticated',
  403 => 'permission-denied',
  404 => 'not-found',
  409 => 'aborted',
  429 => 'resource-exhausted',
  499 => 'cancelled',
  500 => 'internal',
  501 => 'unimplemented',
  503 => 'unavailable',
  504 => 'deadline-exceeded',
  _ => 'unknown',
};

/// Throws the exception that `cloud_firestore` throws on every platform.
Never fail(String code, String message, StackTrace stackTrace) =>
    Error.throwWithStackTrace(
      FirebaseException(
        plugin: 'cloud_firestore',
        code: code,
        message: message,
        stackTrace: stackTrace,
      ),
      stackTrace,
    );
