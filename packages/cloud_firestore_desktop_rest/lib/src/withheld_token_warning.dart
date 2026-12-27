import 'package:flutter/foundation.dart';

/// Whether the warning was already printed; tests set it back.
@visibleForTesting
bool warnedOfWithheldToken = false;

/// In debug mode, warns once that the requests to [url] go out without an ID
/// token because it would travel over plain HTTP to another machine.
void warnOfWithheldToken(Uri url) {
  if (!kDebugMode || warnedOfWithheldToken) return;
  warnedOfWithheldToken = true;
  debugPrint(
    'cloud_firestore_desktop_rest: the requests to ${url.host} go out without '
    'an ID token, even when a user is signed in, because it would travel over '
    'plain HTTP to another machine. With an emulator on another host, forward '
    'its port to this machine.',
  );
}
