# cloud_functions_rest

[`cloud_functions`](https://pub.dev/packages/cloud_functions) for Linux and Windows in pure Dart, over the [HTTPS protocol of callable functions](https://firebase.google.com/docs/functions/callable-reference).

Unofficial: not made or endorsed by Google. Part of [flutterfire-desktop-rest](https://github.com/lukluca/flutterfire-desktop-rest).

## Platforms

| Linux | Windows |
| :-: | :-: |
| yes | yes |

## Setup

Add the package next to `cloud_functions`, pinned to a commit. Flutter registers it by itself on Linux and Windows.

```yaml
dependencies:
  cloud_functions: ^7.1.0
  cloud_functions_rest:
    git:
      url: https://github.com/lukluca/flutterfire-desktop-rest
      ref: <commit>
      path: packages/cloud_functions_rest
  firebase_core: ^5.2.0
  firebase_core_rest: # needed on Linux
    git:
      url: https://github.com/lukluca/flutterfire-desktop-rest
      ref: <commit>
      path: packages/firebase_core_rest
```

Linux also needs [`firebase_core_rest`](https://github.com/lukluca/flutterfire-desktop-rest/tree/main/packages/firebase_core_rest); an app that does not target Linux can leave it out. Then use `FirebaseFunctions` as usual:

```dart
final result = await FirebaseFunctions.instance
    .httpsCallable('hello')
    .call<Object?>({'name': 'Ada'});
```

### ID token

Calls carry no ID token until `CloudFunctionsRest.idTokenSource` is set, before the first call; a debug build prints a warning if it is not. This package does not depend on `firebase_auth`. Where that has an implementation (Windows, today), use its current user:

```dart
CloudFunctionsRest.idTokenSource = (app) async =>
    await FirebaseAuth.instanceFor(app: app).currentUser?.getIdToken();
```

Elsewhere (Linux, today), return a token obtained another way. An app that signs nobody in can set `(_) async => null` to silence the warning.

## Limits

- **App Check:** no token is sent, because neither platform has an attestation provider. A function that enforces App Check refuses these calls.
- **Streaming callables** are not implemented.
- **Large unsigned integers:** a `UInt64Value` above 9223372036854775807, the largest Dart `int`, is returned as a `BigInt`; smaller ones are an `int`. A `BigInt` can be received but not sent: `cloud_functions` does not accept it as a parameter, so send it as a `String`.
- **Tokens over plain HTTP** are sent only to this machine (the emulator), unless `allowInsecureTokenAttachment` is set; a debug build prints a warning when it holds one back.
