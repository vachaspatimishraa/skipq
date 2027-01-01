import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:skipq/main.dart';
import 'package:skipq/widgets/skipq_logo.dart';

void main() {
  testWidgets('SkipQ customer app boots with logo to splash then login with zero prototype bar', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const SkipQCustomerApp());
    expect(find.byType(SkipQLogo), findsOneWidget);
    expect(find.text('SkipQ'), findsOneWidget);
    expect(find.text('FRICTIONLESS CHECKOUT'), findsOneWidget);

    // Advance past splash timer and let mock SharedPreferences resolve
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Welcome to SkipQ'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
    expect(find.byType(SkipQLogo), findsOneWidget);
    // Ensure old prototype switcher labels are gone
    expect(find.text('Mall Backend'), findsNothing);
    expect(find.text('Super-Admin'), findsNothing);
  });
}
