import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:athletiq/screens/fitness/positioning_countdown_overlay.dart';

void main() {
  Widget buildOverlay({
    required int? seconds,
    bool isChecking = false,
    VoidCallback? onCancel,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: Stack(
          children: [
            PositioningCountdownOverlay(
              seconds: seconds,
              isChecking: isChecking,
              onCancel: onCancel ?? () {},
            ),
          ],
        ),
      ),
    );
  }

  testWidgets('shows each countdown value and animates to the next', (
    tester,
  ) async {
    await tester.pumpWidget(buildOverlay(seconds: 5));
    expect(find.text('5'), findsOneWidget);

    await tester.pumpWidget(buildOverlay(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('4'), findsOneWidget);
    expect(find.text('5'), findsNothing);
  });

  testWidgets('shows analysis state and supports countdown cancellation', (
    tester,
  ) async {
    var cancelled = false;

    await tester.pumpWidget(
      buildOverlay(seconds: 5, onCancel: () => cancelled = true),
    );
    await tester.tap(find.text('Cancel'));
    expect(cancelled, isTrue);

    await tester.pumpWidget(buildOverlay(seconds: null, isChecking: true));
    expect(find.text('Checking Position...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Cancel'), findsNothing);
  });
}
