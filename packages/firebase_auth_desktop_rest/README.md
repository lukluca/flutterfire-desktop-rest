# firebase_auth_desktop_rest

[`firebase_auth`](https://pub.dev/packages/firebase_auth) for Linux in pure Dart, over the [REST APIs of Firebase Authentication](https://firebase.google.com/docs/reference/rest/auth).

Unofficial: not made or endorsed by Google. Part of [flutterfire-desktop-rest](https://github.com/lukluca/flutterfire-desktop-rest).

## Platforms

| Linux | Windows |
| :-: | :-: |
| yes | no, use the official plugin |

## Setup

Add the package next to `firebase_auth`, with [`firebase_core_desktop_rest`](https://pub.dev/packages/firebase_core_desktop_rest). Flutter registers them by itself on Linux.

```yaml
dependencies:
  firebase_auth: ^7.1.0
  firebase_auth_desktop_rest: ^0.1.0
  firebase_core: ^5.2.0
  firebase_core_desktop_rest: ^0.1.0
```

Then use `FirebaseAuth` as usual:

```dart
await FirebaseAuth.instance.signInWithEmailAndPassword(
  email: 'ada@example.com',
  password: '...',
);
```

## What works

- **Sign-in:** anonymous, email and password, email link, custom token, and `signInWithCredential` with the tokens of a provider such as Google, which the app obtains by itself.
- **Session:** refresh of the ID token, `authStateChanges`, `idTokenChanges`, `userChanges`, sign-out.
- **User:** reload, profile, password, link and unlink, reauthentication, deletion.
- **Multi-factor authentication** with an authenticator app (TOTP): enrollment, removal, and sign-in with a code. TOTP must be [enabled in the project](https://firebase.google.com/docs/auth/web/totp-mfa).
- **Emails:** verification, password reset, change of address, action codes.
- **Auth emulator**, tenants and the language of the emails.

## Where the session is kept

The user stays signed in across restarts. The session, with its refresh token, is a file in `$XDG_DATA_HOME/firebase_auth_desktop_rest/<executable>` (by default under `~/.local/share`). Only the user of the system can open that directory, but **the file is not encrypted**: any program run by the same user can read it.

To keep the session in memory only, before the sign-in:

```dart
await FirebaseAuth.instance.setPersistence(Persistence.NONE);
```

## Limits

- **Sign-in in a browser window** (`signInWithProvider`, `signInWithPopup`) and **phone numbers** are not implemented: their methods throw an `UnimplementedError`.
- **SMS as a second factor** is not supported, only TOTP is. If an account has both, the resolver lists only the TOTP factors. If it has only SMS, it cannot sign in: the error is a `FirebaseAuthException` with the code `second-factor-required`, without a resolver.
- **API key:** one restricted to some websites or mobile apps is refused with `app-not-authorized`.
- **App Check:** no token is sent. A project that enforces it for Authentication refuses the requests.
- **`User.refreshToken`** is empty, as on the other native platforms.
