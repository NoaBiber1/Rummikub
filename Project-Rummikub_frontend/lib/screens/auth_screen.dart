import 'package:firebase_auth/firebase_auth.dart' as fba;
import 'package:firebase_ui_auth/firebase_ui_auth.dart';
import 'package:firebase_ui_oauth/firebase_ui_oauth.dart';
import 'package:firebase_ui_oauth_google/firebase_ui_oauth_google.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/models.dart';
import '../widgets/auth_brand.dart';
import '../widgets/rummikub_tiles.dart';
import '../widgets/tabletop.dart';

/// Authentication screen using Firebase UI Auth: email/password or Google.
///
/// Visual chrome is custom; sign-in, registration, and password reset still
/// go through [EmailForm] and [ForgotPasswordView]. Google sign-in needs the
/// Google provider enabled in the Firebase console (and the app's SHA-1 for
/// Android); desktop builds also need `--dart-define=GOOGLE_CLIENT_ID=...`.
/// On web it is a Firebase popup, so Hosting must not send
/// `Cross-Origin-Opener-Policy: same-origin` (see `firebase.json`).
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

/// OAuth web client id; only desktop builds use it (web signs in with a
/// Firebase popup, Android and iOS with their own Google config).
const googleClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');

bool get googleSignInAvailable =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS ||
    googleClientId.isNotEmpty;

/// What to tell the player when Google sign-in fails, or null when there is
/// nothing to say (they closed the popup or the account picker themselves).
String? googleSignInErrorMessage(Object error) {
  if (error is AuthCancelledException) return null;
  if (error is fba.FirebaseAuthException) {
    switch (error.code) {
      case 'popup-closed-by-user':
      case 'cancelled-popup-request':
      case 'user-cancelled':
      case 'web-context-cancelled':
        return null;
      case 'popup-blocked':
        return 'The browser blocked the Google sign-in window. '
            'Allow pop-ups for this site and try again.';
      case 'account-exists-with-different-credential':
        return 'This email already has an account with a password. '
            'Log in with your email and password instead.';
      case 'network-request-failed':
        return 'No connection to Google. Check your internet and try again.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'operation-not-allowed':
      case 'unauthorized-domain':
        return 'Google sign-in is not set up for this site yet. '
            'Use your email and password for now.';
    }
  }
  return 'Google sign-in failed. Try again, or use your email and password.';
}

class _AuthScreenState extends State<AuthScreen> {
  AuthAction _action = AuthAction.signIn;
  final EmailAuthProvider _emailProvider = EmailAuthProvider();

