import 'package:flutter/foundation.dart';

/// Whether the warning was already printed; tests set it back.
@visibleForTesting
bool warnedOfMissingSource = false;

/// In debug mode, warns once that the calls go out without an ID token because
/// no source is set.
void warnOfMissingSource() {
  if (!kDebugMode || warnedOfMissingSource) return;
  warnedOfMissingSource = true;
  debugPrint(
    'cloud_functions_desktop_rest: CloudFunctionsRest.idTokenSource is not '
    'set, so functions are called without an ID token. If your app signs '
    'users in, set it before the first call; if it does not, set it to '
    '(_) async => null to silence this warning.',
  );
}
