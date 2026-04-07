import 'package:flutter_test/flutter_test.dart';

import 'package:etvid/main.dart';

void main() {
  testWidgets('Subtitle editor shell renders', (WidgetTester tester) async {
    await tester.pumpWidget(const EtVidApp());

    expect(find.text('EtVid Subtitle Studio'), findsOneWidget);
    expect(find.text('Import Video'), findsOneWidget);
    expect(find.text('Select a video to start subtitle authoring.'), findsOneWidget);
  });
}