  /// The web signs in with a Firebase popup; see [_WebGoogleProvider].
  Widget _googleButton(BuildContext context) {
    const loading = SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
    void onError(Exception error) {
      debugPrint('Google sign-in failed: $error');
      final message = googleSignInErrorMessage(error);
      if (message == null || !context.mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    if (kIsWeb) {
      return OAuthProviderButtonBase(
        key: const ValueKey('google-sign-in'),
        provider: _webGoogle,
        label: 'Sign in with Google',
        action: _action,
        loadingIndicator: loading,
        onError: onError,
      );
    }
    return GoogleSignInButton(
      key: const ValueKey('google-sign-in'),
      clientId: googleClientId,
      action: _action,
      loadingIndicator: loading,
      onError: onError,
    );
  }

  late final _webGoogle = _WebGoogleProvider();

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: authTheme(),
      child: FirebaseUIActions(
        actions: [
          ForgotPasswordAction((context, email) {
            Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => _ForgotPasswordPage(email: email),
              ),
            );
          }),
        ],
        child: Scaffold(
          body: _AuthTable(
            decorated: true,
            card: Column(
              children: [
                _AuthModeToggle(
                  action: _action,
                  onChanged: (action) {
                    setState(() => _action = action);
                  },
                ),
                const SizedBox(height: 20),
                EmailForm(
                  action: _action,
                  provider: _emailProvider,
                  showPasswordVisibilityToggle: true,
                  style: const EmailFormStyle(
                    signInButtonVariant: ButtonVariant.filled,
                  ),
                ),
                if (googleSignInAvailable) ...[
                  const SizedBox(height: 16),
                  const _OrDivider(),
                  const SizedBox(height: 16),
                  _googleButton(context),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Google sign-in on the web: the same Firebase popup the Google button opens
/// there, without the `google_sign_in` plugin. That plugin starts Google
/// Identity Services as soon as the button is built and, with no OAuth client
/// id (the web needs none for the popup), logged an `initTokenClient` error
/// on every load.
class _WebGoogleProvider extends OAuthProvider {
  @override
  final providerId = 'google.com';

  @override
  final fba.GoogleAuthProvider firebaseAuthProvider = fba.GoogleAuthProvider()
    ..setCustomParameters(const {'prompt': 'select_account'});

  @override
  final style = const GoogleProviderButtonStyle();

  @override
  bool supportsPlatform(TargetPlatform platform) => kIsWeb;

  @override
  Future<void> logOutProvider() async {}

  // Mobile and desktop sign-in never run on the web.
  @override
  ProviderArgs get desktopSignInArgs => throw UnsupportedError('web only');

  @override
  OAuthCredential fromDesktopAuthResult(AuthResult result) =>
      throw UnsupportedError('web only');

  @override
  void mobileSignIn(AuthAction action) => throw UnsupportedError('web only');
}

/// The login screens' tabletop: the wordmark on the wall and [card] lying on
/// the table, its top edge just over the horizon. [decorated] lays a run and
/// a group of tiles beside the card when the window is wide enough.
class _AuthTable extends StatelessWidget {
  const _AuthTable({
    required this.card,
    this.decorated = false,
    this.onBack,
  });

  final Widget card;
  final bool decorated;
  final VoidCallback? onBack;

  static const _cardWidth = 420.0;

  /// How far the card reaches up over the horizon.
  static const _overlap = 36.0;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final horizon = safe.top + (size.height * 0.27).clamp(150.0, 240.0);
        final mid = size.width / 2;
        final tiles = decorated && size.width >= 980;
        return SingleChildScrollView(
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: size.height),
            child: TableBackdrop(
              horizon: horizon,
              // The stacks stand clear of the card.
              gap: _cardWidth + 60,
              child: SizedBox(
                width: size.width,
                child: Stack(
                  children: [
                    Column(
                      children: [
                        SizedBox(
                          height: horizon - _overlap,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              24,
                              safe.top + 12,
                              24,
                              20,
                            ),
                            child: const Center(
                              child: RummikubHelperWordmark(),
                            ),
                          ),
                        ),
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            0,
                            16,
                            32 + safe.bottom,
                          ),
                          child: ConstrainedBox(
                            constraints:
                                const BoxConstraints(maxWidth: _cardWidth),
                            child: AuthFormCard(child: card),
                          ),
                        ),
                      ],
                    ),
                    if (tiles) ...[
                      Positioned(
                        right: mid + _cardWidth / 2 + 50,
                        top: horizon + 190,
                        child: _TileRow(
                          angle: -0.12,
                          tiles: [
                            for (var v = 1; v <= 4; v++)
                              Tile(id: 'deco-red-$v', color: 'RED', value: v),
                          ],
                        ),
                      ),
                      Positioned(
                        left: mid + _cardWidth / 2 + 50,
                        top: horizon + 250,
                        child: _TileRow(
                          angle: 0.1,
                          tiles: [
                            for (final color in [
                              'BLUE',
                              'BLACK',
                              'YELLOW',
                              'RED'
                            ])
                              Tile(id: 'deco-7-$color', color: color, value: 7),
                          ],
                        ),
                      ),
                    ],
                    if (onBack != null)
                      Positioned(
                        left: 8 + safe.left,
                        top: 8 + safe.top,
                        child: IconButton(
                          tooltip: 'Back',
                          onPressed: onBack,
                          icon: const Icon(Icons.arrow_back_rounded),
                          color: TableColors.ink,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A few real tiles lying on the table: decoration only.
class _TileRow extends StatelessWidget {
  const _TileRow({required this.tiles, required this.angle});

  final List<Tile> tiles;
  final double angle;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: IgnorePointer(
        child: Transform.rotate(
          angle: angle,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final tile in tiles)
                Padding(
                  padding: const EdgeInsets.only(right: 3),
                  child: TileView(tile: tile, look: TileLook.flat),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OrDivider extends StatelessWidget {
  const _OrDivider();

  @override
  Widget build(BuildContext context) {
    const line = Expanded(child: Divider(color: TableColors.line));
    return const Row(
      children: [
        line,
        Padding(
          padding: EdgeInsets.symmetric(horizontal: 12),
          child: Text('or', style: TextStyle(color: TableColors.muted)),
        ),
        line,
      ],
    );
  }
}

class _AuthModeToggle extends StatelessWidget {
  const _AuthModeToggle({required this.action, required this.onChanged});

  final AuthAction action;
  final ValueChanged<AuthAction> onChanged;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: TableColors.tan,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: TableColors.line),
      ),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            Expanded(
              child: _ToggleTab(
                label: 'Login',
                selected: action == AuthAction.signIn,
                onTap: () => onChanged(AuthAction.signIn),
              ),
            ),
            Expanded(
              child: _ToggleTab(
                label: 'Sign Up',
                selected: action == AuthAction.signUp,
                onTap: () => onChanged(AuthAction.signUp),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToggleTab extends StatelessWidget {
  const _ToggleTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? TableColors.wood : Colors.transparent,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : TableColors.brown,
            ),
          ),
        ),
      ),
    );
  }
}

class _ForgotPasswordPage extends StatelessWidget {
  const _ForgotPasswordPage({this.email});

  final String? email;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: authTheme(),
      child: Scaffold(
        body: _AuthTable(
          onBack: () => Navigator.of(context).pop(),
          card: ForgotPasswordView(email: email),
        ),
      ),
    );
  }
}
