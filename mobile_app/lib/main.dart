import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'services/classification_engine.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(OffloadApp(engine: ClassificationEngine()));
}

class OffloadApp extends StatelessWidget {
  final ClassificationEngine engine;
  const OffloadApp({super.key, required this.engine});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Offload Classifier',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: Colors.indigo, useMaterial3: true),
      home: HomeScreen(engine: engine),
    );
  }
}
