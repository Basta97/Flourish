import 'package:flourish/shared/widgets/readable_width.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [popupDim],
        builder: (context, child) => ReadableWidth(child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (_) => const AlertDialog(content: Text('Hello')),
                ),
                child: Text('${MediaQuery.sizeOf(context).width}'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('phones keep the full width', (tester) async {
    await pump(tester, const Size(400, 800));
    expect(find.text('400.0'), findsOneWidget);
    expect(tester.getSize(find.byType(Scaffold)).width, 400);
  });

  testWidgets('tablets get a centred column that reports its width', (
    tester,
  ) async {
    await pump(tester, const Size(1280, 800));
    expect(find.text('${ReadableWidth.maxWidth}'), findsOneWidget);
    final scaffold = tester.getRect(find.byType(Scaffold));
    expect(scaffold.width, ReadableWidth.maxWidth);
    expect(scaffold.center.dx, 640);
  });

  testWidgets('margins dim with a dialog and a tap there closes it', (
    tester,
  ) async {
    await pump(tester, const Size(1280, 800));
    expect(popupDim.color.a, 0);
    await tester.tap(find.byType(TextButton));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
    expect(popupDim.color.a, greaterThan(0));
    await tester.tapAt(const Offset(40, 400));
    await tester.pumpAndSettle();
    expect(find.text('Hello'), findsNothing);
    expect(popupDim.color.a, 0);
  });
}
