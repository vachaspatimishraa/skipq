import 'package:material_ui/material_ui.dart';
import 'apps/customer_app.dart';
import 'theme/skipq_theme.dart';

/// Default entrypoint: REAL SkipQ Customer App (no prototype tab bar).
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SkipQCustomerApp());
}

class SkipQCustomerApp extends StatelessWidget {
  const SkipQCustomerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SkipQ',
      debugShowCheckedModeBanner: false,
      theme: buildSkipQTheme(),
      home: const CustomerAppRoot(),
    );
  }
}
