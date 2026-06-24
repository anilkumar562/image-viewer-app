// This is a basic Flutter widget test.
//
// To perform an interaction with a widget in your test, use the WidgetTester
// utility in the flutter_test package. For example, you can send tap and scroll
// gestures. You can also use WidgetTester to find child widgets in the widget
// tree, read text, and verify that the values of widget properties are correct.

import 'package:flutter_test/flutter_test.dart';

import 'package:image_viewer/main.dart';

void main() {
  testWidgets('Shows SKU input and preview controls', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const MyApp());

    expect(find.text('SKU Image Viewer'), findsOneWidget);
    expect(find.text('Scan SKU'), findsOneWidget);
    expect(find.text('Fetch Preview'), findsNothing);
    expect(find.text('Scan or enter a SKU to auto search.'), findsOneWidget);
  });
}
