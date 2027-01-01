import 'package:material_ui/material_ui.dart';
import 'apps/mall_app.dart';
import 'theme/skipq_theme.dart';

/// Standalone entrypoint for the SkipQ Mall Backend Portal.
/// Run: flutter run -d chrome -t lib/main_mall.dart
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SkipQMallApp());
}

class SkipQMallApp extends StatelessWidget {
  const SkipQMallApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SkipQ Mall Backend',
      debugShowCheckedModeBanner: false,
      theme: buildSkipQTheme(),
      home: const MallAppRoot(),
    );
  }
}
