## 0.1.0

- Initial version: `firebase_auth` for Linux in pure Dart, with TOTP multi-factor authentication.
- The session is encrypted with a key in the system keyring. Without a keyring it is kept in memory only, unless `FirebaseAuthRest.allowUnencryptedSession` is set. A session in clear text, of a version before the release, is encrypted, or deleted where there is no keyring.
