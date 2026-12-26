import 'package:flutter/foundation.dart';

/// Whether the warning was already printed; tests set it back.
@visibleForTesting
bool warnedOfWithheldToken = false;

/// In debug mode, warns once that the calls to [url] go out without an ID
/// token because it would travel over plain HTTP to another machine.
void warnOfWithheldToken(Uri url) {
  if (!kDebugMode || warnedOfWithheldToken) return;
  warnedOfWithheldToken = true;
  debugPrint(
    'cloud_functions_desktop_rest: functions on ${url.host} are called without '
    'an ID token, even when a user is signed in, because it would travel over '
    'plain HTTP to another machine. If you trust the network, for example '
    'with the emulator on another host, set allowInsecureTokenAttachment to '
    'true on the FirebaseFunctions instance to send it.',
  );
}
