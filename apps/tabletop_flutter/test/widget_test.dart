import 'package:flutter_test/flutter_test.dart';
import 'package:tabletop_flutter/main.dart';

void main() {
  testWidgets('lobby renders the shared-table introduction and game shelf',
      (tester) async {
    await tester.view.setPhysicalSize(const Size(1200, 1800));
    await tester.view.setDevicePixelRatio(1);
    await tester.pumpWidget(const TabletopApp());

    expect(find.text('tabletop'), findsOneWidget);
    expect(find.text('The game shelf'), findsOneWidget);
    expect(find.text('PICK A GAME.\nBRING EVERYONE IN.'), findsOneWidget);
  });
}
