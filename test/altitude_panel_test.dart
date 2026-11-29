import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/widgets/altitude_panel.dart';

Widget wrap(Widget child) =>
    MaterialApp(home: Scaffold(body: Center(child: child)));

AltitudePanel panel({
  required bool expanded,
  required String type,
  VoidCallback? onToggleExpanded,
  ValueChanged<String>? onTypeChanged,
}) =>
    AltitudePanel(
      altitude: 30.4,
      expanded: expanded,
      type: type,
      speed: 1.0,
      distance: 12,
      onToggleExpanded: onToggleExpanded ?? () {},
      onTypeChanged: onTypeChanged ?? (_) {},
    );

void main() {
  testWidgets('收起时显示海拔数值、海拔标签和向下箭头，点击可展开', (tester) async {
    var toggled = false;
    await tester.pumpWidget(wrap(panel(
      expanded: false,
      type: 'walk',
      onToggleExpanded: () => toggled = true,
    )));

    expect(find.text('30m'), findsOneWidget);
    expect(find.text('海拔'), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_down), findsOneWidget);
    expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);

    await tester.tap(find.text('海拔'));
    expect(toggled, isTrue);
  });

  testWidgets('展开时显示速度里程与三个运动模式，无收起箭头与对勾', (tester) async {
    await tester.pumpWidget(wrap(panel(expanded: true, type: 'walk')));

    expect(find.text('30m'), findsOneWidget);
    expect(find.text('海拔'), findsOneWidget);
    expect(find.text('速度'), findsOneWidget);
    expect(find.text('3.6 km/h'), findsOneWidget);
    expect(find.text('里程'), findsOneWidget);
    expect(find.text('12 m'), findsOneWidget);
    // 展开后无收起箭头
    expect(find.byIcon(Icons.keyboard_arrow_up), findsNothing);

    final chips = find.byType(ChoiceChip);
    expect(chips, findsNWidgets(3));
    for (int i = 0; i < 3; i++) {
      expect(tester.widget<ChoiceChip>(chips.at(i)).showCheckmark, isFalse);
    }
    expect(tester.widget<ChoiceChip>(chips.at(0)).selected, isTrue);
    expect(tester.widget<ChoiceChip>(chips.at(1)).selected, isFalse);
    expect(tester.widget<ChoiceChip>(chips.at(2)).selected, isFalse);
  });

  testWidgets('点击运动模式回传类型，点击面板收起', (tester) async {
    String? chosen;
    var toggled = false;
    await tester.pumpWidget(wrap(panel(
      expanded: true,
      type: 'walk',
      onToggleExpanded: () => toggled = true,
      onTypeChanged: (t) => chosen = t,
    )));

    await tester.tap(find.byType(ChoiceChip).at(1));
    expect(chosen, 'bike');
    // 选择 chip 不应触发收起
    expect(toggled, isFalse);

    await tester.tap(find.text('海拔'));
    expect(toggled, isTrue);
  });

  testWidgets('数值字号为 11 且不加粗', (tester) async {
    await tester.pumpWidget(wrap(panel(expanded: true, type: 'walk')));
    final text = tester.widget<Text>(find.text('30m'));
    expect(text.style?.fontSize, 11);
    expect(text.style?.fontWeight, FontWeight.w500);
  });
}
