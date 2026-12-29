import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rummikub_assistant/models/models.dart';
import 'package:rummikub_assistant/providers/game_provider.dart';
import 'package:rummikub_assistant/screens/account_screen.dart';
import 'package:rummikub_assistant/services/firebase_service.dart';

/// Firebase stand-in: no Firebase app is touched.
class FakeAccount extends FirebaseService {
  FakeAccount({
    this.name = 'Dana',
    this.tiles = 7,
    this.error,
    this.hangs = false,
  });

  String name;
  int tiles;
  Object? error;

  /// Never answers, as on a connection that was lost.
  bool hangs;
  final renames = <String>[];
  int signOuts = 0;

  @override
  String? get currentUserEmail => 'dana@example.com';

  @override
  Future<UserProfile?> getCurrentUserProfile() async {
    if (hangs) return Completer<UserProfile?>().future;
    if (error != null) throw error!;
    return UserProfile(
        uid: 'u1', displayName: name, tilesBeatingAlgorithm: tiles);
  }

  @override
  Future<void> updateDisplayName(String displayName) async {
    renames.add(displayName);
    name = displayName.trim();
  }

  @override
  Future<void> signOut() async => signOuts++;
}

Future<GameProvider> pump(
  WidgetTester tester,
  FirebaseService firebase, {
  bool settle = true,
}) async {
  final provider = GameProvider();
  await tester.pumpWidget(
    ChangeNotifierProvider<GameProvider>.value(
      value: provider,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => AccountScreen(firebaseService: firebase),
                  ),
                ),
                child: const Text('Open account'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open account'));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // A spinner never settles.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }
  return provider;
}

void main() {
  testWidgets('shows the name, email and tiles beating the algorithm',
      (tester) async {
    await pump(tester, FakeAccount());

    expect(find.byKey(const ValueKey('account-name')), findsOneWidget);
    expect(find.text('Dana'), findsOneWidget);
    expect(find.text('D'), findsOneWidget);
    expect(find.text('dana@example.com'), findsOneWidget);
    expect(find.text('7 tiles beating the algorithm'), findsOneWidget);
  });

  testWidgets('renames the player', (tester) async {
    final firebase = FakeAccount();
    await pump(tester, firebase);

    await tester.tap(find.text('Edit display name'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('display-name-field')),
      'Noa',
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(firebase.renames, ['Noa']);
    expect(find.text('Noa'), findsOneWidget);
  });

  testWidgets('cancelling the rename changes nothing', (tester) async {
    final firebase = FakeAccount();
    await pump(tester, firebase);

    await tester.tap(find.text('Edit display name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(firebase.renames, isEmpty);
    expect(find.text('Dana'), findsOneWidget);
  });

  testWidgets('offers a retry when the profile cannot be loaded',
      (tester) async {
    final firebase = FakeAccount(error: Exception('offline'));
    await pump(tester, firebase);

    expect(find.textContaining('Could not load your profile'), findsOneWidget);
    final edit = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('Edit display name'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
    );
    expect(edit.onPressed, isNull);

    firebase.error = null;
    await tester.tap(find.textContaining('Could not load your profile'));
    await tester.pumpAndSettle();

    expect(find.text('7 tiles beating the algorithm'), findsOneWidget);
  });

  testWidgets('a profile that never arrives ends in a retry, not a spinner',
      (tester) async {
    final firebase = FakeAccount(hangs: true);
    await pump(tester, firebase, settle: false);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    // The rest of the page does not wait for it.
    expect(find.text('Sign out'), findsOneWidget);

    await tester.pump(const Duration(seconds: 10));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);

    firebase.hangs = false;
    await tester.tap(find.textContaining('Could not load your profile'));
    await tester.pumpAndSettle();
    expect(find.text('7 tiles beating the algorithm'), findsOneWidget);
  });

  testWidgets('signing out ends the game and pops to the first screen',
      (tester) async {
    final firebase = FakeAccount();
    final provider = await pump(tester, firebase);
    provider.updateGameState(
      GameState(
        board: const [],
        rack: [Tile(id: 'r1', color: 'RED', value: 1)],
      ),
    );

    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();

    expect(firebase.signOuts, 1);
    expect(find.text('Open account'), findsOneWidget);
    expect(provider.gameState.rack, isEmpty);
  });
}
