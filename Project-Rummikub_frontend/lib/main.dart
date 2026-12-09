import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'firebase_options.dart';
import 'providers/game_provider.dart';
import 'screens/auth_screen.dart';
import 'screens/home_shell.dart';
import 'widgets/tabletop.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize Firebase with platform-specific options
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // A local run on a PC without Google credentials keeps its scores in the
  // Firestore emulator (run_dev.ps1 and run_demo.ps1 pass its host:port).
  const emulator = String.fromEnvironment('FIRESTORE_EMULATOR');
  if (emulator.isNotEmpty) {
    final at = emulator.lastIndexOf(':');
    FirebaseFirestore.instance.useFirestoreEmulator(
      emulator.substring(0, at),
      int.parse(emulator.substring(at + 1)),
    );
  }

  runApp(const RummikubApp());
}

class RummikubApp extends StatelessWidget {
  const RummikubApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider(
      create: (_) => GameProvider(),
      child: MaterialApp(
        title: 'Rummikub Smart Assistant',
        // The table's wood and cream; screens without their own theme use it.
        theme: tableTheme,
        home: const AuthGate(),
      ),
    );
  }
}

/// AuthGate widget that listens to authentication state changes
/// and shows the appropriate screen based on user login status.
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        // Show loading indicator while checking auth state
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            backgroundColor: TableColors.tableNear,
            body: Center(
              child: CircularProgressIndicator(color: TableColors.wood),
            ),
          );
        }

        // If user is logged in, show the main hub
        if (snapshot.hasData) {
          return const HomeShell();
        }

        // If user is not logged in, show AuthScreen
        return const AuthScreen();
      },
    );
  }
}
