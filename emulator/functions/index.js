const { onCall, HttpsError } = require('firebase-functions/v2/https');

const region = 'europe-west1';

exports.echo = onCall({ region }, (request) => ({ received: request.data }));

exports.whoami = onCall({ region }, (request) => {
  if (!request.auth) throw new HttpsError('unauthenticated', 'Sign in first.');
  return { uid: request.auth.uid };
});

exports.refuse = onCall({ region }, () => {
  throw new HttpsError('failed-precondition', 'Not now.', { reason: 'test' });
});

exports.crash = onCall({ region }, () => {
  throw new Error('Never shown to the caller.');
});
