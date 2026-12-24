import 'package:flutter_test/flutter_test.dart';
import 'package:pos_pro/app.dart';

void main() {
  testWidgets('shows POS PRO dashboard', (tester) async {
    await tester.pumpWidget(const PosProApp());
    expect(find.text('POS PRO'), findsOneWidget);
    expect(find.text('Restaurant overview'), findsOneWidget);
  });
}
