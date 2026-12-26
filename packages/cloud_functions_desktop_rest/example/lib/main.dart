// To run it, create the desktop project first, on Linux or on Windows:
//   flutter create --platforms=linux .      # or windows
//   flutter run -d linux                    # or windows
import 'package:cloud_functions/cloud_functions.dart';
import 'package:cloud_functions_desktop_rest/cloud_functions_desktop_rest.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Replace them with the options of your Firebase project. On Linux, use
  // those of its Web or Windows app.
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: 'demo',
      appId: '1:0:web:0',
      messagingSenderId: '0',
      projectId: 'demo-desktop-rest',
    ),
  );

  // Nobody signs in here. An app with signed-in users returns their ID token.
  CloudFunctionsRest.idTokenSource = (_) async => null;

  runApp(const MaterialApp(home: HelloPage()));
}

/// Calls the function `hello` and shows its answer.
class HelloPage extends StatefulWidget {
  /// Creates the page.
  const HelloPage({super.key});

  @override
  State<HelloPage> createState() => _HelloPageState();
}

class _HelloPageState extends State<HelloPage> {
  String _answer = 'Not called yet.';

  Future<void> _call() async {
    String answer;
    try {
      final result = await FirebaseFunctions.instance
          .httpsCallable('hello')
          .call<Object?>({'name': 'Ada'});
      answer = '${result.data}';
    } on FirebaseFunctionsException catch (e) {
      answer = '${e.code}: ${e.message}';
    }
    if (mounted) setState(() => _answer = answer);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(child: Text(_answer)),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _call,
      label: const Text('Call hello'),
    ),
  );
}
