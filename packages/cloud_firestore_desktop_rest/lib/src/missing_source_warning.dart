import 'package:flutter/foundation.dart';

/// Whether the warning was already printed; tests set it back.
@visibleForTesting
bool warnedOfMissingSource = false;

/// In debug mode, warns once that the requests go out without an ID token
/// because no source is set.
void warnOfMissingSource() {
  if (!kDebugMode || warnedOfMissingSource) return;
  warnedOfMissingSource = true;
  debugPrint(
    'cloud_firestore_desktop_rest: CloudFirestoreRest.idTokenSource is not '
    'set, so the Security Rules see nobody signed in. If your app signs users '
    'in, set it before the first request; if it does not, set it to '
    '(_) async => null to silence this warning.',
  );
}
