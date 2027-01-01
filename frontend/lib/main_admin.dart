import 'package:material_ui/material_ui.dart';
import 'apps/admin_app.dart';
import 'theme/skipq_theme.dart';

/// Standalone entrypoint for the SkipQ Super-Admin Portal.
/// Run: flutter run -d chrome -t lib/main_admin.dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SkipQAdminApp());
}

class SkipQAdminApp extends StatelessWidget {
  const SkipQAdminApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SkipQ Super-Admin',
      debugShowCheckedModeBanner: false,
      theme: buildSkipQTheme(),
      home: const AdminAppRoot(),
    );
  }
}
