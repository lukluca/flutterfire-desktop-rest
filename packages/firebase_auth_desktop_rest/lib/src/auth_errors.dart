import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';

/// The codes of the official plugin for the errors of the server whose name
/// differs. The others are the name of the server in lower case, with dashes.
const _codes = {
  'ADMIN_ONLY_OPERATION': 'admin-restricted-operation',
  'CREDENTIAL_MISMATCH': 'custom-token-mismatch',
  'CREDENTIAL_TOO_OLD_LOGIN_AGAIN': 'requires-recent-login',
  'EMAIL_EXISTS': 'email-already-in-use',
  'EMAIL_NOT_FOUND': 'user-not-found',
  'EXPIRED_OOB_CODE': 'expired-action-code',
  'FEDERATED_USER_ID_ALREADY_LINKED': 'credential-already-in-use',
  'INVALID_CODE': 'invalid-verification-code',
  'INVALID_CREDENTIAL_OR_PROVIDER_ID': 'invalid-credential',
  'INVALID_ID_TOKEN': 'invalid-user-token',
  'INVALID_IDENTIFIER': 'invalid-email',
  'INVALID_IDP_RESPONSE': 'invalid-credential',
  'INVALID_LOGIN_CREDENTIALS': 'invalid-credential',
  'INVALID_MFA_PENDING_CREDENTIAL': 'invalid-multi-factor-session',
  'INVALID_OOB_CODE': 'invalid-action-code',
  'INVALID_PASSWORD': 'wrong-password',
  'INVALID_PENDING_TOKEN': 'invalid-credential',
  'INVALID_REFRESH_TOKEN': 'user-token-expired',
  'MFA_ENROLLMENT_NOT_FOUND': 'multi-factor-info-not-found',
  'MISSING_MFA_ENROLLMENT_ID': 'missing-multi-factor-info',
  'MISSING_MFA_PENDING_CREDENTIAL': 'missing-multi-factor-session',
  'PASSWORD_LOGIN_DISABLED': 'operation-not-allowed',
  'RESET_PASSWORD_EXCEED_LIMIT': 'too-many-requests',
  'SECOND_FACTOR_EXISTS': 'second-factor-already-in-use',
  'SECOND_FACTOR_LIMIT_EXCEEDED': 'maximum-second-factor-count-exceeded',
  'TOKEN_EXPIRED': 'user-token-expired',
  'TOO_MANY_ATTEMPTS_TRY_LATER': 'too-many-requests',
  'UNAUTHORIZED_DOMAIN': 'unauthorized-continue-uri',
  'USER_NOT_FOUND': 'user-token-expired',
};

final _serverError = RegExp(
  r'^([A-Z][A-Z0-9_]+)(?:\s*:\s*(.*))?$',
  dotAll: true,
);

/// The exception for the [message] of a server error, such as
/// `WEAK_PASSWORD : Password should be at least 6 characters`.
FirebaseAuthException authError(
  String message, {
  String? email,
  AuthCredential? credential,
}) {
  final match = _serverError.firstMatch(message);
  final name = match?.group(1);
  final String code;
  if (name != null) {
    code = _codes[name] ?? name.toLowerCase().replaceAll('_', '-');
  } else if (message.startsWith('API key not valid')) {
    code = 'invalid-api-key';
  } else if (message.startsWith('Requests ')) {
    // "Requests from referer <empty> are blocked.": a restriction of the key.
    code = 'app-not-authorized';
  } else {
    code = 'internal-error';
  }
  return FirebaseAuthException(
    code: code,
    message: match?.group(2) ?? message,
    email: email,
    credential: credential,
  );
}

/// An exception that does not come from an error of the server.
FirebaseAuthException localError(String code, String message) =>
    FirebaseAuthException(code: code, message: message);
