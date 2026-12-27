// To run it, create the Linux project first:
//   flutter create --platforms=linux .
//   flutter run -d linux
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_firestore_desktop_rest/cloud_firestore_desktop_rest.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Replace them with the options of the Web or Windows app of your Firebase
  // project, whose Security Rules must let anybody read and write `greetings`.
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: 'demo',
      appId: '1:0:web:0',
      messagingSenderId: '0',
      projectId: 'demo-desktop-rest',
    ),
  );

  // Nobody signs in here. An app with signed-in users returns their ID token.
  CloudFirestoreRest.idTokenSource = (_) async => null;

  runApp(const MaterialApp(home: GreetingPage()));
}

/// Writes a document and shows it as the server keeps it.
class GreetingPage extends StatefulWidget {
  /// Creates the page.
  const new({super.key});

  @override
  State<GreetingPage> createState() => _GreetingPageState();
}

class _GreetingPageState extends State<GreetingPage> {
  String _greeting = 'Not written yet.';

  Future<void> _write() async {
    String greeting;
    try {
      final document = FirebaseFirestore.instance.doc('greetings/linux');
      await document.set({
        'text': 'Hello from Linux',
        'at': FieldValue.serverTimestamp(),
      });
      final data = (await document.get()).data()!;
      greeting = '${data['text']}, ${(data['at'] as Timestamp).toDate()}';
    } on FirebaseException catch (e) {
      greeting = '${e.code}: ${e.message}';
    }
    if (mounted) setState(() => _greeting = greeting);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(child: Text(_greeting)),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _write,
      label: const Text('Write the greeting'),
    ),
  );
}
