// To run it, create the Linux project first:
//   flutter create --platforms=linux .
//   flutter run -d linux
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Replace them with the options of the Web or Windows app of your Firebase
  // project, where anonymous sign-in must be enabled.
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: 'demo',
      appId: '1:0:web:0',
      messagingSenderId: '0',
      projectId: 'demo-desktop-rest',
    ),
  );

  runApp(const MaterialApp(home: SessionPage()));
}

/// Shows who is signed in, also after a restart of the app.
class SessionPage extends StatefulWidget {
  /// Creates the page.
  const new({super.key});

  @override
  State<SessionPage> createState() => _SessionPageState();
}

class _SessionPageState extends State<SessionPage> {
  final Stream<User?> _users = FirebaseAuth.instance.authStateChanges();
  String _error = '';

  Future<void> _toggle() async {
    var error = '';
    try {
      final auth = FirebaseAuth.instance;
      auth.currentUser == null
          ? await auth.signInAnonymously()
          : await auth.signOut();
    } on FirebaseAuthException catch (e) {
      error = '${e.code}: ${e.message}';
    }
    if (mounted) setState(() => _error = error);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: StreamBuilder(
        stream: _users,
        builder: (context, snapshot) =>
            Text('User: ${snapshot.data?.uid ?? 'nobody'}\n$_error'),
      ),
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _toggle,
      label: const Text('Sign in or out'),
    ),
  );
}
