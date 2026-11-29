import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_footprints/widgets/track_range_chip.dart';

void main() {
  testWidgets('悬浮时间条显示范围并可点击', (tester) async {
    var tapped = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: TrackRangeChip(
            label: '2026-11-01 至 2026-11-30',
            onTap: () => tapped = true,
          ),
        ),
      ),
    ));

    expect(find.text('2026-11-01 至 2026-11-30'), findsOneWidget);
    expect(find.byIcon(Icons.date_range), findsOneWidget);
    expect(find.byIcon(Icons.expand_more), findsOneWidget);

    await tester.tap(find.text('2026-11-01 至 2026-11-30'));
    expect(tapped, isTrue);
  });

  testWidgets('时间条字号与海拔面板一致（11px）', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: TrackRangeChip(
              label: '2026-11-28 08:05 ~ 18:30', onTap: () {}),
        ),
      ),
    ));
    final text = tester.widget<Text>(find.text('2026-11-28 08:05 ~ 18:30'));
    expect(text.style?.fontSize, 11);
  });
}
