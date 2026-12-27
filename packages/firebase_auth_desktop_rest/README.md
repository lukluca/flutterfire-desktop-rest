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

The user stays signed in across restarts. The session, with its refresh token, is an encrypted file in `$XDG_DATA_HOME/firebase_auth_desktop_rest/<executable>` (by default under `~/.local/share`), which only the user of the system can open. The key is in the keyring of the desktop, such as GNOME Keyring or KWallet, reached over D-Bus with the Secret Service API.

So a copy of the home directory, such as a backup, does not give access to the account. It is no defence against a program that the same user runs while the keyring is unlocked: Linux keyrings generally do not tell one program from another.

`Firebase.initializeApp` waits for the keyring, for 3 seconds at most, so `currentUser` is right as soon as it returns. The user is never asked to unlock it.

**Without a keyring** (not installed, locked, or a machine with no desktop) the session is kept in memory only and ends with the app; a message in the log says so. A session stored earlier comes back at the next start with the keyring unlocked, unless somebody signs in or out before. To write the session in a file that is **not encrypted** instead, when there is no keyring:

```dart
FirebaseAuthRest.allowUnencryptedSession = true; // before Firebase.initializeApp
```

To keep the session in memory only, always, before the sign-in:

```dart
await FirebaseAuth.instance.setPersistence(Persistence.NONE);
```

## Limits

- **Sign-in in a browser window** (`signInWithProvider`, `signInWithPopup`) and **phone numbers** are not implemented: their methods throw an `UnimplementedError`.
- **SMS as a second factor** is not supported, only TOTP is. If an account has both, the resolver lists only the TOTP factors. If it has only SMS, it cannot sign in: the error is a `FirebaseAuthException` with the code `second-factor-required`, without a resolver.
- **API key:** one restricted to some websites or mobile apps is refused with `app-not-authorized`.
- **App Check:** no token is sent. A project that enforces it for Authentication refuses the requests.
- **`User.refreshToken`** is empty, as on the other native platforms.
