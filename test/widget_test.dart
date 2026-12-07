import 'package:flutter_test/flutter_test.dart';
import 'package:wifi_audit_app/main.dart';

void main() {
  testWidgets('App smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const WifiAuditApp());
    expect(find.text('InfoTree Wi-Fi Infrastructure CheckList'), findsOneWidget);
  });
}
