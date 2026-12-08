import 'package:firebase_auth/firebase_auth.dart' show FirebaseAuthException;
import 'package:firebase_ui_auth/firebase_ui_auth.dart'
    show AuthCancelledException;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rummikub_assistant/screens/auth_screen.dart';

void main() {
  FirebaseAuthException auth(String code) => FirebaseAuthException(code: code);

  test('says nothing when the player cancels', () {
    expect(googleSignInErrorMessage(AuthCancelledException()), isNull);
    for (final code in [
      'popup-closed-by-user',
      'cancelled-popup-request',
      'user-cancelled',
      'web-context-cancelled',
    ]) {
      expect(googleSignInErrorMessage(auth(code)), isNull, reason: code);
    }
  });

  test('explains the failures a player can act on', () {
    expect(
        googleSignInErrorMessage(auth('popup-blocked')), contains('pop-ups'));
    expect(
      googleSignInErrorMessage(
          auth('account-exists-with-different-credential')),
      contains('email and password'),
    );
    expect(googleSignInErrorMessage(auth('network-request-failed')),
        contains('internet'));
    expect(googleSignInErrorMessage(auth('operation-not-allowed')),
        contains('not set up'));
    expect(googleSignInErrorMessage(auth('unauthorized-domain')),
        contains('not set up'));
  });

  test('never shows a raw error', () {
    final message = googleSignInErrorMessage(
      PlatformException(code: 'sign_in_failed', message: 'ApiException: 10'),
    );
    expect(
        message,
        'Google sign-in failed. '
        'Try again, or use your email and password.');
    expect(googleSignInErrorMessage(auth('internal-error')), message);
  });
}
