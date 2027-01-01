import 'package:material_ui/material_ui.dart';
import 'apps/guard_app.dart';
import 'theme/skipq_theme.dart';

/// Standalone entrypoint for the SkipQ Guard App.
/// Build APK: flutter build apk --release -t lib/main_guard.dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SkipQGuardApp());
}

class SkipQGuardApp extends StatelessWidget {
  const SkipQGuardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SkipQ Guard',
      debugShowCheckedModeBanner: false,
      theme: buildSkipQTheme(),
      home: const GuardAppRoot(),
    );
  }
}
