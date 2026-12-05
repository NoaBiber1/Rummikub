import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

/// Returns the signed-in user's Firebase ID token, or null when signed out.
typedef IdTokenProvider = Future<String?> Function();

/// Every backend route except `/health` needs `Authorization: Bearer <token>`.
/// Null without Firebase (widget tests) or a signed-in user; the backend then
/// answers 401.
Future<String?> currentIdToken() async {
  if (Firebase.apps.isEmpty) return null;
  return FirebaseAuth.instance.currentUser?.getIdToken();
}

/// JSON request headers, with the ID token from [idToken] when there is one.
Future<Map<String, String>> backendHeaders(IdTokenProvider idToken) async {
  final token = await idToken();
  return {
    'Content-Type': 'application/json',
    if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
  };
}

/// What to tell the user when the backend answers 401.
const signInAgainMessage =
    'Your sign-in has expired. Please sign out and sign in again.';
