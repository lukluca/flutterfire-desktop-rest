// To run it, create the Linux project first:
//   flutter create --platforms=linux .
//   flutter run -d linux
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Flutter registers firebase_core_desktop_rest by itself. The options are
  // required: use those of the Web or Windows app of your Firebase project.
  final app = await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: 'demo',
      appId: '1:0:web:0',
      messagingSenderId: '0',
      projectId: 'demo-desktop-rest',
    ),
  );

  runApp(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: Text('${app.name}: project ${app.options.projectId}'),
        ),
      ),
    ),
  );
}
