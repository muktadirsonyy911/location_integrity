// Captures the pub.dev screenshots. Run from example/ with a device attached:
//
//   flutter drive --driver=test_driver/screenshot_driver.dart \
//     --target=screenshot_test/screenshots.dart
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:location_integrity_example/main.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('screenshots', (tester) async {
    await tester.pumpWidget(const ExampleApp());
    await binding.convertFlutterSurfaceToImage();
    await tester.pumpAndSettle();

    Future<void> shot(String button, String name, {bool device = false}) async {
      final toggle = find.byType(Switch);
      final on = tester.widget<Switch>(toggle).value;
      if (on != device) await tester.tap(toggle);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle(const Duration(seconds: 1));
      await binding.takeScreenshot(name);
    }

    await shot('Normal', '1_normal');
    await shot('Teleport', '2_teleport');
    await shot('Joystick route', '3_joystick');
    await shot('Clock set back', '4_clock');
    await shot('Mock GPS', '5_device_checks', device: true);
  });
}
