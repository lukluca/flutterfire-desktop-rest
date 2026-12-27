import 'dart:async';
import 'dart:io';

import 'package:firebase_auth_desktop_rest/src/auth_errors.dart';

/// Opens [url], an `otpauth:` one, in the app that the desktop has for it.
/// In tests [command] replaces `xdg-open`.
Future<void> openOtpUrl(String url, {String command = 'xdg-open'}) async {
  // Anything else would open another program.
  if (Uri.tryParse(url)?.scheme != 'otpauth') {
    throw ArgumentError('Not an otpauth: URL');
  }
  int exitCode;
  try {
    final process = await Process.start(command, [url]);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    // On some desktops the command lasts as long as the app it opens.
    exitCode = await process.exitCode.timeout(
      const Duration(seconds: 5),
      onTimeout: () => 0,
    );
  } on ProcessException {
    exitCode = -1;
  }
  if (exitCode != 0) {
    throw localError(
      'internal-error',
      'No app could be opened for the one-time passwords.',
    );
  }
}
