import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
// The only way to tell that no Dart implementation has replaced the default.
// ignore: implementation_imports
import 'package:firebase_auth_platform_interface/src/method_channel/method_channel_firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Whether the warning was already printed; tests set it back.
@visibleForTesting
bool warnedOfMissingAuth = false;

/// In debug mode, warns once if `firebase_auth` has no implementation here, as
/// then it never has a user and the calls go out without an ID token.
void warnIfAuthIsMissing() {
  if (!kDebugMode || warnedOfMissingAuth || !_authIsMissing) return;
  warnedOfMissingAuth = true;
  debugPrint(
    'cloud_functions_rest: firebase_auth has no implementation on this '
    'platform, so functions are called without an ID token. If your app signs '
    'users in, set CloudFunctionsRest.idTokenSource before the first call; '
    'if it does not, set it to (_) async => null to silence this warning.',
  );
}

/// The method channel is the default on every platform, but on Linux the
/// official plugin has nothing at its other end.
bool get _authIsMissing =>
    defaultTargetPlatform == TargetPlatform.linux &&
    FirebaseAuthPlatform.instance is MethodChannelFirebaseAuth;
